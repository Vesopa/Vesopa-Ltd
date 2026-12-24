/**
 * The open till routes take a terminal token, and limit what an unsigned call
 * may do (bug hunt 2026-12-10, ids 1, 2, 3, 5, 6, 7 and 34; src/till_guard.js).
 *
 *   - No token: the route answers exactly as before, for the venue it was
 *     told (every released Vesopa EPOS till calls these with none).
 *   - A terminal token (Vesopa Go sends one on every call): the venue is the
 *     token's, whatever the body or query says.
 *   - A token that does not verify: 401, never the open door.
 *   - "Require till token" on for a venue: an unsigned call is refused.
 *   - Receipts never carry the clerk's PIN; refunds must fit their receipt;
 *     a till customer id of another venue is refused; only a signed call may
 *     queue a Go ticket for a till's printer.
 *
 * No database: fake pools, and the real kitchen router on one of them.
 */
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const express = require('express');
const jwt = require('jsonwebtoken');

const guard = require('../src/till_guard');

const SECRET = 'till-guard-secret';
const OURS = 'arms@venue.test';
const THEIRS = 'other@venue.test';

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

const terminalToken = (office = OURS) => jwt.sign({ scope: 'terminal', office, officeId: 1 }, SECRET);

async function listen(app) {
  const server = await new Promise((resolve) => { const s = app.listen(0, '127.0.0.1', () => resolve(s)); });
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (method, url, { token, body } = {}) => {
    const res = await fetch(base + url, {
      method,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    let json = null;
    try { json = await res.json(); } catch { json = null; }
    return { status: res.status, body: json };
  };
  return { server, call };
}

/** A pool that knows which venues have "require till token" on. */
function flagPool(required = new Set(), { broken = false } = {}) {
  return {
    async query(sql, params = []) {
      if (broken) throw new Error('database away');
      if (/CREATE TABLE IF NOT EXISTS epos_till_security/.test(sql)) return [{}];
      if (/SELECT require_till_token FROM epos_till_security/.test(sql)) {
        return [required.has(params[0]) ? [{ require_till_token: 1 }] : []];
      }
      throw new Error('unexpected SQL ' + sql.slice(0, 60));
    },
  };
}

async function middleware() {
  guard._resetForTests();
  const app = express();
  app.use(express.json());
  // A generous limit, as the real routes sit behind (CodeQL js/missing-rate-limiting).
  app.use(require('express-rate-limit').rateLimit({ windowMs: 60 * 1000, limit: 10000 }));
  const seen = (req, res) => res.json({
    office: guard.tillOffice(req, req.query.office || (req.body && (req.body.office || req.body.email))),
    signed: !!req.terminal,
  });
  const pool = flagPool(new Set(['locked@venue.test']));
  app.get('/till/receipts', guard.optionalTerminal(SECRET, { pool }), seen);
  app.post('/till/orders', guard.optionalTerminal(SECRET, { pool }), seen);
  app.get('/broken', guard.optionalTerminal(SECRET, { pool: flagPool(new Set(), { broken: true }) }), seen);
  const { server, call } = await listen(app);
  try {
    let r = await call('GET', `/till/receipts?office=${OURS}`);
    assert.deepStrictEqual([r.status, r.body], [200, { office: OURS, signed: false }]);
    r = await call('POST', '/till/orders', { body: { id: 'x', email: OURS } });
    assert.deepStrictEqual([r.status, r.body], [200, { office: OURS, signed: false }]);
    ok('no token: the route answers for the venue it was told, as before');

    r = await call('GET', `/till/receipts?office=${THEIRS}`, { token: terminalToken(OURS) });
    assert.deepStrictEqual([r.status, r.body], [200, { office: OURS, signed: true }]);
    r = await call('POST', '/till/orders', { token: terminalToken(OURS), body: { id: 'x', email: THEIRS, office: THEIRS } });
    assert.deepStrictEqual(r.body, { office: OURS, signed: true });
    ok("a terminal token: the venue is the token's, whatever the call names");

    for (const bad of ['not-a-jwt', jwt.sign({ scope: 'terminal', office: OURS }, 'another-secret'),
      jwt.sign({ scope: 'terminal', office: OURS }, SECRET, { expiresIn: -10 })]) {
      r = await call('GET', `/till/receipts?office=${OURS}`, { token: bad });
      assert.strictEqual(r.status, 401);
    }
    ok('a token that does not verify is refused, not let through the open door');

    const kitchen = jwt.sign({ scope: 'kitchen', office: THEIRS }, SECRET);
    r = await call('GET', `/till/receipts?office=${OURS}`, { token: kitchen });
    assert.deepStrictEqual([r.status, r.body], [200, { office: OURS, signed: false }]);
    ok('another device\'s valid token counts as no terminal token');

    r = await call('GET', '/till/receipts?office=locked@venue.test');
    assert.strictEqual(r.status, 401);
    assert.strictEqual(r.body.needs_terminal_token, true);
    r = await call('POST', '/till/orders', { body: { id: 'x', email: 'locked@venue.test' } });
    assert.strictEqual(r.status, 401);
    r = await call('GET', '/till/receipts?office=locked@venue.test', { token: terminalToken('locked@venue.test') });
    assert.deepStrictEqual([r.status, r.body], [200, { office: 'locked@venue.test', signed: true }]);
    ok('"require till token" on: unsigned calls refused, signed ones answered');

    r = await call('GET', `/broken?office=${OURS}`);
    assert.strictEqual(r.status, 200);
    ok('a switch that cannot be read never stops a venue selling');
  } finally {
    server.close();
  }
}

async function helpers() {
  // Receipts: every column the till and the back office read, never the PIN.
  assert.ok(!guard.RECEIPT_ORDER_COLUMNS.includes('clerk_pin'));
  for (const c of ['id', 'total_minor', 'tax_minor', 'discount_minor', 'closed_at', 'table_number',
    'customer_name', 'voucher_code', 'voucher_minor', 'service_minor', 'points_earned',
    'points_redeemed', 'points_balance', 'clerk_name', 'order_note', 'notes', 'covers',
    'subtotal_minor', 'email']) {
    assert.ok(guard.RECEIPT_ORDER_COLUMNS.includes(c), `a receipt lost ${c}`);
  }
  // And every one of them is a column src/sales.js writes, so it exists.
  const sales = fs.readFileSync(path.join(__dirname, '..', 'src', 'sales.js'), 'utf8');
  const insert = sales.slice(sales.indexOf('INSERT IGNORE INTO epos_orders'), sales.indexOf('VALUES', sales.indexOf('INSERT IGNORE INTO epos_orders')));
  for (const c of guard.RECEIPT_ORDER_COLUMNS) {
    if (c === 'created_at') continue; // schema.sql's own default
    assert.ok(new RegExp(`\\b${c}\\b`).test(insert), `${c} is not a column sales.js writes`);
  }
  ok('a receipt names its columns: all the views read, and not clerk_pin');

  // Customer ids.
  const customers = { query: async (_sql, [id]) => [[{ 'c-ours': { email_key: OURS }, 'c-theirs': { email_key: THEIRS } }[id]].filter(Boolean)] };
  assert.strictEqual(await guard.customerIdProblem(customers, OURS, null), null);
  assert.strictEqual(await guard.customerIdProblem(customers, OURS, 'c-new'), null);
  assert.strictEqual(await guard.customerIdProblem(customers, OURS, 'c-ours'), null);
  assert.strictEqual((await guard.customerIdProblem(customers, OURS, 'c-theirs')).status, 409);
  ok("a till customer id of another venue is refused, never renamed");

  // Refunds.
  const ORDER = '11111111-2222-4333-8444-555555555555';
  const refunds = (order, { tips = 0, refunded = 0 } = {}) => {
    const asked = [];
    return {
      asked,
      async query(sql, params) {
        asked.push({ sql, params });
        if (/FROM epos_orders WHERE id = \?/.test(sql)) return [order ? [order] : []];
        if (/FROM epos_payments/.test(sql)) return [[{ tips }]];
        if (/FROM epos_till_events/.test(sql)) return [[{ refunded }]];
        throw new Error('unexpected SQL');
      },
    };
  };
  const ours = { id: ORDER, email: OURS, total_minor: 1000, gratuity_minor: 0, service_minor: 0 };
  const ev = (extra) => ({ id: 'ev-1', kind: 'refund', amount_minor: 400, order_id: ORDER, ...extra });

  assert.strictEqual(await guard.refundEventProblem(refunds(ours), OURS, ev()), null);
  assert.strictEqual(await guard.refundEventProblem(refunds(ours), OURS, { ...ev(), kind: 'no_sale' }), null);
  assert.strictEqual(await guard.refundEventProblem(refunds(ours), OURS, ev({ order_id: null })), null);
  ok('a refund within its receipt, and events that are not refunds, are taken as before');

  const other = await guard.refundEventProblem(refunds({ ...ours, email: THEIRS }), OURS, ev());
  assert.strictEqual(other.status, 409);
  ok("a refund against another venue's receipt is refused (409: the outbox lets it go)");

  assert.strictEqual(await guard.refundEventProblem(refunds(null), OURS, ev()), null);
  ok('a refund whose sale is not here yet is kept: it marks no receipt refunded');

  assert.strictEqual((await guard.refundEventProblem(refunds(ours), OURS, ev({ amount_minor: 1001 }))).status, 409);
  assert.strictEqual((await guard.refundEventProblem(refunds(ours, { refunded: 700 }), OURS, ev())).status, 409);
  assert.strictEqual(await guard.refundEventProblem(refunds(ours, { refunded: 600 }), OURS, ev()), null);
  assert.strictEqual(await guard.refundEventProblem(refunds(ours, { tips: 200 }), OURS, ev({ amount_minor: 1200 })), null);
  assert.strictEqual(await guard.refundEventProblem(refunds({ ...ours, gratuity_minor: 150 }), OURS, ev({ amount_minor: -1150 })), null);
  ok('more than is left (after every other refund) is refused; gratuity and tips count as left');

  const legacy = refunds(ours, { refunded: 900 });
  const r = await guard.refundEventProblem(legacy, OURS, ev({ order_id: null, note: `Receipt ${ORDER} line 2` }));
  assert.strictEqual(r.status, 409);
  const counted = legacy.asked.find((q) => /epos_till_events/.test(q.sql));
  assert.ok(counted.params.includes('ev-1'), 'a retry of the same refund must not count itself');
  ok('an older till\'s "Receipt <id>" note is checked too, and a retry does not count itself');

  // Go tickets.
  assert.strictEqual(guard.goTicketProblem({}, { source: 'go' }).status, 401);
  assert.strictEqual(guard.goTicketProblem({ terminal: {} }, { source: 'go' }), null);
  assert.strictEqual(guard.goTicketProblem({}, { source: undefined }), null);
  ok("only a signed call may send a Go ticket for a till's printer");
}

async function kitchenRoute() {
  guard._resetForTests();
  const asked = [];
  const pool = {
    async query(sql, params) {
      asked.push({ sql, params });
      if (/epos_till_security/.test(sql)) return /CREATE/.test(sql) ? [{}] : [[]];
      return [[]];
    },
  };
  pool.execute = pool.query;
  const { tillKitchenRoutes } = require('../src/kitchen');
  const app = express();
  app.use(express.json());
  app.use(tillKitchenRoutes({ pool, broadcast: () => {}, secret: SECRET }));
  const { server, call } = await listen(app);
  try {
    let r = await call('POST', '/till/kitchen/tickets', { body: { id: 't1', office: OURS, lines: [] } });
    assert.deepStrictEqual([r.status, r.body.status], [202, 'empty']);
    ok('kitchen: an unsigned EPOS ticket is taken as before');

    r = await call('POST', '/till/kitchen/tickets', { body: { id: 't2', office: OURS, source: 'go', lines: [{ name: 'Steak', stations: 'kitchen' }] } });
    assert.strictEqual(r.status, 401);
    ok("kitchen: an unsigned ticket claiming to be Go's is refused");

    r = await call('POST', '/till/kitchen/tickets', { token: terminalToken(OURS), body: { id: 't3', office: THEIRS, source: 'go', lines: [] } });
    assert.deepStrictEqual([r.status, r.body.status], [202, 'empty']);
    assert.ok(asked.every((q) => !(q.params || []).includes(THEIRS)), "the body's office reached the database");
    r = await call('POST', '/till/kitchen/tickets', { token: 'rubbish', body: { id: 't4', office: OURS, lines: [] } });
    assert.strictEqual(r.status, 401);
    ok("kitchen: a Go ticket with its token is taken for the token's venue; a bad token is refused");
  } finally {
    server.close();
  }
}

function wiring() {
  const server = fs.readFileSync(path.join(__dirname, '..', 'src', 'server.js'), 'utf8');
  const routes = [
    "app.post('/till/events', tillToken",
    "app.post('/till/wastage', tillToken",
    "app.get('/till/receipts', tillToken",
    "app.get('/till/receipts/:id', tillToken",
    "app.get('/till/customers', tillToken",
    "app.post('/till/customers', tillToken",
    "app.post('/till/voids', tillToken",
    "app.post(['/till/orders', '/orders'], tillToken",
    "app.get('/reports/end-of-day', tillToken",
  ];
  for (const r of routes) assert.ok(server.includes(r), `not on the terminal token: ${r}`);
  const bodyOf = (start) => {
    const at = server.indexOf(start);
    return server.slice(at, server.indexOf('\n});', at));
  };
  assert.ok(!/SELECT \* FROM epos_orders/.test(bodyOf("app.get('/till/receipts/:id'")), 'the till receipt is SELECT * again');
  const add = bodyOf("app.post('/till/customers'");
  assert.match(add, /if \(!req\.terminal\) c\.card_number = null/);
  assert.match(add, /customerIdProblem/);
  assert.match(add, /ON DUPLICATE KEY UPDATE name = IF\(email_key = VALUES\(email_key\), VALUES\(name\), name\)/);
  assert.match(bodyOf("app.post('/till/events'"), /refundEventProblem/);
  for (const r of ["app.post('/till/events'", "app.post('/till/wastage'", "app.post('/till/voids'", "app.post(['/till/orders'"]) {
    assert.match(bodyOf(r), /req\.terminal\)?\s*[{(]?[\s\S]{0,40}req\.office/, `${r} does not take the token's office`);
  }
  ok('server.js: every open till route takes the token, and the limits are in place');

  const bo = fs.readFileSync(path.join(__dirname, '..', 'src', 'backoffice.js'), 'utf8');
  const voids = bo.slice(bo.indexOf("router.get('/voids'"), bo.indexOf("router.get('/voids'") + 800);
  assert.ok(!/COALESCE\(c\.clark_name, v\.clerk_pin/.test(voids), 'the void log shows a raw PIN again');
  const receipt = bo.slice(bo.indexOf('async function receipt(req)'), bo.indexOf('async function receipt(req)') + 600);
  assert.ok(!/SELECT \* FROM epos_orders/.test(receipt), 'the back-office receipt is SELECT * again');
  ok('backoffice.js: the void log and the receipt carry no clerk PIN');
}

(async () => {
  console.log('Till routes: the terminal token, and what an unsigned call may do\n');
  await middleware();
  await helpers();
  await kitchenRoute();
  wiring();
  console.log(`\ntill-guard: ${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
