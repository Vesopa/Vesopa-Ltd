const A = require('./wallet_apple');

/**
 * The Hold Near Reader card made by PassKit (owner, 2026-12-23), for the few
 * members named in the settings.
 *
 * Apple only lets a certificate it has approved for NFC sign a card a reader
 * can read, and Vesopa's is not approved yet (case 24212344). PassKit's Draft
 * projects sign with PassKit's own, which is. So the tap card can be tried
 * from end to end: the member taps Add to Apple Wallet, the Back Office gives
 * PassKit what the card shows, and PassKit's page puts it in Wallet, tied to
 * their iCloud account.
 *
 * NAMED MEMBERS ONLY, AND THERE IS NO "EVERYBODY" SETTING. A Draft card stops
 * after two days, PassKit wipes Draft data every seven, and Draft may not be
 * used for real customers. Everybody else keeps our own card.
 *
 * Whatever goes wrong here, the member is given our own card instead: the
 * caller gets null, never an error.
 */

/** Long enough for PassKit's usual half second a call, short for a queue. */
const TIMEOUT_MS = 6000;

const list = (v) => String(v || '').split(/[,\s]+/).map((s) => s.trim()).filter(Boolean);

function readConfig(env = process.env) {
  const config = {
    token: String(env.PASSKIT_API_TOKEN || '').trim().replace(/^Bearer\s+/i, ''),
    program: String(env.PASSKIT_PROGRAM_ID || '').trim(),
    tier: String(env.PASSKIT_TIER_ID || '').trim(),
    office: String(env.PASSKIT_OFFICE || '').trim().toLowerCase(),
    members: list(env.PASSKIT_TEST_MEMBERS),
    api: String(env.PASSKIT_API_URL || 'https://api.pub1.passkit.io').trim().replace(/\/+$/, ''),
    page: String(env.PASSKIT_PAGE_URL || 'https://pub1.pskt.io').trim().replace(/\/+$/, ''),
  };
  config.on = Boolean(config.token && config.program && config.tier && config.office && config.members.length);
  return config;
}

/** Whether this member's card is made by PassKit. */
function isFor(config, { office, kind, subjectId }) {
  return config.on && kind === 'loyalty' &&
    String(office || '').toLowerCase() === config.office &&
    config.members.includes(String(subjectId));
}

/**
 * Whether what asked can add it. A card tied to an iCloud account is added
 * from PassKit's own page and needs iOS 17, so it takes a browser on an
 * iPhone. The club's app asks for the card file itself, as "VesopaLoyalty
 * (iPhone)", and could do nothing with a page: it gets our own card.
 */
function canAdd(userAgent) {
  const version = /\biPhone OS (\d+)[_ ]/.exec(String(userAgent || ''));
  return Boolean(version) && Number(version[1]) >= 17;
}

/**
 * What PassKit is told about a member: only what the card shows. No email, no
 * phone number, no date of birth, no points history.
 */
function memberFor(config, brand, subject) {
  const until = A.dayMonthYear(subject.membership_until);
  return {
    programId: config.program,
    tierId: config.tier,
    // Also what the reader reads (the template's NFC payload), so the till
    // knows the member as it does from our own card.
    externalId: String(subject.card_number || ''),
    person: { displayName: String(subject.name || '') },
    // Whole points, never more than they have: the programme counts in them.
    points: Math.max(0, Math.floor(Number(subject.points) || 0)),
    metaData: {
      cardTitle: [subject.scheme || 'Member', subject.tier].filter(Boolean).join(' \u00b7 ').toUpperCase(),
      until: until ? (subject.membership_frozen ? `Frozen, to ${until}` : until) : '\u2013',
      memberNo: A.memberNumber(brand, subject) || '\u2013',
    },
    // PassKit's usual update leaves out a value that is 0 or empty, so a
    // member who spent every point would keep them on the card (tried
    // 2026-12-23). A PUT sets them all.
    operation: 'OPERATION_PUT',
  };
}

function passkitCards({ core, config = readConfig(), fetchImpl = fetch }) {
  const { loadSubject, readProgramBrand } = core;

  async function call(method, path, body, signal) {
    const res = await fetchImpl(config.api + path, {
      method,
      headers: { Authorization: `Bearer ${config.token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
      signal,
    });
    if (!res.ok) {
      await res.text().catch(() => '');
      // The status only: PassKit's own words can repeat a member's details.
      throw Object.assign(new Error(`PassKit answered ${res.status} to ${method} ${path}`), { status: res.status });
    }
    return res.json();
  }

  async function load(office, subjectId) {
    const subject = await loadSubject(office, 'loyalty', subjectId);
    if (!subject || !subject.card_number) return null;
    return memberFor(config, await readProgramBrand(office, 'loyalty'), subject);
  }

  /**
   * The page that puts this member's card in their Wallet, with today's
   * details on it, or null for our own card.
   */
  async function pageFor({ office, kind, subjectId, userAgent }) {
    if (!isFor(config, { office, kind, subjectId }) || !canAdd(userAgent)) return null;
    try {
      const member = await load(office, subjectId);
      if (!member) return null;
      const signal = AbortSignal.timeout(TIMEOUT_MS);
      let made;
      try {
        made = await call('PUT', '/members/member', member, signal);
      } catch (e) {
        // New to PassKit, or wiped with the rest of the Draft.
        if (e.status !== 404) throw e;
        const { operation, ...first } = member;
        made = await call('POST', '/members/member', first, signal);
      }
      const id = String((made && made.id) || '');
      if (!/^[A-Za-z0-9]{10,64}$/.test(id)) throw new Error('PassKit gave no card id');
      return `${config.page}/${id}`;
    } catch (e) {
      console.warn(`[wallet] PassKit card not made, our own card instead: ${e.message}`);
      return null;
    }
  }

  /** Points, tier or membership changed: the card in their Wallet follows. */
  async function memberChanged({ office, kind, subjectId }) {
    if (!isFor(config, { office, kind, subjectId })) return { skipped: true };
    try {
      const member = await load(office, subjectId);
      if (!member) return { skipped: true };
      await call('PUT', '/members/member', member, AbortSignal.timeout(TIMEOUT_MS));
      return { updated: true };
    } catch (e) {
      if (e.status === 404) return { skipped: true }; // never added one
      console.warn(`[wallet] PassKit card not updated: ${e.message}`);
      return { failed: true };
    }
  }

  return { pageFor, memberChanged };
}

/** The running server's one, for notifyPassChanged (wallet_apple_push.js). */
let live = null;
function setLive(cards) {
  live = cards;
}

/** Never throws, and does nothing where PassKit is not set up. */
function memberChanged(change) {
  return live ? live.memberChanged(change) : Promise.resolve({ skipped: true });
}

module.exports = { readConfig, isFor, canAdd, memberFor, passkitCards, setLive, memberChanged };
