const express = require('express');
const { liveDiner } = require('./diner_live');
const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');

const { requireAuth } = require('./auth');
const {
  readAllergens, effectiveAllergens, cleanAllergens,
} = require('./allergens');
// The menu and the price of a basket, shared with the Vesopa Express kiosk so
// the two can never quote the same dish at different prices.
const core = require('./menu_core');
const { BasketError } = core;
const venueLooks = require('./venue_looks');
const dojo = require('./dojo_client');
const teyaClient = require('./teya_client');
const teyaVenue = require('./teya');
const bcClient = require('./barclaycard_client');
const bcVenue = require('./barclaycard');

// ---------------------------------------------------------------------------
// Branding, offers and promotions
// ---------------------------------------------------------------------------

/** Vesopa's own colours, and what a venue that has set nothing gets. */
const THEME_DEFAULT = Object.freeze({
  accent: '#A5C715',
  onAccent: '#10130A',
  page: '#FFFFFF',
  card: '#FFFFFF',
  ink: '#14171C',
  inkSoft: '#5C6470',
  radius: 16,
  font: 'system',
});

/** JSON that never throws. A corrupt draft must not take the editor down. */
function safeJson(raw) {
  try { return JSON.parse(raw); } catch { return null; }
}

const HEX = /^#[0-9a-fA-F]{6}$/;
const FONTS = new Set(['system', 'serif', 'rounded', 'mono']);

/**
 * A palette that is safe to put in a stylesheet.
 *
 * Every colour is checked against a six-digit hex and thrown away if it is not
 * one. These values are interpolated into a <style> block on a public page, so
 * anything that is not a colour is a way of writing CSS into somebody else's
 * menu — and the venue that types it is not necessarily the venue that ends up
 * reading it.
 */
function cleanTheme(raw) {
  let given = raw;
  if (typeof given === 'string' && given.trim()) {
    try { given = JSON.parse(given); } catch { given = null; }
  }
  if (!given || typeof given !== 'object') return { ...THEME_DEFAULT };

  const out = { ...THEME_DEFAULT };
  for (const key of ['accent', 'onAccent', 'page', 'card', 'ink', 'inkSoft']) {
    if (HEX.test(String(given[key] || ''))) out[key] = String(given[key]).toUpperCase();
  }
  const radius = Number(given.radius);
  if (Number.isFinite(radius)) out.radius = Math.max(0, Math.min(28, Math.round(radius)));
  if (FONTS.has(String(given.font))) out.font = String(given.font);
  // A photograph behind the menu. It goes into a CSS url() on a public page,
  // so only an https address or one of our own paths, with nothing in it that
  // could close the url() or the declaration.
  const bg = String(given.bgImage || '').trim();
  if (bg && bg.length <= 500 && SAFE_URL.test(bg)) out.bgImage = bg;
  const dim = Number(given.bgDim);
  if (Number.isFinite(dim)) out.bgDim = Math.max(0, Math.min(95, Math.round(dim)));
  if (typeof given.useLook === 'boolean') out.useLook = given.useLook;
  return out;
}

const SAFE_URL = /^(https:\/\/[^\s"'()<>\\]+|\/[A-Za-z0-9._~\/-]+)$/;

/**
 * A venue with a look of its own (src/venue_looks.js: Pontardawe RFC) gets its
 * menu in its own colours, crest and photograph -- "a proper menu for
 * PontardaweRFC ... not the Vesopa Kitchen branding" (the owner, 2026-10-15).
 *
 * On until the venue turns "Use the club's own look" off in the back office.
 * Anything the venue has set for itself still wins: a colour that is not
 * Vesopa's default, its own logo, banner or background.
 *
 * Returns { theme, logo_url, banner_url, look } with `look` null for a venue
 * without one, which then gets exactly what it got before.
 */
function menuLook(venue) {
  const theme = cleanTheme(venue && venue.theme_json);
  const look = venueLooks.lookFor(venue && venue.slug);
  const own = { theme, logo_url: venue ? venue.logo_url : null, banner_url: venue ? venue.banner_url : null, look: null };
  if (!look || !look.menu || theme.useLook === false) return own;
  const m = look.menu;
  const club = {
    accent: look.glow.toUpperCase(), onAccent: '#FFFFFF', page: m.page, card: m.card, ink: m.ink, inkSoft: m.inkSoft,
  };
  const out = { ...theme, useLook: true };
  for (const [key, value] of Object.entries(club)) {
    if (theme[key] === THEME_DEFAULT[key]) out[key] = value;
  }
  if (!out.bgImage && m.photo) out.bgImage = m.photo;
  if (out.bgDim == null) out.bgDim = 84;
  return {
    theme: out,
    logo_url: (venue.logo_url || '').trim() || m.logo || null,
    banner_url: (venue.banner_url || '').trim() || m.photo || null,
    look,
  };
}

/** At most six, each with a title. A promotion with no title is a gap. */
function cleanPromotions(raw) {
  let given = raw;
  if (typeof given === 'string' && given.trim()) {
    try { given = JSON.parse(given); } catch { given = null; }
  }
  if (!Array.isArray(given)) return [];
  return given
    .map((p) => ({
      title: String((p && p.title) || '').trim().slice(0, 80),
      body: String((p && p.body) || '').trim().slice(0, 240),
      image_url: String((p && p.image_url) || '').trim().slice(0, 500),
      until: /^\d{4}-\d{2}-\d{2}$/.test(String((p && p.until) || '')) ? p.until : null,
    }))
    .filter((p) => p.title)
    .slice(0, 6);
}

/**
 * The venue's offer, as the page needs to state it.
 *
 * Returns null when there is nothing on, so the page can ask one question
 * rather than three.
 */
function offerOf(venue) {
  if (!venue || !venue.offer_active) return null;
  const percent = Math.max(0, Math.min(90, Number(venue.offer_percent) || 0));
  if (!percent) return null;
  const min = Math.max(0, Number(venue.offer_min_spend_minor) || 0);
  return {
    percent,
    min_spend_minor: min,
    label: (venue.offer_label || '').trim() || null,
  };
}

/**
 * What an offer takes off a basket.
 *
 * Rounded down to the penny, and only once the basket has reached the minimum.
 * Computed in one place because the page quotes it and the order stores it, and
 * those two disagreeing is a customer being charged something they were not
 * shown.
 */
function discountFor(offer, subtotalMinor) {
  if (!offer) return 0;
  if (subtotalMinor < offer.min_spend_minor) return 0;
  return Math.floor((subtotalMinor * offer.percent) / 100);
}

// ---------------------------------------------------------------------------
// Opening hours
// ---------------------------------------------------------------------------

const DAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday',
  'Saturday', 'Sunday'];

/** A day with no usable hours in it. */
const SHUT = Object.freeze({ closed: true, open: '09:00', close: '17:00' });

function cleanTime(value, fallback) {
  const m = /^\s*(\d{1,2}):(\d{2})\s*$/.exec(String(value == null ? '' : value));
  if (!m) return fallback;
  const h = Number(m[1]);
  const min = Number(m[2]);
  if (h > 23 || min > 59) return fallback;
  return String(h).padStart(2, '0') + ':' + m[2];
}

/**
 * Seven days, Monday first, whatever was stored.
 *
 * Anything unreadable becomes "open all week", never "closed all week". A
 * venue whose hours JSON has been corrupted should keep taking orders and look
 * wrong, rather than stop taking orders and look fine — the first is noticed in
 * minutes and the second is noticed in a week of missing covers.
 */
function parseHours(raw) {
  let list = null;
  if (Array.isArray(raw)) list = raw;
  else if (typeof raw === 'string' && raw.trim()) {
    try { list = JSON.parse(raw); } catch { list = null; }
  }
  const out = [];
  for (let d = 0; d < 7; d += 1) {
    const row = (Array.isArray(list) && list[d]) || null;
    if (!row) {
      out.push({ closed: false, open: '09:00', close: '23:00' });
      continue;
    }
    out.push({
      closed: !!row.closed,
      open: cleanTime(row.open, '09:00'),
      close: cleanTime(row.close, '23:00'),
    });
  }
  return out;
}

/** Minutes since midnight, or null. */
function minutesOf(hhmm) {
  const m = /^(\d{2}):(\d{2})$/.exec(String(hhmm || ''));
  return m ? Number(m[1]) * 60 + Number(m[2]) : null;
}

/**
 * The venue's own wall clock.
 *
 * Computed on the server on purpose. A phone in a pub can be an hour out, on
 * the wrong timezone, or deliberately set forward, and "are you open" is a
 * question the venue answers rather than the customer's device.
 */
function venueNow(timeZone) {
  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: timeZone || 'Europe/London',
    weekday: 'short', hour: '2-digit', minute: '2-digit', hour12: false,
  }).formatToParts(new Date());
  const get = (type) => (parts.find((x) => x.type === type) || {}).value;
  const short = { Mon: 0, Tue: 1, Wed: 2, Thu: 3, Fri: 4, Sat: 5, Sun: 6 };
  // 24 is what en-GB calls midnight in hour12:false.
  const hour = Number(get('hour')) % 24;
  return {
    day: short[get('weekday')] ?? 0,
    minutes: hour * 60 + Number(get('minute')),
  };
}

/**
 * Is this venue open, and if not, when is it next.
 *
 * A close earlier than an open means the venue runs past midnight — 18:00 to
 * 01:00 is one shift, not a nineteen-hour closure — so that day's window is
 * read as running into the next.
 */
function openState(venue) {
  const hours = parseHours(venue && venue.opening_hours);
  const enabled = !venue || venue.schedule_enabled == null
    ? true
    : !!venue.schedule_enabled;

  if (!enabled) {
    return { enforced: false, open: true, hours, today: null, next: null };
  }

  const now = venueNow(venue && venue.timezone);
  const within = (dayIndex, atMinutes) => {
    const day = hours[dayIndex];
    if (!day || day.closed) return false;
    const from = minutesOf(day.open);
    const to = minutesOf(day.close);
    if (from == null || to == null) return false;
    if (to > from) return atMinutes >= from && atMinutes < to;
    // Runs past midnight, and only the evening half of it belongs to this day.
    //
    // The tail — midnight to the close — is the *previous* day's shift still
    // running, and it is `spill` below that owns it. Answering true for both
    // halves here counted it twice: a venue open Wednesday 18:00-01:00 was
    // reported open at half past midnight on Wednesday *morning*, sixteen hours
    // before that shift starts, even when Tuesday was marked closed.
    return atMinutes >= from;
  };

  // Yesterday's late shift can still be running: at 00:30 on Saturday the
  // thing that is open is Friday's 18:00-01:00, and Saturday's own window has
  // not started. Checked directly rather than by feeding tomorrow's clock into
  // `within`, which happened to give the right answer for the wrong reason.
  const yesterday = (now.day + 6) % 7;
  const spill = (() => {
    const day = hours[yesterday];
    if (!day || day.closed) return false;
    const from = minutesOf(day.open);
    const to = minutesOf(day.close);
    if (from == null || to == null) return false;
    if (to > from) return false;          // did not run past midnight
    return now.minutes < to;              // still inside the tail of it
  })();

  const openNow = within(now.day, now.minutes) || spill;

  let next = null;
  if (!openNow) {
    for (let ahead = 0; ahead < 8 && !next; ahead += 1) {
      const d = (now.day + ahead) % 7;
      const day = hours[d];
      if (!day || day.closed) continue;
      const from = minutesOf(day.open);
      if (from == null) continue;
      if (ahead === 0 && from <= now.minutes) continue;
      next = { day: DAYS[d], today: ahead === 0, at: day.open };
    }
  }

  return {
    enforced: true,
    open: !!openNow,
    hours,
    today: {
      day: DAYS[now.day],
      closed: !!hours[now.day].closed,
      open: hours[now.day].open,
      close: hours[now.day].close,
    },
    next,
  };
}

/**
 * Dine-in: the menu a customer reads off their own phone, and the orders they
 * place from it.
 *
 * THE SHAPE OF THE THING
 *
 * A code is printed and stood on a table. A customer points a phone at it and
 * lands on `/t/<public_id>` — a page that knows which venue and which table it
 * is without asking. They read the menu, build a basket, optionally leave a
 * name and a number, and send it. The till is told over the socket it already
 * holds open, a clerk accepts it, and from that moment it is an ordinary sale
 * against that table: it prints in the kitchen, it appears on the bill, and it
 * is settled at the counter like everything else.
 *
 * WHAT IS DELIBERATELY NOT HERE
 *
 * **Payment.** The venue asked for none yet and there is a good reason to be
 * glad of that: taking money for food nobody has accepted is the one way this
 * feature could cost a venue real money rather than a plate. The lifecycle
 * below leaves the seam for it — an order carries a total from the moment it is
 * placed — but nothing collects.
 *
 * **A customer account.** Name and number are optional and are not a login.
 * Somebody sitting at a table has already proved the only thing that matters,
 * which is that they are at the table.
 *
 * THREE AUDIENCES, THREE KINDS OF ROUTE
 *
 *   * `/api/dinein/*`      — the back office. Signed in, tenanted, and the only
 *                            place any of this is configured.
 *   * `/api/public/dinein/*` — the customer's phone. No credential but the
 *                            table's own id, which is what possession of the
 *                            printed card means.
 *   * `/till/dinein/*`     — the till. Reads what is waiting and moves it
 *                            through the lifecycle.
 *
 * They are one file because they are one feature and the rules that connect
 * them — what "published" means, what a customer may see, what an order may
 * become — belong next to each other rather than three modules apart.
 *
 * WHY THE PATHS ARE WRITTEN OUT IN FULL
 *
 * Because two of the three audiences live at different mount points and the
 * third has to match the platform's existing convention. Every other route a
 * till calls — `/till/products`, `/till/open-bills`, `/till/clock` — is at the
 * root, so a till's dine-in route has to be too. Mounted under `/api` with the
 * rest, it answered `/api/till/dinein/orders`, the till asked for
 * `/till/dinein/orders`, got the back office's 404 page, and the notification
 * badge stayed empty on a till with an order waiting on it.
 *
 * So this router states its own full paths and is mounted at the root, the same
 * way `cards.js` and `devices.js` do for the same reason.
 */
function dineinRoutes({ pool, broadcast, secret }) {
  const router = express.Router();
  const auth = requireAuth(secret);

  /**
   * A till OR a kitchen screen, for the two shop-floor routes.
   *
   * `requireAuth` deliberately refuses an app token and the app middlewares
   * refuse a session one — an app token sits on a machine in a room full of
   * people and must not open the back office. So the `/till/dinein/*` and
   * `/api/kitchen/dinein/*` routes take this, and everything else takes a
   * session.
   *
   * An app token carries `office` (the contact email); a terminal one also
   * carries `officeId`. Neither has the `user` shape the rest of this file
   * reads, so those routes resolve their office through [terminalOffice]
   * rather than [officeOf].
   *
   * The venue asked for the kitchen app to be able to accept a QR order, and
   * for the till to be able to accept one too. That is one decision reached
   * from two rooms, not two features: the transitions, the ETA stamped on
   * acceptance, and the refusal when another screen got there first all have
   * to behave identically, and the surest way to make them identical is for
   * there to be one route.
   *
   * The venue asked for the kitchen app to be able to accept a QR order, and
   * for the till to be able to accept one too. That is one decision reached
   * from two rooms, not two features: the transitions, the ETA stamped on
   * acceptance, and the refusal when another screen got there first all have
   * to behave identically, and the surest way to make them identical is for
   * there to be one route.
   *
   * Neither token can name an office it was not issued for, which is what
   * keeps one venue's screen out of another's orders. Anything else, including
   * a back-office session, is refused here: the back office has its own route
   * with its own listing.
   */
  const appAuth = (req, res, next) => {
    const header = req.headers.authorization || '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : null;
    if (!token) {
      return res.status(401).json({ error: 'This screen is not signed in' });
    }
    let claims;
    try {
      claims = jwt.verify(token, secret);
    } catch {
      return res
        .status(401)
        .json({ error: 'This screen needs to be signed in again.' });
    }
    if (!claims.office || !['terminal', 'kitchen'].includes(claims.scope)) {
      return res.status(401).json({ error: 'Not a till or kitchen token.' });
    }
    req.office = claims.office;
    if (claims.scope === 'terminal') req.terminal = claims;
    else req.kitchen = claims;
    next();
  };

  // -------------------------------------------------------------------------
  // Small shared pieces
  // -------------------------------------------------------------------------

  /** 32 hex characters. The address of a table, or of an order. */
  const newPublicId = () => crypto.randomUUID().replace(/-/g, '');

  /**
   * Which office this signed-in request belongs to.
   *
   * The same rule the floor plan follows: an office user is pinned to their
   * own, and an admin has to name one. Returning null for an unnamed admin is
   * what makes every write below refuse rather than create an orphan row —
   * which is the fault schema_layout_floor_tenancy.sql exists to clean up.
   */
  async function officeOf(req) {
    if (req.user.officeId) return req.user.officeId;
    if (req.user.role !== 'admin') return null;
    if (req.query.office_id) return Number(req.query.office_id);
    if (req.body && req.body.office_id) return Number(req.body.office_id);

    const email = (req.query.office_email) || (req.body && req.body.office_email);
    if (email) {
      const [[office]] = await pool.query(
        'SELECT id FROM offices WHERE contact_email = ?',
        [email]
      );
      if (office) return office.id;
    }
    return null;
  }

  /** The office's contact email, which is what the catalogue is tenanted on. */
  async function emailOf(officeId) {
    const [[office]] = await pool.query(
      'SELECT contact_email FROM offices WHERE id = ?',
      [officeId]
    );
    return office ? office.contact_email : null;
  }

  /**
   * A venue's web address, cleaned into something that can live in a URL.
   *
   * Lower case, letters digits and hyphens, no leading or trailing hyphen, no
   * run of two. Rejected rather than silently mangled when nothing usable is
   * left: a manager who typed "The Bridge!!" should be told the address will be
   * `the-bridge`, not discover it later on a printed card.
   */
  function cleanSlug(raw) {
    // Dashes trimmed with a loop, not /^-+|-+$/: that pattern is slow on a
    // long run of dashes, and this runs on addresses typed by anyone.
    const trimDashes = (s) => {
      let a = 0;
      let b = s.length;
      while (a < b && s[a] === '-') a++;
      while (b > a && s[b - 1] === '-') b--;
      return s.slice(a, b);
    };
    const slug = trimDashes(trimDashes(String(raw || '')
      .slice(0, 512)
      .toLowerCase()
      .trim()
      .replace(/[^a-z0-9]+/g, '-'))
      .slice(0, 64));
    return slug;
  }

  /**
   * Addresses the platform needs for itself.
   *
   * A venue that claimed `api` or `assets` would shadow a real path the moment
   * the public router is mounted at the root, and the failure would look like
   * the back office breaking rather than like a slug being wrong.
   */
  const RESERVED = new Set([
    'api', 'admin', 'assets', 'uploads', 'health', 'ws', 'login', 'logout',
    'menu', 't', 'm', 'o', 'order', 'orders', 'wallet', 'pass', 'passes',
    'static', 'public', 'app', 'www', 'help', 'support', 'about', 'terms',
    'privacy', 'kitchen', 'till', 'display', 'dinein', 'qr',
    // The loyalty app's API lives at /loyalty/v1 on this same address.
    'loyalty',
  ]);

  /** The venue record, created empty on first read so the editor has a row. */
  async function venueRow(officeId) {
    const [[row]] = await pool.query(
      'SELECT * FROM dinein_venue WHERE office_id = ?',
      [officeId]
    );
    if (row) return row;

    await pool.execute(
      'INSERT IGNORE INTO dinein_venue (office_id) VALUES (?)',
      [officeId]
    );
    const [[fresh]] = await pool.query(
      'SELECT * FROM dinein_venue WHERE office_id = ?',
      [officeId]
    );
    return fresh || null;
  }

  // -------------------------------------------------------------------------
  // Back office: the venue's public face
  // -------------------------------------------------------------------------

  router.get('/api/dinein/venue', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      const venue = await venueRow(officeId);
      const [[office]] = await pool.query(
        'SELECT name FROM offices WHERE id = ?',
        [officeId]
      );
      const branded = menuLook(venue);
      res.json({
        ...venue,
        // Always in a known shape, so the editor never has to think about a
        // venue that has set none of this yet. With the club's look filled in
        // where the venue has not chosen, so the editor shows the live menu.
        theme: branded.theme,
        has_look: !!branded.look,
        look_name: branded.look ? branded.look.name || null : null,
        promotions: cleanPromotions(venue.promotions),
        offer: offerOf(venue),
        draft: venue.draft_json ? safeJson(venue.draft_json) : null,
        // Always seven days in a known shape, so the editor never has to think
        // about a venue that has not set any hours yet.
        opening_hours: parseHours(venue.opening_hours),
        open_state: openState(venue),
        // What the page would be called if nothing has been set. Sent rather
        // than defaulted into the column, so a venue that later renames its
        // account is not stuck with the old name frozen into its menu.
        fallback_name: office ? office.name : '',
        // The address a customer would reach this menu at.
        //
        // The editor used to take this off whatever page happened to have
        // loaded it last, which in practice was the Table codes page — so on a
        // fresh visit to the settings page the address shown under "Your web
        // address", the preview frame and the "Open the menu page" link were
        // all built from the back office's own origin. A manager reading the
        // hint was told to print backoffice.vesopaepos.com on their cards.
        base: publicBase(req, venue),
      });
    } catch (e) {
      next(e);
    }
  });

  router.put('/api/dinein/venue', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      await venueRow(officeId);

      const body = req.body || {};
      const sets = [];
      const params = [];

      if (body.slug !== undefined) {
        const slug = cleanSlug(body.slug);
        if (!slug) {
          return res.status(400).json({
            error: 'That address has no letters or numbers in it.',
          });
        }
        if (slug.length < 3) {
          return res.status(400).json({
            error: 'A web address needs at least three characters.',
          });
        }
        if (RESERVED.has(slug)) {
          return res.status(409).json({
            error: 'That address is reserved. Try adding your town to it.',
          });
        }
        const [[taken]] = await pool.query(
          'SELECT office_id FROM dinein_venue WHERE slug = ? AND office_id <> ?',
          [slug, officeId]
        );
        if (taken) {
          return res.status(409).json({
            error: 'Another venue already uses that address.',
          });
        }
        sets.push('slug = ?');
        params.push(slug);
      }

      const plain = [
        'display_name', 'tagline', 'phone', 'address_line', 'postcode',
        'map_url', 'logo_url', 'banner_url', 'accent_colour', 'notice',
        'closed_message', 'offer_label', 'popular_title', 'featured_title',
        // For the foot of the menu: Dojo's website checklist
        // (schema_dojo_online_checkout.sql).
        'legal_name', 'contact_email', 'terms_url', 'privacy_url', 'refund_url',
      ];
      for (const field of plain) {
        if (body[field] === undefined) continue;
        sets.push(field + ' = ?');
        const value = String(body[field]).trim();
        params.push(value === '' ? null : value);
      }

      const flags = [
        'is_published', 'ordering_open', 'require_name', 'require_phone',
        'schedule_enabled', 'offer_active', 'show_popular', 'show_featured',
        // "A setting to automatically accept Menu orders form table ordering
        // app." Read by the TILL, which is what does the accepting — see
        // schema_menu_dinein_auto_accept.sql for why the server cannot.
        'auto_accept_orders',
        // Orders for collection from the venue's own website, paid at the bar
        // (schema_menu_dinein_collection.sql).
        'collection_open',
        // Paying by card on Dojo's hosted checkout, and whether that is the
        // only way to order (schema_menu_dinein_online_pay.sql).
        'online_pay', 'online_pay_required',
      ];
      for (const field of flags) {
        if (body[field] === undefined) continue;
        sets.push(field + ' = ?');
        params.push(body[field] ? 1 : 0);
      }

      // Which of a dish's two pictures leads -- the one set in Products, or
      // the one set on the menu item. Checked against the pair this
      // understands rather than written straight through: anything else would
      // match neither branch when the menu is read and quietly blank every
      // photograph on the QR menu and on every kiosk at once.
      if (body.image_source !== undefined) {
        sets.push('image_source = ?');
        params.push(String(body.image_source) === 'product' ? 'product' : 'menu');
      }

      if (body.eta_minutes !== undefined) {
        // Half an hour either side of sensible. Zero means "we do not say",
        // and four hours is somebody who has typed the wrong box.
        const eta = Math.max(0, Math.min(240, parseInt(body.eta_minutes, 10) || 0));
        sets.push('eta_minutes = ?');
        params.push(eta);
      }

      if (body.collection_minutes !== undefined) {
        // Blank goes back to the kitchen's own estimate (eta_minutes).
        const raw = String(body.collection_minutes ?? '').trim();
        sets.push('collection_minutes = ?');
        params.push(raw === '' ? null : Math.max(5, Math.min(240, parseInt(raw, 10) || 0)));
      }

      if (body.offer_percent !== undefined) {
        // Ninety per cent is where a discount stops being a discount and
        // becomes a mistake somebody made with a keyboard.
        sets.push('offer_percent = ?');
        params.push(Math.max(0, Math.min(90, parseInt(body.offer_percent, 10) || 0)));
      }
      if (body.offer_min_spend_minor !== undefined) {
        sets.push('offer_min_spend_minor = ?');
        params.push(Math.max(0, parseInt(body.offer_min_spend_minor, 10) || 0));
      }
      if (body.promotions !== undefined) {
        sets.push('promotions = ?');
        params.push(JSON.stringify(cleanPromotions(body.promotions)));
      }
      if (body.theme !== undefined) {
        sets.push('theme_json = ?');
        params.push(JSON.stringify(cleanTheme(body.theme)));
      }

      if (body.custom_domain !== undefined) {
        // Host headers carry no scheme, no port and no path, and that is what
        // this is matched against — so anything of that shape is stripped
        // rather than stored and quietly never matching.
        const host = String(body.custom_domain || '')
          .trim().toLowerCase()
          .replace(/^https?:\/\//, '')
          .split(/[/?#]/)[0]
          .replace(/:\d+$/, '')
          .replace(/\.$/, '');
        if (host && !/^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/.test(host)) {
          return res.status(400).json({ error: 'That does not look like a domain name.' });
        }
        if (host) {
          const [[taken]] = await pool.query(
            'SELECT office_id FROM dinein_venue WHERE custom_domain = ? AND office_id <> ?',
            [host, officeId]
          );
          if (taken) {
            return res.status(409).json({
              error: 'Another venue has already claimed that domain.',
            });
          }
        }
        sets.push('custom_domain = ?', 'domain_verified = ?');
        params.push(host || null, 0);
      }

      // The tags the menu page presents itself with.
      //
      // Blank stores NULL rather than an empty string, because NULL is what
      // makes the page carry on deriving them — the venue name, the tagline,
      // the banner. A venue that clears the box goes back to the default
      // rather than to a page that describes itself as nothing.
      for (const [field, column, cap] of [
        ['meta_title', 'meta_title', 255],
        ['meta_description', 'meta_description', 500],
        ['meta_image_url', 'meta_image_url', 500],
      ]) {
        if (body[field] === undefined) continue;
        const value = String(body[field] || '').trim().slice(0, cap);
        sets.push(column + ' = ?');
        params.push(value || null);
      }

      if (body.opening_hours !== undefined) {
        // Normalised on the way in, so that whatever is read back out is seven
        // days in a known shape whoever wrote it.
        sets.push('opening_hours = ?');
        params.push(JSON.stringify(parseHours(body.opening_hours)));
      }

      if (!sets.length) return res.json({ ok: true, changed: 0 });

      await pool.execute(
        'UPDATE dinein_venue SET ' + sets.join(', ') + ' WHERE office_id = ?',
        [...params, officeId]
      );
      broadcast({ type: 'dinein.updated' });
      res.json({ ok: true, venue: await venueRow(officeId) });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Whether an address is free, for the editor to ask as it is typed.
   *
   * Answers the cleaned form as well as the verdict, because the commonest
   * outcome is that the address is available *and* is not quite what was typed
   * — and a manager should see "the-bridge" before they save, not after.
   */
  /**
   * Keep a draft of the menu page without publishing it.
   *
   * A separate column from the live row, because the live row is what somebody
   * standing at a table is reading right now. A venue trying a new colour at
   * four in the afternoon must not be able to publish it by pressing the wrong
   * button, and must be able to come back to it tomorrow.
   */
  router.put('/api/dinein/draft', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      await venueRow(officeId);
      await pool.execute(
        'UPDATE dinein_venue SET draft_json = ?, draft_saved_at = NOW() WHERE office_id = ?',
        [JSON.stringify(req.body || {}), officeId]
      );
      res.json({ ok: true, saved_at: new Date().toISOString() });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/api/dinein/draft', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      await pool.execute(
        'UPDATE dinein_venue SET draft_json = NULL, draft_saved_at = NULL WHERE office_id = ?',
        [officeId]
      );
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.get('/api/dinein/slug-check', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      const slug = cleanSlug(req.query.slug);
      if (!slug || slug.length < 3) {
        return res.json({ slug, ok: false, reason: 'Too short.' });
      }
      if (RESERVED.has(slug)) {
        return res.json({ slug, ok: false, reason: 'That address is reserved.' });
      }
      const [[taken]] = await pool.query(
        'SELECT office_id FROM dinein_venue WHERE slug = ?',
        [slug]
      );
      if (taken && taken.office_id !== officeId) {
        return res.json({ slug, ok: false, reason: 'Already taken.' });
      }
      res.json({ slug, ok: true });
    } catch (e) {
      next(e);
    }
  });

  // -------------------------------------------------------------------------
  // Back office: the menu
  // -------------------------------------------------------------------------

  router.get('/api/dinein/menu', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      const [sections] = await pool.query(
        'SELECT * FROM dinein_sections WHERE office_id = ? ORDER BY sort_order, id',
        [officeId]
      );
      // The catalogue's own name comes with each dish, as a placeholder for the
      // menu name. The editor used to show the PLU there — "PLU 1042" — which
      // is what the till calls it and means nothing to somebody writing a menu.
      // What they want to see is what the product is already called.
      const email = await emailOf(officeId);
      const [items] = await pool.query(
        'SELECT i.*, p.product_name AS catalogue_name,' +
          // What this item would show if it overrode nothing, so the editor can
          // say "Inherits: Milk, Gluten" rather than just "Inherits" and leave
          // somebody to go and look.
          '       p.allergens AS product_allergens' +
          '  FROM dinein_items i' +
          '  LEFT JOIN bo_products p ON p.email = ? AND p.pluid = i.plu_id' +
          ' WHERE i.office_id = ? ORDER BY i.sort_order, i.id',
        [email, officeId]
      );
      res.json(
        sections.map((s) => ({
          ...s,
          items: items.filter((i) => i.section_id === s.id),
        }))
      );
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/dinein/sections', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      const b = req.body || {};
      const [r] = await pool.execute(
        'INSERT INTO dinein_sections (office_id, name, blurb, image_url, sort_order)' +
          ' VALUES (?, ?, ?, ?, ?)',
        [
          officeId,
          String(b.name || 'New section').trim().slice(0, 120),
          b.blurb ? String(b.blurb).slice(0, 300) : null,
          b.image_url ? String(b.image_url).slice(0, 500) : null,
          Number(b.sort_order) || 0,
        ]
      );
      broadcast({ type: 'dinein.updated' });
      res.status(201).json({ id: r.insertId });
    } catch (e) {
      next(e);
    }
  });

  router.put('/api/dinein/sections/:id', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      const b = req.body || {};
      const sets = [];
      const params = [];
      for (const field of ['name', 'blurb', 'image_url']) {
        if (b[field] === undefined) continue;
        sets.push(field + ' = ?');
        const value = String(b[field]).trim();
        params.push(value === '' ? null : value);
      }
      for (const field of ['sort_order']) {
        if (b[field] === undefined) continue;
        sets.push(field + ' = ?');
        params.push(Number(b[field]) || 0);
      }
      if (b.active !== undefined) {
        sets.push('active = ?');
        params.push(b.active ? 1 : 0);
      }
      if (!sets.length) return res.json({ ok: true, changed: 0 });

      const [r] = await pool.execute(
        'UPDATE dinein_sections SET ' + sets.join(', ') + ' WHERE id = ?' +
          (officeId == null ? '' : ' AND office_id = ?'),
        officeId == null
          ? [...params, req.params.id]
          : [...params, req.params.id, officeId]
      );
      if (!r.affectedRows) {
        return res.status(404).json({ error: 'Section not found.' });
      }
      broadcast({ type: 'dinein.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/api/dinein/sections/:id', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      const [r] = await pool.execute(
        'DELETE FROM dinein_sections WHERE id = ?' +
          (officeId == null ? '' : ' AND office_id = ?'),
        officeId == null ? [req.params.id] : [req.params.id, officeId]
      );
      if (!r.affectedRows) {
        return res.status(404).json({ error: 'Section not found.' });
      }
      broadcast({ type: 'dinein.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Put products onto a section, several at a time.
   *
   * A batch because that is how the job is actually done: a manager opens the
   * catalogue beside the section, ticks nine starters and presses Add. Nine
   * round trips would each be a separate failure to recover from, and the
   * partial result — four starters on the menu — is worse than either outcome.
   */
  router.post('/api/dinein/sections/:id/items', auth, async (req, res, next) => {
    const conn = await pool.getConnection();
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      const [[section]] = await conn.query(
        'SELECT id, office_id FROM dinein_sections WHERE id = ?',
        [req.params.id]
      );
      if (!section || section.office_id !== officeId) {
        return res.status(404).json({ error: 'Section not found.' });
      }

      const plus = Array.isArray(req.body.plu_ids)
        ? req.body.plu_ids
        : [req.body.plu_id];
      const wanted = plus
        .map((n) => Number(n))
        .filter((n) => Number.isInteger(n) && n > 0);
      if (!wanted.length) {
        return res.status(400).json({ error: 'Nothing to add.' });
      }

      // Only products this venue actually owns. Without this a crafted request
      // could put another venue's PLU on a menu, and the price the customer
      // then saw would be read from a catalogue that is not theirs.
      const email = await emailOf(officeId);
      const [owned] = await conn.query(
        'SELECT pluid AS plu_id, product_name FROM bo_products' +
          ' WHERE email = ? AND pluid IN (' +
          wanted.map(() => '?').join(',') + ')',
        [email, ...wanted]
      );
      if (!owned.length) {
        return res.status(400).json({ error: 'None of those products are yours.' });
      }

      const [[last]] = await conn.query(
        'SELECT COALESCE(MAX(sort_order), 0) AS top FROM dinein_items WHERE section_id = ?',
        [section.id]
      );

      await conn.beginTransaction();
      let order = last.top;
      let added = 0;
      for (const product of owned) {
        order += 1;
        const [r] = await conn.execute(
          'INSERT INTO dinein_items (section_id, office_id, plu_id, name, sort_order)' +
            ' VALUES (?, ?, ?, ?, ?)',
          [section.id, officeId, product.plu_id, product.product_name, order]
        );
        if (r.affectedRows) added += 1;
      }
      await conn.commit();

      broadcast({ type: 'dinein.updated' });
      res.status(201).json({ ok: true, added });
    } catch (e) {
      await conn.rollback().catch(() => {});
      next(e);
    } finally {
      conn.release();
    }
  });

  router.put('/api/dinein/items/:id', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      const b = req.body || {};
      const sets = [];
      const params = [];
      for (const field of ['name', 'description', 'image_url', 'diet_tag']) {
        if (b[field] === undefined) continue;
        sets.push(field + ' = ?');
        const value = String(b[field]).trim();
        params.push(value === '' ? null : value);
      }
      for (const flag of ['is_popular', 'is_featured']) {
        if (b[flag] === undefined) continue;
        sets.push(flag + ' = ?');
        params.push(b[flag] ? 1 : 0);
      }
      // The menu's override of what the catalogue says.
      //
      // Absent leaves the column alone. Null clears it back to "inherit from
      // the product", which is what nearly every item wants. An array — even
      // an empty one — is this menu entry answering for itself. See
      // src/allergens.js; the three-way distinction is the whole design.
      if (b.allergens !== undefined) {
        sets.push('allergens = ?');
        params.push(b.allergens === null ? null : cleanAllergens(b.allergens));
      }
      if (b.sort_order !== undefined) {
        sets.push('sort_order = ?');
        params.push(Number(b.sort_order) || 0);
      }
      if (b.available !== undefined) {
        sets.push('available = ?');
        params.push(b.available ? 1 : 0);
      }
      if (b.section_id !== undefined) {
        sets.push('section_id = ?');
        params.push(Number(b.section_id));
      }
      if (!sets.length) return res.json({ ok: true, changed: 0 });

      const [r] = await pool.execute(
        'UPDATE dinein_items SET ' + sets.join(', ') + ' WHERE id = ?' +
          (officeId == null ? '' : ' AND office_id = ?'),
        officeId == null
          ? [...params, req.params.id]
          : [...params, req.params.id, officeId]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'Item not found.' });
      broadcast({ type: 'dinein.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/api/dinein/items/:id', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      const [r] = await pool.execute(
        'DELETE FROM dinein_items WHERE id = ?' +
          (officeId == null ? '' : ' AND office_id = ?'),
        officeId == null ? [req.params.id] : [req.params.id, officeId]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'Item not found.' });
      broadcast({ type: 'dinein.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // -------------------------------------------------------------------------
  // Back office: the tables, and what to print for them
  // -------------------------------------------------------------------------

  /**
   * Every table with a public address, and the link that opens it.
   *
   * The link is built here rather than in the browser so that one place decides
   * what a table URL looks like. It is going onto a laminated card; a second
   * opinion about its shape is the last thing this needs.
   */
  router.get('/api/dinein/tables', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      const venue = await venueRow(officeId);
      const [tables] = await pool.query(
        'SELECT t.id, t.room_id, t.table_number, t.name, t.label, t.public_id,' +
          '       t.qr_enabled, t.seats, r.name AS room_name' +
          '  FROM floor_tables t' +
          '  LEFT JOIN floor_rooms r ON r.id = t.room_id' +
          ' WHERE t.office_id = ?' +
          ' ORDER BY r.sort_order, r.id, t.table_number',
        [officeId]
      );
      // The venue's own domain once it answers on one, so the address printed
      // on a card and the address shown in the panel are the same address.
      const base = publicBase(req, venue);
      res.json({
        base,
        slug: venue ? venue.slug : null,
        custom_domain: venue ? venue.custom_domain || null : null,
        domain_verified: venue ? !!venue.domain_verified : false,
        tables: tables.map((t) => ({
          ...t,
          display_name: tableName(t),
          url: t.public_id ? base + '/t/' + t.public_id : null,
        })),
      });
    } catch (e) {
      next(e);
    }
  });

  /**
   * What a table is called on a customer's phone.
   *
   * The name if the venue set one, the label if not, and "Table 7" as the last
   * resort — because a table has to be called *something* on a screen somebody
   * is about to carry food towards.
   */
  function tableName(t) {
    // "null" and "undefined" are junk a bad save once wrote, not names.
    const real = (v) => {
      const s = (v == null ? '' : String(v)).trim();
      return /^(null|undefined)$/i.test(s) ? '' : s;
    };
    const name = real(t.name);
    if (name) return name;
    const label = real(t.label);
    if (label) return label;
    return 'Table ' + t.table_number;
  }

  /**
   * The address this server is reachable at, from the request that arrived.
   *
   * Behind nginx, so `X-Forwarded-Proto` and `X-Forwarded-Host` are what say
   * how the customer got here; falling back to the socket's own view would
   * print `http://127.0.0.1:3000` onto a card.
   */
  function publicBase(req, venue) {
    // Shown through another domain's reverse proxy (2026-10-19): the request
    // is addressed to the venue's own domain and forwarded for another name.
    // Links, sign-in and the card payment's return all stay on that name, so
    // somebody testing on the proxy (Dojo, on a vesopa.com address) never
    // lands on the venue's domain.
    if (venue && venue.custom_domain && req.headers['x-forwarded-host']) {
      const visitor = String(req.headers['x-forwarded-host']).split(',')[0].trim().toLowerCase().split(':')[0];
      const site = String(req.headers.host || '').trim().toLowerCase().split(':')[0];
      const own = String(venue.custom_domain).trim().toLowerCase();
      if (visitor && visitor !== own && visitor !== 'www.' + own && (site === own || site === 'www.' + own)
          && /^[a-z0-9.-]+$/.test(visitor)) {
        return 'https://' + visitor;
      }
    }
    // A venue that owns a domain and has pointed it here gets its own address on
    // its own cards. Only once it has actually answered on that name: printing
    // a hundred cards against a DNS record that was never made is a hundred
    // tables that cannot order, and the flag is set by a real request arriving
    // rather than by somebody typing it into a form — see venueForHost in
    // dinein_pages.js.
    if (venue && venue.custom_domain && venue.domain_verified) {
      return 'https://' + venue.custom_domain;
    }

    // PUBLIC_BASE_URL is the menu host — menu.vesopaepos.com — and not the host
    // this request happened to arrive on. A card generated by a manager sitting
    // in the back office must carry the address a customer will scan, not the
    // address of the office they generated it from.
    const configured = (process.env.PUBLIC_BASE_URL || '').trim();
    if (configured) return configured.replace(/\/+$/, '');
    const proto = req.headers['x-forwarded-proto'] || req.protocol || 'https';
    const host = req.headers['x-forwarded-host'] || req.headers.host || '';
    return String(proto).split(',')[0].trim() + '://' + String(host).split(',')[0].trim();
  }

  // -------------------------------------------------------------------------
  // Back office: the printed card
  // -------------------------------------------------------------------------

  router.get('/api/dinein/designs', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      const [rows] = await pool.query(
        'SELECT * FROM dinein_qr_designs WHERE office_id = ? ORDER BY is_default DESC, id',
        [officeId]
      );
      res.json(rows.map((r) => ({ ...r, elements: parseElements(r.elements) })));
    } catch (e) {
      next(e);
    }
  });

  /**
   * A design's elements, or the starter layout.
   *
   * A brand new design is not empty: an empty page is a page nobody knows what
   * to do with, and every one of these ends up being the same four things — the
   * venue's name, the code, the table's name and a line telling somebody to
   * scan it. So that is what a new one arrives as, ready to be moved.
   */
  function parseElements(raw) {
    if (!raw) return defaultElements();
    try {
      const parsed = JSON.parse(raw);
      return Array.isArray(parsed) ? parsed : defaultElements();
    } catch {
      return defaultElements();
    }
  }

  function defaultElements() {
    return [
      { kind: 'venue_name', x: 10, y: 6, w: 80, h: 10, size: 26, align: 'center', bold: true },
      { kind: 'qr', x: 22, y: 22, w: 56, h: 40 },
      { kind: 'table_name', x: 10, y: 66, w: 80, h: 9, size: 22, align: 'center', bold: true },
      { kind: 'text', x: 10, y: 78, w: 80, h: 8, size: 13, align: 'center',
        text: 'Scan to see the menu and order' },
    ];
  }

  router.post('/api/dinein/designs', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      const b = req.body || {};
      const [r] = await pool.execute(
        'INSERT INTO dinein_qr_designs' +
          ' (office_id, name, page_size, page_w_mm, page_h_mm, background, elements, is_default)' +
          ' VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          officeId,
          String(b.name || 'Table card').trim().slice(0, 120),
          String(b.page_size || 'a5').slice(0, 24),
          Number(b.page_w_mm) || 148,
          Number(b.page_h_mm) || 210,
          String(b.background || '#FFFFFF').slice(0, 16),
          JSON.stringify(b.elements || defaultElements()),
          b.is_default ? 1 : 0,
        ]
      );
      res.status(201).json({ id: r.insertId });
    } catch (e) {
      next(e);
    }
  });

  router.put('/api/dinein/designs/:id', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      const b = req.body || {};
      const sets = [];
      const params = [];
      for (const field of ['name', 'page_size', 'background']) {
        if (b[field] === undefined) continue;
        sets.push(field + ' = ?');
        params.push(String(b[field]).slice(0, 120));
      }
      for (const field of ['page_w_mm', 'page_h_mm']) {
        if (b[field] === undefined) continue;
        sets.push(field + ' = ?');
        params.push(Number(b[field]) || 0);
      }
      if (b.elements !== undefined) {
        sets.push('elements = ?');
        params.push(JSON.stringify(b.elements));
      }
      if (b.is_default !== undefined) {
        sets.push('is_default = ?');
        params.push(b.is_default ? 1 : 0);
      }
      if (!sets.length) return res.json({ ok: true, changed: 0 });

      const [r] = await pool.execute(
        'UPDATE dinein_qr_designs SET ' + sets.join(', ') + ' WHERE id = ?' +
          (officeId == null ? '' : ' AND office_id = ?'),
        officeId == null
          ? [...params, req.params.id]
          : [...params, req.params.id, officeId]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'Design not found.' });

      // Only one default. Done after the write rather than before, so a failed
      // save cannot leave the venue with no default at all.
      if (b.is_default) {
        await pool.execute(
          'UPDATE dinein_qr_designs SET is_default = 0 WHERE office_id = ? AND id <> ?',
          [officeId, req.params.id]
        );
      }
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/api/dinein/designs/:id', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      const [r] = await pool.execute(
        'DELETE FROM dinein_qr_designs WHERE id = ?' +
          (officeId == null ? '' : ' AND office_id = ?'),
        officeId == null ? [req.params.id] : [req.params.id, officeId]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'Design not found.' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // -------------------------------------------------------------------------
  // Back office: what has been ordered
  // -------------------------------------------------------------------------

  router.get('/api/dinein/orders', auth, async (req, res, next) => {
    try {
      const officeId = await officeOf(req);
      if (officeId == null) {
        return res.status(400).json({ error: 'Choose an office first.' });
      }
      const orders = await readOrders(officeId, {
        status: req.query.status,
        limit: Number(req.query.limit) || 100,
      });
      res.json(orders);
    } catch (e) {
      next(e);
    }
  });

  /**
   * Orders with their lines, in one pair of queries rather than N+1.
   *
   * The till polls the waiting list every few seconds as a backstop to the
   * socket, so this runs far more often than its size suggests.
   */
  async function readOrders(officeId, { status, limit = 100, sinceHours = 24, liveOnly = false } = {}) {
    const filters = ['office_id = ?'];
    const params = [officeId];
    if (status) {
      const wanted = String(status).split(',').map((s) => s.trim()).filter(Boolean);
      if (wanted.length) {
        filters.push('status IN (' + wanted.map(() => '?').join(',') + ')');
        params.push(...wanted);
      }
    }
    filters.push('placed_at >= (NOW() - INTERVAL ? HOUR)');
    params.push(sinceHours);

    const capped = Math.max(1, Math.min(500, Number(limit) || 100));
    // The table's current number comes along, because that is what the till
    // places a bill against and it is not what the order stored — the order
    // holds the table's *id* and the label it had at the time, on purpose (see
    // schema_menu_dinein.sql). Joined rather than copied so a table renumbered
    // between the order and the clerk accepting it puts the food on the right
    // bill. LEFT, so an order whose table has since been deleted still reaches
    // the till, which then asks the clerk where to put it.
    const [orders] = await pool.query(
      'SELECT o.*, t.table_number' +
        '  FROM dinein_orders o' +
        '  LEFT JOIN floor_tables t ON t.id = o.table_id' +
        ' WHERE ' + filters.map((f) => 'o.' + f).join(' AND ') +
        (liveOnly ? ' AND COALESCE(o.is_demo, 0) = 0' : '') +
        ' ORDER BY o.placed_at DESC LIMIT ' + capped,
      params
    );
    if (!orders.length) return [];

    const [lines] = await pool.query(
      'SELECT * FROM dinein_order_lines WHERE dinein_order_id IN (' +
        orders.map(() => '?').join(',') + ') ORDER BY id',
      orders.map((o) => o.id)
    );

    // What is in each line, read at the moment somebody asks rather than
    // copied onto the order when it was placed.
    //
    // The order is a request, not a sale — nothing has been cooked yet — so
    // the useful answer is what the catalogue says NOW. A venue that corrects
    // a wrong declaration at four o'clock must not have the old one still
    // sitting on the tills and the kitchen screens for the rest of service.
    // The snapshot that has to be frozen is the KITCHEN TICKET, taken when the
    // order is accepted and the food is actually going to be made; see
    // schema_product_allergens.sql.
    const plus = [...new Set(lines.map((l) => l.plu_id).filter(Boolean))];
    const allergensByPlu = new Map();
    if (plus.length) {
      const [rows] = await pool.query(
        'SELECT pluid, allergens FROM bo_products' +
          ' WHERE email = ? AND pluid IN (' + plus.map(() => '?').join(',') + ')',
        [await emailOf(officeId), ...plus]
      );
      for (const r of rows) allergensByPlu.set(r.pluid, r.allergens);
    }

    // Which of these came from a Vesopa Express kiosk ("pay at the counter"),
    // and the collection number it carries. Such an order has no table -- a
    // kiosk has none -- and the till has to take payment for it at the
    // counter rather than put it on a table's bill, so it needs to know.
    //
    // Its own query rather than a join, so a server whose schema predates
    // Express (and the scratch schemas the tests build) still answers; and
    // added as a field on each order rather than changing the shape of the
    // array every till on the previous release parses.
    const kioskNumbers = new Map();
    try {
      const [kiosk] = await pool.query(
        'SELECT dinein_order_id, number FROM epos_express_orders' +
          ' WHERE dinein_order_id IN (' + orders.map(() => '?').join(',') + ')',
        orders.map((o) => o.id)
      );
      for (const k of kiosk) kioskNumbers.set(k.dinein_order_id, k.number);
    } catch (e) {
      if (!e || e.code !== 'ER_NO_SUCH_TABLE') throw e;
    }

    return orders.map((o) => ({
      ...o,
      // A website order for collection has no table either and is paid at
      // the counter the same way, so it carries its own order number as the
      // collection number -- the number the customer was shown on placing it.
      // Every till that takes a kiosk counter order then takes this one.
      kiosk_number: kioskNumbers.get(o.id) ?? (o.table_id == null ? o.id : null),
      lines: lines
        .filter((l) => l.dinein_order_id === o.id)
        .map((l) => ({
          ...l,
          allergens: readAllergens(allergensByPlu.get(l.plu_id) || null),
          // Whether anybody has answered, which the array cannot say: an
          // unanswered dish and one that contains none of the fourteen both
          // read as empty. A kitchen screen must not print "no allergens"
          // over a question nobody filled in.
          allergens_declared: !!allergensByPlu.get(l.plu_id),
        })),
    }));
  }

  // -------------------------------------------------------------------------
  // The customer's phone
  // -------------------------------------------------------------------------

  /**
   * Open a table by the id printed on its card.
   *
   * Everything the phone needs in one reply: the venue, the table, and the
   * menu. One request rather than three, because this is the first thing that
   * happens after a scan and it is happening on pub wifi.
   */
  router.get('/api/public/dinein/table/:publicId', async (req, res, next) => {
    try {
      const [[table]] = await pool.query(
        'SELECT t.id, t.office_id, t.table_number, t.name, t.label, t.qr_enabled,' +
          '       r.name AS room_name' +
          '  FROM floor_tables t' +
          '  LEFT JOIN floor_rooms r ON r.id = t.room_id' +
          ' WHERE t.public_id = ?',
        [req.params.publicId]
      );
      if (!table) {
        return res.status(404).json({ error: 'That code does not match a table.' });
      }
      const payload = await menuFor(table.office_id, req);
      if (payload.error) return res.status(payload.status || 404).json(payload);

      res.json({
        ...payload,
        table: {
          public_id: req.params.publicId,
          name: tableName(table),
          room: table.room_name || null,
          // A table whose code has been turned off still resolves, and says so.
          // A dead link is indistinguishable from a broken one to the person
          // holding the phone, and they will ask a member of staff either way —
          // better that the screen answers the question first.
          ordering: !!table.qr_enabled,
        },
      });
    } catch (e) {
      next(e);
    }
  });

  /**
   * The floor, for somebody who opened the menu without scanning a table.
   *
   * WHY THERE IS A PICKER AT ALL
   *
   * A code on a table answers "where do I take this" without anybody being
   * asked, and that stays the way in. Somebody who followed a link instead —
   * off the venue's website, or from a friend — has no code, and until now
   * simply could not order at all. This is the fallback, and it is deliberately
   * the fallback: scanning is one action, choosing off a plan is three.
   *
   * WHAT IS AND IS NOT SENT
   *
   * The rooms, and the tables that take orders, with their positions — so the
   * plan a customer sees is the plan the venue drew rather than a list of
   * numbers. Each table's printed code comes with it, because choosing a table
   * here has to place an order by exactly the route scanning it would.
   *
   * `busy` says a bill is already open on that table, read from the till's own
   * open bills rather than from anything the menu remembers. It is shown, and
   * it is still selectable: a table with a bill on it is the commonest table to
   * be sitting at, and a second round belongs on that same bill. What the flag
   * is for is the other case — somebody about to pick an empty table they are
   * not actually sitting at gets to see that it is empty.
   *
   * Nothing about the bill itself is sent. What is on it, what it comes to and
   * who is on it are none of a stranger's business, and "busy" is the whole of
   * what a picker needs to know.
   */
  router.get('/api/public/dinein/floor/:slug', async (req, res, next) => {
    try {
      const [[venue]] = await pool.query(
        'SELECT office_id, display_name, is_published FROM dinein_venue WHERE slug = ?',
        [cleanSlug(req.params.slug)]
      );
      if (!venue || !venue.is_published) {
        return res.status(404).json({ error: 'No venue at that address.' });
      }

      const [rooms] = await pool.query(
        'SELECT id, name, sort_order, outline, cols, `rows` FROM floor_rooms' +
          ' WHERE office_id = ? ORDER BY sort_order, id',
        [venue.office_id]
      );
      const [tables] = await pool.query(
        'SELECT id, room_id, table_number, label, name, public_id,' +
          ' pos_x, pos_y, width, height, shape, seats FROM floor_tables' +
          ' WHERE office_id = ? AND qr_enabled = 1 AND public_id IS NOT NULL' +
          ' ORDER BY table_number',
        [venue.office_id]
      );

      // The till tenants its open bills on the office's contact email, the same
      // way the catalogue is tenanted. Without a match here every table would
      // read as free, which is worse than not showing the state at all.
      const email = await emailOf(venue.office_id);
      let busy = new Set();
      if (email) {
        const [open] = await pool.query(
          "SELECT DISTINCT table_number, room_id FROM epos_open_bills" +
            " WHERE office = ? AND status <> 'closed'",
          [email]
        );
        busy = new Set(open.map((o) => String(o.table_number)));
      }

      res.json({
        venue: { name: (venue.display_name || '').trim() || null },
        rooms: rooms.map((r) => ({
          id: r.id,
          name: r.name,
          cols: r.cols || 12,
          rows: r.rows || 8,
          outline: r.outline || null,
        })),
        tables: tables.map((t) => ({
          public_id: t.public_id,
          room_id: t.room_id,
          name: tableName(t),
          seats: t.seats || null,
          x: t.pos_x, y: t.pos_y, w: t.width, h: t.height,
          shape: t.shape || 'rect',
          busy: busy.has(String(t.table_number)),
        })),
      });
    } catch (e) {
      next(e);
    }
  });

  /** The same menu, reached by the venue's own address rather than a table. */
  router.get('/api/public/dinein/venue/:slug', async (req, res, next) => {
    try {
      const [[venue]] = await pool.query(
        'SELECT office_id FROM dinein_venue WHERE slug = ?',
        [cleanSlug(req.params.slug)]
      );
      if (!venue) return res.status(404).json({ error: 'No venue at that address.' });
      const payload = await menuFor(venue.office_id, req);
      if (payload.error) return res.status(payload.status || 404).json(payload);
      // No table, so no ordering: a customer who found the menu on the website
      // is not sitting anywhere, and food has to go somewhere.
      res.json({ ...payload, table: null });
    } catch (e) {
      next(e);
    }
  });

  /**
   * The published menu for one office, priced from the live catalogue.
   *
   * The price is joined at read time and never stored on the menu row. A menu
   * carrying its own prices is a second price list, and the one that goes stale
   * is always the one the customer is reading.
   */
  /**
   * The add-ons each of these PLUs offers, priced.
   *
   * WHY THIS REUSES THE TILL'S MODIFIERS RATHER THAN A TABLE OF ITS OWN
   *
   * A venue already answers "which mixer with that gin?" once, in the back
   * office, and the till already sells the answer as a child line that prices,
   * taxes, prints and reports as what it is. Giving the QR menu a parallel
   * add-on table would mean the same venue maintaining the same list twice and
   * discovering the difference when a customer is charged one price at the bar
   * and another on their phone.
   *
   * So this reads the same wiring the till reads:
   *
   *   epos_product_modifiers   which questions a product asks, in order
   *   epos_modifier_groups     the question, and how many answers it takes
   *   epos_screen_buttons      the answers — a group owns a screen of them
   *   bo_products              what each answer costs
   *
   * The till fetches the screens themselves and lays the buttons out; a phone
   * has no use for a grid, so the answers are flattened to a list here.
   *
   * Returns {} for a venue that has never made a modifier group, which is most
   * of them — and an item with no groups is one that goes straight into the
   * basket with no sheet in the way.
   */
  function addOnsFor(email, pluIds) {
    // The body lives in src/menu_core.js, beside the pricing, and is shared
    // with the kiosk.
    return core.addOnsFor(pool, email, pluIds);
  }

  async function menuFor(officeId, req) {
    const [[venue]] = await pool.query(
      'SELECT * FROM dinein_venue WHERE office_id = ?',
      [officeId]
    );
    if (!venue || !venue.is_published) {
      return {
        error: 'This menu is not open yet.',
        status: 404,
      };
    }

    const [[office]] = await pool.query(
      'SELECT name FROM offices WHERE id = ?',
      [officeId]
    );
    const email = await emailOf(officeId);

    // The sections, their items priced from the live catalogue, and the
    // questions each item asks -- src/menu_core.js, shared with the kiosk.
    const sections = await core.menuSections(pool, officeId, email);
    const branded = menuLook(venue);

    return {
      venue: {
        // Its own address, so a page reached by a table code — which carries no
        // slug in its URL — still knows which venue it is showing, and can be
        // returned to later.
        slug: venue.slug || null,
        name: (venue.display_name || (office ? office.name : '') || '').trim(),
        tagline: venue.tagline,
        phone: venue.phone,
        address: [venue.address_line, venue.postcode].filter(Boolean).join(', '),
        map_url: venue.map_url,
        logo_url: branded.logo_url,
        banner_url: branded.banner_url,
        accent: branded.theme.accent || venue.accent_colour || '#A5C715',
        notice: venue.notice,
        ordering_open: !!venue.ordering_open,
        require_name: !!venue.require_name,
        require_phone: !!venue.require_phone,
        // The venue's own colours, not Vesopa's. Cleaned server-side: these
        // end up in a <style> block on a public page.
        theme: branded.theme,
        offer: offerOf(venue),
        promotions: cleanPromotions(venue.promotions),
        // Two lists, and whether the venue wants either shown. A venue with
        // eight dishes does not want two grids of them above its own menu.
        show_popular: venue.show_popular == null ? true : !!venue.show_popular,
        show_featured: venue.show_featured == null ? true : !!venue.show_featured,
        popular_title: (venue.popular_title || '').trim() || 'Popular',
        featured_title: (venue.featured_title || '').trim() || 'Featured',
        // The hours, and the venue's own answer to "are you open" — worked out
        // here rather than on the phone, whose clock is not evidence.
        schedule: openState(venue),
        closed_message: venue.closed_message || null,
        eta_minutes: Number(venue.eta_minutes) || 25,
        // Orders for collection from the venue's website (no table). Absent
        // column (schema not applied yet) reads as off.
        collection_open: !!venue.collection_open,
        // Pay by card now, on Dojo's page. Off on a venue whose schema is not
        // applied yet (the columns read as undefined).
        online_pay: !!venue.online_pay,
        online_pay_required: !!venue.online_pay && !!venue.online_pay_required,
        // Card payments in test mode (the demo key): said plainly on the menu,
        // because a real guest paying in test mode would get no food.
        online_demo: !!venue.online_pay && isTestPay(await payMethodFor(email)),
        collection_minutes: Number(venue.collection_minutes) || Number(venue.eta_minutes) || 25,
        base: publicBase(req, venue),
      },
      sections,
    };
  }

  /**
   * Place an order.
   *
   * PRICED HERE, NOT ON THE PHONE
   *
   * The basket that arrives carries menu item ids and quantities, and nothing
   * else is believed. Every price and every name is read back out of the
   * catalogue inside the transaction that writes the order, so a customer who
   * edits the page in front of them changes what they see and not what they are
   * charged — and so a price the venue changed while somebody was reading is
   * the price that applies.
   */
  router.post('/api/public/dinein/table/:publicId/order', async (req, res, next) => {
    const conn = await pool.getConnection();
    try {
      const [[table]] = await conn.query(
        'SELECT t.id, t.office_id, t.table_number, t.name, t.label, t.qr_enabled' +
          '  FROM floor_tables t WHERE t.public_id = ?',
        [req.params.publicId]
      );
      if (!table) {
        return res.status(404).json({ error: 'That code does not match a table.' });
      }
      if (!table.qr_enabled) {
        return res.status(403).json({
          error: 'This table is not taking orders from phones. Please order at the bar.',
        });
      }

      const [[venue]] = await conn.query(
        'SELECT * FROM dinein_venue WHERE office_id = ?',
        [table.office_id]
      );
      if (!venue || !venue.is_published || !venue.ordering_open) {
        return res.status(403).json({
          error: 'The kitchen is not taking orders through the app just now.',
        });
      }

      // Outside the venue's own hours nothing is taken. The page knows this and
      // says so before anybody fills a basket, but the page is not the
      // authority: a tab left open since lunchtime, a cached copy, or anybody
      // calling this endpoint directly all arrive here, and the kitchen closing
      // has to mean the same thing to all of them.
      const state = openState(venue);
      if (state.enforced && !state.open) {
        return res.status(409).json({
          error: venue.closed_message
            || (state.next
              ? 'The kitchen is closed. It opens ' +
                (state.next.today ? 'today' : state.next.day) + ' at ' + state.next.at + '.'
              : 'The kitchen is closed just now.'),
          closed: true,
          schedule: state,
        });
      }

      const offer = offerOf(venue);

      // Signed in or not. A guest order is the ordinary case and carries null.
      const who = await liveDiner(pool, dinerOf(req));
      const dinerId = who && who.office === table.office_id ? who.id : null;

      const body = req.body || {};
      const name = String(body.name || '').trim().slice(0, 120);
      const phone = String(body.phone || '').trim().slice(0, 40);
      if (venue.require_name && !name) {
        return res.status(400).json({ error: 'Please leave a name.' });
      }
      if (venue.require_phone && !phone) {
        return res.status(400).json({ error: 'Please leave a phone number.' });
      }

      // Priced here, from the catalogue, inside this connection -- and by
      // src/menu_core.js, which the kiosk uses too, so a dish cannot cost one
      // thing at the table and another at the kiosk by the door.
      const email = await emailOf(table.office_id);
      let priced;
      try {
        priced = await core.priceBasket(conn, {
          officeId: table.office_id,
          email,
          basket: body.lines,
        });
      } catch (e) {
        if (e instanceof BasketError) {
          return res.status(e.status).json({ error: e.message });
        }
        throw e;
      }
      const lines = priced.lines;
      let total = priced.subtotal;

      // The offer, applied here and nowhere else.
      //
      // The page quotes a discount and this stores one, and those two
      // disagreeing is somebody being charged a figure they were never shown.
      // So the page's arithmetic is treated as a display of this, never as an
      // input to it: nothing about the discount is read from the request.
      const subtotal = total;
      const discount = discountFor(offer, subtotal);
      total = subtotal - discount;

      // Paying by card first, when the venue offers it and the customer chose
      // it (or the venue asks everybody to). Checked before anything is
      // written: an order the venue cannot take payment for must not exist.
      let payKey = null;
      if (wantsCard(venue, body, total)) {
        payKey = await payMethodFor(email);
        if (!payKey) {
          return res.status(409).json({ error: 'Card payment is not set up here yet. Please order and pay at the bar.' });
        }
      }

      const label = tableName(table);
      const { orderId, publicId } = await writeOrder(conn, {
        officeId: table.office_id,
        email,
        tableId: table.id,
        label,
        name,
        phone,
        note: String(body.note || '').trim().slice(0, 500) || null,
        dinerId,
        total,
        lines,
        status: payKey ? 'awaiting_payment' : 'placed',
      });

      let payUrl = null;
      if (payKey) {
        payUrl = await startCardPayment(payKey, {
          orderId, publicId, total, venue, lines,
          redirectUrl: publicBase(req, venue) + '/o/' + publicId,
        });
        if (!payUrl) {
          return res.status(502).json({ error: 'The card payment page could not be opened. Please try again, or pay at the bar.' });
        }
      }

      res.status(201).json({
        ok: true,
        public_id: publicId,
        // The number the tracker shows and the customer says across a bar.
        number: orderId,
        subtotal_minor: subtotal,
        discount_minor: discount,
        total_minor: total,
        status: payKey ? 'awaiting_payment' : 'placed',
        // Where to send the customer to pay: Dojo's own page, which comes back
        // to the order's tracker. Null when they pay at the bar.
        pay_url: payUrl,
      });
    } catch (e) {
      await conn.rollback().catch(() => {});
      next(e);
    } finally {
      conn.release();
    }
  });

  /**
   * Write a priced order and its lines in one transaction, then tell the till.
   *
   * Shared by a table's order and a collection order, so the two cannot drift:
   * the till reads both from the same rows. `tableId` null is an order with no
   * table, the shape a Vesopa Express "pay at the counter" order already has
   * (express_kiosk.js, sendToCounter), which every till accepts.
   */
  async function writeOrder(conn, { officeId, email, tableId, label, name, phone, note, dinerId, total, lines, status = 'placed', extra = null }) {
    const publicId = newPublicId();
    // More columns for an order of another kind (a delivery: delivery.js),
    // written in the same INSERT so no till can read the order half-written.
    // Only the columns named here, never a caller's free choice.
    const more = Object.entries(extra || {}).filter(([k]) => EXTRA_COLUMNS.has(k));
    await conn.beginTransaction();
    const [order] = await conn.execute(
      'INSERT INTO dinein_orders' +
        ' (public_id, office_id, table_id, table_label, customer_name,' +
        '  customer_phone, note, status, diner_id, total_minor' +
        more.map(([k]) => ', ' + k).join('') + ')' +
        ' VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?' + more.map(() => ', ?').join('') + ')',
      [
        publicId,
        officeId,
        tableId,
        label,
        name || null,
        phone || null,
        note || null,
        status,
        dinerId,
        total,
        ...more.map(([, v]) => (v === undefined ? null : v)),
      ]
    );
    // Parents first, then their add-ons, so a child always has a real id to
    // name. The rows are inserted in basket order, which is also reading
    // order — a modifier immediately follows the item it belongs to, which
    // is what every reader downstream relies on to indent it.
    const rowIds = [];
    for (const line of lines) {
      const parentRowId =
        line.parentIndex === null ? null : rowIds[line.parentIndex] ?? null;
      const [written] = await conn.execute(
        'INSERT INTO dinein_order_lines' +
          ' (dinein_order_id, plu_id, name, qty, unit_price_minor, note,' +
          '  parent_line_id, is_modifier, unavailable_action)' +
          ' VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          order.insertId,
          line.plu_id,
          line.name,
          line.qty,
          line.unit,
          line.note,
          parentRowId,
          line.isModifier ? 1 : 0,
          line.unavailable,
        ]
      );
      rowIds.push(written.insertId);
    }
    await conn.commit();

    // The till is told immediately. Scoped to the office, so one venue's
    // socket never sees another's order arrive. An order still being paid for
    // is told when the payment lands (settleCardPayment), not now.
    if (status === 'placed') {
      tellTill(email, { orderId: order.insertId, publicId, label, total, lineCount: lines.length });
    }
    return { orderId: order.insertId, publicId };
  }

  /** The columns writeOrder's `extra` may set (schema_menu_dinein_delivery.sql). */
  const EXTRA_COLUMNS = new Set([
    'fulfilment', 'delivery_address', 'delivery_postcode', 'delivery_lat', 'delivery_lng',
    'delivery_distance_m', 'delivery_fee_minor', 'delivery_state', 'delivery_instructions',
    'cash_due_minor',
  ]);

  function tellTill(email, { orderId, publicId, label, total, lineCount }) {
    // The venue's people, when they asked to hear about orders (src/bo_push.js; once per order).
    require('./bo_push').orderPlaced(pool, email, { id: orderId, table: label, total, lines: lineCount });
    broadcast(
      // A bare subscribe is not a credential: it gets the nudge only. The
      // order's private id (which opens and cancels the order), the customer's
      // name and the total go only to sockets that proved the venue.
      { type: 'dinein.order', order_id: orderId, lines: lineCount },
      { office: email, secret: { public_id: publicId, table: label, total_minor: total } }
    );
  }

  // -------------------------------------------------------------------------
  // Paying for an order by card, on Dojo's hosted checkout (2026-10-15)
  // -------------------------------------------------------------------------
  //
  // "In the Vesopa kitchen menu add the hosted payment with public dojo api
  // so that people can pay easily. Enabled from the back office." The order
  // waits as 'awaiting_payment', which no till or kitchen screen asks for, and
  // becomes 'placed' -- reaching the till like any other order, with "PAID
  // ONLINE BY CARD" in its note -- only once Dojo's intent says captured. A
  // redirect back from Dojo proves only that a browser arrived, so the answer
  // is always read from the intent: when the tracker asks, and by a sweep for
  // the customer who never comes back to the page.

  /** Whether this order is to be paid by card now. */
  function wantsCard(venue, body, total) {
    if (!venue || !venue.online_pay || !(total > 0)) return false;
    return !!venue.online_pay_required || (body && body.pay) === 'card';
  }

  /** The venue's online Dojo key: the one its tickets and memberships use. */
  async function cardKeyFor(email) {
    try {
      return await require('./memberships').paymentKeyFor(pool, email);
    } catch (e) {
      console.error('[dinein] no payment key:', e.message);
      return null;
    }
  }

  /**
   * How this venue's menu takes card payments: Teya's hosted checkout when
   * the venue chose Teya for online payments (teya.js), else its Dojo key as
   * before. Null when neither is set up.
   */
  async function payMethodFor(email) {
    // Barclaycard Smartpay Fuse first, when the venue turned it on (2026-10-20).
    try {
      const b = await bcVenue.onlineFor(pool, email);
      if (b) return { provider: 'barclays', barclays: b };
    } catch (e) {
      console.error('[dinein] Barclaycard settings unreadable:', e.message);
    }
    try {
      const t = await teyaVenue.onlineFor(pool, email);
      if (t) return { provider: 'teya', teya: t };
    } catch (e) {
      // Teya unreadable is not a reason to break the Dojo menu.
      console.error('[dinein] Teya settings unreadable:', e.message);
    }
    const key = await cardKeyFor(email);
    return key ? { provider: 'dojo', key } : null;
  }

  /** Test money: Dojo's sandbox key or Teya's sandbox. */
  function isTestPay(m) {
    if (!m) return false;
    if (m.provider === 'teya') return m.teya.env === 'sandbox';
    if (m.provider === 'barclays') return m.barclays.env === 'sandbox';
    return String(m.key || '').startsWith('sk_sandbox_');
  }

  /** The Teya connection an order was started on, whatever the venue has since switched to. */
  async function teyaFor(o) {
    return teyaVenue.onlineForEnv(pool, await emailOf(o.office_id), o.pay_env || 'sandbox');
  }

  /** Open Teya's hosted checkout for the order. */
  async function startTeyaPayment(t, { orderId, publicId, total, venue, lines, redirectUrl }) {
    try {
      const items = (lines || []).filter((l) => !l.isModifier).map((l) => ({
        description: String(l.name || 'Item').slice(0, 100),
        quantity: Math.max(1, Number(l.qty) || 1),
        unit_price: Math.round(Number(l.unit) || 0),
      }));
      // The basket is shown on Teya's page only when it adds up to the amount
      // (add-ons and offers change the sum); otherwise one line for the order.
      const sum = items.reduce((a, l) => a + l.quantity * l.unit_price, 0);
      const session = await teyaClient.createSession(t.env, await t.token(), {
        amountMinor: total,
        reference: `menu-${orderId}`,
        storeId: t.storeId,
        successUrl: redirectUrl,
        cancelUrl: redirectUrl,
        failureUrl: redirectUrl,
        lines: sum === total ? items : [{ description: `${String(venue.display_name || 'Menu').trim().slice(0, 50)} order #${orderId}`, quantity: 1, unit_price: total }],
      }, `menu-${orderId}`);
      if (!session.session_id || !session.session_url) throw new Error('Teya returned no checkout page');
      await pool.execute(
        "UPDATE dinein_orders SET pay_status = 'pending', dojo_intent_id = ?, pay_provider = 'teya', pay_env = ?, pay_url = ?, is_demo = ? WHERE id = ?",
        [session.session_id, t.env, String(session.session_url).slice(0, 512), t.env === 'sandbox' ? 1 : 0, orderId]
      );
      return session.session_url;
    } catch (e) {
      console.error('[dinein] Teya checkout failed for order', publicId, e.message);
      await pool.execute(
        "UPDATE dinein_orders SET status = 'cancelled', pay_status = 'failed', status_note = ? WHERE id = ?",
        ['The card payment page could not be opened. Nothing was charged.', orderId]
      ).catch(() => {});
      return null;
    }
  }

  /**
   * Barclaycard: the card form is Barclaycard's own (Unified Checkout), shown
   * on a page of ours at the order's address, so the order only needs marking
   * as waiting for it. The payment itself is taken when the form answers.
   */
  async function startBarclaysPayment(b, { orderId, publicId, redirectUrl }) {
    const url = new URL(redirectUrl).origin + '/api/public/dinein/order/' + encodeURIComponent(publicId) + '/card';
    await pool.execute(
      "UPDATE dinein_orders SET pay_status = 'pending', dojo_intent_id = ?, pay_provider = 'barclays', pay_env = ?, pay_url = ?, is_demo = ? WHERE id = ?",
      [`bc-${publicId}`.slice(0, 80), b.env, url.slice(0, 512), b.env === 'sandbox' ? 1 : 0, orderId]
    );
    return url;
  }

  /** Open the checkout for the order. Null (and the order cancelled) when it will not open. */
  async function startCardPayment(method, args) {
    if (method && method.provider === 'teya') return startTeyaPayment(method.teya, args);
    if (method && method.provider === 'barclays') return startBarclaysPayment(method.barclays, args);
    const key = method && method.provider === 'dojo' ? method.key : method;
    const { orderId, publicId, total, venue, redirectUrl } = args;
    try {
      const intent = await dojo.createCheckoutIntent(key, {
        amountMinor: total,
        reference: `menu-${orderId}`,
        description: `${String(venue.display_name || 'Menu').trim().slice(0, 50)} order #${orderId}`,
        redirectUrl,
      });
      // A sandbox key is a test: the order is marked so no till, kitchen
      // screen or takings figure ever sees it (online_checkout.js demo).
      await pool.execute(
        "UPDATE dinein_orders SET pay_status = 'pending', dojo_intent_id = ?, is_demo = ? WHERE id = ?",
        [intent.id, String(key).startsWith('sk_sandbox_') ? 1 : 0, orderId]
      );
      return dojo.checkoutUrl(intent.id);
    } catch (e) {
      console.error('[dinein] Dojo checkout failed for order', publicId, e.message);
      await pool.execute(
        "UPDATE dinein_orders SET status = 'cancelled', pay_status = 'failed', status_note = ? WHERE id = ?",
        ['The card payment page could not be opened. Nothing was charged.', orderId]
      ).catch(() => {});
      return null;
    }
  }

  const PAY_FAILED = new Set(['canceled', 'cancelled', 'declined', 'reversed', 'failed']);
  const PAY_EXPIRES_MINUTES = 60;

  /**
   * Ask Dojo about an order still being paid for, and move it on: to the till
   * when paid, to cancelled when the payment failed or was left for an hour.
   * The conditional UPDATE is the claim, so two callers cannot both send it.
   */
  async function settleCardPayment(orderId) {
    const [[o]] = await pool.query(
      'SELECT id, public_id, office_id, status, dojo_intent_id, total_minor, table_label, is_demo,' +
        ' pay_provider, pay_env, TIMESTAMPDIFF(MINUTE, placed_at, NOW()) AS age' +
        '  FROM dinein_orders WHERE id = ?',
      [orderId]
    );
    if (!o || o.status !== 'awaiting_payment' || !o.dojo_intent_id) return null;
    if (o.pay_provider === 'teya') return settleTeyaPayment(o);
    if (o.pay_provider === 'barclays') return settleBarclaysPayment(o);
    const email = await emailOf(o.office_id);
    const key = await cardKeyFor(email);
    if (!key) return null;
    let intent;
    try {
      intent = await dojo.getIntent(key, o.dojo_intent_id);
    } catch (e) {
      // 404: Dojo no longer has the payment (it deletes one that is cancelled,
      // and may drop one left unpaid). Nothing can have been charged on a
      // payment that does not exist, so the order is closed as not paid
      // (2026-10-19) instead of waiting on it for ever. Any other failure --
      // a 5xx, a timeout, Dojo unreachable -- is not an answer: ask again on
      // the next pass and never cancel on it.
      if (!(e && e.status === 404)) throw e;
      intent = { status: 'failed' };
    }
    // Dojo's own word for where the payment is: created (not paid yet, or a
    // card declined and the customer may try again on the same page),
    // authorized (the bank has approved it and it is being captured),
    // captured (paid), or canceled / reversed / failed.
    const state = String((intent && intent.status) || '').toLowerCase();
    if (dojo.intentPaid(intent)) {
      const [r] = await pool.execute(
        "UPDATE dinein_orders SET status = 'placed', pay_status = 'paid', paid_minor = total_minor," +
          " paid_at = NOW(), note = LEFT(CONCAT('PAID ONLINE BY CARD. ', COALESCE(note, '')), 500)" +
          " WHERE id = ? AND status = 'awaiting_payment'",
        [o.id]
      );
      // A test payment stops here: paid, but never sent to the till.
      if (r.affectedRows && !Number(o.is_demo)) {
        const [[n]] = await pool.query('SELECT COUNT(*) AS c FROM dinein_order_lines WHERE dinein_order_id = ?', [o.id]);
        tellTill(email, { orderId: o.id, publicId: o.public_id, label: o.table_label, total: Number(o.total_minor), lineCount: Number(n.c) });
      }
    } else if (PAY_FAILED.has(state) || (Number(o.age) >= PAY_EXPIRES_MINUTES && state !== 'authorized')) {
      // Never expired while 'authorized': the bank has approved it and Dojo
      // is capturing, so cancelling would void money the customer has paid.
      if (!PAY_FAILED.has(state)) await dojo.cancelIntent(key, o.dojo_intent_id);
      await pool.execute(
        "UPDATE dinein_orders SET status = 'cancelled', pay_status = 'failed', status_note = ?" +
          " WHERE id = ? AND status = 'awaiting_payment'",
        [Number(o.age) >= PAY_EXPIRES_MINUTES && !PAY_FAILED.has(state)
          ? 'The card payment was not finished within an hour, so the order was cancelled. Nothing was charged.'
          : 'The card payment did not go through, so nothing went to the kitchen and nothing was charged.', o.id]
      );
    }
    return state;
  }

  /**
   * Barclaycard has no session to ask: a payment is taken while the customer
   * waits on the card page (POST .../card), so an order still waiting has not
   * been paid. It is only given up on after an hour, and never while a
   * payment is being taken.
   */
  async function settleBarclaysPayment(o) {
    const [[now]] = await pool.query('SELECT pay_status, pay_txn, pay_env, customer_name FROM dinein_orders WHERE id = ?', [o.id]);
    if (now && now.pay_status === 'processing') return 'authorized';
    if (now && now.pay_status === 'verifying' && now.pay_txn) {
      // Paid in Barclaycard's form; confirm with Barclaycard's record.
      const email = await emailOf(o.office_id);
      const creds = await bcVenue.credsFor(pool, email, now.pay_env || 'sandbox');
      if (!creds) return 'authorized';
      const r = await bcClient.completedPayment(creds, now.pay_txn, { tries: 1 });
      if (!r || r.pending) {
        // Not confirmed within the hour: not taken. Open again, so the
        // order can be paid at the bar or cancelled.
        if (Number(o.age) >= PAY_EXPIRES_MINUTES) {
          await pool.execute("UPDATE dinein_orders SET pay_status = 'pending', pay_txn = NULL WHERE id = ? AND pay_status = 'verifying'", [o.id]);
        }
        return 'authorized';
      }
      if (r.approved && r.amountMinor === Number(o.total_minor)) {
        await bookBarclaysPaid({ ...o, customer_name: now.customer_name }, email, creds, { paymentId: r.id });
        return 'captured';
      }
      if (r.soft) { try { await bcClient.undo(creds, r.id, { reference: `menu-${o.id}`, amountMinor: Number(o.total_minor) }); } catch (_) {} }
      await pool.execute("UPDATE dinein_orders SET pay_status = 'pending', pay_txn = NULL WHERE id = ? AND pay_status = 'verifying'", [o.id]);
      return 'declined';
    }
    if (Number(o.age) >= PAY_EXPIRES_MINUTES) {
      await pool.execute(
        "UPDATE dinein_orders SET status = 'cancelled', pay_status = 'failed', status_note = ?" +
          " WHERE id = ? AND status = 'awaiting_payment' AND pay_status NOT IN ('processing', 'verifying')",
        ['The card payment was not finished within an hour, so the order was cancelled. Nothing was charged.', o.id]
      );
      return 'failed';
    }
    return 'created';
  }

  /**
   * The same for an order on Teya's hosted checkout. Teya's session says
   * ACTIVE (not paid yet; a declined card can try again on the same page),
   * PROCESSING, COMPLETED or EXPIRED, and its payment_status NONE, SUCCESS
   * or FAILED. Only SUCCESS is paid.
   */
  async function settleTeyaPayment(o) {
    const t = await teyaFor(o);
    if (!t) return null;
    let session;
    try {
      session = await teyaClient.getSession(t.env, await t.token(), o.dojo_intent_id);
    } catch (e) {
      // As for Dojo: only "Teya has no such session" closes the order; a
      // 5xx or a timeout is asked again next time.
      if (!(e && e.status === 404)) throw e;
      session = { session_status: 'EXPIRED', payment_status: 'NONE' };
    }
    const status = String(session.session_status || '').toUpperCase();
    const payment = String(session.payment_status || '').toUpperCase();
    if (payment === 'SUCCESS') {
      const [r] = await pool.execute(
        "UPDATE dinein_orders SET status = 'placed', pay_status = 'paid', paid_minor = total_minor, pay_txn = ?," +
          " paid_at = NOW(), note = LEFT(CONCAT('PAID ONLINE BY CARD. ', COALESCE(note, '')), 500)" +
          " WHERE id = ? AND status = 'awaiting_payment'",
        [session.transaction_id ? String(session.transaction_id).slice(0, 64) : null, o.id]
      );
      // A test payment stops here: paid, but never sent to the till.
      if (r.affectedRows && !Number(o.is_demo)) {
        const [[n]] = await pool.query('SELECT COUNT(*) AS c FROM dinein_order_lines WHERE dinein_order_id = ?', [o.id]);
        tellTill(await emailOf(o.office_id), { orderId: o.id, publicId: o.public_id, label: o.table_label, total: Number(o.total_minor), lineCount: Number(n.c) });
      }
      return 'captured';
    }
    const over = status === 'EXPIRED' || status === 'COMPLETED';
    // Never given up on while Teya is processing a payment.
    if (over || (Number(o.age) >= PAY_EXPIRES_MINUTES && status !== 'PROCESSING')) {
      await pool.execute(
        "UPDATE dinein_orders SET status = 'cancelled', pay_status = 'failed', status_note = ?" +
          " WHERE id = ? AND status = 'awaiting_payment'",
        [over
          ? 'The card payment did not go through, so nothing went to the kitchen and nothing was charged.'
          : 'The card payment was not finished within an hour, so the order was cancelled. Nothing was charged.', o.id]
      );
      return 'failed';
    }
    if (status === 'PROCESSING') return 'authorized';
    return payment === 'FAILED' ? 'declined' : 'created';
  }

  /**
   * Teya's payment webhook (teya.js, signature already checked). Settles the
   * order from Teya's own session. Teya's checkout cannot be called off, so a
   * payment can land on an order already cancelled (the customer cancelled or
   * chose to pay at the bar, then paid on the tab they left open). That money
   * is never kept: a cancelled order is refunded in full, and one being paid
   * at the bar is marked paid so the bar does not charge twice.
   */
  router.settleTeya = async (orderId, data) => {
    const [[o]] = await pool.query(
      'SELECT id, public_id, office_id, status, pay_status, dojo_intent_id, total_minor, table_label, is_demo, pay_env, pay_txn' +
        ' FROM dinein_orders WHERE id = ?',
      [orderId]
    );
    if (!o) return;
    if (o.status === 'awaiting_payment') {
      await settleCardPayment(o.id);
      return;
    }
    const txn = data && data.transaction_id ? String(data.transaction_id).slice(0, 64) : null;
    if (!txn || o.pay_status === 'paid' || o.pay_status === 'refunded' || o.pay_txn === txn) return;
    const t = await teyaFor(o);
    if (!t) return;
    // Teya's word, not the webhook's: is this session really paid?
    const session = await teyaClient.getSession(t.env, await t.token(), o.dojo_intent_id);
    if (String(session.payment_status || '').toUpperCase() !== 'SUCCESS') return;
    const email = await emailOf(o.office_id);
    if (o.status === 'cancelled' || o.status === 'rejected') {
      const amount = Number((data.amount && data.amount.value) || o.total_minor);
      await teyaClient.refundOnline(t.env, await t.token(), { transactionId: txn, amountMinor: amount, reference: `menu-${o.id}-late` }, `menu-late-refund-${o.id}`);
      await pool.execute(
        "UPDATE dinein_orders SET pay_status = 'refunded', pay_txn = ?, paid_minor = ?, refunded_minor = ?, refunded_at = NOW()," +
          ' status_note = ? WHERE id = ?',
        [txn, amount, amount, `A card payment arrived after this order was cancelled, so \u00a3${(amount / 100).toFixed(2)} has been refunded to your card.`, o.id]
      );
      console.warn('[dinein] late Teya payment on a cancelled order refunded:', o.public_id);
      return;
    }
    await pool.execute(
      "UPDATE dinein_orders SET pay_status = 'paid', pay_txn = ?, paid_minor = total_minor, paid_at = NOW()," +
        " note = LEFT(CONCAT('PAID ONLINE BY CARD. ', COALESCE(note, '')), 500) WHERE id = ? AND pay_status IS NULL",
      [txn, o.id]
    );
    broadcast({ type: 'dinein.changed', order_id: o.id, status: o.status }, { office: email });
  };

  // The sweep: every minute, the orders of the last three hours still waiting
  // on Dojo. Quiet when the columns are not there yet.
  if (pool && process.env.NODE_ENV !== 'test' && !dineinRoutes.sweeping) {
    dineinRoutes.sweeping = true;
    const sweep = setInterval(async () => {
      try {
        const [rows] = await pool.query(
          "SELECT id FROM dinein_orders WHERE status = 'awaiting_payment'" +
            ' AND placed_at >= NOW() - INTERVAL 3 HOUR ORDER BY id LIMIT 50'
        );
        for (const row of rows) {
          await settleCardPayment(row.id).catch((e) => console.error('[dinein] settle', row.id, e.message));
        }
      } catch {
        // Missing column or a database blip: try again next minute.
      }
    }, 60 * 1000);
    if (sweep.unref) sweep.unref();
  }

  /**
   * An order for collection, from the venue's own website (2026-10-10,
   * Pontardawe RFC on pontardawerfc.com).
   *
   * No table: the customer is not in the building yet. A name and a phone
   * number are always required, because the bar has to call out who it is for
   * and ring somebody who has not turned up. It is paid at the bar on
   * collection, so it arrives on the till as an order with no table, labelled
   * "Collect <name>", exactly as a kiosk "pay at the counter" order does. Only
   * when the venue has switched collection on (schema_menu_dinein_collection.sql),
   * is published and taking orders, and within its hours.
   */
  router.post('/api/public/dinein/venue/:slug/order', async (req, res, next) => {
    const conn = await pool.getConnection();
    try {
      const [[venue]] = await conn.query(
        'SELECT * FROM dinein_venue WHERE slug = ?',
        [cleanSlug(req.params.slug)]
      );
      if (!venue || !venue.is_published) {
        return res.status(404).json({ error: 'No venue at that address.' });
      }
      if (!venue.ordering_open || !venue.collection_open) {
        return res.status(403).json({
          error: 'Orders for collection are not being taken online just now. Please call the club.',
        });
      }
      const state = openState(venue);
      if (state.enforced && !state.open) {
        return res.status(409).json({
          error: venue.closed_message
            || (state.next
              ? 'The kitchen is closed. It opens ' +
                (state.next.today ? 'today' : state.next.day) + ' at ' + state.next.at + '.'
              : 'The kitchen is closed just now.'),
          closed: true,
          schedule: state,
        });
      }

      const body = req.body || {};
      const name = String(body.name || '').trim().slice(0, 120);
      const phone = String(body.phone || '').trim().slice(0, 40);
      if (!name) return res.status(400).json({ error: 'Please leave a name for the order.' });
      if (phone.replace(/[^0-9]/g, '').length < 7) {
        return res.status(400).json({ error: 'Please leave a phone number we can call.' });
      }

      const email = await emailOf(venue.office_id);
      let priced;
      try {
        priced = await core.priceBasket(conn, { officeId: venue.office_id, email, basket: body.lines });
      } catch (e) {
        if (e instanceof BasketError) return res.status(e.status).json({ error: e.message });
        throw e;
      }
      const subtotal = priced.subtotal;
      const discount = discountFor(offerOf(venue), subtotal);
      const total = subtotal - discount;

      const who = await liveDiner(pool, dinerOf(req));
      const dinerId = who && who.office === venue.office_id ? who.id : null;
      const when = String(body.collect_at || '').trim().slice(0, 40);
      const note = [
        'Online order for collection - pay at the bar',
        when ? 'Collect: ' + when : null,
        String(body.note || '').trim().slice(0, 400) || null,
      ].filter(Boolean).join('. ');

      const label = ('Collect ' + name).slice(0, 60);
      const { orderId, publicId } = await writeOrder(conn, {
        officeId: venue.office_id,
        email,
        tableId: null,
        label,
        name,
        phone,
        note,
        dinerId,
        total,
        lines: priced.lines,
      });

      res.status(201).json({
        ok: true,
        public_id: publicId,
        number: orderId,
        subtotal_minor: subtotal,
        discount_minor: discount,
        total_minor: total,
        status: 'placed',
        ready_in_minutes: Number(venue.collection_minutes) || Number(venue.eta_minutes) || 25,
      });
    } catch (e) {
      await conn.rollback().catch(() => {});
      next(e);
    } finally {
      conn.release();
    }
  });

  /** Where an order has got to, for the customer watching their own phone. */
  // =========================================================================
  // OPTIONAL ACCOUNTS
  // =========================================================================
  //
  // Ordering as a guest is the default and stays the default. Somebody sitting
  // at a table with a plate coming is not going to make an account first, and
  // asking them to is how a QR menu gets abandoned halfway through a basket.
  //
  // An account buys exactly one thing: the orders you have placed, on whatever
  // phone you are holding. Everything else works identically without one.
  //
  // Scoped per venue, like every other table in this system. A single
  // platform-wide identity would put one venue's customer list within reach of
  // a bug in another venue's code path, and the venues are separate businesses.

  const DINER_DAYS = 90;

  /** The office behind a slug, or null. */
  async function officeForSlug(slug) {
    const [[row]] = await pool.query(
      'SELECT office_id FROM dinein_venue WHERE slug = ? AND is_published = 1',
      [cleanSlug(slug)]
    );
    return row ? row.office_id : null;
  }

  /** The office behind a table's printed code, or null. */
  async function officeForTable(publicId) {
    const [[row]] = await pool.query(
      'SELECT office_id FROM floor_tables WHERE public_id = ?',
      [String(publicId || '')]
    );
    return row ? row.office_id : null;
  }

  function dinerToken(diner) {
    return jwt.sign(
      { scope: 'diner', diner: diner.id, office: diner.office_id },
      secret,
      { expiresIn: DINER_DAYS + 'd' }
    );
  }

  /**
   * Who is asking, if anybody.
   *
   * Never throws and never refuses: an expired or malformed token means a
   * guest, not an error. A customer whose token has aged out mid-meal should
   * be able to keep ordering, not be shown a login wall between them and their
   * chips.
   */
  function dinerOf(req) {
    const header = String(req.headers.authorization || '');
    if (!header.startsWith('Bearer ')) return null;
    try {
      const claims = jwt.verify(header.slice(7), secret);
      if (claims.scope !== 'diner') return null;
      return { id: Number(claims.diner), office: Number(claims.office), iat: Number(claims.iat) };
    } catch {
      return null;
    }
  }

  const EMAIL = /^[^@\s]+@[^@\s.]+\.[^@\s]+$/;

  router.post('/api/public/dinein/account/register', async (req, res, next) => {
    try {
      const body = req.body || {};
      const officeId = body.table
        ? await officeForTable(body.table)
        : await officeForSlug(body.slug);
      if (officeId == null) {
        return res.status(404).json({ error: 'No venue at that address.' });
      }

      const email = String(body.email || '').trim().toLowerCase().slice(0, 190);
      const password = String(body.password || '');
      if (!EMAIL.test(email)) {
        return res.status(400).json({ error: 'That does not look like an email address.' });
      }
      // Length, and nothing else. Composition rules push people towards
      // Passw0rd! and away from three words they will remember.
      if (password.length < 8) {
        return res.status(400).json({ error: 'Use at least eight characters.' });
      }

      const [[existing]] = await pool.query(
        'SELECT id FROM dinein_diners WHERE office_id = ? AND email = ?',
        [officeId, email]
      );
      if (existing) {
        return res.status(409).json({
          error: 'There is already an account with that address here. Sign in instead.',
        });
      }

      const hash = await bcrypt.hash(password, 10);
      const [r] = await pool.execute(
        'INSERT INTO dinein_diners (office_id, email, pass_hash, name, phone, last_seen)' +
          ' VALUES (?, ?, ?, ?, ?, NOW())',
        [
          officeId, email, hash,
          String(body.name || '').trim().slice(0, 120) || null,
          String(body.phone || '').trim().slice(0, 40) || null,
        ]
      );
      const diner = { id: r.insertId, office_id: officeId };
      res.json({
        ok: true,
        token: dinerToken(diner),
        account: { email, name: body.name || null, phone: body.phone || null },
      });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/public/dinein/account/login', async (req, res, next) => {
    try {
      const body = req.body || {};
      const officeId = body.table
        ? await officeForTable(body.table)
        : await officeForSlug(body.slug);
      if (officeId == null) {
        return res.status(404).json({ error: 'No venue at that address.' });
      }

      const email = String(body.email || '').trim().toLowerCase();
      const [[diner]] = await pool.query(
        'SELECT * FROM dinein_diners WHERE office_id = ? AND email = ?',
        [officeId, email]
      );

      // The same answer either way. Telling somebody an address is not
      // registered here tells anybody who asks which of a venue's customers
      // have accounts.
      const wrong = { error: 'That email and password do not match.' };
      // An account made by signing in with a code has no password: the same
      // answer as no account (bcrypt throws on a missing hash, which was a 500).
      if (!diner || !diner.pass_hash) {
        // Still spend the time, so that a missing account is not detectably
        // faster than a wrong password.
        await bcrypt.compare(String(body.password || ''), '$2a$10$' + 'x'.repeat(53));
        return res.status(401).json(wrong);
      }
      const ok = await bcrypt.compare(String(body.password || ''), diner.pass_hash);
      if (!ok) return res.status(401).json(wrong);

      await pool.execute('UPDATE dinein_diners SET last_seen = NOW() WHERE id = ?', [diner.id]);
      res.json({
        ok: true,
        token: dinerToken(diner),
        account: { email: diner.email, name: diner.name, phone: diner.phone },
      });
    } catch (e) {
      next(e);
    }
  });

  /** Everything this account has ordered here, newest first. */
  router.get('/api/public/dinein/account/orders', async (req, res, next) => {
    try {
      const who = await liveDiner(pool, dinerOf(req));
      if (!who) return res.status(401).json({ error: 'Sign in to see your orders.' });
      const [rows] = await pool.query(
        'SELECT id AS number, public_id, table_label, status, total_minor, placed_at' +
          '  FROM dinein_orders' +
          ' WHERE diner_id = ? AND office_id = ?' +
          ' ORDER BY placed_at DESC LIMIT 50',
        [who.id, who.office]
      );
      res.json({ orders: rows });
    } catch (e) {
      next(e);
    }
  });

  router.get('/api/public/dinein/order/:publicId', async (req, res, next) => {
    let payState = null;
    try {
      // Back from Dojo, or waiting on it: ask Dojo now rather than make the
      // customer wait for the sweep.
      try {
        const [[w]] = await pool.query(
          "SELECT id FROM dinein_orders WHERE public_id = ? AND status = 'awaiting_payment'",
          [req.params.publicId]
        );
        if (w) payState = await settleCardPayment(w.id);
      } catch (e) {
        if (e && e.code !== 'ER_BAD_FIELD_ERROR') console.error('[dinein] settle on view:', e.message);
      }
      // The venue comes with it.
      //
      // Somebody who has just ordered is on a page with no way back to the menu
      // they ordered from — and the address they arrived at, /o/<32 characters>,
      // says nothing about where they are. Joining the venue here is what lets
      // that page offer a way back, and name the place while it is at it.
      const [[order]] = await pool.query(
        'SELECT o.id, o.public_id, o.table_label, o.status, o.status_note,' +
          '       o.total_minor, o.eta_minutes, o.placed_at, o.accepted_at,' +
          '       o.ready_at, o.served_at,' +
          '       v.slug AS venue_slug, v.display_name AS venue_name,' +
          '       o.dojo_intent_id, o.pay_status, o.paid_minor, o.refunded_minor, o.is_demo, v.online_pay_required' +
          '  FROM dinein_orders o' +
          '  LEFT JOIN dinein_venue v ON v.office_id = o.office_id' +
          ' WHERE o.public_id = ?',
        [req.params.publicId]
      );
      if (!order) return res.status(404).json({ error: 'No such order.' });
      const [lines] = await pool.query(
        'SELECT name, qty, unit_price_minor, note FROM dinein_order_lines' +
          ' WHERE dinein_order_id = (SELECT id FROM dinein_orders WHERE public_id = ?)' +
          ' ORDER BY id',
        [req.params.publicId]
      );
      // A delivery's own progress (schema_menu_dinein_delivery.sql), on its
      // own query so a server whose schema predates delivery still answers.
      let delivery = null;
      try {
        const [[d]] = await pool.query(
          'SELECT fulfilment, delivery_state, delivery_postcode, delivery_fee_minor,' +
            '       driver_name, assigned_at, out_at, delivered_at, cash_due_minor, delivery_note' +
            '  FROM dinein_orders WHERE id = ?',
          [order.id]
        );
        if (d && d.fulfilment === 'delivery') {
          delivery = {
            state: d.delivery_state,
            postcode: d.delivery_postcode,
            fee_minor: d.delivery_fee_minor,
            // The first name only: who is at the door, not who they are.
            driver: d.driver_name ? String(d.driver_name).trim().split(/\s+/)[0] : null,
            assigned_at: d.assigned_at,
            out_at: d.out_at,
            delivered_at: d.delivered_at,
            cash_due_minor: d.cash_due_minor,
            note: d.delivery_note,
          };
        }
      } catch (e) {
        if (!e || e.code !== 'ER_BAD_FIELD_ERROR') throw e;
      }
      // A number somebody can say across a bar. The public_id is 32 random
      // characters because it has to be unguessable; that is the opposite of
      // what you want when a customer is trying to tell a member of staff which
      // order is theirs. The row id is already unique and already sequential.
      const {
        id, venue_slug: slug, venue_name: name,
        dojo_intent_id: intentId, online_pay_required: payRequired, ...rest
      } = order;
      res.json({
        ...rest,
        // Still being paid for: Dojo's state, and the way back to its page.
        pay: rest.status === 'awaiting_payment' && intentId
          // Through our own /pay, which refreshes Dojo's client session secret
          // first, so a retry after a failed attempt works.
          ? { url: `/api/public/dinein/order/${encodeURIComponent(req.params.publicId)}/pay`, state: payState || 'created', can_pay_at_bar: !payRequired }
          : null,
        number: id,
        lines,
        // Null on a venue that has since been unpublished or renamed away. The
        // page checks before it offers a link, rather than sending somebody to
        // an address that answers 404.
        venue: slug ? { slug, name: (name || '').trim() || null } : null,
        delivery,
      });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Withdraw an order that nobody has picked up yet.
   *
   * Only from `placed`. Once a clerk has accepted it the kitchen may already
   * have it, and a customer cancelling food that is under a grill is a decision
   * for the person standing next to the grill.
   */
  /**
   * Back to Dojo's checkout for an order still being paid for, with a fresh
   * client session secret (Dojo's go-live checklist: a successful payment
   * after an unsuccessful one). A plain link the tracker's "Pay now" uses.
   */
  router.get('/api/public/dinein/order/:publicId/card', async (req, res, next) => {
    try {
      const [[o]] = await pool.query(
        'SELECT o.id, o.office_id, o.status, o.public_id, o.pay_provider, o.pay_env, o.total_minor, o.table_label, v.display_name' +
          '  FROM dinein_orders o LEFT JOIN dinein_venue v ON v.office_id = o.office_id WHERE o.public_id = ?',
        [req.params.publicId]
      );
      if (!o || o.status !== 'awaiting_payment' || o.pay_provider !== 'barclays') {
        return res.redirect(303, '/o/' + encodeURIComponent(String(req.params.publicId).slice(0, 64)));
      }
      const creds = await bcVenue.credsFor(pool, await emailOf(o.office_id), o.pay_env || 'sandbox');
      if (!creds) return res.redirect(303, '/o/' + o.public_id);
      let session;
      try {
        session = await bcVenue.cardSession(creds, req, Number(o.total_minor), `menu-${o.id}`);
      } catch (e) {
        console.error('[dinein] Barclaycard card form failed for', o.public_id, e.message);
        return res.redirect(303, '/o/' + o.public_id);
      }
      return bcVenue.renderCardPage(res, {
        session,
        venue: o.display_name || 'Your order',
        title: `Order #${o.id}`,
        detail: o.table_label || '',
        amountMinor: Number(o.total_minor),
        env: o.pay_env,
        postUrl: `/api/public/dinein/order/${encodeURIComponent(o.public_id)}/card`,
        backUrl: '/o/' + o.public_id,
        backLabel: 'Back to the order',
      });
    } catch (e) {
      return next(e);
    }
  });

  /**
   * The card form answered with a transient token: take the payment. The
   * order is claimed first (pay_status 'processing'), so a double press or a
   * second tab cannot charge twice.
   */
  router.post('/api/public/dinein/order/:publicId/card', express.json({ limit: '64kb' }), async (req, res, next) => {
    try {
      const body = req.body || {};
      const [[o]] = await pool.query(
        'SELECT id, office_id, status, public_id, pay_provider, pay_env, total_minor, table_label, customer_name, is_demo' +
          '  FROM dinein_orders WHERE public_id = ?',
        [req.params.publicId]
      );
      if (!o) return res.status(404).json({ error: 'No such order.' });
      const back = '/o/' + o.public_id;
      if (body.declined) return res.json({ ok: false });
      if (o.status !== 'awaiting_payment' || o.pay_provider !== 'barclays') return res.json({ ok: true, redirect: back });
      if (!body.token && !body.complete) return res.status(400).json({ error: 'The card form gave no payment.' });
      const email = await emailOf(o.office_id);
      const creds = await bcVenue.credsFor(pool, email, o.pay_env || 'sandbox');
      if (!creds) return res.status(409).json({ error: 'Card payments are no longer set up here. Please pay at the bar.', redirect: back });
      const [claim] = await pool.execute(
        "UPDATE dinein_orders SET pay_status = 'processing' WHERE id = ? AND status = 'awaiting_payment' AND pay_status = 'pending'",
        [o.id]
      );
      if (!claim.affectedRows) return res.status(409).json({ error: 'This order is already being paid. Wait a moment.', redirect: back });
      let t;
      try {
        // 3-D Secure and the payment happen in Barclaycard's form; Barclaycard's
        // own record is checked here (amount and this order's reference).
        t = await bcVenue.takeCard(creds, {
          token: body.token ? String(body.token).slice(0, 20000) : null,
          complete: body.complete || null,
          reference: `menu-${o.id}`,
          amountMinor: Number(o.total_minor),
          billTo: { name: o.customer_name || 'Guest' },
        });
      } catch (e) {
        console.error('[dinein] Barclaycard payment failed for', o.public_id, e.message);
        t = { ok: false, message: 'Barclaycard did not answer. Please try again.' };
      }
      if (t.pending) {
        // Paid in the form; Barclaycard's record is a moment behind. The
        // order page's next look (settleBarclaysPayment) confirms it.
        await pool.execute("UPDATE dinein_orders SET pay_status = 'verifying', pay_txn = ? WHERE id = ?", [String(t.paymentId).slice(0, 64), o.id]);
        return res.json({ ok: true, redirect: back });
      }
      if (!t.ok) {
        await pool.execute("UPDATE dinein_orders SET pay_status = 'pending' WHERE id = ? AND pay_status = 'processing'", [o.id]);
        return res.status(402).json({ error: t.message });
      }
      const paid = await bookBarclaysPaid(o, email, creds, t);
      if (!paid) return res.status(409).json({ error: 'The order was cancelled before the payment finished, so it has been given back.', redirect: back });
      res.json({ ok: true, redirect: back });
    } catch (e) {
      return next(e);
    }
  });

  /** A Barclaycard payment that went through: the order goes to the till. */
  async function bookBarclaysPaid(o, email, creds, t) {
    const [r] = await pool.execute(
      "UPDATE dinein_orders SET status = 'placed', pay_status = 'paid', paid_minor = total_minor, pay_txn = ?," +
        " paid_at = NOW(), note = LEFT(CONCAT('PAID ONLINE BY CARD. ', COALESCE(note, '')), 500)" +
        " WHERE id = ? AND status = 'awaiting_payment'",
      [String(t.paymentId).slice(0, 64), o.id]
    );
    if (!r.affectedRows) {
      // Cancelled while the card was being read: the money goes straight back.
      try { await bcClient.undo(creds, t.paymentId, { reference: `menu-${o.id}`, amountMinor: Number(o.total_minor) }); } catch (e) {
        console.error('[dinein] Barclaycard give-back after cancel failed for', o.public_id, e.message);
      }
      return false;
    }
    // A test payment stops here: paid, but never sent to the till.
    if (!Number(o.is_demo)) {
      const [[n]] = await pool.query('SELECT COUNT(*) AS c FROM dinein_order_lines WHERE dinein_order_id = ?', [o.id]);
      tellTill(email, { orderId: o.id, publicId: o.public_id, label: o.table_label, total: Number(o.total_minor), lineCount: Number(n.c) });
    }
    return true;
  }

  router.get('/api/public/dinein/order/:publicId/pay', async (req, res, next) => {
    try {
      const [[o]] = await pool.query(
        "SELECT id, office_id, status, dojo_intent_id, public_id, pay_provider, pay_url FROM dinein_orders WHERE public_id = ?",
        [req.params.publicId]
      );
      // An address that is not an order goes to the order page, which says so
      // in the venue's own look, rather than a bare line of text (2026-10-19).
      if (!o) return res.redirect(303, '/o/' + encodeURIComponent(String(req.params.publicId).slice(0, 64)));
      if (o.status !== 'awaiting_payment' || !o.dojo_intent_id) return res.redirect(303, '/o/' + o.public_id);
      // Teya's page takes another card on the same session while it is open,
      // and Barclaycard's card page can be opened again as often as needed.
      if (o.pay_provider === 'teya' || o.pay_provider === 'barclays') return res.redirect(303, o.pay_url || '/o/' + o.public_id);
      const key = await cardKeyFor(await emailOf(o.office_id));
      try {
        if (key) await dojo.refreshClientSecret(key, o.dojo_intent_id);
      } catch (e) {
        // Dojo answered with an error (a 4xx or 5xx). Back to the order page,
        // which offers Pay now again, Pay at the bar and Cancel, rather than a
        // server error in front of somebody halfway through paying.
        console.error('[dinein] Dojo would not reopen checkout for', o.public_id, e.message);
        return res.redirect(303, '/o/' + o.public_id);
      }
      return res.redirect(303, dojo.checkoutUrl(o.dojo_intent_id));
    } catch (e) {
      return next(e);
    }
  });

  /**
   * The customer gives up on paying by card and pays at the bar instead, when
   * the venue allows it. Dojo is asked first: a payment that went through in
   * the meantime is honoured as paid, never cancelled under somebody's feet.
   */
  router.post('/api/public/dinein/order/:publicId/pay-at-bar', async (req, res, next) => {
    try {
      const [[o]] = await pool.query(
        'SELECT o.id, o.office_id, o.status, o.dojo_intent_id, o.pay_provider, o.total_minor, o.table_label, v.online_pay_required' +
          '  FROM dinein_orders o LEFT JOIN dinein_venue v ON v.office_id = o.office_id WHERE o.public_id = ?',
        [req.params.publicId]
      );
      if (!o) return res.status(404).json({ error: 'No such order.' });
      if (o.status !== 'awaiting_payment') return res.json({ ok: true, status: o.status });
      if (o.online_pay_required) {
        return res.status(409).json({ error: 'This venue takes payment by card when you order.' });
      }
      const state = await settleCardPayment(o.id);
      const [[now]] = await pool.query('SELECT status FROM dinein_orders WHERE id = ?', [o.id]);
      if (now.status !== 'awaiting_payment') return res.json({ ok: true, status: now.status, state });
      const email = await emailOf(o.office_id);
      const key = o.pay_provider === 'teya' || o.pay_provider === 'barclays' ? null : await cardKeyFor(email);
      if (key && o.dojo_intent_id) await dojo.cancelIntent(key, o.dojo_intent_id);
      const [r] = await pool.execute(
        "UPDATE dinein_orders SET status = 'placed', pay_status = NULL, placed_at = NOW()" +
          " WHERE id = ? AND status = 'awaiting_payment' AND COALESCE(pay_status, '') NOT IN ('processing', 'verifying')",
        [o.id]
      );
      if (!r.affectedRows) {
        const [[st]] = await pool.query('SELECT status, pay_status FROM dinein_orders WHERE id = ?', [o.id]);
        if (st && st.status === 'awaiting_payment') return res.status(409).json({ error: 'Your card payment is being confirmed right now. Wait a moment and look again.' });
      }
      if (r.affectedRows) {
        const [[n]] = await pool.query('SELECT COUNT(*) AS c FROM dinein_order_lines WHERE dinein_order_id = ?', [o.id]);
        tellTill(email, { orderId: o.id, publicId: req.params.publicId, label: o.table_label, total: Number(o.total_minor), lineCount: Number(n.c) });
      }
      res.json({ ok: true, status: 'placed' });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/public/dinein/order/:publicId/cancel', async (req, res, next) => {
    try {
      // Not paid yet: Dojo is asked first, so money that has just moved is
      // not left on an order the customer thinks they cancelled; then the
      // payment is called off so it cannot be finished afterwards.
      const [[w]] = await pool.query(
        "SELECT id, office_id, dojo_intent_id, pay_provider FROM dinein_orders WHERE public_id = ? AND status = 'awaiting_payment'",
        [req.params.publicId]
      ).catch(() => [[null]]);
      if (w) {
        await settleCardPayment(w.id).catch(() => null);
        const [[still]] = await pool.query('SELECT status FROM dinein_orders WHERE id = ?', [w.id]);
        if (still.status === 'awaiting_payment') {
          const key = w.pay_provider === 'teya' || w.pay_provider === 'barclays' ? null : await cardKeyFor(await emailOf(w.office_id));
          if (key && w.dojo_intent_id) await dojo.cancelIntent(key, w.dojo_intent_id);
          const [gone] = await pool.execute(
            "UPDATE dinein_orders SET status = 'cancelled', pay_status = 'failed', status_note = ?" +
              " WHERE id = ? AND status = 'awaiting_payment' AND COALESCE(pay_status, '') NOT IN ('processing', 'verifying')",
            ['Cancelled before paying. Nothing was charged.', w.id]
          );
          if (!gone.affectedRows) {
            return res.status(409).json({ error: 'Your payment is being confirmed right now. Wait a moment and look again.' });
          }
          return res.json({ ok: true, status: 'cancelled' });
        }
        return res.status(409).json({ error: 'Your payment has just gone through, so the order is with the kitchen. Please speak to a member of staff.' });
      }
      const [r] = await pool.execute(
        'UPDATE dinein_orders SET status = ?, status_note = ?' +
          ' WHERE public_id = ? AND status = ?',
        ['cancelled', 'Cancelled by the customer', req.params.publicId, 'placed']
      );
      if (!r.affectedRows) {
        return res.status(409).json({
          error: 'That order has already been picked up. Please speak to a member of staff.',
        });
      }
      const [[order]] = await pool.query(
        'SELECT office_id FROM dinein_orders WHERE public_id = ?',
        [req.params.publicId]
      );
      if (order) {
        broadcast(
          { type: 'dinein.changed', public_id: req.params.publicId },
          { office: await emailOf(order.office_id) }
        );
      }
      res.json({ ok: true, status: 'cancelled' });
    } catch (e) {
      next(e);
    }
  });

  // -------------------------------------------------------------------------
  // The till
  // -------------------------------------------------------------------------

  /**
   * Which office a commissioned terminal belongs to.
   *
   * `officeId` has been on the terminal token since it was introduced, but the
   * email is what a till commissioned on an older build is certain to carry —
   * so the id is preferred and the email is the fallback, rather than a till
   * that has not been signed in again since being told it has no orders.
   */
  async function terminalOffice(req) {
    if (req.terminal && req.terminal.officeId) return req.terminal.officeId;
    if (!req.office) return null;
    const [[office]] = await pool.query(
      'SELECT id FROM offices WHERE contact_email = ?',
      [req.office]
    );
    return office ? office.id : null;
  }

  /**
   * What is waiting, for the till's notification.
   *
   * The `status` filter defaults to the three states a clerk can act on,
   * because the commonest call by far is "is there anything for me".
   */
  router.get(
    ['/till/dinein/orders', '/api/kitchen/dinein/orders'],
    appAuth,
    async (req, res, next) => {
      try {
        const officeId = await terminalOffice(req);
        if (officeId == null) {
          return res.status(400).json({ error: 'Unknown office.' });
        }
        res.json(
          await readOrders(officeId, {
            status: req.query.status || 'placed,accepted,ready',
            limit: Number(req.query.limit) || 50,
            // Test payments (the online checkout's demo key) never reach a
            // live till or kitchen screen.
            liveOnly: true,
          })
        );
      } catch (e) {
        next(e);
      }
    }
  );

  /**
   * The handful of dine-in settings a terminal needs to behave correctly.
   *
   * One small route rather than widening `/till/dinein/orders`, whose response
   * is a bare JSON array that every till and kitchen screen on the previous
   * release parses as one. Turning that into an object to carry a flag would
   * break every terminal that has not updated yet, on the poll they run every
   * few seconds, which is the worst thing to break.
   *
   * Only what a terminal acts on. The venue's opening hours, branding and
   * offers all belong to the customer's phone and none of them mean anything
   * behind the counter.
   */
  router.get(
    ['/till/dinein/settings', '/api/kitchen/dinein/settings'],
    appAuth,
    async (req, res, next) => {
      try {
        const officeId = await terminalOffice(req);
        if (officeId == null) {
          return res.status(400).json({ error: 'Unknown office.' });
        }
        const [[venue]] = await pool.query(
          'SELECT auto_accept_orders FROM dinein_venue WHERE office_id = ?',
          [officeId]
        );
        // Off when the venue has no dine-in row at all, which is every venue
        // that has never opened the QR menu. A till that could not read this
        // must never start accepting things by itself.
        res.json({ auto_accept_orders: venue ? Number(venue.auto_accept_orders) === 1 : false });
      } catch (e) {
        next(e);
      }
    }
  );

  /**
   * Say which sale an accepted order became.
   *
   * NORMALLY THIS IS NOT NEEDED. A clerk pressing Accept rings the order onto
   * a bill first and sends the sale id with the acceptance, in one call.
   *
   * Auto-accept cannot do that, and the reason is worth writing down: it runs
   * on every till in the venue at once, so it has to CLAIM the order before
   * ringing it up — otherwise three terminals all ring the same food onto
   * three local bills and only one of them wins the transition, which is a
   * table charged twice with nobody having touched anything. The claim comes
   * first and the sale id follows here.
   *
   * Only fills a blank. An order that already names a sale keeps it, so a
   * retry cannot repoint a QR order at a different bill.
   */
  router.post(
    ['/till/dinein/orders/:id/link', '/api/kitchen/dinein/orders/:id/link'],
    appAuth,
    async (req, res, next) => {
      try {
        const officeId = await terminalOffice(req);
        if (officeId == null) {
          return res.status(400).json({ error: 'Unknown office.' });
        }
        const saleId = String((req.body && req.body.order_id) || '').trim();
        if (!saleId) return res.status(400).json({ error: 'order_id is required' });

        const [r] = await pool.execute(
          'UPDATE dinein_orders SET order_id = ?' +
            ' WHERE id = ? AND office_id = ? AND order_id IS NULL',
          [saleId, req.params.id, officeId]
        );
        // Not an error. Another terminal linked it, or it was linked when it
        // was accepted -- both mean the order knows which sale it became.
        res.json({ ok: true, linked: r.affectedRows === 1 });
      } catch (e) {
        next(e);
      }
    }
  );

  /**
   * Move an order along.
   *
   * The transitions are stated rather than implied, so a stale screen cannot
   * move an order backwards. A clerk pressing Accept on a notification that has
   * already been accepted by the terminal next to them gets a plain refusal
   * instead of a second kitchen ticket.
   */
  const ALLOWED = {
    accepted: ['placed'],
    ready: ['accepted'],
    served: ['accepted', 'ready'],
    rejected: ['placed', 'accepted'],
  };

  /**
   * Give a paid order's money back, through Dojo, and take the order away.
   *
   * The owner, 2026-10-15: a paid order must not simply be refused, "once tap
   * cancel, the till user must have to return the money". The whole amount
   * goes back to the card it came from, with an idempotency key of the order's
   * own so a second press, a retry or a second till cannot refund twice. The
   * order is then 'rejected' with a note the customer's tracker shows, and the
   * kitchen screens drop it. Registered before the general action route
   * below, which would otherwise read "refund" as an unknown action.
   */
  async function refundOrder(officeId, id, reasonRaw) {
    const reply = (status, json) => ({ status, json });
        const [[o]] = await pool.query(
          'SELECT id, office_id, status, pay_status, paid_minor, dojo_intent_id, refunded_at, order_id, pay_provider, pay_env, pay_txn' +
            '  FROM dinein_orders WHERE id = ? AND office_id = ?',
          [id, officeId]
        );
        if (!o) return reply(404, { error: 'No such order.' });
        if (o.refunded_at || o.pay_status === 'refunded') {
          return reply(409, { error: 'This order has already been refunded.' });
        }
        if (o.pay_status !== 'paid' || !o.dojo_intent_id || !(Number(o.paid_minor) > 0)) {
          return reply(409, { error: 'This order was not paid online, so there is nothing to refund.' });
        }
        const email = await emailOf(officeId);
        const reason = String(reasonRaw || '').trim().slice(0, 200) || 'Refunded by the venue';
        const amount = Number(o.paid_minor);
        let refund;
        if (o.pay_provider === 'barclays') {
          // Paid on Barclaycard: refunded through Barclaycard, on the keys of
          // the environment the order was paid in.
          const creds = await bcVenue.credsFor(pool, email, o.pay_env || 'sandbox');
          if (!creds || !o.pay_txn) return reply(409, { error: 'Barclaycard is no longer set up for this venue, so the refund cannot be made from here.' });
          try {
            const r = await bcClient.refund(creds, o.pay_txn, { reference: `menu-${o.id}-refund`, amountMinor: amount });
            refund = { id: r.id };
          } catch (e) {
            console.error('[dinein] Barclaycard refund failed for order', o.id, e.message);
            return reply(502, { error: String(e.message || 'Barclaycard did not answer').slice(0, 160) + ' Nothing has been changed; try again.' });
          }
        } else if (o.pay_provider === 'teya') {
          // Paid on Teya's checkout: refunded through Teya, on the
          // connection the order was paid on.
          const t = await teyaFor(o);
          if (!t || !o.pay_txn) return reply(409, { error: 'Teya online payments are no longer connected for this venue, so the refund cannot be made from here.' });
          try {
            const r = await teyaClient.refundOnline(t.env, await t.token(), { transactionId: o.pay_txn, amountMinor: amount, reference: `menu-${o.id}-refund` }, `menu-refund-${o.id}`);
            refund = { id: r.transaction_id || r.refund_id || r.id };
          } catch (e) {
            console.error('[dinein] Teya refund failed for order', o.id, e.message);
            return reply(502, { error: String(e.message || 'Teya did not answer').slice(0, 160) + ' Nothing has been changed; try again.' });
          }
        } else {
          const key = await cardKeyFor(email);
          if (!key) return reply(409, { error: 'Card payments are not set up for this venue, so the refund cannot be made from here.' });
          try {
            refund = await dojo.refundIntent(key, o.dojo_intent_id, {
              amountMinor: amount,
              reason,
              idempotencyKey: `menu-refund-${o.id}`,
            });
          } catch (e) {
            console.error('[dinein] refund failed for order', o.id, e.message);
            return reply(502, { error: 'Dojo did not take the refund: ' + String(e.message || 'no answer').slice(0, 160) + '. Nothing has been changed; try again.' });
          }
        }
        const pounds = (amount / 100).toFixed(2);
        await pool.execute(
          "UPDATE dinein_orders SET status = 'rejected', pay_status = 'refunded', refunded_minor = ?," +
            ' refunded_at = NOW(), refund_ref = ?, status_note = ? WHERE id = ?',
          [amount, String((refund && (refund.refundId || refund.id)) || '').slice(0, 80) || null,
            `${reason}. £${pounds} has been refunded to your card; it can take a few days to show.`.slice(0, 300), o.id]
        );
        broadcast(
          { type: 'dinein.changed', order_id: o.id, status: 'rejected' },
          { office: email }
        );
        return reply(200, { ok: true, refunded_minor: amount, sale_id: o.order_id || null, status: 'rejected' });
    }

  router.post(
    ['/till/dinein/orders/:id/refund', '/api/kitchen/dinein/orders/:id/refund'],
    appAuth,
    async (req, res, next) => {
      try {
        const officeId = await terminalOffice(req);
        if (officeId == null) return res.status(400).json({ error: 'Unknown office.' });
        const out = await refundOrder(officeId, req.params.id, req.body && req.body.reason);
        res.status(out.status).json(out.json);
    } catch (e) {
        next(e);
      }
    }
  );

  async function moveOrder(officeId, id, actionRaw, body) {
    const reply = (status, json) => ({ status, json });
      const action = String(actionRaw);
      const from = ALLOWED[action];
      if (!from) return reply(400, { error: 'Unknown action.' });

      // A paid order is refunded, never just refused: refusing it would keep
      // the customer's money for food that is not coming.
      if (action === 'rejected') {
        try {
          const [[p]] = await pool.query(
            'SELECT pay_status FROM dinein_orders WHERE id = ? AND office_id = ?',
            [id, officeId]
          );
          if (p && p.pay_status === 'paid') {
            return reply(409, { error: 'This order was paid online. Use Cancel and refund, so the customer gets their money back.' });
          }
        } catch (e) {
          if (e && e.code !== 'ER_BAD_FIELD_ERROR') throw e;
        }
      }

      const stamp = {
        accepted: 'accepted_at',
        ready: 'ready_at',
        served: 'served_at',
      }[action];

      /*
       * Who accepted it: a clerk, or the venue's auto-accept setting.
       *
       * Sent by the terminal because the terminal is the only thing that
       * knows — the same POST arrives either way. Anything that is not
       * literally 'auto' is recorded as 'clerk', so a terminal that sends
       * nothing (every build before this one) is not silently recorded as
       * having accepted things by itself.
       *
       * "Why did this go straight to the kitchen?" is the first question asked
       * about an order that should have been refused, and the answer has to
       * survive the setting being turned off afterwards.
       */
      const acceptedBy = action === 'accepted'
        ? (String(body && body.by) === 'auto' ? 'auto' : 'clerk')
        : null;

      // Accepting is the moment a customer is promised a time, so the venue's
      // current setting is copied onto the order rather than read back from the
      // venue when the tracker draws. Otherwise a landlord changing the default
      // from twenty minutes to forty at eight o'clock would silently move the
      // clock on everybody already waiting.
      let eta = null;
      if (action === 'accepted') {
        const [[venue]] = await pool.query(
          'SELECT eta_minutes FROM dinein_venue WHERE office_id = ?',
          [officeId]
        );
        eta = venue && venue.eta_minutes != null ? Number(venue.eta_minutes) : 25;
      }

      const [r] = await pool.execute(
        'UPDATE dinein_orders SET status = ?, status_note = ?' +
          (stamp ? ', ' + stamp + ' = NOW()' : '') +
          (eta != null ? ', eta_minutes = ?' : '') +
          (acceptedBy ? ', accepted_by = ?' : '') +
          (body && body.order_id ? ', order_id = ?' : '') +
          ' WHERE id = ? AND office_id = ? AND status IN (' +
          from.map(() => '?').join(',') + ')',
        [
          action,
          (body && body.note ? String(body.note).slice(0, 300) : null),
          ...(eta != null ? [eta] : []),
          ...(acceptedBy ? [acceptedBy] : []),
          ...(body && body.order_id ? [String(body.order_id)] : []),
          id,
          officeId,
          ...from,
        ]
      );
      if (!r.affectedRows) {
        // Already where it was asked to go (pressed twice, or the kitchen
        // screen and the till both pressed Ready): that is a yes, not an
        // error. Accepting is the exception: a second till must not ring
        // up an order another has taken (2026-10-20).
        const [[now]] = await pool.query(
          'SELECT status FROM dinein_orders WHERE id = ? AND office_id = ?',
          [id, officeId]
        );
        if (!now) return reply(404, { error: 'That order is no longer there.' });
        if (now.status === action && action !== 'accepted') {
          return reply(200, { ok: true, status: action, already: true });
        }
        const words = {
          placed: 'still waiting to be accepted',
          accepted: 'already accepted on another till',
          ready: 'already marked ready',
          served: 'already served',
          rejected: 'cancelled',
          cancelled: 'cancelled',
        }[now.status] || now.status;
        return reply(409, {
          error: `That order is ${words}, so it was not changed.`,
          status: now.status,
        });
      }
      broadcast(
        { type: 'dinein.changed', order_id: Number(id), status: action },
        { office: await emailOf(officeId) }
      );
      return reply(200, { ok: true, status: action });
  }

  router.post(
    ['/till/dinein/orders/:id/:action', '/api/kitchen/dinein/orders/:id/:action'],
    appAuth,
    async (req, res, next) => {
    try {
      const officeId = await terminalOffice(req);
        if (officeId == null) return res.status(400).json({ error: 'Unknown office.' });
        const out = await moveOrder(officeId, req.params.id, req.params.action, req.body || {});
        res.status(out.status).json(out.json);
    } catch (e) {
      next(e);
    }
    }
  );

  /**
   * Dojo's payment_intent.status_updated webhook (server.js): settle the
   * menu order the intent belongs to, if any. Quiet for everything else.
   */
  router.settleIntent = async (intentId) => {
    if (!intentId) return;
    const [[o]] = await pool.query(
      "SELECT id FROM dinein_orders WHERE dojo_intent_id = ? AND status = 'awaiting_payment' LIMIT 1",
      [String(intentId)]
    );
    if (o) await settleCardPayment(o.id);
  };

  // What src/delivery.js builds on, so a delivery is priced, written, paid
  // for and moved along by the very code every other order is.
  router.internals = {
    writeOrder, payMethodFor, startCardPayment, isTestPay, moveOrder, refundOrder,
    readOrders, emailOf, cleanSlug, dinerOf, publicBase, settleCardPayment,
  };

  return router;
}

// `openState` and `parseHours` are exported for the test that drives them
// directly. They are pure functions of a venue row and the clock, and the
// alternative — asserting on them through an HTTP route — would mean standing
// up a venue for every one of a dozen cases about midnight.
module.exports = {
  menuLook,
  dineinRoutes,
  openState, parseHours, cleanTime,
  // cleanTheme is interpolated into a <style> block on a public page and
  // discountFor decides what somebody pays. Both are pure and both are driven
  // directly by dinein-offers.test.js.
  cleanTheme, cleanPromotions, offerOf, discountFor,
};
