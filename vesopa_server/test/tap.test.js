/**
 * Vesopa Tap's server half (src/tap.js), with Dojo faked at the edge and the
 * two tables kept in memory. No database needed.
 *
 * THE RULES THAT MATTER
 *
 *   1. Only a terminal token gets in; the Dojo key never leaves the server.
 *   2. A venue on sandbox (or with nothing saved) uses Dojo's Tap to Pay
 *      sandbox on Dojo's staging host; a live venue uses its own key.
 *   3. The same payment id sent twice is one intent, never two charges.
 *   4. A payment is paid only when Dojo's intent says Captured, and it moves
 *      once: the card log gets one row however often the phone asks.
 *   5. Android is told plainly that it waits for Dojo's SDK.
 */

process.env.EXPRESS_SECRET_KEY = process.env.EXPRESS_SECRET_KEY || 'tap-test-sealing-key';

const assert = require('assert');
const http = require('http');
const express = require('express');

const { issueTerminalToken } = require('../src/auth');
const { seal } = require('../src/express_kiosk');
const tap = require('../src/tap');

const SECRET = 'tap-test-secret';
const LIVE_KEY = 'sk_prod_' + 'test-only-not-a-key';

// ---- an in-memory pool for the two tables tap.js touches --------------------
const settings = new Map();
const tapSettings = new Map();
const payments = new Map();
const cardLog = new Map();
const offices = new Map(); // email -> {id, name, plan}
const stripeRows = new Map(); // email -> its epos_stripe_settings row
const practice = new Set(); // practice copies of a venue
const users = new Map();
const machineRefunds = new Map();
const pool = {
  async getConnection() {
    return {
      query: (sql, args) => pool.query(sql, args),
      execute: (sql, args) => pool.query(sql, args),
      beginTransaction: async () => {},
      commit: async () => {},
      rollback: async () => {},
      release() {},
    };
  },
  async query(sql, args = []) {
    const s = sql.replace(/\s+/g, ' ').trim();
    if (s.startsWith('SELECT * FROM epos_tap_settings')) {
      const row = tapSettings.get(args[0]);
      return [row ? [row] : []];
    }
    if (s.startsWith('INSERT INTO epos_tap_settings')) {
      tapSettings.set(args[0], { office: args[0], enabled: 1, tips_enabled: 1, tip_percents: args[1], service_percents: args[2], allow_cash: 1, receipt_email: 1 });
      return [{ affectedRows: 1 }];
    }
    if (/^SELECT id(, office_id)? FROM backoffice_users WHERE email/.test(s)) return [users.has(args[0]) ? [{ id: 1 }] : []];
    if (/^SELECT id(, name)? FROM offices WHERE contact_email/.test(s)) return [offices.has(args[0]) ? [offices.get(args[0])] : []];
    if (s.startsWith('SELECT plan FROM offices WHERE contact_email')) return [offices.has(args[0]) ? [{ plan: offices.get(args[0]).plan }] : []];
    if (s.startsWith('INSERT INTO offices')) {
      const id = offices.size + 100;
      offices.set(args[1], { id, name: args[0], plan: 'tap' });
      return [{ insertId: id }];
    }
    if (s.startsWith('INSERT INTO backoffice_users')) {
      users.set(args[0], { password: args[1] });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith("SELECT * FROM epos_tap_payments WHERE intent_id = ? AND state = 'waiting'")) {
      const row = [...payments.values()].find((p) => p.intent_id === args[0] && p.state === 'waiting');
      return [row ? [{ ...row }] : []];
    }
    if (s.startsWith("UPDATE epos_tap_payments SET state = ?, dojo_status = ? WHERE id = ? AND state = 'waiting'")) {
      const row = payments.get(args[2]);
      if (!row || row.state !== 'waiting') return [{ affectedRows: 0 }];
      Object.assign(row, { state: args[0], dojo_status: args[1] });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('SELECT api_key_enc, environment FROM epos_dojo_settings') || s.startsWith('SELECT api_key_enc, environment, platform FROM epos_dojo_settings')) {
      const row = settings.get(args[0]);
      return [row ? [row] : []];
    }
    if (s.startsWith('SELECT dojo_key_enc FROM epos_express_settings')) return [[]];
    if (s.startsWith('SELECT * FROM epos_go_devices WHERE office = ?')) {
      return [[
        { device_id: 'go-0b63', name: 'iPhone (Vesopa Go) 0B63', platform: 'ios', form: 'tablet' },
        { device_id: 'go-51b0', name: 'iPhone (Vesopa Go) 51B0', platform: 'ios', form: 'phone' },
      ]];
    }
    if (/^SELECT r.permissions FROM backoffice_users/.test(s)) return [[]];
    if (s.startsWith('SELECT demo_of FROM offices')) return [[{ demo_of: practice.has(args[0]) ? 7 : null }]];
    if (s.startsWith('SELECT enabled, use_tap, environment FROM epos_stripe_settings')) {
      if (stripeRows.get(args[0]) === 'no table') throw Object.assign(new Error('no such table'), { code: 'ER_NO_SUCH_TABLE' });
      return [stripeRows.has(args[0]) ? [stripeRows.get(args[0])] : []];
    }
    if (s.startsWith('SELECT slug, enabled FROM epos_loyalty_app')) return [loyaltyApps[args[0]] ? [loyaltyApps[args[0]]] : []];
    if (s.startsWith('SELECT members_only FROM epos_loyalty_app')) return [loyaltyApps[args[0]] ? [loyaltyApps[args[0]]] : []];
    if (s.startsWith('SELECT environment FROM epos_dojo_settings')) {
      const row = settings.get(args[0]);
      return [row ? [{ environment: row.environment }] : []];
    }
    if (s.startsWith('SELECT * FROM epos_tap_payments')) {
      const row = payments.get(args[0]);
      return [row && row.office === args[1] ? [{ ...row }] : []];
    }
    if (s.startsWith('INSERT INTO epos_tap_payments')) {
      const [id, office, terminal, intent_id, amount_minor, tip_minor, bill_ref, clerk, state, environment, via, session_id] = args;
      payments.set(id, { id, office, terminal, intent_id, amount_minor, tip_minor, bill_ref, clerk, state, environment, via, session_id, refunded_minor: 0 });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('SELECT api_key_enc, environment, terminal_id FROM epos_dojo_settings') || s.startsWith('SELECT api_key_enc, environment, terminal_id, platform, base_url FROM epos_dojo_settings')) {
      const row = settings.get(args[0]);
      return [row ? [row] : []];
    }
    if (s.startsWith('UPDATE epos_tap_payments SET refunded_minor = ?,')) {
      const row = payments.get(args[2]);
      Object.assign(row, { refunded_minor: args[0], state: args[1] });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('UPDATE epos_tap_payments SET state = ?')) {
      const [state, dojoStatus, id, office] = args;
      const row = payments.get(id);
      if (!row || row.office !== office || row.state !== 'waiting') return [{ affectedRows: 0 }];
      Object.assign(row, { state, dojo_status: dojoStatus });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('UPDATE epos_tap_payments SET intent_id = ?') || s.startsWith('UPDATE epos_tap_payments SET session_id = ?')) {
      payments.get(args[1])[s.includes('intent_id = ?') ? 'intent_id' : 'session_id'] = args[0];
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith("UPDATE epos_tap_payments SET state = 'cancelled'")) {
      const row = payments.get(args[0]);
      if (!row || row.office !== args[1] || row.state !== 'waiting') return [{ affectedRows: 0 }];
      row.state = 'cancelled';
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('CREATE TABLE IF NOT EXISTS epos_tap_machine_refunds')) return [{}];
    if (s.startsWith('SELECT * FROM epos_tap_machine_refunds')) {
      const row = machineRefunds.get(args[0]);
      return [row && row.office === args[1] ? [{ ...row }] : []];
    }
    if (s.startsWith('INSERT INTO epos_tap_machine_refunds')) {
      const [id, office, terminal, payment_id, machine_ref, linked, amount_minor, state, approved_by, reason, bill_ref, environment] = args;
      machineRefunds.set(id, { id, office, terminal, payment_id, machine_ref, linked, amount_minor, state, approved_by, reason, bill_ref, environment });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('UPDATE epos_tap_machine_refunds SET state = ?')) {
      const row = machineRefunds.get(args[2]);
      if (!row || row.state !== 'waiting') return [{ affectedRows: 0 }];
      Object.assign(row, { state: args[0], dojo_status: args[1] });
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('UPDATE epos_tap_payments SET refunded_minor = COALESCE')) {
      const row = payments.get(args[2]);
      row.refunded_minor = (row.refunded_minor || 0) + args[0];
      if (row.refunded_minor >= row.amount_minor + row.tip_minor) row.state = 'refunded';
      return [{ affectedRows: 1 }];
    }
    if (s.startsWith('INSERT IGNORE INTO epos_card_transactions')) {
      // The bill it names comes last but one, whatever is written of it.
      if (!cardLog.has(args[0])) cardLog.set(args[0], { office: args[1], outcome: args[3], amount: args[4], bill: args.at(-2) });
      return [{ affectedRows: 1 }];
    }
    throw new Error('unexpected SQL in test: ' + s.slice(0, 80));
  },
};

// Loyalty apps: one people may join, one switched off, one for listed members.
const loyaltyApps = {
  'machine@venue.test': { slug: 'the-kitchen', enabled: 1, members_only: 0 },
  'live@venue.test': { slug: 'not-yet', enabled: 0, members_only: 0 },
  'club@venue.test': { slug: 'the-club', enabled: 1, members_only: 1 },
};

// ---- Dojo, faked ------------------------------------------------------------
const calls = [];
let intentStatus = 'Created';
let sessionStatus = 'InitiateRequested';
let sessionCancels = true;
let startFails = null; // the machine's session: a status it answers, or 0 for no answer
let startWaits = null;
let refundFails = null; // the same for a refund
let intentCancels = true;
const signatures = [];
let intentCount = 0;
async function fakeFetch(url, init) {
  calls.push({ url, init });
  const reply = (status, body) => ({ ok: status < 300, status, statusText: '', text: async () => JSON.stringify(body) });
  if (url.endsWith('/tap/apple-terminal/secret')) return reply(200, { secret: 'tap-secret-123' });
  if (url.endsWith('/terminal-sessions') && init.method === 'POST') {
    const d = JSON.parse(init.body).details;
    if (startWaits) await startWaits;
    if (startFails === 0) throw new Error('timed out');
    if (startFails) return reply(startFails, { title: 'Terminal is busy' });
    return reply(200, { id: d.sessionType === 'Sale' ? 'ts_1' : `ts_${d.sessionType}`, status: 'InitiateRequested' });
  }
  if (/\/terminal-sessions\/[^/]+\/signature$/.test(url)) { signatures.push(JSON.parse(init.body).accepted); return reply(200, {}); }
  if (/\/terminal-sessions\/[^/]+\/cancel$/.test(url)) return sessionCancels ? reply(200, {}) : reply(422, { title: 'Card is in' });
  if (/\/terminal-sessions\/[^/]+$/.test(url)) return reply(200, { status: sessionStatus, notificationEvents: [{ notificationType: 'EnterPin' }] });
  if (url.endsWith('/refunds') && init.method === 'POST') {
    if (refundFails === 0) throw new Error('timed out');
    if (refundFails) return reply(refundFails, { title: 'Not today' });
    return reply(200, { refundId: 'rf_1' });
  }
  if (url.endsWith('/payment-intents') && init.method === 'POST') {
    intentCount += 1;
    return reply(200, { id: `pi_test_${intentCount}`, status: 'Created' });
  }
  if (/\/payment-intents\/[^/]+\/cancel$/.test(url)) return reply(200, { status: 'Canceled' });
  if (init.method === 'DELETE' && !intentCancels) return reply(422, { title: 'Card is in' });
  if (/\/payment-intents\/[^/]+$/.test(url)) return reply(200, { status: intentStatus });
  return reply(404, { title: 'not here' });
}

async function main() {
  const app = express();
  app.use(express.json());
  // A Vesopa ID token, faked: "verified:<email>" or "unverified:<email>".
  const verifyIdToken = async (t) => {
    const [kind, email] = String(t || '').split(':');
    if (!email) throw new Error('bad token');
    return { email, email_verified: kind === 'verified', name: 'Jo' };
  };
  const seats = [];
  const signInDevice = async (_db, d) => { seats.push(d); return `seat-${seats.length}`; };
  const routes = tap.tapRoutes({ pool, secret: SECRET, fetchImpl: fakeFetch, verifyIdToken, signInDevice });
  app.use(routes);
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}`;

  const token = (office) => issueTerminalToken({ officeEmail: office, officeId: 1, email: 'manager@example.com' }, SECRET);
  const go = async (method, path, { auth = token('sandbox@venue.test'), body } = {}) => {
    const r = await fetch(base + path, {
      method,
      headers: { ...(auth ? { Authorization: 'Bearer ' + auth } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: r.status, body: await r.json().catch(() => null) };
  };

  try {
    // 1. Only terminals.
    assert.strictEqual((await go('GET', '/api/tap/config', { auth: null })).status, 401);

    // 2. Sandbox venue: Dojo's Tap sandbox key, on the staging host.
    const config = await go('GET', '/api/tap/config');
    assert.strictEqual(config.status, 200);
    assert.strictEqual(config.body.environment, 'sandbox');
    assert.strictEqual(config.body.android, false);
    // Not a Go-registered venue: no modes locked.
    assert.deepStrictEqual(config.body.locked_modes, []);
    // "New here?" (2026-12-23): the venue's own loyalty app, or null. Never a
    // made-up address: none, switched off, and members only all answer null.
    assert.strictEqual(config.body.join_url, null);
    const joinOf = async (office) => (await go('GET', '/api/tap/config', { auth: token(office) })).body.join_url;
    assert.match(await joinOf('machine@venue.test'), /^https:\/\/[^/]+\/(app\/)?the-kitchen\/$/);
    assert.strictEqual(await joinOf('live@venue.test'), null);
    assert.strictEqual(await joinOf('club@venue.test'), null);
    // A pretend payment is only ever offered where no real card is taken
    // (2026-12-25): live Stripe beside an old Dojo sandbox row is not a test venue.
    const isTest = async (office) => (await go('GET', '/api/tap/config', { auth: token(office) })).body.test_venue;
    const live = { enabled: 1, use_tap: 1, environment: 'live' };
    for (const [office, dojo, stripe, expected] of [
      ['t-dojo@venue.test', 'sandbox', null, true],
      ['t-both@venue.test', 'sandbox', live, false],
      ['t-notable@venue.test', 'sandbox', 'no table', true],
      ['t-stripetest@venue.test', 'sandbox', { ...live, environment: 'sandbox' }, true],
      ['t-stripeoff@venue.test', 'sandbox', { ...live, enabled: 0 }, true],
      ['t-notap@venue.test', 'sandbox', { ...live, use_tap: 0 }, true],
      ['t-real@venue.test', 'live', null, false],
      ['t-none@venue.test', null, null, false],
    ]) {
      if (dojo) settings.set(office, { api_key_enc: null, environment: dojo });
      if (stripe) stripeRows.set(office, stripe);
      assert.strictEqual(await isTest(office), expected, office);
    }
    // A practice copy is always one, whatever was copied into it.
    practice.add('t-copy@venue.test');
    stripeRows.set('t-copy@venue.test', live);
    assert.strictEqual(await isTest('t-copy@venue.test'), true);
    // Card Machines tabs (2026-12-20): Dojo always, the others where set up; the device follows the venue.
    assert.deepStrictEqual(config.body.card_machines, { own: '', dojo: true, teya: false, stripe: false });
    const notSet = await go('PUT', '/api/tap/card-provider', { body: { provider: 'teya' } });
    assert.strictEqual(notSet.status, 409);
    assert.match(notSet.body.error, /Teya is not set up/);
    assert.strictEqual((await go('PUT', '/api/tap/card-provider', { body: { provider: 'barclays' } })).status, 400);
    const secret = await go('POST', '/api/tap/secret', { body: { platform: 'ios' } });
    assert.strictEqual(secret.status, 200);
    assert.strictEqual(secret.body.secret, 'tap-secret-123');
    const sent = calls.at(-1);
    // api.dojo.tech for sandbox keys too: the staging host refuses every sandbox key (2026-11-04).
    assert.strictEqual(sent.url, 'https://api.dojo.tech/tap/apple-terminal/secret');
    assert.strictEqual(secret.body.sdk_env, 'staging');
    assert.strictEqual(tap.sdkEnvOf('ts_prod_abc'), 'production', 'a ts_prod secret runs the SDK in production');
    assert.strictEqual(tap.TAP_SANDBOX_KEY, require('../src/dojo_settings').PUBLIC_SANDBOX_KEY);
    assert.strictEqual(sent.init.headers.Authorization, 'Basic ' + tap.TAP_SANDBOX_KEY);
    assert.strictEqual(sent.init.headers.version, '2023-12-12');
    // Once only: two spellings were joined into "2023-12-12, 2023-12-12",
    // which Dojo refuses ("Invalid version provided.").
    assert.strictEqual(sent.init.headers.Version, undefined);
    assert.strictEqual(sent.init.headers['software-house-id'], 'SL942X04');
    assert.ok(!JSON.stringify(secret.body).includes('sk_'), 'no key ever goes to the phone');

    // 5. Android waits for Dojo.
    const android = await go('POST', '/api/tap/secret', { body: { platform: 'android' } });
    assert.strictEqual(android.status, 501);
    assert.match(android.body.error, /Android SDK/);

    // Live venue: its own key, Dojo's production host.
    settings.set('live@venue.test', { api_key_enc: seal(LIVE_KEY), environment: 'live' });
    await go('POST', '/api/tap/secret', { auth: token('live@venue.test'), body: { platform: 'ios' } });
    assert.strictEqual(calls.at(-1).url, 'https://api.dojo.tech/tap/apple-terminal/secret');
    assert.strictEqual(calls.at(-1).init.headers.Authorization, 'Basic ' + LIVE_KEY);

    // 3. One payment id, one intent.
    const pay = { id: 'pay-0001-abcd', amount_minor: 2450, tip_minor: 250, bill_ref: 'table-6', clerk: 'Sam' };
    const first = await go('POST', '/api/tap/payments', { body: pay });
    assert.strictEqual(first.status, 201);
    assert.strictEqual(first.body.state, 'waiting');
    const intentBody = JSON.parse(calls.at(-1).init.body);
    assert.deepStrictEqual(intentBody.Amount, { Value: 2700, CurrencyCode: 'GBP' }, 'tip on top, in pence');
    const again = await go('POST', '/api/tap/payments', { body: pay });
    assert.strictEqual(again.body.intent_id, first.body.intent_id);
    assert.strictEqual(intentCount, 1, 'never a second charge');
    assert.strictEqual((await go('POST', '/api/tap/payments', { body: { ...pay, id: 'x' } })).status, 400);
    assert.strictEqual((await go('POST', '/api/tap/payments', { body: { ...pay, id: 'pay-0002-abcd', amount_minor: -5 } })).status, 400);

    // Another venue cannot read it.
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0001-abcd', { auth: token('live@venue.test') })).status, 404);

    // 4. Paid only on Captured, once.
    intentStatus = 'Created';
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0001-abcd')).body.state, 'waiting');
    intentStatus = 'Captured';
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0001-abcd')).body.state, 'paid');
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0001-abcd')).body.state, 'paid');
    assert.strictEqual([...cardLog.values()].filter((r) => r.outcome === 'approved').length, 1);
    assert.strictEqual([...cardLog.values()][0].amount, 2700);

    // Cancel: a waiting payment only.
    await go('POST', '/api/tap/payments', { body: { ...pay, id: 'pay-0003-abcd' } });
    assert.strictEqual((await go('POST', '/api/tap/payments/pay-0003-abcd/cancel')).body.state, 'cancelled');
    assert.strictEqual((await go('POST', '/api/tap/payments/pay-0001-abcd/cancel')).body.state, 'paid', 'a paid payment stays paid');

    // Tips and the venue switch (owner: tips are a venue setting, on by default).
    assert.strictEqual(config.body.tips, true);
    assert.deepStrictEqual(config.body.tip_percents, [10, 12.5, 15]);
    assert.deepStrictEqual(config.body.service_percents, [0, 10, 12.5]);
    tapSettings.set('notips@venue.test', { office: 'notips@venue.test', enabled: 1, tips_enabled: 0, tip_percents: '10', service_percents: '0', allow_cash: 1, receipt_email: 1 });
    const noTip = await go('POST', '/api/tap/payments', { auth: token('notips@venue.test'), body: { ...pay, id: 'pay-0009-abcd' } });
    assert.strictEqual(noTip.status, 400, 'a tip is refused where tips are off');
    tapSettings.set('off@venue.test', { office: 'off@venue.test', enabled: 0, tips_enabled: 1, tip_percents: '10', service_percents: '0', allow_cash: 1, receipt_email: 1 });
    assert.strictEqual((await go('POST', '/api/tap/secret', { auth: token('off@venue.test'), body: { platform: 'ios' } })).status, 403);

    // The webhook finishes a payment whose phone went away, once.
    await go('POST', '/api/tap/payments', { body: { ...pay, id: 'pay-0004-abcd' } });
    const intent4 = payments.get('pay-0004-abcd').intent_id;
    await routes.onDojoEvent({ paymentIntentId: intent4, status: 'Captured' });
    await routes.onDojoEvent({ paymentIntentId: intent4, status: 'Captured' });
    assert.strictEqual(payments.get('pay-0004-abcd').state, 'paid');
    assert.strictEqual([...cardLog.values()].filter((r) => r.outcome === 'approved').length, 2, 'one log row per payment');
    await routes.onDojoEvent({ paymentIntentId: 'pi_unknown', status: 'Captured' });

    // Registering a new venue from the app.
    const reg = await go('POST', '/api/tap/register', {
      auth: null, body: { id_token: 'verified:new@venue.test', venue_name: 'The New Inn', postcode: 'sa8 4eg', business_type: 'Pub or bar', name: 'iPhone (Vesopa Tap)' },
    });
    assert.strictEqual(reg.status, 201);
    assert.ok(reg.body.terminalToken, 'the phone is a till straight away');
    assert.strictEqual(reg.body.user.officeName, 'The New Inn');
    assert.strictEqual(offices.get('new@venue.test').plan, 'tap');
    assert.ok(users.get('new@venue.test').password.startsWith('$2'), 'a hashed, unusable password');
    assert.strictEqual(seats[0].kind, 'till', 'counts as a till');
    assert.strictEqual(tapSettings.get('new@venue.test').tip_percents, '10,12.5,15');
    const regAgain = await go('POST', '/api/tap/register', { auth: null, body: { id_token: 'verified:new@venue.test', venue_name: 'Again' } });
    assert.strictEqual(regAgain.status, 409, 'one venue per account');
    assert.strictEqual(regAgain.body.code, 'account_has_venue', 'says why');
    assert.strictEqual(regAgain.body.email, 'new@venue.test', 'names the account');
    assert.strictEqual((await go('POST', '/api/tap/register', { auth: null, body: { id_token: 'unverified:x@venue.test', venue_name: 'X Bar' } })).status, 403);
    assert.strictEqual((await go('POST', '/api/tap/register', { auth: null, body: { id_token: 'nonsense', venue_name: 'X Bar' } })).status, 401);
    // The new venue's phone can use its token at once.
    const regConfig = await go('GET', '/api/tap/config', { auth: reg.body.terminalToken });
    assert.strictEqual(regConfig.status, 200);
    // Registered through Go: plan 'tap', Kitchen and Display locked (go_plan.js).
    assert.strictEqual(regConfig.body.plan, 'tap');
    assert.deepStrictEqual(regConfig.body.locked_modes, ['kitchen', 'display']);

    // The card machine instead of the phone: the venue's card-machine key and default machine.
    settings.set('machine@venue.test', { api_key_enc: seal('sk_sandbox_' + 'machine-test'), environment: 'sandbox', terminal_id: 'tm_123' });
    const m = await go('POST', '/api/tap/payments', { auth: token('machine@venue.test'), body: { ...pay, id: 'pay-0010-abcd', via: 'machine' } });
    assert.strictEqual(m.status, 201);
    assert.strictEqual(m.body.via, 'machine');
    const started = calls.find((c) => c.url.endsWith('/terminal-sessions'));
    assert.strictEqual(started.url, 'https://api.dojo.tech/terminal-sessions');
    assert.strictEqual(JSON.parse(started.init.body).terminalId, 'tm_123');
    // The machine's own session is followed, its prompt passed on.
    const mm = { auth: token('machine@venue.test') };
    const waiting = await go('GET', '/api/tap/payments/pay-0010-abcd', mm);
    assert.strictEqual(waiting.body.state, 'waiting');
    assert.strictEqual(waiting.body.prompt, 'EnterPin');
    // TS-05/TS-08: a new Go asks, and is told to check the signature; an
    // older one has it accepted for it, as the till does.
    sessionStatus = 'SignatureVerificationRequired';
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0010-abcd?signature=ask', mm)).body.state, 'signature');
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0010-abcd', mm)).body.state, 'waiting');
    assert.deepStrictEqual(signatures, [true]);
    const sig = await go('POST', '/api/tap/payments/pay-0010-abcd/signature', { ...mm, body: { accepted: false } });
    assert.strictEqual(sig.body.signature, 'declined');
    assert.deepStrictEqual(signatures, [true, false]);
    // ERR-422: a cancel the machine refuses leaves the payment waiting.
    sessionStatus = 'Authorized';
    sessionCancels = false;
    const refused = await go('POST', '/api/tap/payments/pay-0010-abcd/cancel', mm);
    assert.strictEqual(refused.body.cancel_refused, true);
    assert.strictEqual(payments.get('pay-0010-abcd').state, 'waiting', 'never cancelled while the card is in');
    sessionCancels = true;
    // TS-14: an expired session is unconfirmed, not failed.
    sessionStatus = 'Expired';
    intentStatus = 'Created';
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0010-abcd', mm)).body.state, 'expired');
    assert.strictEqual(payments.get('pay-0010-abcd').state, 'waiting');
    sessionStatus = 'Captured';
    intentStatus = 'Captured';
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0010-abcd', mm)).body.state, 'paid');
    // TS-11: cancelled at the machine is not a sale.
    await go('POST', '/api/tap/payments', { ...mm, body: { ...pay, id: 'pay-0012-abcd', via: 'machine' } });
    sessionStatus = 'Canceled';
    assert.strictEqual((await go('GET', '/api/tap/payments/pay-0012-abcd', mm)).body.state, 'cancelled');

    // The answer to "take this payment" lost on the way (2026-12-25). Asked
    // again with the phone's own id it is never a second payment, and the
    // phone can always find out what became of it.
    const sale = (id) => go('POST', '/api/tap/payments', { ...mm, body: { ...pay, id, via: 'machine' } });
    const find = async (id) => { const r = await go('GET', `/api/tap/payments/${id}`, mm); return [r.status, r.body.state ?? r.body.known]; };
    const starts = () => calls.filter((c) => c.url.endsWith('/terminal-sessions')).length;
    sessionStatus = 'InitiateRequested';
    intentStatus = 'Created';
    // Pressed again while the first is still starting: one payment.
    let go2;
    startWaits = new Promise((r) => { go2 = r; });
    let before = starts();
    const both = [sale('pay-0020-abcd'), sale('pay-0020-abcd')];
    setTimeout(go2, 50);
    assert.deepStrictEqual((await Promise.all(both)).map((r) => r.status).sort(), [200, 201]);
    assert.strictEqual(starts(), before + 1);
    // Asked about while it is still starting: waited for, not "never heard of".
    startWaits = new Promise((r) => { go2 = r; });
    const third = sale('pay-0021-abcd');
    await new Promise((r) => setTimeout(r, 20));
    setTimeout(go2, 50);
    assert.deepStrictEqual(await find('pay-0021-abcd'), [200, 'waiting']);
    assert.strictEqual((await third).status, 201);
    startWaits = null;
    // The machine said no: certain, and the phone is told so.
    startFails = 409;
    const busy = await sale('pay-0022-abcd');
    assert.deepStrictEqual([busy.status, busy.body.started], [502, false]);
    assert.deepStrictEqual(await find('pay-0022-abcd'), [200, 'failed']);
    // The machine never answered and the intent could not be called off: it may have the payment.
    startFails = 0;
    intentCancels = false;
    const lost = await sale('pay-0023-abcd');
    assert.deepStrictEqual([lost.status, lost.body.started], [502, undefined]);
    assert.deepStrictEqual(await find('pay-0023-abcd'), [200, 'waiting']);
    assert.strictEqual((await go('POST', '/api/tap/payments/pay-0023-abcd/cancel', mm)).body.cancel_refused, true);
    intentStatus = 'Captured';
    assert.deepStrictEqual(await find('pay-0023-abcd'), [200, 'paid']);
    // No answer, but the intent was called off: nothing can be taken.
    intentCancels = true;
    intentStatus = 'Created';
    const off = await sale('pay-0024-abcd');
    assert.deepStrictEqual([off.status, off.body.started], [502, false]);
    startFails = null;
    // Never came here: said once, and the same message arriving late is refused.
    assert.deepStrictEqual(await find('pay-0025-abcd'), [404, false]);
    before = starts();
    const late = await sale('pay-0025-abcd');
    assert.deepStrictEqual([late.status, late.body.started], [409, false]);
    assert.strictEqual(starts(), before);
    sessionStatus = 'Captured';
    intentStatus = 'Captured';

    // Refunds on the card machine: linked to the whole of what is left of a
    // machine sale (RF-04), any amount without one (RF-03), declined never booked (RF-06a).
    const noBoss = await go('POST', '/api/tap/machine-refunds', { ...mm, body: { id: 'mref-0001-abcd', amount_minor: 300 } });
    assert.strictEqual(noBoss.status, 400, 'a manager approves');
    const total10 = payments.get('pay-0010-abcd').amount_minor + payments.get('pay-0010-abcd').tip_minor;
    const linked = await go('POST', '/api/tap/machine-refunds', { ...mm, body: { id: 'mref-0002-abcd', amount_minor: total10, payment_id: 'pay-0010-abcd', approved_by: 'Sam' } });
    assert.strictEqual(linked.status, 201);
    assert.strictEqual(linked.body.linked, true);
    assert.strictEqual(JSON.parse(calls.filter((c) => c.url.endsWith('/terminal-sessions')).at(-1).init.body).details.matchedRefund.paymentIntentId,
      payments.get('pay-0010-abcd').intent_id);
    sessionStatus = 'Captured';
    assert.strictEqual((await go('GET', '/api/tap/machine-refunds/mref-0002-abcd', mm)).body.state, 'paid');
    assert.strictEqual(payments.get('pay-0010-abcd').state, 'refunded');
    const over = await go('POST', '/api/tap/machine-refunds', { ...mm, body: { id: 'mref-0003-abcd', amount_minor: 100, payment_id: 'pay-0010-abcd', approved_by: 'Sam' } });
    assert.strictEqual(over.status, 409, 'nothing left to refund');
    const any = await go('POST', '/api/tap/machine-refunds', { ...mm, body: { id: 'mref-0004-abcd', amount_minor: 450, approved_by: 'Sam', reason: 'No receipt' } });
    assert.strictEqual(any.body.linked, false);
    assert.strictEqual(JSON.parse(calls.filter((c) => c.url.endsWith('/terminal-sessions')).at(-1).init.body).details.unlinkedRefund.amount.value, 450);
    sessionStatus = 'Declined';
    assert.strictEqual((await go('GET', '/api/tap/machine-refunds/mref-0004-abcd', mm)).body.state, 'failed');
    assert.match((await go('POST', '/api/tap/payments', { body: { ...pay, id: 'pay-0011-abcd', via: 'machine' } })).body.error, /No card machine/);

    // Refunds: a manager's approval, never more than was paid, part then the rest.
    assert.strictEqual((await go('POST', '/api/tap/payments/pay-0001-abcd/refund', { body: { amount_minor: 500 } })).status, 400, 'needs approval');
    const part = await go('POST', '/api/tap/payments/pay-0001-abcd/refund', { body: { amount_minor: 500, approved_by: 'Sam', reason: 'Cold food' } });
    assert.strictEqual(part.status, 200);
    assert.strictEqual(part.body.refunded_minor, 500);
    assert.strictEqual(part.body.state, 'paid');
    assert.strictEqual((await go('POST', '/api/tap/payments/pay-0001-abcd/refund', { body: { amount_minor: 99999, approved_by: 'Sam' } })).status, 400);
    const rest = await go('POST', '/api/tap/payments/pay-0001-abcd/refund', { body: { approved_by: 'Sam' } });
    assert.strictEqual(rest.body.state, 'refunded');
    assert.strictEqual(rest.body.refunded_minor, 2700);
    const refundCall = calls.filter((c) => c.url.endsWith('/refunds')).at(-1);
    assert.ok(refundCall.url.startsWith('https://api.dojo.tech/'), 'a phone payment is refunded where it was taken');
    assert.ok(refundCall.init.headers.idempotencyKey);
    assert.strictEqual((await go('POST', '/api/tap/payments/pay-0003-abcd/refund', { body: { approved_by: 'Sam' } })).status, 409, 'only paid payments');
    const logged = () => [...cardLog.values()].at(-1).bill;
    assert.strictEqual(logged(), 'table-6', 'a refund of a sale names it');

    // A payment given back off a bill that is still open: the card log names no
    // bill, or the sale it becomes would read as part refunded. A plain no says
    // so; anything else may have gone through.
    const back = (id, extra = {}, auth) => go('POST', `/api/tap/payments/${id}/refund`, { auth, body: { approved_by: 'Sam', off_bill: true, ...extra } });
    for (const [id, via] of [['pay-0030-abcd', 'tap'], ['pay-0031-abcd', 'machine']]) {
      const auth = via === 'machine' ? token('machine@venue.test') : undefined;
      payments.set(id, { ...payments.get(via === 'machine' ? 'pay-0010-abcd' : 'pay-0001-abcd'), id, via, state: 'paid', refunded_minor: 0 });
      refundFails = 422;
      assert.deepStrictEqual([(await back(id, {}, auth)).status, (await back(id, {}, auth)).body.started], [502, false], `${via}: Dojo said no`);
      for (const lost of [0, 500, 409]) {
        refundFails = lost;
        const r = await back(id, {}, auth);
        assert.ok(r.status >= 500 && r.body.started === undefined, `${via}: ${lost} settles nothing`);
      }
      refundFails = null;
      assert.strictEqual((await back(id, {}, auth)).body.state, 'refunded');
      assert.strictEqual(logged(), null, `${via}: no bill in the card log`);
    }
    payments.get('pay-0031-abcd').state = 'paid';
    payments.get('pay-0031-abcd').refunded_minor = 0;
    await go('POST', '/api/tap/machine-refunds', { ...mm, body: { id: 'mref-0005-abcd', amount_minor: total10, payment_id: 'pay-0031-abcd', approved_by: 'Sam', off_bill: true } });
    assert.strictEqual(machineRefunds.get('mref-0005-abcd').bill_ref, null);
    for (const [fails, started] of [[422, false], [0, undefined], [500, undefined]]) {
      startFails = fails;
      const r = await go('POST', '/api/tap/machine-refunds', { ...mm, body: { id: 'mref-0006-abcd', amount_minor: 100, approved_by: 'Sam' } });
      assert.deepStrictEqual([r.status, r.body.started], [502, started], `the machine answered ${fails}`);
    }
    startFails = null;

    // The venue's Go devices: an iPad stored as an iPhone reads iPad.
    const boss = require('jsonwebtoken').sign({ sub: 1, email: 'sandbox@venue.test' }, SECRET);
    const devices = await go('GET', '/api/tap/devices', { auth: boss });
    assert.strictEqual(devices.status, 200);
    assert.deepStrictEqual(devices.body.devices.map((d) => [d.device_id, d.name]),
      [['go-0b63', 'iPad (Vesopa Go) 0B63'], ['go-51b0', 'iPhone (Vesopa Go) 51B0']]);

    // Settings cleaning.
    assert.deepStrictEqual(tap.cleanPercents('15, 10,abc,99, 12.5,10'), [10, 12.5, 15]);
    assert.strictEqual(tap.cleanSettings({ tip_percents: '', enabled: false }).tip_percents, '10,12.5,15');
    assert.strictEqual(tap.cleanSettings({ enabled: false }).enabled, 0);

    // Pure helpers.
    assert.strictEqual(tap.paymentState({ status: 'Reversed' }), 'failed');
    assert.strictEqual(tap.paymentState({ status: 'Authorized' }), 'waiting');
    assert.strictEqual(tap.cleanMinor(1_000_001), null);
    assert.strictEqual(tap.secretPath('ios'), '/tap/apple-terminal/secret');

    console.log('tap.test.js: all passed');
  } finally {
    server.close();
  }
}

main().catch((e) => { console.error(e); process.exit(1); });
