/**
 * Vesopa Tap -- card payments on the clerk's own phone, server half.
 *
 * A Vesopa Tap phone is a terminal: it is signed in with Continue with Vesopa
 * through /api/terminal/vesopa/commission like any till, holds a terminal
 * token, takes a till seat (the owner, 25 Oct 2026: "counts as a till") and
 * reads the venue's menu, staff and open bills through the till's own
 * endpoints. What a till does not have is a card reader inside it. The phone
 * does: Dojo's Tap to Pay on iPhone SDK (and Android, when Dojo publish it)
 * turns the phone's NFC into a contactless reader.
 *
 * THE KEY STAYS HERE
 *
 * A till fetches its venue's Dojo key (/api/till/dojo-settings) because it
 * talks to the card machine itself. A phone must not: it leaves the building
 * in a pocket. So everything that needs the key happens on this server:
 *
 *   POST /api/tap/secret          a short-lived Tap to Pay terminal secret
 *                                 (Dojo: six hours) the SDK activates with
 *   POST /api/tap/payments        a payment intent for one tender, created
 *                                 ONCE per client payment id
 *   GET  /api/tap/payments/:id    how that payment is going, asked of Dojo
 *   POST /api/tap/payments/:id/cancel
 *
 * NOTHING IS PAID UNTIL DOJO SAYS CAPTURED
 *
 * The SDK's own result is what the clerk sees first, but the phone settles a
 * bill only on this server's answer, which is read from the intent itself.
 * Dojo ignore Idempotency-Key (see dojo_client.js), so a phone that loses its
 * connection mid-request and sends the same payment again gets the intent it
 * already has, never a second charge: the row is keyed on the phone's own id.
 *
 * Every attempt, paid or not, goes into epos_card_transactions as the tills'
 * do (Dojo accreditation asked for declines to be logged too).
 *
 * Off until a venue turns it on: mounted only when the `tap` module is
 * allowed (see modules.js). Schema: schema/schema_tap.sql.
 */

const crypto = require('crypto');
const express = require('express');
const bcrypt = require('bcryptjs');

const { requireAuth, requireTerminal, issueTerminalToken } = require('./auth');
const { attachAccess, requirePermission } = require('./permissions');
const { unseal } = require('./express_kiosk');
const dojoClient = require('./dojo_client');
const { goOptionsFor, saveGoOptions, goLayoutsFor, saveGoLayout, FORMS } = require('./go_options');
const goPlan = require('./go_plan');
const { partnerIds } = dojoClient;
const connectClient = require('./connect_client');
const { cardAsks, TOO_LATE } = require('./card_asks');
const { checkApproval, ApprovalError } = require('./go_approval');
const { regionStore, checkAddress } = require('./region');
const { joinUrl } = require('./loyalty_host');

/**
 * A venue's Vesopa Tap settings (owner, 25 Oct 2026: tips are a venue
 * setting, on by default). Read by the phones through /api/tap/config and
 * set in the back office under Vesopa Tap.
 */
const DEFAULTS = {
  enabled: 1,
  tips_enabled: 1,
  tip_percents: '10,12.5,15',
  service_percents: '0,10,12.5',
  allow_cash: 1,
  receipt_email: 1,
};

/** "10, 12.5,15" as [10, 12.5, 15]: up to four, each 0-30%, one decimal. */
function cleanPercents(raw, { allowZero = false } = {}) {
  const list = String(raw ?? '').split(',').map((s) => Math.round(Number(s.trim()) * 10) / 10)
    .filter((n) => Number.isFinite(n) && n >= (allowZero ? 0 : 0.5) && n <= 30);
  return [...new Set(list)].sort((a, b) => a - b).slice(0, 4);
}

function cleanSettings(body, old = DEFAULTS) {
  const flag = (k) => (body[k] === undefined ? Number(old[k]) : (body[k] === true || Number(body[k]) === 1 ? 1 : 0));
  const tips = body.tip_percents === undefined ? cleanPercents(old.tip_percents) : cleanPercents(body.tip_percents);
  const service = body.service_percents === undefined
    ? cleanPercents(old.service_percents, { allowZero: true })
    : cleanPercents(body.service_percents, { allowZero: true });
  return {
    enabled: flag('enabled'),
    tips_enabled: flag('tips_enabled'),
    tip_percents: (tips.length ? tips : cleanPercents(DEFAULTS.tip_percents)).join(','),
    service_percents: (service.length ? service : [0]).join(','),
    allow_cash: flag('allow_cash'),
    receipt_email: flag('receipt_email'),
  };
}

/** The settings as a phone reads them. */
function phoneSettings(s) {
  return {
    enabled: !!Number(s.enabled),
    tips: !!Number(s.tips_enabled),
    tip_percents: cleanPercents(s.tip_percents),
    service_percents: cleanPercents(s.service_percents, { allowZero: true }),
    allow_cash: !!Number(s.allow_cash),
    receipt_email: !!Number(s.receipt_email),
  };
}

/** The API version Dojo's Tap to Pay pages use for the secret. */
const TAP_VERSION = process.env.DOJO_TAP_API_VERSION || '2023-12-12';
/** The version every other Vesopa call to Dojo uses. */
const API_VERSION = process.env.DOJO_API_VERSION || '2024-02-05';

/**
 * Dojo's public Tap to Pay sandbox key, printed on
 * https://docs.dojo.tech/tap-to-pay-on-iphone for anybody to test with (as
 * dojo_settings.js keeps the card-machine one). A venue still on sandbox, or
 * with no key saved, is on this. Never a live key.
 */
//
// 2026-11-04, checked by hand: that key, and the one in DOJO_TAP_SANDBOX_KEY,
// are refused (401) by staging-api.dojo.dev AND api.dojo.tech, so every
// venue without a live key failed before the reader started. Dojo's public
// card-machine sandbox key (dojo_settings.js) is accepted by api.dojo.tech
// for Tap to Pay secrets and intents, so that is the sandbox now, on
// api.dojo.tech. DOJO_TAP_SANDBOX_KEY_OVERRIDE puts another back.
const TAP_SANDBOX_KEY = process.env.DOJO_TAP_SANDBOX_KEY_OVERRIDE || require('./dojo_settings').PUBLIC_SANDBOX_KEY;

/** Where Tap to Pay lives: api.dojo.tech, sandbox keys included (see above). */
function tapBase(key) {
  if (String(key || '').startsWith('sk_sandbox_') && process.env.DOJO_TAP_SANDBOX_BASE_URL_OVERRIDE) {
    return process.env.DOJO_TAP_SANDBOX_BASE_URL_OVERRIDE.replace(/\/+$/, '');
  }
  return (process.env.DOJO_TAP_BASE_URL || 'https://api.dojo.tech').replace(/\/+$/, '');
}

/**
 * Which environment Dojo's Tap to Pay SDK must run in for [secret]: a
 * secret api.dojo.tech issues is `ts_prod_…` for sandbox keys too, and the
 * SDK has to match it, whatever the account's own environment.
 */
function sdkEnvOf(secret) {
  return /^ts_prod/.test(String(secret || '')) ? 'production' : 'staging';
}

/**
 * The secret endpoint per phone. Android's is not published yet (Dojo's page
 * was a 404 on 25 Oct 2026); until it is set, an Android phone is told so
 * plainly rather than handed an iPhone secret it cannot use.
 */
function secretPath(platform) {
  if (platform === 'ios') return '/tap/apple-terminal/secret';
  if (platform === 'android') return process.env.DOJO_TAP_ANDROID_SECRET_PATH || null;
  return null;
}

class TapError extends Error {
  constructor(status, message, extra = {}) {
    super(message);
    this.status = status;
    this.extra = extra;
  }
}

/** One call to Dojo with the venue's key and Vesopa's partner ids. */
async function dojo(key, method, path, { body, version = API_VERSION, fetchImpl, extraHeaders = {} } = {}) {
  const ids = partnerIds(key);
  const headers = {
    ...extraHeaders,
    Authorization: 'Basic ' + key,
    // Once. Sent as both `version` and `Version`, fetch joined them into
    // "2023-12-12, 2023-12-12" and Dojo refused every Tap to Pay call with
    // "Invalid version provided." -- the reader never switched on (2026-11-02).
    version,
    Accept: 'application/json',
    'software-house-id': ids.softwareHouseId,
    'reseller-id': ids.resellerId,
  };
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  let response;
  try {
    response = await (fetchImpl || fetch)(tapBase(key) + path, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(30000),
    });
  } catch (e) {
    throw new TapError(502, 'Dojo could not be reached: ' + e.message);
  }
  const text = await response.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch { json = null; }
  if (!response.ok) {
    const said = (json && (json.title || json.detail || json.message || json.error)) || text.slice(0, 200) || response.statusText;
    // 502 whatever Dojo answered: to the phone it is the payment service, not this request, that failed.
    throw Object.assign(new TapError(502, 'Dojo said: ' + String(said).split(key).join('<key>')), { dojo: response.status });
  }
  return json;
}

/**
 * What a Dojo intent means for the bill.
 *
 *   paid      Captured (CaptureMode Auto) -- the money is in
 *   failed    Canceled or Reversed -- no money moved; try again with a new payment
 *   refunded  Refunded -- after the fact
 *   waiting   anything else (Created, Authorized on its way to Captured)
 */
function paymentState(intent) {
  const s = String((intent && intent.status) || '').toLowerCase();
  if (s === 'captured') return 'paid';
  if (s === 'canceled' || s === 'cancelled' || s === 'reversed') return 'failed';
  if (s === 'refunded') return 'refunded';
  return 'waiting';
}

/** Whole pence, positive, at most £10,000 a tender. */
function cleanMinor(v, { allowZero = false } = {}) {
  const n = Number(v);
  if (!Number.isInteger(n)) return null;
  if (n < (allowZero ? 0 : 1) || n > 1_000_000) return null;
  return n;
}

const PAYMENT_ID = /^[A-Za-z0-9_-]{8,64}$/;

function tapRoutes({ pool, secret, fetchImpl, verifyIdToken, signInDevice, broadcast = null }) {
  const regions = regionStore(pool);
  const router = express.Router();
  const terminal = requireTerminal(secret);
  const opts = { fetchImpl };
  const asks = cardAsks(pool);
  const auth = requireAuth(secret);
  const guard = (key) => [auth, attachAccess({ pool }), requirePermission(key)];

  /** The manager who approved a refund, checked where Go sends the PIN (go_approval.js). */
  async function approvalOf(req, action) {
    try {
      return await checkApproval(pool, req.office, req.body, { action, permission: 'can_refund' });
    } catch (e) {
      if (e instanceof ApprovalError) throw new TapError(e.status, e.message);
      throw e;
    }
  }

  /** The venue's Tap settings, or the defaults (a venue that never saved, or no table yet). */
  async function settingsFor(office) {
    try {
      const [[row]] = await pool.query('SELECT * FROM epos_tap_settings WHERE office = ?', [office]);
      return row ? { ...DEFAULTS, ...row } : { ...DEFAULTS };
    } catch (e) {
      if (e.code === 'ER_NO_SUCH_TABLE') return { ...DEFAULTS };
      throw e;
    }
  }

  /**
   * The card machine instead of the phone (no NFC, a card that wants chip
   * and PIN, Android before Dojo's SDK): the venue's own card-machine key and
   * default machine, exactly as its tills use them -- or Dojo's public
   * card-machine sandbox when it has none, as dojo_settings.js does.
   */
  async function machineFor(office) {
    let row;
    try {
      [[row]] = await pool.query(
        'SELECT api_key_enc, environment, terminal_id, platform, base_url FROM epos_dojo_settings WHERE office = ?', [office]);
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
      [[row]] = await pool.query(
        'SELECT api_key_enc, environment, terminal_id FROM epos_dojo_settings WHERE office = ?', [office]);
    }
    const own = row && row.api_key_enc ? unseal(row.api_key_enc) : null;
    const { PUBLIC_SANDBOX_KEY } = require('./dojo_settings');
    return {
      key: own || PUBLIC_SANDBOX_KEY,
      environment: own && row.environment === 'live' ? 'live' : 'sandbox',
      terminalId: row && row.terminal_id ? row.terminal_id : null,
      // A Paymentsense Connect account (Pontardawe RFC's machines): its own
      // host and key, spoken to as the till does (connect_client.js).
      connect: own && row.platform === 'connect' && row.base_url ? { key: own, baseUrl: row.base_url } : null,
    };
  }

  /** Whether the venue has Vesopa Go seats; false when that cannot be told. */
  async function goLicensed(office) {
    try {
      // null is "no limit" (a practice venue, licences.js), not "none": the
      // Pontardawe RFC demo venue showed "not on this venue's licence" with
      // the comparison alone (owner, 2026-10-31).
      const limit = await require('./licences').limitFor(pool, office, 'go');
      return limit == null || limit > 0;
    } catch (e) {
      console.warn('[go] licence:', e.message);
      return false;
    }
  }

  /** Whether the venue takes real cards through Stripe, whatever its Dojo row says. */
  async function onLiveStripe(office) {
    try {
      const [[row]] = await pool.query(
        'SELECT enabled, use_tap, environment FROM epos_stripe_settings WHERE office = ?', [office]);
      return !!row && !!Number(row.enabled) && !!Number(row.use_tap) && row.environment === 'live';
    } catch (e) {
      if (e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE') return false;
      throw e;
    }
  }

  /**
   * A practice venue, or one whose own card machine is on Dojo's sandbox.
   * Never one that takes real cards through Stripe (2026-12-25): a venue can
   * keep an old sandbox Dojo row, and Go's "Test payment" key there could
   * charge a real card on its Stripe reader.
   */
  async function isTestVenue(office) {
    try {
      const [[o]] = await pool.query('SELECT demo_of FROM offices WHERE contact_email = ?', [office]);
      if (o && o.demo_of != null) return true;
      if (await onLiveStripe(office)) return false;
      const [[d]] = await pool.query('SELECT environment FROM epos_dojo_settings WHERE office = ?', [office]);
      return !!d && d.environment !== 'live';
    } catch (e) {
      if (e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE') return false;
      throw e;
    }
  }

  /** The settings, or a 403 when the venue has switched Vesopa Tap off. */
  async function requireOn(office) {
    const s = await settingsFor(office);
    if (!Number(s.enabled)) throw new TapError(403, 'Vesopa Tap is switched off for this venue in the back office.');
    return s;
  }

  /** The signed-in back-office user's venue. */
  async function officeOf(req) {
    if (req.user && req.user.officeId) {
      const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]);
      if (o) return o.contact_email;
    }
    return req.user && (req.user.officeEmail || req.user.email);
  }

  /**
   * The Dojo account key Tap to Pay uses for a venue, and whether it is live:
   * the card settings' own key when they are a live Dojo account; else the
   * live online-payments key (Pontardawe RFC's card settings are a
   * Paymentsense Connect key, which is no Dojo API key: its Dojo account key
   * is the online one); else Dojo's sandbox.
   *
   * DOJO_TAP_BORROW ("test@venue=lender@venue,...") lets a test venue take
   * Tap to Pay on another venue's live key. Owner, 2026-11-02: the Vesopa
   * Kitchen on Pontardawe RFC's, while Dojo's public sandbox key answers 401.
   * That is real money into the lender's account. The setting names offices
   * only; the key stays sealed in the lender's settings.
   */
  async function liveKeyOf(office) {
    let row;
    try {
      [[row]] = await pool.query('SELECT api_key_enc, environment, platform FROM epos_dojo_settings WHERE office = ?', [office]);
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
      [[row]] = await pool.query('SELECT api_key_enc, environment FROM epos_dojo_settings WHERE office = ?', [office]);
    }
    if (row && row.api_key_enc && row.environment === 'live' && (row.platform || 'dojo') === 'dojo') {
      return unseal(row.api_key_enc);
    }
    try {
      const [[ex]] = await pool.query('SELECT dojo_key_enc FROM epos_express_settings WHERE office = ?', [office]);
      const online = ex && ex.dojo_key_enc ? unseal(ex.dojo_key_enc) : null;
      if (online && /^sk_prod_/.test(online)) return online;
    } catch (e) {
      if (e.code !== 'ER_NO_SUCH_TABLE' && e.code !== 'ER_BAD_FIELD_ERROR') throw e;
    }
    return null;
  }

  function lenderOf(office) {
    for (const pair of String(process.env.DOJO_TAP_BORROW || '').split(',')) {
      const [from, to] = pair.split('=').map((s) => s.trim().toLowerCase());
      if (from && to && from === String(office || '').toLowerCase()) return to;
    }
    return null;
  }

  /**
   * Test venues take Tap to Pay on their own Dojo sandbox key, never a
   * borrowed live one (owner, 2026-11-04: "enable test on The Vesopa
   * Kitchen"): no real money. DOJO_TAP_TEST_OFFICES, comma separated; The
   * Vesopa Kitchen by default.
   */
  const TAP_TEST_OFFICES = new Set(String(process.env.DOJO_TAP_TEST_OFFICES || 'manager@vesopa.co.uk')
    .split(',').map((s) => s.trim().toLowerCase()).filter(Boolean));

  async function sandboxKeyOf(office) {
    try {
      const [[row]] = await pool.query('SELECT api_key_enc FROM epos_dojo_settings WHERE office = ?', [office]);
      const key = row && row.api_key_enc ? unseal(row.api_key_enc) : null;
      return key && /^sk_sandbox_/.test(key) ? key : null;
    } catch {
      return null;
    }
  }

  /**
   * The venue's Dojo location for Tap to Pay on iPhone (2026-11-04): Dojo's
   * SDK has setLocation and a locationNotConfigured error its guide never
   * mentions, and activation without one came back with no terminal order
   * ("Order-id is missing"). DOJO_TAP_LOCATIONS = office=location, comma
   * separated; from Dojo (Account > Locations, or Dojo's partner team).
   */
  function tapLocationOf(office) {
    for (const pair of String(process.env.DOJO_TAP_LOCATIONS || '').split(',')) {
      const [from, loc] = pair.split('=').map((s) => s.trim());
      if (from && loc && from.toLowerCase() === String(office || '').toLowerCase()) return loc;
    }
    return null;
  }

  async function keyFor(office) {
    if (TAP_TEST_OFFICES.has(String(office || '').toLowerCase())) {
      return { key: (await sandboxKeyOf(office)) || TAP_SANDBOX_KEY, environment: 'sandbox' };
    }
    const own = await liveKeyOf(office);
    if (own) return { key: own, environment: 'live' };
    const lender = lenderOf(office);
    const borrowed = lender ? await liveKeyOf(lender) : null;
    if (borrowed) return { key: borrowed, environment: 'live' };
    return { key: TAP_SANDBOX_KEY, environment: 'sandbox' };
  }

  async function logAttempt(row, outcome, dojoStatus, message) {
    const id = crypto.createHash('sha1').update(`tap:${row.id}:${outcome}:${dojoStatus || ''}`).digest('hex');
    await pool.query(
      `INSERT IGNORE INTO epos_card_transactions
         (id, office, terminal, at, kind, outcome, amount_minor, intent_id, dojo_status, message, order_id, software_house_id)
       VALUES (?, ?, ?, UTC_TIMESTAMP(), 'sale', ?, ?, ?, ?, ?, ?, ?)`,
      [id, row.office, row.terminal, outcome, row.amount_minor + row.tip_minor, row.intent_id,
        dojoStatus || null, message ? String(message).slice(0, 500) : null, row.bill_ref, partnerIds('').softwareHouseId]
    ).catch((e) => console.warn('[tap] card log:', e.message));
  }

  const who = (req) => String(req.seatId || req.terminal.jti || req.terminal.commissionedBy || 'tap').slice(0, 128);
  const send = (res, e, next) => (e instanceof TapError ? res.status(e.status).json({ error: e.message, ...e.extra }) : next(e));
  const view = (row) => ({
    id: row.id,
    intent_id: row.intent_id,
    amount_minor: row.amount_minor,
    tip_minor: row.tip_minor,
    state: row.state,
    environment: row.environment,
    via: row.via || 'tap',
    refunded_minor: Number(row.refunded_minor) || 0,
  });

  /**
   * A customer's details changed at the counter (Vesopa Go's Customers): the
   * name, phone and email only. Points, discounts and memberships stay the
   * back office's. The venue is the terminal's own, so a phone can only ever
   * touch its own venue's customers.
   */
  router.put('/api/tap/customers/:id', terminal, express.json(), async (req, res, next) => {
    try {
      const b = req.body || {};
      const clean = (v, n) => (v === undefined ? undefined : (String(v || '').trim().slice(0, n) || null));
      const name = clean(b.name, 120);
      if (name === null) return res.status(400).json({ error: 'A customer needs a name.' });
      const sets = [];
      const args = [];
      for (const [col, v] of [['name', name], ['phone', clean(b.phone, 40)], ['email', clean(b.email, 190)]]) {
        if (v === undefined) continue;
        sets.push(`${col} = ?`);
        args.push(v);
      }
      if (!sets.length) return res.json({ ok: true });
      const [r] = await pool.execute(
        `UPDATE epos_customers SET ${sets.join(', ')} WHERE id = ? AND email_key = ?`,
        [...args, String(req.params.id).slice(0, 64), req.office]);
      if (!r.affectedRows) return res.status(404).json({ error: 'No such customer at this venue.' });
      res.json({ ok: true });
    } catch (e) { send(res, e, next); }
  });

  /**
   * The venue's Dojo card machines that are free, for Go's card machine page
   * (pick this device's machine, switch mid-service), with the venue's own
   * default. Each payment names the machine it wants (terminal_id).
   */
  /**
   * What Dojo's Tap to Pay on Pocket SDK needs on the Pocket (2026-10-31,
   * docs.dojo.tech/tap-to-pay-on-pocket/sdk-integration): the venue's Dojo API
   * key, the partner ids and whether it is live. The SDK will not start without
   * the key, so it goes to this venue's own signed-in Go devices only, is never
   * cached on the server's side of the answer, and the app keeps it in memory.
   *
   * The key is the Dojo account's API key: the card settings' own when they
   * are a live Dojo account; else the online-payments key (Pontardawe RFC's
   * card settings are a Paymentsense Connect key, its Dojo account key is
   * the online one); else Dojo's sandbox.
   */
  router.get('/api/tap/pocket-config', terminal, async (req, res, next) => {
    try {
      res.set('Cache-Control', 'no-store');
      // A borrowed key never goes to a phone: the Pocket SDK holds the key it is given.
      const own = await liveKeyOf(req.office);
      const key = own || TAP_SANDBOX_KEY;
      const environment = own ? 'live' : 'sandbox';
      const ids = partnerIds('');
      console.log(`[go] pocket config for ${req.office} (${environment}) to ${who(req)}`);
      res.json({ api_key: key, environment, software_house_id: ids.softwareHouseId, reseller_id: ids.resellerId });
    } catch (e) { send(res, e, next); }
  });

  /**
   * A Tap to Pay problem on a Go device, into this server's log (2026-11-04),
   * so a failure at a venue can be read here: what Dojo's SDK said, the step,
   * the phone's model, Android version, NFC and whether Dojo's app is on it.
   * Short fields only; nothing about the card.
   */
  router.post('/api/tap/client-log', terminal, (req, res) => {
    const b = req.body || {};
    const f = (k, n = 160) => String(b[k] == null ? '' : b[k]).replace(/\s+/g, ' ').slice(0, n);
    console.log(`[go] tap problem ${req.office} ${who(req)}: ${f('platform', 10)} ${f('step', 20)} ${f('code', 30)} "${f('message', 240)}"`
      + ` app=${f('app', 12)}${b.allowed == null ? '' : ` allowed=${f('allowed', 5)}`} sdkReady=${f('sdk_ready', 5)} env=${f('environment', 10)} model="${f('model', 60)}" android=${f('sdk', 5)}/${f('android', 8)} patch=${f('patch', 12)} devOptions=${f('devOptions', 5)} nfc=${f('nfc', 5)} dojoApp=${f('dojoApp', 5)}${b.detail ? ` detail="${f('detail', 900)}"` : ''}`);
    res.json({ ok: true });
  });

  router.get('/api/tap/terminals', terminal, async (req, res, next) => {
    try {
      const m = await machineFor(req.office);
      if (m.connect) {
        try {
          const list = await connectClient.listTerminals(m.connect, opts);
          return res.json({
            environment: 'live',
            platform: 'connect',
            default_terminal_id: m.terminalId,
            terminals: list.map((t) => ({ id: t.tid, tid: t.tid, status: t.status || null })),
          });
        } catch (err) {
          return res.json({ environment: 'live', platform: 'connect', default_terminal_id: m.terminalId, terminals: [],
            error: 'The card machine account would not list the machines: ' + err.message });
        }
      }
      try {
        const list = await dojoClient.listTerminals(m.key);
        res.json({
          environment: m.environment,
          default_terminal_id: m.terminalId,
          terminals: (Array.isArray(list) ? list : []).map((t) => ({
            id: t.id || t.terminalId,
            tid: (t.properties && t.properties.tid) || t.tid || null,
            status: t.status || null,
          })),
        });
      } catch (err) {
        res.json({ environment: m.environment, default_terminal_id: m.terminalId, terminals: [], error: 'Dojo would not list the card machines: ' + err.message });
      }
    } catch (e) { send(res, e, next); }
  });

  /** Somebody with no PIN has none to match: not "null", and not nothing. */
  const pinMatches = (pin, typed) => pin != null && String(pin).trim() !== '' && String(pin) === String(typed ?? '');

  /**
   * The member of staff `body.clerk_id` with PIN `body.pin`, when they are a
   * manager of `office` (or in no group, which is every key, as on the till);
   * else null. A manager's say-so, checked here and not only on the device.
   */
  async function managerOf(office, body) {
    const [[clerk]] = await pool.query(
      `SELECT c.clark_name AS name, c.pin_code AS pin, c.permission_group_id AS grp, g.is_manager
         FROM bo_clarks c
         LEFT JOIN epos_permission_groups g ON g.id = c.permission_group_id AND g.email = c.email
        WHERE c.id = ? AND c.email = ? AND COALESCE(c.active, 1) = 1`,
      [Number(body.clerk_id) || 0, office]);
    if (!clerk || !pinMatches(clerk.pin, body.pin) || (clerk.grp != null && !Number(clerk.is_manager))) return null;
    return clerk;
  }

  /**
   * The venue's look, changed from Go by a manager (owner, 2026-12-12: the
   * logo's corner radius on the idle and PIN screens, 4 to 9). The same Go
   * option the back office sets (Vesopa Go options > Look), so every device
   * of the venue follows it.
   */
  router.put('/api/tap/go-options/look', terminal, express.json(), async (req, res, next) => {
    try {
      const b = req.body || {};
      const clerk = await managerOf(req.office, b);
      if (!clerk) return res.status(403).json({ error: 'Only a manager can change how the venue looks.' });
      const radius = Number(b.mark_radius);
      if (!Number.isFinite(radius)) return res.status(400).json({ error: 'A corner radius from 4 to 9.' });
      const go = await saveGoOptions(pool, req.office, { mark_radius: radius }, `${clerk.name} on Vesopa Go`);
      res.json({ mark_radius: go.mark_radius });
    } catch (e) { send(res, e, next); }
  });

  /** Go's own layouts for one kind of device: { screenId: buttons }. */
  router.get('/api/tap/layouts', terminal, async (req, res, next) => {
    try {
      res.json({ layouts: await goLayoutsFor(pool, req.office, String(req.query.form || '')) });
    } catch (e) { send(res, e, next); }
  });

  /**
   * A screen rearranged on a device, for that kind of device only (the till's
   * screen is not touched); `buttons: null` puts it back to the till's.
   * A manager's say-so, checked here and not only on the device: the clerk id
   * and PIN must be a member of staff of this venue who is a manager (or in no
   * group, which is every key, as on the till).
   */
  router.put('/api/tap/layouts/:form/:screenId', terminal, express.json({ limit: '512kb' }), async (req, res, next) => {
    try {
      const form = String(req.params.form);
      const screenId = Number(req.params.screenId);
      if (!FORMS.includes(form) || !Number.isInteger(screenId)) return res.status(400).json({ error: 'Which screen, for which kind of device?' });
      const b = req.body || {};
      const clerk = await managerOf(req.office, b);
      if (!clerk) return res.status(403).json({ error: 'Only a manager can change the layout.' });
      const [[screen]] = await pool.query(
        'SELECT id, surface, grid_rows, grid_cols FROM epos_screens WHERE id = ? AND office = ?', [screenId, req.office]);
      if (!screen) return res.status(404).json({ error: 'No such screen at this venue.' });
      let buttons = null;
      if (Array.isArray(b.buttons)) {
        const { normaliseButton, buttonToJson, BAR_KEYS } = require('./screens');
        const seen = new Set();
        buttons = [];
        for (const raw of b.buttons.slice(0, 400)) {
          const n = normaliseButton(raw, { rows: screen.grid_rows, cols: screen.grid_cols, surface: screen.surface });
          if (!n || seen.has(`${n.grid_row}:${n.grid_col}`)) continue;
          seen.add(`${n.grid_row}:${n.grid_col}`);
          const json = buttonToJson(n);
          // Pay, Void, Refund and the like are for a bar on the tills. Go's own
          // layout may have them among the products (owner, 2026-12-25): kept,
          // where they used to come back as a key that did nothing.
          if (n.kind === 'function' && !n.function_key && BAR_KEYS.includes(raw.functionKey)) json.functionKey = raw.functionKey;
          buttons.push(json);
        }
      }
      await saveGoLayout(pool, req.office, form, screenId, buttons, clerk.name);
      res.json({ ok: true, buttons });
    } catch (e) { send(res, e, next); }
  });

  // ---- Photos on Go's buttons (owner, 2026-10-28) ------------------------------
  //
  // A product's photo is its back-office picture, else the one the venue's
  // online menu shows for it (dinein_items), and a section's is the online
  // menu section's. A manager changes a photo or a price on the device:
  // PATCH /till/products/:pluid (the till's own route) for the product, and
  // the online menu's item picture through /api/tap/menu-photo, so the tills,
  // every Go device and the online menu all show the same thing.

  async function officeIdOf(office) {
    const [[o]] = await pool.query('SELECT id FROM offices WHERE contact_email = ?', [office]);
    return o ? o.id : null;
  }

  router.get('/api/tap/photos', terminal, async (req, res, next) => {
    try {
      const products = {};
      const sections = {};
      const [rows] = await pool.query(
        "SELECT pluid, image_url FROM bo_products WHERE email = ? AND image_url IS NOT NULL AND image_url <> ''", [req.office]);
      for (const r of rows) products[String(r.pluid)] = r.image_url;
      const officeId = await officeIdOf(req.office);
      if (officeId != null) {
        try {
          const [items] = await pool.query(
            "SELECT plu_id, image_url FROM dinein_items WHERE office_id = ? AND image_url IS NOT NULL AND image_url <> ''", [officeId]);
          for (const i of items) if (!products[String(i.plu_id)]) products[String(i.plu_id)] = i.image_url;
          const [secs] = await pool.query(
            "SELECT name, image_url FROM dinein_sections WHERE office_id = ? AND image_url IS NOT NULL AND image_url <> ''", [officeId]);
          for (const sct of secs) sections[String(sct.name).trim().toLowerCase()] = sct.image_url;
        } catch (e) {
          if (e.code !== 'ER_NO_SUCH_TABLE' && e.code !== 'ER_BAD_FIELD_ERROR') throw e;
        }
      }
      res.json({ products, sections });
    } catch (e) { send(res, e, next); }
  });

  /** A photo taken or chosen on the device: JPEG or PNG as base64, up to 4 MB, into the back office's uploads. */
  router.post('/api/tap/uploads', terminal, express.json({ limit: '6mb' }), async (req, res, next) => {
    try {
      const m = /^data:image\/(jpeg|png);base64,([A-Za-z0-9+/=]+)$/.exec(String((req.body || {}).data || ''));
      if (!m) return res.status(400).json({ error: 'A JPEG or PNG photo, please.' });
      const bytes = Buffer.from(m[2], 'base64');
      if (bytes.length > 4 * 1024 * 1024) return res.status(413).json({ error: 'That photo is over 4 MB.' });
      const okJpeg = bytes[0] === 0xff && bytes[1] === 0xd8;
      const okPng = bytes[0] === 0x89 && bytes[1] === 0x50;
      if (!okJpeg && !okPng) return res.status(400).json({ error: 'That is not a photo.' });
      const name = `${crypto.randomUUID()}.${okJpeg ? 'jpg' : 'png'}`;
      const dir = require('path').join(__dirname, '..', 'public', 'uploads');
      await require('fs').promises.mkdir(dir, { recursive: true });
      await require('fs').promises.writeFile(require('path').join(dir, name), bytes);
      res.status(201).json({ url: `/uploads/${name}` });
    } catch (e) { send(res, e, next); }
  });

  /** The online menu shows the product's new photo too (its dine-in items for that PLU). */
  // ---- Every back-office report on Go (owner, 2026-11-26: "Vesopa Go should
  // be capable to do everything ... without touching the back office") -------
  //
  // The back office's own report engine (reports.js runReport), for the venue
  // the terminal token proves: the same reports, periods, terminals and
  // filters as Reports in the back office, answered in the same JSON. Run by a
  // member of staff whose PIN is checked here, not only on the phone: a
  // manager, one whose group may read the X report, or anyone when the venue
  // lets clerks open Reports (Vesopa Go options).
  async function reportReader(office, body) {
    const b = body || {};
    let clerk = null;
    try {
      [[clerk]] = await pool.query(
        `SELECT c.clark_name AS name, c.pin_code AS pin, c.permission_group_id AS grp, g.is_manager, g.can_x_report
           FROM bo_clarks c
           LEFT JOIN epos_permission_groups g ON g.id = c.permission_group_id AND g.email = c.email
          WHERE c.id = ? AND c.email = ? AND COALESCE(c.active, 1) = 1`,
        [Number(b.clerk_id) || 0, office]);
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
      [[clerk]] = await pool.query(
        'SELECT clark_name AS name, pin_code AS pin, NULL AS grp, 1 AS is_manager, 1 AS can_x_report FROM bo_clarks WHERE id = ? AND email = ?',
        [Number(b.clerk_id) || 0, office]);
    }
    if (!clerk || !pinMatches(clerk.pin, b.pin)) throw new TapError(403, 'Sign on again to read the reports.');
    const allowed = clerk.grp == null || Number(clerk.is_manager) || Number(clerk.can_x_report)
      || (await goOptionsFor(pool, office)).reports_clerks;
    if (!allowed) throw new TapError(403, 'Reports are for managers at this venue.');
    return clerk;
  }

  router.get('/api/tap/reports/catalogue', terminal, async (req, res, next) => {
    try {
      const r = require('./reports');
      const office = req.office;
      res.set('Cache-Control', 'no-store');
      res.json({
        groups: Object.entries(r.GROUPS).map(([key, label]) => ({ key, label })),
        reports: Object.entries(r.REPORTS).map(([key, v]) => ({ key, label: v.label, description: v.description, group: v.group, filters: v.filters || [] })),
        ranges: Object.entries(r.RANGES).map(([key, v]) => ({ key, label: v.label })),
        terminals: await r.terminalsInUse({ pool, office }).catch(() => []),
        clerks: await r.clerksInUse({ pool, office }).catch(() => []),
        departments: await r.departmentsOf({ pool, office }).catch(() => []),
      });
    } catch (e) { send(res, e, next); }
  });

  router.post('/api/tap/reports/run', terminal, express.json(), async (req, res, next) => {
    try {
      const r = require('./reports');
      const b = req.body || {};
      await reportReader(req.office, b);
      const [[o]] = await pool.query('SELECT name FROM offices WHERE contact_email = ?', [req.office]);
      let report;
      try {
        report = await r.runReport({
          pool,
          office: req.office,
          siteName: (o && o.name) || req.office,
          report: b.report,
          period: b.period,
          from: b.from,
          to: b.to,
          terminal: b.terminal,
          filters: b.filters || {},
        });
      } catch (e) {
        if (/No such report|date range/.test(e.message)) throw new TapError(400, e.message);
        throw e;
      }
      // The printed text of each cell and, for Go's charts, its number.
      const { rawCell } = require('./tap_overview');
      const cells = (columns) => (row) => ({
        values: columns.map((c) => r.formatCell(row, c)),
        raw: columns.map((c) => rawCell(row, c)),
      });
      res.json({
        ...report,
        from: report.from.toISOString(),
        to: report.to.toISOString(),
        generatedAt: report.generatedAt.toISOString(),
        header: r.reportHeader(report),
        sections: report.sections.map((part) => ({
          title: part.title,
          columns: part.columns,
          rows: part.rows.map(cells(part.columns)),
          total: part.total ? cells(part.columns)(part.total) : null,
        })),
      });
    } catch (e) { send(res, e, next); }
  });

  // Go's Reports over any period, and its counter pages (receipt PDF, the
  // drawer, the venue's own screens): files of their own (owner, 2026-12-25).
  router.use(require('./tap_overview').tapOverviewRoutes({ pool, terminal, send, reportReader, TapError }));
  router.use(require('./tap_counter').tapCounterRoutes({ pool, secret, terminal, send, managerOf, reportReader, TapError, broadcast }));

  // ---- Today across the venue (owner, 2026-10-28: live reports on Go) ---------
  //
  // Every till's and every Go device's closed sales today, as the back
  // office's Financial Summary counts them (epos_orders closed today, by the
  // same day boundary): the takings, how they were paid, by staff, by hour, by
  // department and the best sellers. Go asks every few seconds while Reports
  // is open, so this stays a handful of indexed sums.
  router.get('/api/tap/today', terminal, async (req, res, next) => {
    try {
      const { resolveRange, sqlDateTime } = require('./reports');
      const { from, to } = resolveRange('today');
      const w = 'o.email = ? AND o.closed_at BETWEEN ? AND ?';
      const params = [req.office, sqlDateTime(from), sqlDateTime(to)];
      const q = async (sql) => {
        try { return (await pool.query(sql, params))[0]; } catch (e) {
          if (e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE') return [];
          throw e;
        }
      };
      const [totals] = await q(`SELECT COUNT(*) AS sales, COALESCE(SUM(o.total_minor), 0) AS net_minor,
          COALESCE(SUM(o.covers), 0) AS covers, COALESCE(SUM(o.gratuity_minor), 0) AS tips_minor,
          COALESCE(SUM(COALESCE(o.discount_minor, 0) + o.voucher_minor + o.points_value_minor + o.promo_minor), 0) AS discount_minor,
          MIN(o.closed_at) AS first_at, MAX(o.closed_at) AS last_at
        FROM epos_orders o WHERE ${w}`);
      const payments = await q(`SELECT pay.method AS method, COUNT(*) AS count,
          COALESCE(SUM(COALESCE(pay.applied_minor, pay.amount_minor)), 0) AS total_minor
        FROM epos_payments pay JOIN epos_orders o ON o.id = pay.order_id WHERE ${w} GROUP BY pay.method ORDER BY total_minor DESC`);
      const staff = await q(`SELECT COALESCE(NULLIF(o.clerk_name, ''), 'No clerk recorded') AS name, COUNT(*) AS count,
          COALESCE(SUM(o.total_minor), 0) AS total_minor
        FROM epos_orders o WHERE ${w} GROUP BY name ORDER BY total_minor DESC LIMIT 20`);
      const hours = await q(`SELECT HOUR(o.closed_at) AS hour, COALESCE(SUM(o.total_minor), 0) AS total_minor
        FROM epos_orders o WHERE ${w} GROUP BY hour ORDER BY hour`);
      const departments = await q(`SELECT COALESCE(NULLIF(TRIM(p.department_name), ''), 'Unassigned') AS name,
          COALESCE(SUM(l.quantity * l.unit_price_minor), 0) AS total_minor
        FROM epos_order_lines l JOIN epos_orders o ON o.id = l.order_id
        LEFT JOIN bo_products p ON p.pluid = l.plu_id AND p.email = o.email
        WHERE ${w} GROUP BY COALESCE(NULLIF(TRIM(p.department_name), ''), 'Unassigned') ORDER BY total_minor DESC LIMIT 12`);
      // The last five payments, newest first (owner, 2026-12-12): the Home of
      // a venue with no products shows them under the day's takings.
      const recent = await q(`SELECT pay.method AS method, COALESCE(pay.applied_minor, pay.amount_minor) AS amount_minor,
          COALESCE(pay.taken_at, o.closed_at) AS at, NULLIF(o.clerk_name, '') AS clerk
        FROM epos_payments pay JOIN epos_orders o ON o.id = pay.order_id
        WHERE ${w} ORDER BY at DESC LIMIT 5`);
      const products = await q(`SELECT l.name AS name, COALESCE(SUM(l.quantity), 0) AS quantity,
          COALESCE(SUM(l.quantity * l.unit_price_minor), 0) AS total_minor
        FROM epos_order_lines l JOIN epos_orders o ON o.id = l.order_id
        WHERE ${w} GROUP BY l.name ORDER BY total_minor DESC LIMIT 15`);
      const t = totals || {};
      const num = (v) => Number(v) || 0;
      res.json({
        from: from.toISOString(),
        sales: num(t.sales),
        net_minor: num(t.net_minor),
        covers: num(t.covers),
        tips_minor: num(t.tips_minor),
        discount_minor: num(t.discount_minor),
        average_minor: num(t.sales) > 0 ? Math.round(num(t.net_minor) / num(t.sales)) : 0,
        last_at: t.last_at || null,
        payments: payments.map((r) => ({ method: r.method, count: num(r.count), total_minor: num(r.total_minor) })),
        staff: staff.map((r) => ({ name: r.name, count: num(r.count), total_minor: num(r.total_minor) })),
        hours: hours.map((r) => ({ hour: num(r.hour), total_minor: num(r.total_minor) })),
        departments: departments.map((r) => ({ name: r.name, total_minor: Math.round(num(r.total_minor)) })),
        products: products.map((r) => ({ name: r.name, quantity: num(r.quantity), total_minor: Math.round(num(r.total_minor)) })),
        recent: recent.map((r) => ({
          method: r.method,
          amount_minor: num(r.amount_minor),
          at: r.at instanceof Date ? r.at.toISOString() : (r.at || null),
          clerk: r.clerk || null,
        })),
      });
    } catch (e) { send(res, e, next); }
  });

  router.put('/api/tap/menu-photo/:plu', terminal, express.json(), async (req, res, next) => {
    try {
      const url = String((req.body || {}).image_url || '').trim();
      if (!/^(\/uploads\/|https:\/\/)[^\s"'<>]{1,480}$/.test(url)) return res.status(400).json({ error: 'That is not a photo address.' });
      const officeId = await officeIdOf(req.office);
      if (officeId == null) return res.json({ ok: true, changed: 0 });
      try {
        const [r] = await pool.execute('UPDATE dinein_items SET image_url = ? WHERE office_id = ? AND plu_id = ?',
          [url, officeId, Number(req.params.plu)]);
        res.json({ ok: true, changed: r.affectedRows });
      } catch (e) {
        if (e.code === 'ER_NO_SUCH_TABLE') return res.json({ ok: true, changed: 0 });
        throw e;
      }
    } catch (e) { send(res, e, next); }
  });

  /** Staff photos for the signed-on chip: { staff id: url }. Empty without the column. */
  router.get('/api/tap/staff-photos', terminal, async (req, res, next) => {
    try {
      const [rows] = await pool.query(
        'SELECT id, photo_url FROM bo_clarks WHERE email = ? AND photo_url IS NOT NULL', [req.office]);
      res.json({ photos: Object.fromEntries(rows.map((r) => [String(r.id), r.photo_url])) });
    } catch (e) {
      if (e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE') return res.json({ photos: {} });
      send(res, e, next);
    }
  });

  async function tapProviderFor(office, seatId) {
    // This device's own choice first (Devices, Terminals).
    const own = await require('./terminal_licences').deviceProvider(pool, office, seatId);
    if (own === 'stripe' || own === 'dojo') return own;
    // A device given Teya of its own (2026-12-17, iPad 0B63 at The Vesopa
    // Kitchen): not the venue's Stripe Tap to Pay, so Go pays on Teya (its
    // /till/teya/config says so). Go only tells 'stripe' from anything else.
    if (own === 'teya') return 'teya';
    try {
      const [[row]] = await pool.query(
        'SELECT enabled, use_tap FROM epos_stripe_settings WHERE office = ?', [office]);
      return row && Number(row.enabled) && Number(row.use_tap) ? 'stripe' : 'dojo';
    } catch (e) {
      // Stripe's table not made yet, or a failed read: a phone still needs its
      // configuration, and Dojo is what every venue was on before.
      if (e.code !== 'ER_NO_SUCH_TABLE') console.warn('[tap] could not read the Tap to Pay provider:', e.message);
      return 'dojo';
    }
  }

  /**
   * The card machines this venue can use, and this device's own choice
   * (Devices, Terminals; '' follows the venue). Go's Card Machines tabs
   * (Teya | Dojo | Vesopa Reader, owner 2026-12-20) show these. Never throws.
   */
  async function cardMachines(office, seatId) {
    const out = { own: '', dojo: true, teya: false, stripe: false };
    try {
      const own = await require('./terminal_licences').deviceProvider(pool, office, seatId);
      out.own = ['dojo', 'teya', 'stripe'].includes(own) ? own : '';
    } catch (_) { /* follows the venue */ }
    try {
      out.teya = await require('./teya').teyaOnPhones(pool, office);
    } catch (_) { out.teya = false; }
    try {
      const [[row]] = await pool.query('SELECT enabled FROM epos_stripe_settings WHERE office = ?', [office]);
      out.stripe = !!(row && Number(row.enabled));
    } catch (_) { out.stripe = false; }
    return out;
  }

  /**
   * A Go device choosing its own card machine (Settings, Card payments, Card
   * Machines): saved where the back office's choice for it lives (Devices,
   * Terminals), so the two always agree. '' goes back to the venue's choice.
   */
  router.put('/api/tap/card-provider', terminal, express.json(), async (req, res, next) => {
    try {
      const provider = String((req.body && req.body.provider) || '');
      if (!['', 'dojo', 'teya', 'stripe'].includes(provider)) return res.status(400).json({ error: 'Choose Teya, Dojo or Vesopa Pay.' });
      if (provider) {
        const m = await cardMachines(req.office, req.seatId);
        if (!m[provider]) {
          const name = provider === 'stripe' ? 'Vesopa Pay' : provider === 'teya' ? 'Teya' : 'Dojo';
          return res.status(409).json({ error: `${name} is not set up for this venue. Set it up in the back office, Card Payments.` });
        }
      }
      const done = await require('./terminal_licences').setDeviceProvider(pool, req.office, req.seatId, provider, 'go');
      if (!done) return res.status(409).json({ error: 'This device is not in the back office (Devices, Terminals) yet, so choose its card machine there.' });
      res.json({ ok: true, provider, card_machines: await cardMachines(req.office, req.seatId) });
    } catch (e) { send(res, e, next); }
  });

  /** What this phone needs to know before it offers Tap to Pay. */
  router.get('/api/tap/config', terminal, async (req, res, next) => {
    try {
      const { environment } = await keyFor(req.office);
      // The venue's country (region.js): Go formats money in its currency and
      // offers only the payments that work there (2026-12-09).
      const region = await regions.regionFor(req.office);
      // A Bangladesh venue's QR starter set (venue_features.js): Go hides
      // what the venue has not asked for yet (2026-12-10).
      let features = null;
      if (region.country === 'BD') {
        try { features = await require('./venue_features').featureSet(pool, req.office); } catch (_) { features = null; }
      }
      const plan = await goPlan.planOf(pool, req.office);
      res.json({
        environment,
        region: features ? { ...region, features } : region,
        ios: true,
        android: Boolean(secretPath('android')),
        cards: ['visa', 'mastercard', 'maestro', 'amex'],
        ...phoneSettings(await settingsFor(req.office)),
        // Who takes Tap to Pay here: Stripe where the venue switched it on
        // (src/barclaycard.js, payment-providers), Dojo everywhere else.
        tap_provider: await tapProviderFor(req.office, req.seatId),
        card_machines: await cardMachines(req.office, req.seatId),
        // Vesopa Go's own options (go_options.js), and whether the venue has
        // Go at all: it is licensed per venue, none unless offered (licences.js).
        go: await goOptionsFor(pool, req.office),
        go_licensed: await goLicensed(req.office),
        // The venue's plan: 'tap' for one registered through Vesopa Go, whose
        // devices cannot be a Vesopa Kitchen or a customer display (go_plan.js).
        plan,
        locked_modes: goPlan.lockedModes(plan),
        // QR Pay (qr_pay.js): whether this venue can take it, and how.
        qr_pay: typeof router.qrSettings === 'function' ? await router.qrSettings(req.office) : { available: false },
        // A venue that takes no real money (its card machine on Dojo's
        // sandbox, or a practice copy): Go may take a pretend Tap to Pay on a
        // device without it, such as an iPad (owner, 2026-11-02).
        test_venue: await isTestVenue(req.office),
        // Where a customer joins the venue's loyalty scheme on their own phone
        // (loyalty_host.js), or null: Go shows it as a code beside its card reader.
        join_url: await joinUrl(pool, req.office),
        // Dojo's partner ids, shown on the card machine page as the till shows them.
        software_house_id: partnerIds('').softwareHouseId,
        reseller_id: partnerIds('').resellerId,
      });
    } catch (e) { send(res, e, next); }
  });

  /** A Tap to Pay terminal secret for the SDK's activate, link and pay calls. */
  router.post('/api/tap/secret', terminal, async (req, res, next) => {
    try {
      await requireOn(req.office);
      const platform = String((req.body && req.body.platform) || '');
      const path = secretPath(platform);
      if (!path) {
        throw new TapError(501, platform === 'android'
          ? 'Tap to Pay on Android is waiting for Dojo\'s Android SDK. Use the card machine for now.'
          : 'Say which phone this is: ios or android.');
      }
      const { key, environment } = await keyFor(req.office);
      const answer = await dojo(key, 'POST', path, { version: TAP_VERSION, ...opts });
      const value = answer && (answer.secret || answer.terminalSecret || answer.value);
      if (!value) throw new TapError(502, 'Dojo did not send a Tap to Pay secret.');
      // Which phone asked and on which key: where a stuck set-up starts (2026-11-04).
      console.log(`[go] tap secret for ${req.office} (${environment}, sdk ${sdkEnvOf(value)}) to ${platform} ${who(req)}`);
      res.json({ secret: value, environment, sdk_env: sdkEnvOf(value), expires_in: 6 * 3600, location_id: tapLocationOf(req.office) });
    } catch (e) { send(res, e, next); }
  });

  /**
   * One tender on a bill. `id` is the phone's own id for this payment, so the
   * same request sent twice is the same payment.
   *
   * On a card machine the row is written before the machine is told, so a
   * phone that lost the answer always finds the payment by its id. An error
   * that says `started: false` is certain: the machine has nothing of it.
   */
  router.post('/api/tap/payments', terminal, async (req, res, next) => {
    let done = null;
    try {
      const b = req.body || {};
      const id = String(b.id || '');
      if (!PAYMENT_ID.test(id)) throw new TapError(400, 'A payment needs its own id.');
      const amount = cleanMinor(b.amount_minor);
      const tip = cleanMinor(b.tip_minor || 0, { allowZero: true });
      if (amount === null || tip === null) throw new TapError(400, 'That amount cannot be taken.');

      done = await asks.begin(req.office, id);
      if (!done) throw new TapError(503, 'That payment is still being started.');
      if (asks.isClosed(req.office, id)) throw new TapError(409, TOO_LATE, { started: false });
      const [[had]] = await pool.query('SELECT * FROM epos_tap_payments WHERE id = ? AND office = ?', [id, req.office]);
      if (had) return res.json(view(had));
      const settings = await requireOn(req.office);
      if (tip && !Number(settings.tips_enabled)) throw new TapError(400, 'Tips are switched off for this venue.');

      const billRef = String(b.bill_ref || '').slice(0, 64) || null;
      const reference = String(b.reference || billRef || 'vesopa-tap').slice(0, 40);
      const description = b.description ? String(b.description).slice(0, 80) : 'Vesopa Tap';
      const via = b.via === 'machine' ? 'machine' : 'tap';
      const row = {
        id, office: req.office, terminal: who(req), intent_id: '', amount_minor: amount, tip_minor: tip,
        bill_ref: billRef, clerk: String(b.clerk || '').slice(0, 120) || null, state: 'waiting', environment: null, via, session_id: null,
      };
      const keep = () => pool.query(
        `INSERT INTO epos_tap_payments
           (id, office, terminal, intent_id, amount_minor, tip_minor, bill_ref, clerk, state, environment, via, session_id)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        [row.id, row.office, row.terminal, row.intent_id, row.amount_minor, row.tip_minor, row.bill_ref, row.clerk, row.state,
          row.environment, row.via, row.session_id]
      );
      if (via === 'machine') {
        // The venue's card machine, the way the tills drive it (dojo_client.js).
        const m = await machineFor(req.office);
        const terminalId = String(b.terminal_id || m.terminalId || '');
        if (!terminalId) throw new TapError(400, 'No card machine is set for this venue. Choose one under Card payments.', { started: false });
        row.environment = m.connect ? 'live' : m.environment;
        const said = (e, sure) => new TapError(502, 'The card machine did not start: ' + e.message, sure ? { started: false } : {});
        // Said no: the row says so, and the id is never started again.
        const refused = (e) => pool.query(
          "UPDATE epos_tap_payments SET state = ?, dojo_status = ? WHERE id = ? AND office = ? AND state = 'waiting'",
          ['failed', 'NotStarted', row.id, row.office]).then(() => said(e, true));
        if (m.connect) {
          // Connect: the machine is told the amount directly; the request id
          // is what the payment is followed and refunded by.
          await keep();
          try {
            const requestId = await connectClient.start(m.connect, terminalId, { type: 'SALE', amountMinor: amount + tip }, opts);
            row.intent_id = connectClient.ref(terminalId, requestId);
          } catch (e) {
            // No answer (0) or theirs broke (5xx): the machine may have it.
            throw e.status >= 400 && e.status < 500 ? await refused(e) : said(e, false);
          }
          await pool.query('UPDATE epos_tap_payments SET intent_id = ? WHERE id = ? AND office = ?', [row.intent_id, row.id, row.office]);
        } else {
          let intent;
          try {
            intent = await dojoClient.createIntent(m.key, { amountMinor: amount + tip, reference, description }, opts);
          } catch (e) {
            throw said(e, true); // no machine was told yet
          }
          if (!intent || !intent.id) throw new TapError(502, 'Dojo did not create the payment.', { started: false });
          row.intent_id = intent.id;
          await keep();
          try {
            const session = await dojoClient.startSession(m.key, { terminalId, intentId: intent.id }, opts);
            row.session_id = session && session.id ? String(session.id) : null;
          } catch (e) {
            // Calling the intent off settles it: no card can pay it after that.
            const off = await dojoClient.cancelIntent(m.key, intent.id, opts);
            throw off || (e.status >= 400 && e.status < 500) ? await refused(e) : said(e, false);
          }
          await pool.query('UPDATE epos_tap_payments SET session_id = ? WHERE id = ? AND office = ?', [row.session_id, row.id, row.office]);
        }
      } else {
        const k = await keyFor(req.office);
        row.environment = k.environment;
        const intent = await dojo(k.key, 'POST', '/payment-intents', {
          ...opts,
          body: {
            // The tip rides in the amount; the split is kept in our own row.
            Amount: { Value: amount + tip, CurrencyCode: 'GBP' },
            Reference: reference,
            Description: description,
            CaptureMode: 'Auto',
          },
        });
        if (!intent || !intent.id) throw new TapError(502, 'Dojo did not create the payment.');
        row.intent_id = intent.id;
        await keep();
      }
      res.status(201).json(view(row));
    } catch (e) { send(res, e, next); } finally { if (done) done(); }
  });

  /**
   * The card machine's own reference for a payment or a refund on it: a
   * Connect transaction (connect:<tid>:<requestId>) or a Dojo terminal
   * session id. Null for Tap to Pay.
   */
  function machineRef(row) {
    if (connectClient.parseRef(row.intent_id)) return row.intent_id;
    return row.via === 'machine' && row.session_id ? row.session_id : null;
  }

  /**
   * Where a card machine has got to with [ref]: paid, failed, cancelled,
   * signature (it waits for the clerk to check one), expired (it stopped
   * answering; the money may have moved) or waiting, with its latest prompt
   * (PresentCard, EnterPin...) for the screen.
   */
  async function machineState(m, ref) {
    const connected = connectClient.parseRef(ref);
    if (connected) {
      const tx = await connectClient.get(m.connect, connected.tid, connected.requestId, opts);
      const notes = (tx && tx.notifications) || [];
      return { state: connectClient.state(tx), status: tx.transactionResult || null, prompt: notes.length ? String(notes[notes.length - 1]) : null };
    }
    const session = await dojoClient.getSession(m.key, ref, opts);
    const s = dojoClient.sessionState(session);
    const status = session && session.status ? String(session.status) : null;
    return {
      state: s === 'failed' ? (/cancel/i.test(status || '') ? 'cancelled' : 'failed') : s === 'uncertain' ? 'expired' : s,
      status,
      prompt: dojoClient.lastPrompt(session),
    };
  }

  function answerMachine(m, ref, accepted) {
    const connected = connectClient.parseRef(ref);
    return connected
      ? connectClient.answerSignature(m.connect, connected.tid, connected.requestId, accepted, opts)
      : dojoClient.answerSignature(m.key, ref, accepted, opts);
  }

  /** True when the machine took the cancel; false once a card is in. */
  function cancelMachine(m, ref) {
    const connected = connectClient.parseRef(ref);
    return connected
      ? connectClient.cancel(m.connect, connected.tid, connected.requestId, opts)
      : dojoClient.cancelSession(m.key, ref, opts);
  }

  /** Dojo's intent for a payment, from the host and key that made it. */
  async function intentOf(row) {
    if (row.via === 'machine') {
      const m = await machineFor(row.office);
      return dojoClient.getIntent(m.key, row.intent_id, opts);
    }
    const { key } = await keyFor(row.office);
    return dojo(key, 'GET', '/payment-intents/' + encodeURIComponent(row.intent_id), opts);
  }

  /**
   * How a payment is going, from Dojo's intent, never from the phone's word.
   * One that never came here is `known: false`, and from then on refused.
   */
  router.get('/api/tap/payments/:id', terminal, async (req, res, next) => {
    try {
      const row = await asks.lookUp(req.office, req.params.id, async () => (
        await pool.query('SELECT * FROM epos_tap_payments WHERE id = ? AND office = ?', [req.params.id, req.office]))[0][0]);
      if (row === undefined) throw new TapError(503, 'That payment is still being started.');
      if (!row) throw new TapError(404, 'No such payment.', { known: false });
      if (row.state !== 'waiting') return res.json(view(row));
      // The machine account never said which payment it is: only its screen knows.
      if (!row.intent_id) return res.json({ ...view(row), state: 'expired', prompt: null });
      let intent;
      let state;
      let prompt = null;
      // Vesopa Go 1.2.30+ checks a signature itself (owner, 2026-11-03, and
      // Dojo's TS-05/TS-08): it asks with ?signature=ask and is told
      // `signature`. Anything older is answered as the till does by default.
      const ask = req.query.signature === 'ask';
      const mref = machineRef(row);
      try {
        if (mref) {
          const m = await machineFor(row.office);
          const got = await machineState(m, mref);
          prompt = got.prompt;
          intent = { status: got.status };
          state = got.state;
          if (state === 'signature') {
            if (ask) return res.json({ ...view(row), state: 'signature', prompt });
            await answerMachine(m, mref, true).catch(() => null);
            state = 'waiting';
          }
          if (state === 'expired') {
            // The machine stopped answering; the card may still have gone
            // through. Dojo's intent says whether the money moved (TS-14).
            const i = connectClient.parseRef(row.intent_id) ? null : await intentOf(row).catch(() => null);
            if (i && paymentState(i) === 'paid') {
              state = 'paid';
              intent = i;
            } else {
              return res.json({ ...view(row), state: 'expired', prompt });
            }
          }
        } else {
          intent = await intentOf(row);
          state = paymentState(intent);
        }
      } catch (e) {
        if (e instanceof TapError) throw e;
        throw new TapError(502, 'Dojo could not be asked: ' + e.message);
      }
      if (state !== 'waiting') {
        // Guarded by the old state, so a racing poll and webhook change it once.
        const [r] = await pool.query(
          "UPDATE epos_tap_payments SET state = ?, dojo_status = ? WHERE id = ? AND office = ? AND state = 'waiting'",
          [state, intent.status || null, row.id, row.office]);
        if (r.affectedRows) {
          await logAttempt(row, state === 'paid' ? 'approved' : state === 'cancelled' ? 'cancelled' : 'declined', intent.status);
        }
        row.state = state;
      }
      res.json({ ...view(row), prompt });
    } catch (e) { send(res, e, next); }
  });

  /**
   * The clerk's answer to the machine's "check the signature" (Dojo TS-05:
   * accepted completes the sale; TS-08: declined is never money taken).
   */
  router.post('/api/tap/payments/:id/signature', terminal, express.json(), async (req, res, next) => {
    try {
      const [[row]] = await pool.query('SELECT * FROM epos_tap_payments WHERE id = ? AND office = ?', [req.params.id, req.office]);
      if (!row) throw new TapError(404, 'No such payment.');
      const mref = machineRef(row);
      if (!mref) throw new TapError(400, 'Only a card machine payment asks for a signature.');
      const accepted = (req.body || {}).accepted === true;
      const m = await machineFor(row.office);
      try {
        await answerMachine(m, mref, accepted);
      } catch (e) {
        throw new TapError(502, 'The card machine did not take the answer: ' + e.message);
      }
      await logAttempt({ ...row, id: `${row.id}:sig:${accepted ? 'y' : 'n'}` }, accepted ? 'signature accepted' : 'signature declined',
        'SignatureVerification', `Signature ${accepted ? 'accepted' : 'declined'} by ${String((req.body || {}).by || who(req)).slice(0, 120)}`);
      res.json({ ...view(row), signature: accepted ? 'accepted' : 'declined' });
    } catch (e) { send(res, e, next); }
  });

  /** The clerk gave up: the intent is cancelled if Dojo still allows it. */
  router.post('/api/tap/payments/:id/cancel', terminal, async (req, res, next) => {
    try {
      const [[row]] = await pool.query('SELECT * FROM epos_tap_payments WHERE id = ? AND office = ?', [req.params.id, req.office]);
      if (!row) throw new TapError(404, 'No such payment.');
      if (row.state !== 'waiting') return res.json(view(row));
      if (!row.intent_id) return res.json({ ...view(row), cancel_refused: true });
      const mref = machineRef(row);
      if (mref) {
        // The machine's own cancel. Refused once the card is in (Dojo
        // ERR-422): then the payment is left alone and followed to its
        // verdict, never marked cancelled while the money may be moving.
        const m = await machineFor(req.office);
        if (!(await cancelMachine(m, mref))) {
          return res.json({ ...view(row), cancel_refused: true });
        }
      } else if (row.via === 'machine') {
        // The machine never answered when it was told: the intent is called
        // off, or left to be followed.
        const m = await machineFor(req.office);
        if (!(await dojoClient.cancelIntent(m.key, row.intent_id, opts))) return res.json({ ...view(row), cancel_refused: true });
      } else {
        const { key } = await keyFor(req.office);
        // DELETE is Dojo's cancel (POST …/cancel is a 404: checked on the live
        // API 2026-11-04, and what the till has always sent, dojo_client.js).
        await dojo(key, 'DELETE', '/payment-intents/' + encodeURIComponent(row.intent_id), opts).catch(() => null);
      }
      const [r] = await pool.query(
        "UPDATE epos_tap_payments SET state = 'cancelled' WHERE id = ? AND office = ? AND state = 'waiting'", [row.id, row.office]);
      if (r.affectedRows) await logAttempt(row, 'cancelled', 'Canceled');
      row.state = r.affectedRows ? 'cancelled' : row.state;
      res.json(view(row));
    } catch (e) { send(res, e, next); }
  });

  // ---- Refunds on the card machine (2026-11-03) --------------------------------
  //
  // The till's three refund routes (vesopa_epos dojo_refund.dart), in Go:
  // straight back to the card (POST /payments/:id/refund, above), and these
  // two, where the customer presents the card on the venue's machine:
  //   linked     a Dojo MatchedRefund on the sale's intent: what is left of it
  //              (Dojo RF-04), only for a sale taken on the same machine account
  //   any amount a Dojo UnlinkedRefund, or Connect's REFUND: no sale needed, a
  //              manager approves (RF-03)
  // Started and then followed, like a sale, so the phone shows each prompt and
  // can answer a signature or cancel; a declined refund is said as declined
  // (RF-06a) and never booked.

  let refundsReady = null;
  function ensureRefunds() {
    refundsReady ||= pool.query(`CREATE TABLE IF NOT EXISTS epos_tap_machine_refunds (
        id VARCHAR(64) NOT NULL PRIMARY KEY,
        office VARCHAR(191) NOT NULL,
        terminal VARCHAR(128) NULL,
        payment_id VARCHAR(64) NULL,
        machine_ref VARCHAR(191) NOT NULL,
        linked TINYINT(1) NOT NULL DEFAULT 0,
        amount_minor INT NOT NULL,
        state VARCHAR(16) NOT NULL DEFAULT 'waiting',
        dojo_status VARCHAR(64) NULL,
        approved_by VARCHAR(120) NOT NULL,
        reason VARCHAR(200) NULL,
        bill_ref VARCHAR(64) NULL,
        environment VARCHAR(12) NULL,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        KEY office_created (office, created_at)
      )`).catch((e) => { refundsReady = null; throw e; });
    return refundsReady;
  }

  const refundView = (row) => ({
    id: row.id,
    payment_id: row.payment_id || null,
    amount_minor: row.amount_minor,
    linked: !!Number(row.linked),
    state: row.state,
    environment: row.environment,
  });

  router.post('/api/tap/machine-refunds', terminal, express.json(), async (req, res, next) => {
    try {
      await ensureRefunds();
      const b = req.body || {};
      const id = String(b.id || '');
      if (!PAYMENT_ID.test(id)) throw new TapError(400, 'A refund needs its own id.');
      const [[had]] = await pool.query('SELECT * FROM epos_tap_machine_refunds WHERE id = ? AND office = ?', [id, req.office]);
      if (had) return res.json(refundView(had));
      let amount = cleanMinor(b.amount_minor);
      if (amount === null) throw new TapError(400, 'That amount cannot be refunded.');
      // Checked against the manager's PIN when Go sends it; today's Go sends
      // only a name, which is logged and taken as before (go_approval.js).
      const approvedBy = (await approvalOf(req, 'machine refund')).name;
      const reason = String(b.reason || 'Refund').slice(0, 200);
      const m = await machineFor(req.office);
      const terminalId = String(b.terminal_id || m.terminalId || '');
      if (!terminalId) throw new TapError(400, 'No card machine is set for this venue. Choose one under Card payments.');

      // The sale it is against, when there is one: never more than is left.
      let sale = null;
      if (b.payment_id) {
        [[sale]] = await pool.query('SELECT * FROM epos_tap_payments WHERE id = ? AND office = ?', [String(b.payment_id), req.office]);
        if (!sale) throw new TapError(404, 'That card payment is not in the back office.');
        if (sale.state !== 'paid') throw new TapError(409, 'Only a paid payment can be refunded.');
        const left = sale.amount_minor + sale.tip_minor - (Number(sale.refunded_minor) || 0);
        if (amount > left) throw new TapError(400, `At most ${(left / 100).toFixed(2)} can be refunded.`);
      }
      // Linked only where Dojo can match it: the whole of what is left of a
      // sale taken on this machine account. A part refund goes as any amount.
      const left = sale ? sale.amount_minor + sale.tip_minor - (Number(sale.refunded_minor) || 0) : 0;
      const linked = !!(sale && !m.connect && sale.via === 'machine' && !connectClient.parseRef(sale.intent_id) && amount === left && b.linked !== false);
      let ref;
      try {
        if (m.connect) {
          const requestId = await connectClient.start(m.connect, terminalId, { type: 'REFUND', amountMinor: amount }, opts);
          ref = connectClient.ref(terminalId, requestId);
        } else {
          const session = await dojoClient.startRefundSession(m.key, linked
            ? { terminalId, intentId: sale.intent_id }
            : { terminalId, amountMinor: amount }, opts);
          if (!session || !session.id) throw new Error('no session');
          ref = String(session.id);
        }
      } catch (e) {
        // Refused is certain; an answer that never came is not (`started`, as below).
        const no = e.status >= 400 && e.status < 500 && e.status !== 408;
        throw new TapError(502, 'The card machine did not start the refund: ' + e.message, no ? { started: false } : {});
      }
      if (linked) amount = left;
      const row = {
        id, office: req.office, terminal: who(req), payment_id: sale ? sale.id : null, machine_ref: ref, linked: linked ? 1 : 0,
        amount_minor: amount, state: 'waiting', approved_by: approvedBy, reason,
        // Off a bill that is still open: no refund of the sale it will be.
        bill_ref: b.off_bill === true ? null : String(b.bill_ref || (sale && sale.bill_ref) || '').slice(0, 64) || null,
        environment: m.connect ? 'live' : m.environment,
      };
      await pool.query(
        `INSERT INTO epos_tap_machine_refunds
           (id, office, terminal, payment_id, machine_ref, linked, amount_minor, state, approved_by, reason, bill_ref, environment)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        [row.id, row.office, row.terminal, row.payment_id, row.machine_ref, row.linked, row.amount_minor, row.state,
          row.approved_by, row.reason, row.bill_ref, row.environment]);
      res.status(201).json(refundView(row));
    } catch (e) { send(res, e, next); }
  });

  router.get('/api/tap/machine-refunds/:id', terminal, async (req, res, next) => {
    try {
      await ensureRefunds();
      const [[row]] = await pool.query('SELECT * FROM epos_tap_machine_refunds WHERE id = ? AND office = ?', [req.params.id, req.office]);
      if (!row) throw new TapError(404, 'No such refund.');
      if (row.state !== 'waiting') return res.json(refundView(row));
      const m = await machineFor(row.office);
      let got;
      try {
        got = await machineState(m, row.machine_ref);
      } catch (e) {
        throw new TapError(502, 'The card machine could not be asked: ' + e.message);
      }
      if (got.state === 'signature' || got.state === 'expired') return res.json({ ...refundView(row), state: got.state, prompt: got.prompt });
      if (got.state === 'waiting') return res.json({ ...refundView(row), prompt: got.prompt });
      const [r] = await pool.query(
        "UPDATE epos_tap_machine_refunds SET state = ?, dojo_status = ? WHERE id = ? AND office = ? AND state = 'waiting'",
        [got.state, got.status, row.id, row.office]);
      if (r.affectedRows) {
        if (got.state === 'paid' && row.payment_id) {
          await pool.query(
            `UPDATE epos_tap_payments SET refunded_minor = COALESCE(refunded_minor, 0) + ?,
                    state = IF(COALESCE(refunded_minor, 0) + ? >= amount_minor + tip_minor, 'refunded', state)
              WHERE id = ? AND office = ?`, [row.amount_minor, row.amount_minor, row.payment_id, row.office]);
        }
        const rid = crypto.createHash('sha1').update(`tap-machine-refund:${row.id}:${got.state}`).digest('hex');
        await pool.query(
          `INSERT IGNORE INTO epos_card_transactions
             (id, office, terminal, at, kind, outcome, amount_minor, intent_id, dojo_status, message, order_id, software_house_id)
           VALUES (?, ?, ?, UTC_TIMESTAMP(), ?, ?, ?, ?, ?, ?, ?, ?)`,
          [rid, row.office, row.terminal, row.linked ? 'refund' : 'unlinked refund',
            got.state === 'paid' ? 'approved' : got.state === 'cancelled' ? 'cancelled' : 'declined',
            row.amount_minor, row.machine_ref, got.status, `${row.reason || 'Refund'} (approved by ${row.approved_by})`.slice(0, 500),
            row.bill_ref, partnerIds('').softwareHouseId]
        ).catch((e) => console.warn('[tap] machine refund log:', e.message));
      }
      row.state = got.state;
      res.json(refundView(row));
    } catch (e) { send(res, e, next); }
  });

  router.post('/api/tap/machine-refunds/:id/signature', terminal, express.json(), async (req, res, next) => {
    try {
      await ensureRefunds();
      const [[row]] = await pool.query('SELECT * FROM epos_tap_machine_refunds WHERE id = ? AND office = ?', [req.params.id, req.office]);
      if (!row) throw new TapError(404, 'No such refund.');
      const m = await machineFor(row.office);
      await answerMachine(m, row.machine_ref, (req.body || {}).accepted === true)
        .catch((e) => { throw new TapError(502, 'The card machine did not take the answer: ' + e.message); });
      res.json(refundView(row));
    } catch (e) { send(res, e, next); }
  });

  router.post('/api/tap/machine-refunds/:id/cancel', terminal, async (req, res, next) => {
    try {
      await ensureRefunds();
      const [[row]] = await pool.query('SELECT * FROM epos_tap_machine_refunds WHERE id = ? AND office = ?', [req.params.id, req.office]);
      if (!row) throw new TapError(404, 'No such refund.');
      if (row.state !== 'waiting') return res.json(refundView(row));
      const m = await machineFor(row.office);
      if (!(await cancelMachine(m, row.machine_ref))) return res.json({ ...refundView(row), cancel_refused: true });
      await pool.query("UPDATE epos_tap_machine_refunds SET state = 'cancelled' WHERE id = ? AND office = ? AND state = 'waiting'", [row.id, row.office]);
      res.json({ ...refundView(row), state: 'cancelled' });
    } catch (e) { send(res, e, next); }
  });

  /**
   * What the phone's Tap to Pay said when it went wrong (Dojo's SDK error,
   * Apple's reader), into the card log, so the back office's Card payments
   * page shows why a tap failed. Never card data: a code and a message.
   */
  /** A Tap to Pay set-up step (activate, link) that failed on the phone before any payment. */
  router.post('/api/tap/client-error', terminal, express.json(), (req, res) => {
    const b = req.body || {};
    const clip = (v, n) => String(v || '').replace(/[\r\n]+/g, ' ').slice(0, n);
    console.warn(`[go] tap set-up failed for ${req.office} at ${clip(b.where, 20)} (${clip(b.env, 12)}): ${clip(b.code, 40)} ${clip(b.message, 300)} by ${who(req)}`);
    res.json({ ok: true });
  });

  router.post('/api/tap/payments/:id/client-error', terminal, express.json(), async (req, res, next) => {
    try {
      const [[row]] = await pool.query('SELECT * FROM epos_tap_payments WHERE id = ? AND office = ?', [req.params.id, req.office]);
      if (!row) throw new TapError(404, 'No such payment.');
      const b = req.body || {};
      const code = String(b.code || 'error').slice(0, 60);
      const message = `${String(b.where || 'tap').slice(0, 40)}: ${String(b.message || '').slice(0, 400)}`;
      await logAttempt({ ...row, id: `${row.id}:${Date.now()}` }, 'error', code, message);
      res.json({ ok: true });
    } catch (e) { send(res, e, next); }
  });

  /**
   * A refund of a paid payment, all or part. The phone asks only after a
   * manager's PIN (the app's void rule); who approved it is kept in the card
   * log. Refunds go back to the card that paid, never as cash.
   *
   * With `off_bill` the payment comes off a bill that is still open. The card
   * log then names no bill for it: the bill is paid some other way later, and
   * would read as part refunded (receipt_status.js).
   *
   * A refund Dojo or the machine said no to answers `started: false`. Without
   * that, the money may have gone back.
   */
  router.post('/api/tap/payments/:id/refund', terminal, async (req, res, next) => {
    try {
      const b = req.body || {};
      const [[row]] = await pool.query('SELECT * FROM epos_tap_payments WHERE id = ? AND office = ?', [req.params.id, req.office]);
      if (!row) throw new TapError(404, 'No such payment.');
      if (row.state !== 'paid') throw new TapError(409, 'Only a paid payment can be refunded.');
      const total = row.amount_minor + row.tip_minor;
      const left = total - (Number(row.refunded_minor) || 0);
      const amount = cleanMinor(b.amount_minor ?? left);
      if (amount === null || amount > left) throw new TapError(400, `At most ${(left / 100).toFixed(2)} can be refunded.`);
      const approvedBy = (await approvalOf(req, 'card refund')).name;
      const reason = String(b.reason || 'Refund').slice(0, 200);
      const idem = `tap-refund-${row.id}-${(Number(row.refunded_minor) || 0) + amount}`;
      const connected = connectClient.parseRef(row.intent_id);
      if (connected) {
        // Connect refunds at the machine: the customer presents the card
        // again. Followed here until the machine answers (about two minutes).
        const m = await machineFor(row.office);
        const requestId = await connectClient.start(m.connect, connected.tid, { type: 'REFUND', amountMinor: amount }, opts);
        let outcome = 'waiting';
        for (let i = 0; i < 120 && outcome === 'waiting'; i++) {
          await new Promise((r) => setTimeout(r, 1000));
          const tx = await connectClient.get(m.connect, connected.tid, requestId, opts).catch(() => null);
          outcome = tx ? connectClient.state(tx) : 'waiting';
          if (outcome === 'signature') {
            await connectClient.acceptSignature(m.connect, connected.tid, requestId, opts).catch(() => null);
            outcome = 'waiting';
          }
        }
        if (outcome !== 'paid') {
          throw new TapError(502, outcome === 'waiting'
            ? 'The card machine has not answered the refund. Check it before trying again.'
            : `The card machine did not refund it (${outcome}).`, outcome === 'waiting' ? {} : { started: false });
        }
      } else if (row.via === 'machine') {
        const m = await machineFor(row.office);
        await dojoClient.refundIntent(m.key, row.intent_id, { amountMinor: amount, reason, idempotencyKey: idem }, opts);
      } else {
        const { key } = await keyFor(row.office);
        await dojo(key, 'POST', '/payment-intents/' + encodeURIComponent(row.intent_id) + '/refunds', {
          ...opts, body: { amount, refundReason: reason }, extraHeaders: { idempotencyKey: idem },
        });
      }
      const refunded = (Number(row.refunded_minor) || 0) + amount;
      await pool.query(
        'UPDATE epos_tap_payments SET refunded_minor = ?, state = ? WHERE id = ? AND office = ?',
        [refunded, refunded >= total ? 'refunded' : 'paid', row.id, row.office]);
      const rid = crypto.createHash('sha1').update(idem).digest('hex');
      await pool.query(
        `INSERT IGNORE INTO epos_card_transactions
           (id, office, terminal, at, kind, outcome, amount_minor, intent_id, dojo_status, message, order_id, software_house_id)
         VALUES (?, ?, ?, UTC_TIMESTAMP(), 'refund', 'approved', ?, ?, 'Refunded', ?, ?, ?)`,
        [rid, row.office, who(req), amount, row.intent_id, `${reason} (approved by ${approvedBy})`.slice(0, 500), b.off_bill === true ? null : row.bill_ref,
          partnerIds('').softwareHouseId]
      ).catch((e) => console.warn('[tap] refund log:', e.message));
      res.json({ ...view(row), refunded_minor: refunded, state: refunded >= total ? 'refunded' : 'paid' });
    } catch (e) {
      const said = e && (e.dojo || (e.name === 'DojoError' && e.status));
      const no = said >= 400 && said < 500 && ![408, 409, 429].includes(said) ? { started: false } : {};
      if (e && e.name === 'DojoError') return res.status(502).json({ error: 'Dojo refused the refund: ' + e.message, ...no });
      if (e instanceof TapError) Object.assign(e.extra, no);
      send(res, e, next);
    }
  });

  /**
   * An emailed receipt for a sale this venue recorded (POST /till/orders):
   * the same PDF the back office downloads, sent from the venue's mailer.
   */
  const receiptSends = new Map(); // terminal -> [times]
  router.post('/api/tap/receipts', terminal, express.json(), async (req, res, next) => {
    try {
      const b = req.body || {};
      const to = String(b.email || '').trim().slice(0, 254);
      if (!/^[^\s@<>"]+@[^\s@<>"]+\.[a-z]{2,}$/i.test(to)) throw new TapError(400, 'That email address does not look right.');
      const me = who(req);
      const recent = (receiptSends.get(me) || []).filter((t) => Date.now() - t < 3600e3);
      if (recent.length >= 60) throw new TapError(429, 'Too many receipts from this phone in an hour.');
      const settings = await requireOn(req.office);
      if (!Number(settings.receipt_email)) throw new TapError(403, 'Emailed receipts are switched off for this venue.');

      const [[order]] = await pool.query('SELECT * FROM epos_orders WHERE id = ? AND email = ?', [String(b.order_id || ''), req.office]);
      if (!order) throw new TapError(404, 'That sale is not in the back office yet. Try again in a moment.');
      const [lines] = await pool.query(
        `SELECT name, quantity, unit_price_minor, tax_percentage, note, is_modifier
           FROM epos_order_lines WHERE order_id = ? ORDER BY line_no`, [order.id]);
      const [pays] = await pool.query(
        'SELECT method, amount_minor, taken_at, reference, entry_mode, cash_breakdown FROM epos_payments WHERE order_id = ?', [order.id]);
      const [[office]] = await pool.query('SELECT name FROM offices WHERE contact_email = ?', [req.office]);
      const venue = (office && office.name) || 'Your venue';
      const { receiptPdf, loadBranding } = require('./receipt_pdf');
      const { sendMail } = require('./mailer');
      // The venue's own receipt, as the till prints it; the customer's copy, not a reprint.
      const pdf = await receiptPdf({ order, lines, payments: pays, status: null }, venue, { branding: await loadBranding(pool, req.office), reprint: false, receiptUrl: require('./public_receipt').receiptUrl(req, order.id, secret) });
      const total = (Number(order.total_minor) / 100).toFixed(2);
      await sendMail({
        to,
        subject: `Your receipt from ${venue}`,
        text: `Thank you for visiting ${venue}. Your receipt for £${total} is attached.`,
        html: `<p>Thank you for visiting <b>${venue.replace(/[<>&]/g, '')}</b>.</p><p>Your receipt for <b>£${total}</b> is attached.</p>`,
        attachments: [{ filename: `receipt-${String(order.id).slice(0, 8)}.pdf`, content: pdf, contentType: 'application/pdf' }],
      });
      receiptSends.set(me, [...recent, Date.now()]);
      res.json({ sent: true });
    } catch (e) { send(res, e, next); }
  });

  // The venue's language, English or Welsh (src/venue_language.js).
  router.use(require('./venue_language').venueLanguageRoutes({
    pool, terminal, guard, officeOf, device: require('./terminal_licences').requireDevice(secret),
  }));

  // ---- The back office ----------------------------------------------------------

  router.get('/api/tap/settings', guard('commerce.tender'), async (req, res, next) => {
    try {
      const office = await officeOf(req);
      const s = await settingsFor(office);
      const { environment } = await keyFor(office);
      res.json({ ...cleanSettings({}, s), environment, go: await goOptionsFor(pool, office), go_licensed: await goLicensed(office) });
    } catch (e) { send(res, e, next); }
  });

  router.put('/api/tap/settings', guard('commerce.edit'), express.json(), async (req, res, next) => {
    try {
      const office = await officeOf(req);
      const s = cleanSettings(req.body || {}, await settingsFor(office));
      await pool.query(
        `INSERT INTO epos_tap_settings
           (office, enabled, tips_enabled, tip_percents, service_percents, allow_cash, receipt_email, updated_by)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE enabled = VALUES(enabled), tips_enabled = VALUES(tips_enabled),
           tip_percents = VALUES(tip_percents), service_percents = VALUES(service_percents),
           allow_cash = VALUES(allow_cash), receipt_email = VALUES(receipt_email), updated_by = VALUES(updated_by)`,
        [office, s.enabled, s.tips_enabled, s.tip_percents, s.service_percents, s.allow_cash, s.receipt_email,
          String(req.user.email || '').slice(0, 255)]
      );
      const body = req.body || {};
      const go = body.go && typeof body.go === 'object'
        ? await saveGoOptions(pool, office, body.go, req.user.email)
        : await goOptionsFor(pool, office);
      res.json({ ...s, go });
    } catch (e) { send(res, e, next); }
  });

  /** The phones signed in to this venue (till seats named by Vesopa Tap). */
  router.get('/api/tap/phones', guard('commerce.tender'), async (req, res, next) => {
    try {
      const office = await officeOf(req);
      const [rows] = await pool.query(
        `SELECT id, device_name, signed_in_by, signed_in_at, last_seen_at, released_at
           FROM bo_till_seats
          WHERE office = ? AND device_name LIKE '%Vesopa Tap%'
          ORDER BY released_at IS NULL DESC, last_seen_at DESC`, [office]);
      res.json({ phones: rows });
    } catch (e) { send(res, e, next); }
  });

  // ---- Go's devices (owner, 2026-10-30): screens and a screen saver each ------

  /** A Go device reporting itself; answers its own screen saver picture, if any. */
  router.post('/api/tap/device', terminal, express.json(), async (req, res, next) => {
    try {
      const b = req.body || {};
      const id = String(b.device_id || '').trim().slice(0, 80);
      if (!id) return res.status(400).json({ error: 'device_id is required' });
      const int = (v) => (Number.isFinite(Number(v)) ? Math.round(Number(v)) : null);
      const str = (v, n) => (v == null ? null : String(v).slice(0, n));
      try {
        await pool.query(
          `INSERT INTO epos_go_devices (office, device_id, name, platform, form, width_pt, height_pt, pixel_ratio, app_version, last_seen_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, UTC_TIMESTAMP())
           ON DUPLICATE KEY UPDATE name = VALUES(name), platform = VALUES(platform), form = VALUES(form),
             width_pt = VALUES(width_pt), height_pt = VALUES(height_pt), pixel_ratio = VALUES(pixel_ratio),
             app_version = VALUES(app_version), last_seen_at = UTC_TIMESTAMP()`,
          [req.office, id, str(b.name, 120), str(b.platform, 20), str(b.form, 10), int(b.width_pt), int(b.height_pt),
            Number.isFinite(Number(b.pixel_ratio)) ? Number(b.pixel_ratio) : null, str(b.app_version, 20)]);
        const [[row]] = await pool.query('SELECT idle_image_url FROM epos_go_devices WHERE office = ? AND device_id = ?', [req.office, id]);
        res.json({ idle_image_url: (row && row.idle_image_url) || null });
      } catch (e) {
        if (e.code === 'ER_NO_SUCH_TABLE') return res.json({ idle_image_url: null });
        throw e;
      }
    } catch (e) { send(res, e, next); }
  });

  /** The venue's Go devices for the back office, newest first. */
  router.get('/api/tap/devices', guard('commerce.tender'), async (req, res, next) => {
    try {
      const office = await officeOf(req);
      const [rows] = await pool.query(
        'SELECT * FROM epos_go_devices WHERE office = ? ORDER BY last_seen_at DESC', [office])
        .catch((e) => (e.code === 'ER_NO_SUCH_TABLE' ? [[]] : Promise.reject(e)));
      const names = require('./go_device_names').namesFrom(rows);
      res.json({ devices: rows.map((d) => ({ ...d, name: names.of(d.name) })) });
    } catch (e) { send(res, e, next); }
  });

  /** One device's own screen saver picture; null goes back to the venue's. */
  router.put('/api/tap/devices/:id/idle', guard('commerce.edit'), express.json(), async (req, res, next) => {
    try {
      const office = await officeOf(req);
      const url = (req.body || {}).idle_image_url;
      const clean = url == null || url === '' ? null : String(url).trim();
      if (clean && !/^(\/uploads\/|https:\/\/)[^\s"'<>]{1,480}$/.test(clean)) return res.status(400).json({ error: 'That is not a picture address.' });
      const [r] = await pool.query('UPDATE epos_go_devices SET idle_image_url = ? WHERE office = ? AND device_id = ?', [clean, office, req.params.id]);
      if (!r.affectedRows) return res.status(404).json({ error: 'No such device.' });
      res.json({ ok: true, idle_image_url: clean });
    } catch (e) { send(res, e, next); }
  });

  /** Card payments taken on phones on one day (default today), newest first. */
  router.get('/api/tap/payments', guard('commerce.tender'), async (req, res, next) => {
    try {
      const office = await officeOf(req);
      const day = /^\d{4}-\d{2}-\d{2}$/.test(String(req.query.date || '')) ? req.query.date : new Date().toISOString().slice(0, 10);
      const [rows] = await pool.query(
        `SELECT id, intent_id, amount_minor, tip_minor, bill_ref, clerk, state, dojo_status, environment, created_at
           FROM epos_tap_payments
          WHERE office = ? AND created_at >= ? AND created_at < DATE_ADD(?, INTERVAL 1 DAY)
          ORDER BY created_at DESC LIMIT 500`, [office, day, day]);
      const paid = rows.filter((r) => r.state === 'paid');
      res.json({
        date: day,
        payments: rows,
        totals: {
          count: paid.length,
          amount_minor: paid.reduce((s, r) => s + r.amount_minor, 0),
          tip_minor: paid.reduce((s, r) => s + r.tip_minor, 0),
        },
      });
    } catch (e) { send(res, e, next); }
  });

  // ---- A new venue, from the app ---------------------------------------------------

  /**
   * A new venue on Vesopa Go: its office, its first back-office user (no
   * usable password; it signs in with Vesopa) and Go's settings. One venue
   * per email. Used by the app's register below and by go.vesopa.com's
   * sign-up (go_onboarding.js), so both make a venue the same way.
   */
  async function createVenue({ email, personName, venueName, businessType, postcode, country, district, area }) {
    email = String(email || '').trim().toLowerCase();
    if (!email) throw new TapError(403, 'Your Vesopa account needs a confirmed email address.');
    const name = String(venueName || '').trim().replace(/\s+/g, ' ').slice(0, 120);
    if (name.length < 2) throw new TapError(400, 'Give the venue a name.');
    // Bangladesh venues give a district and area in place of a postcode (2026-12-09).
    const place = checkAddress({ country, postcode, district, area });
    if (place.error) throw new TapError(400, place.error);
    const pc = place.country === 'BD' ? `${place.district}, ${place.area}`.slice(0, 120) : place.postcode;
    const type = String(businessType || '').trim().slice(0, 60);
    const conn = await pool.getConnection();
    try {
      const [[user]] = await conn.query('SELECT id, office_id FROM backoffice_users WHERE email = ?', [email]);
      const [[office]] = await conn.query('SELECT id, name FROM offices WHERE contact_email = ?', [email]);
      if (user || office) {
        // Named, so the app can say which account and venue it is and offer
        // to open it or sign up with another account (owner, 2026-11-17: a
        // registration "failed" and opened Vesopa EPOS Ltd instead).
        let venue = office && office.name;
        if (!venue && user && user.office_id) {
          const [[o]] = await conn.query('SELECT name FROM offices WHERE id = ?', [user.office_id]);
          venue = o && o.name;
        }
        throw new TapError(409, `${email} already has a Vesopa venue${venue ? `, ${venue}` : ''}. One Vesopa account has one venue: `
          + 'open it, or sign up with another email to register a new venue.', { code: 'account_has_venue', email, venue: venue || null });
      }
      await conn.beginTransaction();
      const [o] = await conn.execute(
        "INSERT INTO offices (name, contact_email, plan, status) VALUES (?, ?, 'tap', 'active')", [name, email]);
      const unusable = await bcrypt.hash(crypto.randomBytes(32).toString('hex'), 10);
      await conn.execute(
        `INSERT INTO backoffice_users (email, password, name, company, approved, role, office_id)
         VALUES (?, ?, ?, ?, 'Y', 'office', ?)`,
        [email, unusable, String(personName || name).slice(0, 120), name, o.insertId]);
      await conn.execute(
        `INSERT INTO epos_tap_settings (office, enabled, tips_enabled, tip_percents, service_percents, allow_cash, receipt_email, updated_by)
         VALUES (?, 1, 1, ?, ?, 1, 1, ?)`,
        [email, DEFAULTS.tip_percents, DEFAULTS.service_percents, `register:${type || 'tap'}${pc ? ' ' + pc : ''}`.slice(0, 255)]);
      if (place.country !== 'GB') {
        await regions.ensure();
        await regions.setRegion(email, place, conn);
        // No UK VAT outside the UK: the venue starts on one 0% rate it can change.
        await conn.execute(
          "INSERT INTO bo_tax_rates (office_id, name, percentage, is_default) VALUES (?, 'No VAT', 0, 1)", [o.insertId])
          .catch((e) => console.warn('[tap] tax rate not seeded:', e.message));
      }
      await conn.commit();
      return { email, name, officeId: o.insertId, country: place.country };
    } catch (e) {
      await conn.rollback().catch(() => {});
      throw e;
    } finally {
      conn.release();
    }
  }
  router.createVenue = createVenue;
  router.regions = regions;

  /**
   * "Register a new venue" in Vesopa Go: a Vesopa ID token (verified email)
   * becomes a venue (createVenue) and this phone its first till. Card payments
   * are then set up in the app's sign-up (go_onboarding.js): Stripe by default.
   */
  const registered = new Map(); // ip -> [times], a brake on scripted sign-ups
  router.post('/api/tap/register', express.json(), async (req, res, next) => {
    try {
      const ip = String(req.ip || '');
      const recent = (registered.get(ip) || []).filter((t) => Date.now() - t < 3600e3);
      if (recent.length >= 5) throw new TapError(429, 'Too many new venues from here. Try again in an hour.');

      const b = req.body || {};
      if (!verifyIdToken) throw new TapError(503, 'Registering from the app is not available on this server.');
      let claims;
      try {
        claims = await verifyIdToken(b.id_token);
      } catch {
        throw new TapError(401, 'That Vesopa sign-in could not be accepted. Try again.');
      }
      const email = String(claims.email || '').trim().toLowerCase();
      if (!email || claims.email_verified === false) throw new TapError(403, 'Your Vesopa account needs a confirmed email address.');
      const made = await createVenue({
        email, personName: claims.name, venueName: b.venue_name, businessType: b.business_type, postcode: b.postcode,
        country: b.country, district: b.district, area: b.area,
      });
      registered.set(ip, [...recent, Date.now()]);
      // Its Vesopa apps at auth.vesopa.com, so the owner can open the back
      // office straight away (owner, 2026-12-12; src/venue_provision.js).
      require('./venue_provision').grantVenueApps(made.email, { actor: 'Vesopa Go registration' }).catch(() => {});

      const owner = { officeEmail: made.email, officeId: made.officeId, email: made.email, officeName: made.name };
      const seatId = signInDevice
        ? await signInDevice(pool, {
          office: made.email, kind: 'till', deviceId: String(b.device_id || '').slice(0, 64) || null,
          deviceName: String(b.name || 'Phone (Vesopa Go)').slice(0, 120), by: made.email,
        })
        : null;
      res.status(201).json({ terminalToken: issueTerminalToken(owner, secret, undefined, seatId), user: owner });
    } catch (e) {
      send(res, e, next);
    }
  });

  // ---- Dojo's webhook ---------------------------------------------------------------

  /**
   * A captured intent from Dojo's webhook: a phone that went away mid-payment
   * still gets its payment marked paid. Guarded by `state = 'waiting'`, so the
   * phone's poll and the webhook change it once between them.
   */
  router.onDojoEvent = async (e) => {
    if (!e || !e.paymentIntentId) return;
    const status = String(e.status || '').toLowerCase();
    const state = status === 'captured' || status === 'succeeded' ? 'paid'
      : status === 'canceled' || status === 'cancelled' || status === 'reversed' ? 'failed' : null;
    // Every Dojo event for a Go payment, in the log beside the phone's own
    // reports (2026-11-04): what Dojo said, whether or not it settles anything.
    try {
      const [[seen]] = await pool.query('SELECT id, office, state, via FROM epos_tap_payments WHERE intent_id = ?', [e.paymentIntentId]);
      if (seen) {
        console.log(`[go] dojo webhook ${e.environment || ''} ${seen.office} payment ${seen.id} (${seen.via || 'tap'}, was ${seen.state}): `
          + `${e.event || ''} ${e.status || ''}${e.terminalId ? ` terminal ${e.terminalId}` : ''}`);
      }
    } catch { /* logging only */ }
    if (!state) return;
    try {
      const [[row]] = await pool.query("SELECT * FROM epos_tap_payments WHERE intent_id = ? AND state = 'waiting'", [e.paymentIntentId]);
      if (!row) return;
      const [r] = await pool.query(
        "UPDATE epos_tap_payments SET state = ?, dojo_status = ? WHERE id = ? AND state = 'waiting'",
        [state, e.status || null, row.id]);
      if (r.affectedRows) await logAttempt(row, state === 'paid' ? 'approved' : 'declined', e.status, 'webhook');
    } catch (err) {
      if (err.code !== 'ER_NO_SUCH_TABLE') console.warn('[tap] webhook:', err.message);
    }
  };

  return router;
}

module.exports = {
  tapRoutes, tapBase, sdkEnvOf, secretPath, paymentState, cleanMinor, cleanPercents, cleanSettings, phoneSettings, DEFAULTS, TAP_SANDBOX_KEY,
};
