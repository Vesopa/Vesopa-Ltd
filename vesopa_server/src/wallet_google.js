const jwt = require('jsonwebtoken');

/**
 * The Google Wallet half of the pass system: credentials, the REST client, the
 * four pass templates and the signed "Add to Google Wallet" link.
 *
 * Deliberately free of express and of the database. Everything here is a pure
 * function of its arguments plus, at the edges, an HTTP call — which is what
 * makes it testable without an issuer account, and what let the whole of this
 * file be verified before the service-account key existed.
 *
 * Vocabulary, because Google's two nouns are easy to swap by accident:
 *
 *   class   the template. One per office per kind. Holds the programme name,
 *           the logo, the terms. Changing it changes every card already in
 *           every customer's phone, which is the point.
 *   object  one person's card. Holds their name, their points, their barcode.
 *           Points at a class.
 *
 * There are two ways to get a card into a phone and this module supports both:
 *
 *   by reference  the class and object are created at Google over REST first,
 *                 and the link carries only the object's id. The link stays
 *                 short. This is the normal path.
 *   inline        the whole class and object travel inside the signed link and
 *                 Google creates them on first save. No REST call, no OAuth —
 *                 useful before the service account has issuer permission, and
 *                 the only path that works if walletobjects is unreachable.
 *                 The link gets long, and past ~1800 characters browsers
 *                 truncate it, so this is a fallback and not the default.
 */

const WALLET_API = 'https://walletobjects.googleapis.com/walletobjects/v1';
const TOKEN_URL = 'https://oauth2.googleapis.com/token';
const SAVE_PREFIX = 'https://pay.google.com/gp/v/save/';
const SCOPE = 'https://www.googleapis.com/auth/wallet_object.issuer';

// Google truncates nothing itself; browsers do. Anything past this and the
// save link may arrive at pay.google.com incomplete, which presents as a
// blank "something went wrong" page with no clue as to why.
const SAFE_JWT_LENGTH = 1800;

/**
 * The five passes this system issues, stated once.
 *
 * One row per kind, carrying both halves of the world: what Apple calls it and
 * what Google calls it. They are registered together because they are the same
 * decision — "a gift card" is one product, and having its Apple identifier in
 * a plist, its Google resource in this file and its label in a template is how
 * the three drift apart.
 *
 *   appleType   the pass type identifier registered at developer.apple.com.
 *               Fixed for the life of the certificate: changing it invalidates
 *               every pass already in every phone, so these are effectively
 *               permanent.
 *   appleStyle  Apple's pass style. `storeCard` for anything with a balance or
 *               a scheme behind it, `coupon` for an offer with an end date,
 *               `generic` for identity.
 *   classResource / objectResource   the Google Wallet REST resources.
 *   payloadKey  the key this kind takes inside a save JWT.
 *
 * Note where the two platforms disagree, because it is not a mistake: Apple
 * models the *shape* of the card and Google models what it is *for*, so all
 * five are one Apple style while Google gives most of them their own resource.
 *
 * WHY ALL FIVE ARE eventTicket
 *
 * They used to be three storeCards, a generic and a coupon — the style that
 * described each card best. They are all `eventTicket` now, and none of them is
 * an event.
 *
 * iOS honours `groupingIdentifier` on `eventTicket` and `boardingPass` and on
 * nothing else. Without it a venue's five cards sit as five separate items in
 * the wallet, and a customer holding cards from three venues has fifteen things
 * to scroll past looking for the one they want. With it, each venue collapses
 * into one stack. The only other way to group them would be a pass type ID and
 * a certificate *per venue*, which is a certificate to issue and renew for
 * every customer we sign.
 *
 * So the style is chosen for the grouping behaviour rather than the semantics,
 * which is a trade worth naming: `eventTicket` also gives a 98pt strip instead
 * of a 144pt one, which is what makes a membership card look like a card rather
 * than a full-screen poster.
 *
 * `appleType`, `classResource`, `objectResource` and `payloadKey` are all
 * unchanged. Nothing is re-issued and no customer re-downloads anything.
 */
const PASS_TYPES = {
  loyalty: {
    label: 'Loyalty Card',
    appleType: 'pass.com.vesopa.loyalty',
    appleStyle: 'eventTicket',
    classResource: 'loyaltyClass',
    objectResource: 'loyaltyObject',
    payloadKey: 'loyaltyObjects',
  },
  // "Membership" to a customer, `customer` in this codebase since before the
  // Apple identifiers existed. The internal name is not worth a rename across
  // four tables and a settings screen; the label is what anybody sees.
  customer: {
    label: 'Membership Card',
    appleType: 'pass.com.vesopa.membership',
    appleStyle: 'eventTicket',
    classResource: 'genericClass',
    objectResource: 'genericObject',
    payloadKey: 'genericObjects',
  },
  giftcard: {
    label: 'Gift Card',
    appleType: 'pass.com.vesopa.giftcard',
    appleStyle: 'eventTicket',
    classResource: 'giftCardClass',
    objectResource: 'giftCardObject',
    payloadKey: 'giftCardObjects',
  },
  staff: {
    label: 'Staff Card',
    appleType: 'pass.com.vesopa.staff',
    appleStyle: 'eventTicket',
    classResource: 'genericClass',
    objectResource: 'genericObject',
    payloadKey: 'genericObjects',
  },
  promo: {
    label: 'Promotion',
    // `promotions`, plural, and not a typo. The certificate Apple issued says
    // pass.com.vesopa.promotions, and the certificate is the authority — it is
    // already issued and cannot be renamed. A .pkpass whose passTypeIdentifier
    // differs from its signing certificate by one letter is rejected with an
    // error that does not name the field.
    appleType: 'pass.com.vesopa.promotions',
    appleStyle: 'eventTicket',
    classResource: 'offerClass',
    objectResource: 'offerObject',
    payloadKey: 'offerObjects',
  },
};

/**
 * The order a venue's cards appear in, top to bottom, inside its stack.
 *
 * Ours, not Apple's — iOS has no key for it, so it is applied wherever passes
 * are listed: the back office, the join page, and the till's list.
 *
 * Ordered by how urgently somebody needs the card in their hand. Staff first
 * because it opens a till at the start of a shift; loyalty last because it is
 * the one the customer opens deliberately rather than under pressure.
 */
const CARD_ORDER = ['staff', 'customer', 'giftcard', 'promo', 'loyalty'];

/** Sort any list of things carrying a `kind` into [CARD_ORDER]. */
function byCardOrder(a, b) {
  const rank = (k) => {
    const at = CARD_ORDER.indexOf(k);
    return at === -1 ? CARD_ORDER.length : at;
  };
  return rank(a) - rank(b);
}

/** The Google resources behind each kind. Derived, so it cannot disagree. */
const KINDS = Object.fromEntries(
  Object.entries(PASS_TYPES).map(([kind, t]) => [
    kind,
    { classResource: t.classResource, objectResource: t.objectResource },
  ])
);

/** The key each kind takes in a save JWT's payload. Also derived. */
const PAYLOAD_KEYS = Object.fromEntries(
  Object.entries(PASS_TYPES).map(([kind, t]) => [kind, t.payloadKey])
);

class WalletError extends Error {
  constructor(message, status) {
    super(message);
    this.name = 'WalletError';
    this.status = status || 502;
  }
}

/**
 * Google accepts `[a-zA-Z0-9._-]` and nothing else in the half of an id that
 * follows the issuer number. An office is identified by its contact email, so
 * the `@` and the dots have to go somewhere: lower-cased, every disallowed run
 * collapsed to a single dash.
 *
 * Truncating is safe but collisions are not, so the tail carries a short hash
 * of the full input. Two offices at the same domain with long local parts would
 * otherwise flatten onto one class and share a loyalty programme.
 */
function idSuffix(...parts) {
  const raw = parts
    .map((p) => String(p == null ? '' : p))
    .join('-')
    .toLowerCase();
  // Dashes trimmed with a loop: /^-+|-+$/ is slow on a long run of dashes.
  let cleaned = raw.replace(/[^a-z0-9._-]+/g, '-');
  let a = 0;
  let b = cleaned.length;
  while (a < b && cleaned[a] === '-') a++;
  while (b > a && cleaned[b - 1] === '-') b--;
  cleaned = cleaned.slice(a, b);
  if (cleaned.length <= 80) return cleaned || 'x';

  let hash = 0;
  for (let i = 0; i < raw.length; i += 1) {
    hash = (hash * 31 + raw.charCodeAt(i)) >>> 0;
  }
  return `${cleaned.slice(0, 72)}-${hash.toString(36)}`;
}

/**
 * Reads the Google credentials out of the environment.
 *
 * Both shapes are accepted because both are what people actually have:
 * GOOGLE_WALLET_SA_FILE pointing at the JSON key Google hands you, or the
 * email and key pasted in as two variables (which is what a pm2 ecosystem file
 * or a container secret usually carries). The file wins if both are set.
 *
 * Never throws on a missing configuration. An office with no wallet
 * credentials must still be able to load the back office and sell — the routes
 * check `configured` and answer 503 with a readable reason instead.
 */
function readConfig(env = process.env) {
  const problems = [];
  let email = String(env.GOOGLE_WALLET_SA_EMAIL || '').trim();
  let key = String(env.GOOGLE_WALLET_SA_KEY || '');

  const file = String(env.GOOGLE_WALLET_SA_FILE || '').trim();
  if (file) {
    try {
      // Required lazily: a deployment that configures the key inline should not
      // need the file to exist, and requiring fs at module scope in a file this
      // otherwise pure invites someone to reach for it.
      const parsed = JSON.parse(require('fs').readFileSync(file, 'utf8'));
      email = String(parsed.client_email || email).trim();
      key = String(parsed.private_key || key);
    } catch (e) {
      problems.push(`GOOGLE_WALLET_SA_FILE could not be read: ${e.message}`);
    }
  }

  // A key pasted into an env var arrives with literal backslash-n rather than
  // newlines, and a PEM with no line breaks fails to parse with an error that
  // says nothing useful about why.
  if (key.includes('\\n')) key = key.replace(/\\n/g, '\n');
  key = key.trim();

  const issuerId = String(env.GOOGLE_WALLET_ISSUER_ID || '').trim();
  const origins = String(env.GOOGLE_WALLET_ORIGINS || '')
    .split(/[,\s]+/)
    .map((s) => s.trim())
    .filter(Boolean);

  if (!issuerId) problems.push('GOOGLE_WALLET_ISSUER_ID is not set');
  else if (!/^\d{10,25}$/.test(issuerId)) {
    problems.push(`GOOGLE_WALLET_ISSUER_ID "${issuerId}" is not an issuer number`);
  }
  if (!email) problems.push('No service-account email (GOOGLE_WALLET_SA_EMAIL or _SA_FILE)');
  else if (!/^[^@\s]+@[^@\s]+\.iam\.gserviceaccount\.com$/.test(email)) {
    problems.push(`"${email}" is not a service-account address`);
  }
  if (!key) problems.push('No signing key (GOOGLE_WALLET_SA_KEY or _SA_FILE)');
  else if (!key.includes('BEGIN') || !key.includes('PRIVATE KEY')) {
    problems.push('The signing key is not a PEM private key');
  }
  if (!origins.length) {
    problems.push('GOOGLE_WALLET_ORIGINS is not set (the sites the save button appears on)');
  }

  // What a newly created class claims about itself. DRAFT means "not submitted"
  // and its passes are savable only by the accounts on the issuer's test list;
  // UNDER_REVIEW is the class asking Google for publishing access, and is the
  // right default because it is the state a class has to reach before anyone
  // outside the test list can be given a card. APPROVED is Google's to set and
  // claiming it here achieves nothing.
  const reviewStatus =
    String(env.GOOGLE_WALLET_REVIEW_STATUS || '').trim().toUpperCase() ||
    'UNDER_REVIEW';

  return {
    issuerId,
    email,
    key,
    origins,
    reviewStatus,
    configured: problems.length === 0,
    problems,
  };
}

// ---------------------------------------------------------------------------
// Templates. One builder per kind, each returning the class and the object.
// ---------------------------------------------------------------------------

/** Only send an image field if there is actually a URL; Google rejects empty. */
function image(url, description) {
  if (!url) return undefined;
  return {
    sourceUri: { uri: String(url) },
    contentDescription: {
      defaultValue: { language: 'en-GB', value: description || 'Logo' },
    },
  };
}

function text(value) {
  return { defaultValue: { language: 'en-GB', value: String(value) } };
}

/** '2026-06-19' as 'June 2026'; anything else as it came. */
function monthYear(value) {
  const m = /^(\d{4})-(\d{2})/.exec(String(value || ''));
  if (!m) return value ? String(value) : '';
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  return `${months[Number(m[2]) - 1] || m[2]} ${m[1]}`;
}

/** Points history as short lines: "+12  →  117   17 Dec". Blank when none. */
function recentLines(history) {
  return (history || [])
    .filter((h) => h && h.at && Number(h.points))
    .slice(0, 5)
    .map((h) => {
      const when = new Date(h.at).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'Europe/London' });
      const n = Number(h.points);
      const moved = `${n > 0 ? '+' : '−'}${Math.abs(Math.round(n * 100) / 100)}`;
      return `${moved}  →  ${Math.round(Number(h.balance_after || 0) * 100) / 100}   ${when}`;
    })
    .join('\n');
}

/** A row of "label / value" on the face of the card. Blanks are dropped. */
function textModules(pairs) {
  return pairs
    .filter(([, v]) => v !== undefined && v !== null && String(v).trim() !== '')
    .map(([header, body], i) => ({ id: `m${i}`, header: String(header), body: String(body) }));
}

/**
 * The barcode.
 *
 * QR by default because that is what a phone camera and a 2D scanner both
 * read, and because a loyalty number long enough to be unguessable does not fit
 * a readable CODE_128. `alternateText` matters more than it looks: it is what
 * the customer reads out when the scanner will not focus.
 */
function barcode(value, alternateText) {
  if (!value) return undefined;
  return {
    type: 'QR_CODE',
    value: String(value),
    alternateText: String(alternateText || value),
  };
}

/**
 * Builds the class and object for one pass.
 *
 * `brand` is the office's row from epos_wallet_settings; `subject` is the
 * person or promotion the card is for. Returns `{ classId, objectId, klass,
 * object }` — `klass` rather than `class`, which is a reserved word.
 */
function buildPass({ kind, config, office, brand = {}, subject = {} }) {
  if (!KINDS[kind]) throw new WalletError(`Unknown pass kind "${kind}"`, 400);
  const { issuerId, reviewStatus } = config;

  // A venue's own Google Wallet profile (venue_looks.js `google`, set on the
  // brand by wallet.js applyLook): its own class ids, modules, links, place,
  // callbacks and Smart Tap. A venue without one is built exactly as before.
  const g = brand.google || {};
  const own = g.classIds && g.classIds[kind];
  const classId = own ? `${issuerId}.${own}` : `${issuerId}.${idSuffix(office, kind)}`;
  const objectId = own
    ? `${issuerId}.${own}.${idSuffix(subject.id)}`
    : `${issuerId}.${idSuffix(office, kind, subject.id)}`;

  const issuerName = brand.issuer_name || brand.program_name || 'Vesopa';
  const programName = brand.program_name || issuerName;
  const logo = image(brand.logo_url, `${issuerName} logo`);
  const hero = image(brand.hero_url, `${issuerName}`);
  const hexBackgroundColor = brand.hex_background || undefined;

  // Google requires terms on a loyalty or offer class and shows them under
  // "Details". A programme with no terms written is worse than a bland default.
  const terms =
    brand.terms ||
    g.terms ||
    `Issued by ${issuerName}. This card is not a payment card and has no cash value. ` +
      `Points and offers are subject to the terms displayed in store.`;

  const links = [];
  if (brand.homepage_url) {
    links.push({ uri: brand.homepage_url, description: 'Website', id: 'site' });
  }
  if (brand.support_phone) {
    links.push({ uri: `tel:${brand.support_phone}`, description: 'Call us', id: 'phone' });
  }
  if (g.links) {
    // The venue's own links in place of the receipt's website (owner,
    // 2026-11-19: the club's site and vesopaepos.com); the phone stays,
    // unless the venue's list has its own (owner, 2026-12-17: "call us
    // showing twice").
    const own = g.links.map((l, i) => ({ uri: l.uri, description: l.description, id: l.id || `link${i}` }));
    const hasPhone = own.some((l) => /^tel:/i.test(l.uri)) || (g.tiles || []).some((t) => /^tel:/i.test(String(t.uri)));
    links.splice(0, links.length, ...own, ...(hasPhone ? [] : links.filter((l) => l.id === 'phone')));
  }
  // On the class only. Google shows a class's links and an object's links
  // both, so the same list on each showed every link twice (owner,
  // 2026-12-17, the Google card's links).
  const linksModuleData = links.length ? { uris: links } : undefined;

  // What the venue's profile adds to a class of either kind.
  const smartTap = g.smartTap && !brand.no_smart_tap;
  const classExtras = {
    multipleDevicesAndHoldersAllowedStatus: 'MULTIPLE_HOLDERS',
    imageModulesData: g.images
      ? g.images.map((im, i) => ({ id: `image${i}`, mainImage: image(im.uri, im.description) }))
      : undefined,
    messages: g.messages
      ? g.messages.map((m, i) => ({ id: m.id || `message${i}`, header: m.header, body: m.body, messageType: 'TEXT' }))
      : undefined,
    // Google's save and delete calls (wallet.js POST /wallet/google/callback).
    // updateRequestUrl is deprecated by Google and not sent.
    callbackOptions: g.callbackUrl ? { url: g.callbackUrl, updateRequestUrl: g.updateUrl || undefined } : undefined,
    // Where the club is: Google offers the card on the lock screen nearby.
    merchantLocations: g.merchantLocations || undefined,
    // Hold near reader: a Smart Tap reader set up with the redemption
    // issuer's collector ID reads the object's smartTapRedemptionValue, the
    // same code the QR carries, and types it into the till like a scan.
    enableSmartTap: smartTap ? true : undefined,
    redemptionIssuers: smartTap ? [String(g.redemptionIssuer || issuerId)] : undefined,
  };
  const classTexts = (terms) => textModules([...(g.texts || []), ['Terms', terms]]);
  const tapValue = smartTap ? String(subject.card_number || subject.id || '') || undefined : undefined;
  const wordmark = image(g.wordmark, `${issuerName}`);

  if (kind === 'loyalty' && g.poster && g.poster.loyalty) {
    return posterCard();
  }

  if (kind === 'loyalty') {
    return {
      classId,
      objectId,
      klass: {
        id: classId,
        issuerName,
        programName,
        programLogo: logo,
        heroImage: hero,
        hexBackgroundColor,
        reviewStatus,
        countryCode: 'GB',
        ...classExtras,
        wideProgramLogo: wordmark,
        homepageUri: g.homepage ? { uri: g.homepage.uri, description: g.homepage.description } : undefined,
        locations: g.locations || undefined,
        accountNameLabel: g.loyalty && g.loyalty.accountNameLabel,
        accountIdLabel: g.loyalty && g.loyalty.accountIdLabel,
        rewardsTierLabel: g.loyalty && g.loyalty.rewardsTierLabel,
        rewardsTier: g.loyalty && g.loyalty.rewardsTier,
        // Found in the Google Wallet app by searching for the club, with
        // sign-up and sign-in on the members' site.
        discoverableProgram: g.discoverable
          ? {
              merchantSignupInfo: {
                signupWebsite: { uri: g.discoverable.signup, description: 'Join' },
                // Only where the signup page takes Google's POST of them.
                signupSharedDatas: g.discoverable.share || undefined,
              },
              merchantSigninInfo: { signinWebsite: { uri: g.discoverable.signin || g.discoverable.signup } },
              state: g.discoverable.state || 'TRUSTED_TESTERS',
            }
          : undefined,
        linksModuleData,
        textModulesData: classTexts(terms),
      },
      object: {
        id: objectId,
        classId,
        state: subject.state || 'ACTIVE',
        accountId: String(subject.card_number || subject.id || ''),
        accountName: String(subject.name || ''),
        barcode: barcode(subject.card_number || subject.id, subject.card_number),
        smartTapRedemptionValue: tapValue,
        locations: g.locations || undefined,
        // The two numbers on the face of a loyalty card. `loyaltyPoints` is the
        // headline; `secondaryLoyaltyPoints` is the tier, which Google has no
        // field for and which is far too useful to leave off the card.
        loyaltyPoints: {
          label: 'Points',
          balance: { int: Number(subject.points || 0) },
        },
        secondaryLoyaltyPoints: subject.tier
          ? { label: 'Tier', balance: { string: String(subject.tier) } }
          : undefined,
        textModulesData: textModules([
          // The membership number, not the card number. They are two halves of
          // the same thing — 999800001 is what the scanner reads, 1 is what the
          // member reads out on the phone — and only one of them is worth
          // printing in words.
          ['Member no', subject.member_no],
          ['Scheme', subject.scheme],
          ['Member since', subject.member_since],
          ['Phone', subject.phone],
        ]),
      },
    };
  }

  if (kind === 'giftcard') {
    // Google's gift card object carries the balance itself, in a currency
    // object rather than as text, which is what makes the phone show "£25.00"
    // in the right place and update it when the till spends some of it.
    const money = (minor, currency) => ({
      micros: Math.round(Number(minor || 0) * 10000),
      currencyCode: currency || 'GBP',
    });
    return {
      classId,
      objectId,
      klass: {
        id: classId,
        issuerName,
        reviewStatus,
        countryCode: 'GB',
        programLogo: logo,
        heroImage: hero,
        hexBackgroundColor,
        // The card's own title, not the loyalty programme's: a venue running a
        // rewards scheme and selling gift cards is running two things.
        merchantName: issuerName,
        localizedMerchantName: text(issuerName),
        // Google shows these two under the balance, and a gift card with no
        // stated terms is the one people ring up about.
        allowMultipleUsersPerObject: false,
        linksModuleData,
        textModulesData: textModules([['Terms', terms]]),
      },
      object: {
        id: objectId,
        classId,
        state: subject.state || 'ACTIVE',
        cardNumber: String(subject.card_number || subject.id || ''),
        balance: money(subject.balance_minor, subject.currency),
        // Google will not accept a balance without the moment it was true.
        // Without it the phone shows a figure with no date and no way for the
        // holder to tell whether it is this morning's or last Christmas's.
        balanceUpdateTime: subject.balance_at || new Date().toISOString(),
        barcode: barcode(subject.card_number || subject.id, subject.card_number),
        validTimeInterval: subject.expires_on
          ? { end: { date: `${subject.expires_on}T23:59:59.000Z` } }
          : undefined,
        textModulesData: textModules([
          ['Issued', subject.issued_on],
          ['Expires', subject.expires_on],
          ['For', subject.name],
        ]),
      },
    };
  }

  if (kind === 'promo') {
    return {
      classId,
      objectId,
      klass: {
        id: classId,
        issuerName,
        provider: issuerName,
        title: subject.title || programName,
        // The offer is redeemed by showing the phone at the counter, not by
        // typing a code into a website.
        redemptionChannel: 'INSTORE',
        reviewStatus,
        countryCode: 'GB',
        programLogo: logo,
        heroImage: hero,
        hexBackgroundColor,
        details: subject.details || terms,
        finePrint: terms,
        linksModuleData,
      },
      object: {
        id: objectId,
        classId,
        state: subject.state || 'ACTIVE',
        barcode: barcode(subject.card_number || subject.id, subject.card_number),
        // An offer with no end date stays in the wallet for ever and is a
        // support call waiting to happen, so the promotion's own end date is
        // carried through when it has one.
        validTimeInterval: subject.ends_on
          ? { end: { date: `${subject.ends_on}T23:59:59.000Z` } }
          : undefined,
        textModulesData: textModules([
          ['Offer', subject.details],
          ['Valid until', subject.ends_on],
        ]),
      },
    };
  }

  /**
   * The members' card as a Generic pass, laid out like the Apple poster card
   * (owner, 2026-12-17: "why the pass is not designed like apple"): the
   * club's name, the member's scheme over their name in large type, the
   * match picture, then Points, Tier and Member No in one row and the QR.
   * A loyalty card cannot do this: its large line is the programme's name,
   * the same for everyone. Google Wallet's Generic template rules
   * (developers.google.com/wallet/generic/resources/template): one card row
   * puts the hero picture above it; the list line and the details are
   * chosen here, so nothing shows twice.
   *
   * Its own class (venue_looks.js google.poster.loyalty), a Generic one, so
   * a member adds it once; their old loyalty card is told so and expires
   * when the new one is saved (wallet.js).
   */
  function posterCard() {
    const posterClass = `${issuerId}.${g.poster.loyalty}`;
    const posterObject = `${posterClass}.${idSuffix(subject.id)}`;
    const T = (id, header, body) =>
      body === undefined || body === null || String(body).trim() === ''
        ? null
        : { id, header: String(header), body: String(body) };
    const points = Number(subject.points || 0);
    const pointsText = Number.isInteger(points) ? String(points) : String(Math.round(points * 100) / 100);
    const since = monthYear(subject.member_since);
    const field = (path) => ({ firstValue: { fields: [{ fieldPath: path }] } });
    const tiles = (g.tiles || [])
      .map((t, i) => ({ ...t, uri: t.uri === '@rewards' ? subject.rewards_url : t.uri, sortIndex: i + 1 }))
      .filter((t) => t.uri)
      .map((t) => ({
        header: text(t.header),
        body: t.body ? text(t.body) : undefined,
        image: image(t.image, t.header),
        uri: t.uri,
        sortIndex: t.sortIndex,
      }));
    // A venue offer while it runs (owner, 2026-12-18: Christmas offer): a row
    // on the front, first in the details, its own banner in place of the
    // how-to picture and a message (wallet.js sends the notification once).
    const offer = brand.offer && brand.offer.active ? brand.offer : null;
    const offerMessage = offer
      ? {
          id: offer.id,
          header: offer.headline || offer.title,
          body: offer.body,
          messageType: 'TEXT',
          displayInterval: offer.until ? { end: { date: `${offer.until}T23:59:59Z` } } : undefined,
        }
      : null;
    const details = [
      ...(offer ? ["object.textModulesData['offer']"] : []),
      ...(g.texts || []).map((_, i) => `class.textModulesData['about${i}']`),
      "object.textModulesData['recent']",
      "object.textModulesData['card']",
      ...links.map((l) => `class.linksModuleData.uris['${l.id}']`),
      "class.textModulesData['terms']",
    ];
    return {
      classId: posterClass,
      objectId: posterObject,
      resource: 'customer',
      offerMessage,
      klass: {
        id: posterClass,
        ...classExtras,
        // One picture in the details: scan or tap at the bar, with the
        // contactless mark (owner, 2026-12-17).
        imageModulesData: offer && brand.offer_banner_url
          ? [{ id: 'offer', mainImage: image(brand.offer_banner_url, `${offer.title}: ${offer.body}`) }]
          : brand.howto_url
            ? [{ id: 'howto', mainImage: image(brand.howto_url, 'Scan the QR or tap your phone at the bar to earn and spend points') }]
            : undefined,
        // The moving shine round the QR (Google's only animation).
        securityAnimation: g.shimmer ? { animationType: 'FOIL_SHIMMER' } : undefined,
        classTemplateInfo: {
          cardTemplateOverride: {
            // Two to a row, as Google's 2026 layout sets them.
            cardRowTemplateInfos: [
              { twoItems: { startItem: field("object.textModulesData['points']"), endItem: field("object.textModulesData['tier']") } },
              { twoItems: { startItem: field("object.textModulesData['memberno']"), endItem: field("object.textModulesData['since']") } },
              ...(offer ? [{ oneItem: { item: field("object.textModulesData['offer']") } }] : []),
            ],
          },
          // Google Wallet's home tile: the club's name, then the points under
          // it in plain text, as a stored-value card shows its balance (owner,
          // 2026-12-18).
          listTemplateOverride: {
            firstRowOption: { fieldOption: { fields: [{ fieldPath: "object.textModulesData['club']" }] } },
            secondRowOption: { fields: [{ fieldPath: "object.textModulesData['summary']" }] },
          },
          detailsTemplateOverride: {
            detailsItemInfos: details.map((path) => ({ item: field(path) })),
          },
        },
        textModulesData: [
          ...(g.texts || []).map(([header, body], i) => T(`about${i}`, header, body)),
          T('terms', 'Terms', terms),
        ].filter(Boolean),
        linksModuleData,
      },
      object: {
        id: posterObject,
        classId: posterClass,
        state: subject.state || 'ACTIVE',
        cardTitle: text(issuerName),
        subheader: text(subject.scheme || 'Member'),
        header: text(subject.name || 'Member'),
        logo,
        // The crest and the club's name across the top: dark by day, white at
        // night. Sent every time, because an object is PATCHed and a wide
        // logo left from an earlier card would otherwise stay (owner,
        // 2026-12-18: white name on the day card).
        wideLogo: wordmark,
        heroImage: image(brand.poster_url || brand.hero_url, `${issuerName} members' card`),
        hexBackgroundColor: hexBackgroundColor || '#0E0D0F',
        barcode: barcode(subject.card_number || subject.id, subject.card_number),
        smartTapRedemptionValue: tapValue,
        textModulesData: [
          T('points', 'Points', pointsText),
          T('tier', 'Tier', subject.tier || 'Member'),
          T('memberno', 'Member No', subject.member_no),
          // The line under the club's name on Google Wallet's home: the
          // points only (owner, 2026-12-18).
          offer ? T('offer', offer.title, offer.body) : null,
          T('club', 'Club', issuerName),
          T('summary', 'Points', `${pointsText} ${pointsText === '1' ? 'point' : 'points'}`),
          T('since', 'Member Since', since),
          T('card', 'Card Number', subject.card_number),
          // Points earned and spent, newest first (owner, 2026-12-17: "how
          // can I see the points received or redeemed").
          T('recent', 'Recent Points', recentLines(subject.history)),
        ].filter(Boolean),
        // The latest points change, as a notification on the phone. One at
        // a time: each change replaces the last.
        messages: offerMessage || subject.points_message
          ? [
              offerMessage,
              subject.points_message
                ? { id: subject.points_message.id, header: subject.points_message.header, body: subject.points_message.body, messageType: 'TEXT_AND_NOTIFY' }
                : null,
            ].filter(Boolean)
          : undefined,
        // The option tiles; the rewards tile opens this member's own page.
        valueAddedModuleData: tiles.length ? tiles : undefined,
      },
      // The card it replaces, so wallet.js can tell it and, once this one is
      // saved, expire it.
      legacy: g.classIds && g.classIds.loyalty
        ? { classId: `${issuerId}.${g.classIds.loyalty}`, objectId: `${issuerId}.${g.classIds.loyalty}.${idSuffix(subject.id)}` }
        : undefined,
    };
  }

  // customer and staff are both generic passes. A generic class is nearly
  // empty by design — everything visible lives on the object, which is why
  // these two share a class and still look completely different.
  const isStaff = kind === 'staff';
  return {
    classId,
    objectId,
    resource: kind,
    klass: {
      id: classId,
      issuerName,
      reviewStatus,
      ...classExtras,
      textModulesData: g.texts ? classTexts(terms) : undefined,
      linksModuleData,
    },
    object: {
      id: objectId,
      classId,
      state: subject.state || 'ACTIVE',
      // cardTitle, header, logo and hexBackgroundColor are the four fields a
      // generic object cannot be created without.
      cardTitle: text(issuerName),
      header: text(subject.name || (isStaff ? 'Staff' : 'Member')),
      subheader: text(isStaff ? subject.role || 'Staff' : programName),
      logo,
      wideLogo: wordmark,
      heroImage: hero,
      hexBackgroundColor: hexBackgroundColor || (isStaff ? '#1f2937' : '#0f5132'),
      barcode: barcode(subject.card_number || subject.id, subject.card_number),
      smartTapRedemptionValue: tapValue,
      textModulesData: isStaff
        ? textModules([
            ['Staff', subject.name],
            ['Role', subject.role],
            ['Card', subject.card_number],
          ])
        : textModules([
            ['Member', subject.name],
            ['Member no', subject.member_no],
          ['Scheme', subject.scheme],
            ['Card', subject.card_number],
            ['Discount', subject.discount],
            ['Phone', subject.phone],
          ]),
    },
  };
}

/**
 * Strips `undefined` recursively.
 *
 * JSON.stringify already drops undefined properties, but the Wallet REST API
 * is also sent objects that survived a round trip through code that checks
 * `'field' in object`, and an explicitly-undefined key there reads as present.
 * Cheaper to normalise once than to reason about it at each call site.
 */
function prune(value) {
  if (Array.isArray(value)) return value.map(prune).filter((v) => v !== undefined);
  if (value && typeof value === 'object') {
    const out = {};
    for (const [k, v] of Object.entries(value)) {
      const pruned = prune(v);
      if (pruned !== undefined) out[k] = pruned;
    }
    return out;
  }
  return value;
}

// ---------------------------------------------------------------------------
// The signed save link.
// ---------------------------------------------------------------------------

/**
 * Signs an "Add to Google Wallet" link.
 *
 * `payload` is either `{ ids: [...] }` — the short form, for objects that
 * already exist at Google — or `{ klass, object, kind }` for the inline form.
 *
 * Returns `{ url, length, tooLong }`. `tooLong` is reported rather than thrown
 * because a link over the safe length usually still works; it is the caller's
 * job to prefer the short form when it can, and the back office shows the
 * warning so the length problem is visible before a customer meets it.
 */
function saveUrl({ config, kind, ids, klass, object }) {
  if (!config.configured) {
    throw new WalletError(`Google Wallet is not configured: ${config.problems.join('; ')}`, 503);
  }
  const key = PAYLOAD_KEYS[kind];
  if (!key) throw new WalletError(`Unknown pass kind "${kind}"`, 400);

  const payload = {};
  if (ids && ids.length) {
    payload[key] = ids.map((id) => ({ id: String(id) }));
  } else if (object) {
    payload[key] = [prune(object)];
    if (klass) {
      payload[`${key.replace(/Objects$/, 'Classes')}`] = [prune(klass)];
    }
  } else {
    throw new WalletError('A save link needs either object ids or an object', 400);
  }

  const token = jwt.sign(
    {
      iss: config.email,
      aud: 'google',
      typ: 'savetowallet',
      iat: Math.floor(Date.now() / 1000),
      origins: config.origins,
      payload,
    },
    config.key,
    { algorithm: 'RS256' }
  );

  const url = `${SAVE_PREFIX}${token}`;
  return { url, token, length: url.length, tooLong: token.length > SAFE_JWT_LENGTH };
}

// ---------------------------------------------------------------------------
// The REST client.
// ---------------------------------------------------------------------------

/**
 * Exchanges the service-account key for an access token.
 *
 * Cached until a minute before it expires. The exchange is the first thing that
 * fails when the key is wrong, and its error body is the single most useful
 * diagnostic in the whole integration, so it is passed through verbatim rather
 * than flattened to "authentication failed".
 */
function makeTokenSource(config, fetchImpl = fetch) {
  let cached = null;

  return async function accessToken() {
    if (cached && cached.expires > Date.now() + 60_000) return cached.token;

    const now = Math.floor(Date.now() / 1000);
    const assertion = jwt.sign(
      { iss: config.email, scope: SCOPE, aud: TOKEN_URL, iat: now, exp: now + 3600 },
      config.key,
      { algorithm: 'RS256' }
    );

    const res = await fetchImpl(TOKEN_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        assertion,
      }).toString(),
    });

    const body = await res.text();
    if (!res.ok) {
      throw new WalletError(`Google refused the service-account key: ${body}`, 502);
    }
    const parsed = JSON.parse(body);
    cached = {
      token: parsed.access_token,
      expires: Date.now() + Number(parsed.expires_in || 3600) * 1000,
    };
    return cached.token;
  };
}

/**
 * A REST client for walletobjects.
 *
 * `fetchImpl` is injectable so the whole of this can be driven in a test
 * without an issuer account; nothing else in here knows the difference.
 */
/** Class fields a venue's profile adds that Google may refuse until set up. */
const OPTIONAL_CLASS_FIELDS = ['enableSmartTap', 'redemptionIssuers', 'discoverableProgram', 'callbackOptions', 'merchantLocations'];

function makeClient(config, fetchImpl = fetch) {
  const accessToken = makeTokenSource(config, fetchImpl);

  async function call(method, path, body) {
    const token = await accessToken();
    const res = await fetchImpl(`${WALLET_API}${path}`, {
      method,
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
      },
      body: body === undefined ? undefined : JSON.stringify(prune(body)),
    });

    const raw = await res.text();
    let parsed = null;
    try {
      parsed = raw ? JSON.parse(raw) : null;
    } catch {
      parsed = null;
    }

    if (!res.ok) {
      const message =
        (parsed && parsed.error && parsed.error.message) || raw || res.statusText;
      const err = new WalletError(message, res.status);
      err.googleStatus = res.status;
      throw err;
    }
    return parsed;
  }

  return {
    /**
     * Creates the class if it is missing, updates it if it is not.
     *
     * A blind POST answers 409 on the second deploy and a blind PUT answers 404
     * on the first, so both are tried. PUT rather than PATCH: the class is
     * generated whole from the office's settings every time, and a PATCH would
     * leave a field that had been cleared in the back office still set at
     * Google.
     */
    async upsertClass(kind, klass) {
      const { classResource } = KINDS[kind];
      const put = async (k) => {
        try {
          return await call('PUT', `/${classResource}/${encodeURIComponent(k.id)}`, k);
        } catch (e) {
          if (e.googleStatus !== 404) throw e;
          return call('POST', `/${classResource}`, k);
        }
      };
      try {
        return await put(klass);
      } catch (e) {
        // Smart Tap, discovery and callbacks are extras a venue's profile
        // asks for; one Google will not take yet (Smart Tap before the
        // issuer has a collector key) must not stop the card being issued.
        const extras = OPTIONAL_CLASS_FIELDS.filter((f) => klass[f] !== undefined);
        if (e.googleStatus !== 400 || !extras.length) throw e;
        const plain = { ...klass };
        for (const f of extras) delete plain[f];
        let saved = await put(plain);
        // Then each extra on its own, so one Google refuses (it says only
        // "invalid argument") does not take the others with it. Smart Tap's
        // two fields go together.
        const groups = [];
        for (const f of extras) {
          if (f === 'redemptionIssuers' && extras.includes('enableSmartTap')) continue;
          groups.push(f === 'enableSmartTap' && extras.includes('redemptionIssuers') ? [f, 'redemptionIssuers'] : [f]);
        }
        const kept = {};
        const dropped = [];
        let because = e.message;
        for (const group of groups) {
          const attempt = { ...plain, ...kept };
          for (const f of group) attempt[f] = klass[f];
          try {
            saved = await put(attempt);
            for (const f of group) kept[f] = klass[f];
          } catch (err) {
            if (err.googleStatus !== 400) throw err;
            dropped.push(...group);
            because = err.message;
          }
        }
        return dropped.length ? { ...saved, droppedFields: dropped, droppedBecause: because } : saved;
      }
    },

    /**
     * Same shape for objects, with one difference that matters: an existing
     * object is PATCHed, not replaced. The object holds the customer's points,
     * and a PUT built from a stale read would set the balance back.
     */
    async upsertObject(kind, object) {
      const { objectResource } = KINDS[kind];
      const send = async (o) => {
        try {
          return await call('PATCH', `/${objectResource}/${encodeURIComponent(o.id)}`, o);
        } catch (e) {
          if (e.googleStatus !== 404) throw e;
          return call('POST', `/${objectResource}`, o);
        }
      };
      try {
        return await send(object);
      } catch (e) {
        // As for the class: the Smart Tap value never stops a card.
        if (e.googleStatus !== 400 || object.smartTapRedemptionValue === undefined) throw e;
        const { smartTapRedemptionValue, ...plain } = object; // eslint-disable-line no-unused-vars
        return send(plain);
      }
    },

    /** Changes the named fields of an object that exists; nothing else. */
    async patchObject(kind, objectId, fields) {
      const { objectResource } = KINDS[kind];
      return call('PATCH', `/${objectResource}/${encodeURIComponent(objectId)}`, fields);
    },

    /** Adds a message to a card; TEXT_AND_NOTIFY also shows it on the phone. */
    async addMessage(kind, objectId, message) {
      const { objectResource } = KINDS[kind];
      return call('POST', `/${objectResource}/${encodeURIComponent(objectId)}/addMessage`, { message });
    },

    async getClass(kind, classId) {
      const { classResource } = KINDS[kind];
      return call('GET', `/${classResource}/${encodeURIComponent(classId)}`);
    },

    async getObject(kind, objectId) {
      const { objectResource } = KINDS[kind];
      return call('GET', `/${objectResource}/${encodeURIComponent(objectId)}`);
    },

    /** Used by the diagnostic route to prove the credentials actually work. */
    async listClasses(kind, issuerId) {
      const { classResource } = KINDS[kind];
      return call('GET', `/${classResource}?issuerId=${encodeURIComponent(issuerId)}`);
    },

    accessToken,
  };
}

// ---------------------------------------------------------------------------
// Google's callbacks: a pass saved or deleted (class callbackOptions.url).
// Signed with ECv2SigningOnly, as Google Pay tokens are: Google's root key
// signs an intermediate key, which signs the message for this issuer.
// https://developers.google.com/wallet/generic/use-cases/use-callbacks-for-saves-and-deletions
// ---------------------------------------------------------------------------

const CALLBACK_SENDER = 'GooglePayPasses';
const CALLBACK_PROTOCOL = 'ECv2SigningOnly';
const CALLBACK_KEYS_URL = 'https://pay.google.com/gp/m/issuer/keys';

/** Each part as its 4-byte little-endian length and its UTF-8 bytes. */
function lengthPrefixed(...parts) {
  return Buffer.concat(parts.flatMap((p) => {
    const bytes = Buffer.from(String(p), 'utf8');
    const len = Buffer.alloc(4);
    len.writeUInt32LE(bytes.length);
    return [len, bytes];
  }));
}

function ecVerify(keyB64, data, sigB64) {
  try {
    const key = require('crypto').createPublicKey({ key: Buffer.from(String(keyB64), 'base64'), format: 'der', type: 'spki' });
    return require('crypto').verify('sha256', data, { key, dsaEncoding: 'der' }, Buffer.from(String(sigB64), 'base64'));
  } catch {
    return false;
  }
}

/**
 * The message inside one callback, once Google's signatures check out, as
 * { classId, objectId, expTimeMillis, eventType: 'save' | 'del', nonce }.
 * `rootKeys` is the "keys" list from CALLBACK_KEYS_URL. Throws a WalletError
 * (400) for anything not signed by Google for this issuer, or out of date.
 */
function verifyCallback(body, { issuerId, rootKeys, now = Date.now() }) {
  const bad = (why) => new WalletError(`Wallet callback refused: ${why}`, 400);
  let token;
  try {
    token = typeof body === 'string' ? JSON.parse(body) : body;
  } catch {
    throw bad('not JSON');
  }
  if (!token || token.protocolVersion !== CALLBACK_PROTOCOL) throw bad('not ECv2SigningOnly');
  const ik = token.intermediateSigningKey || {};
  const roots = (rootKeys || []).filter((k) => k.protocolVersion === CALLBACK_PROTOCOL
    && (!k.keyExpiration || Number(k.keyExpiration) > now));
  const keyData = lengthPrefixed(CALLBACK_SENDER, CALLBACK_PROTOCOL, ik.signedKey || '');
  const byGoogle = (ik.signatures || []).some((sig) => roots.some((r) => ecVerify(r.keyValue, keyData, sig)));
  if (!byGoogle) throw bad('intermediate key not signed by Google');
  let signedKey;
  try {
    signedKey = JSON.parse(ik.signedKey);
  } catch {
    throw bad('intermediate key unreadable');
  }
  if (!(Number(signedKey.keyExpiration) > now)) throw bad('intermediate key expired');
  const msgData = lengthPrefixed(CALLBACK_SENDER, String(issuerId), CALLBACK_PROTOCOL, token.signedMessage || '');
  if (!ecVerify(signedKey.keyValue, msgData, token.signature)) throw bad('message not signed for this issuer');
  let message;
  try {
    message = JSON.parse(token.signedMessage);
  } catch {
    throw bad('message unreadable');
  }
  if (message.expTimeMillis && Number(message.expTimeMillis) < now) throw bad('message expired');
  return message;
}

module.exports = {
  CALLBACK_KEYS_URL,
  verifyCallback,
  lengthPrefixed,
  PASS_TYPES,
  CARD_ORDER,
  byCardOrder,
  KINDS,
  PAYLOAD_KEYS,
  SAFE_JWT_LENGTH,
  SAVE_PREFIX,
  WALLET_API,
  WalletError,
  buildPass,
  idSuffix,
  makeClient,
  makeTokenSource,
  prune,
  readConfig,
  saveUrl,
};
