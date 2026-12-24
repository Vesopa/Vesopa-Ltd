/**
 * A customer's last visits on the till, and the list's filter
 * (src/customer_visits.js, GET /till/customers/:id/visits).
 *
 *   - The venue is the terminal token's, as on /till/receipts/:id: another
 *     venue's customer answers nothing.
 *   - Newest first, at most 20, a few item names, extras left out, and never
 *     the clerk's PIN or how it was paid.
 *   - "Usually has" only for an item on at least half of three or more visits.
 *   - A database without the column answers an empty list, not an error.
 *
 * No database: a fake pool that reads the SQL it is given.
 */
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const express = require('express');
const jwt = require('jsonwebtoken');

const guard = require('../src/till_guard');
const V = require('../src/customer_visits');

const SECRET = 'customer-visits-secret';
const OURS = 'arms@venue.test';
const THEIRS = 'other@venue.test';

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const noColumn = (what) => Object.assign(new Error(`Unknown column '${what}'`), { code: 'ER_BAD_FIELD_ERROR' });
const token = (office = OURS) => jwt.sign({ scope: 'terminal', office, officeId: 1 }, SECRET);

/** Orders and lines as epos_orders and epos_order_lines hold them. */
function pool({ orders = [], lines = [], customerColumn = true, lineNumbers = true, broken = false } = {}) {
  const asked = [];
  return {
    asked,
    async query(sql, params = []) {
      asked.push({ sql, params });
      if (broken) throw Object.assign(new Error('gone'), { code: 'PROTOCOL_CONNECTION_LOST' });
      if (/CREATE TABLE IF NOT EXISTS epos_till_security/.test(sql)) return [{}];
      if (/FROM epos_till_security/.test(sql)) return [[]];
      if (/FROM epos_orders/.test(sql)) {
        if (!customerColumn) throw noColumn('customer_id');
        const [customer, office] = params;
        const limit = Number(/LIMIT (\d+)/.exec(sql)[1]);
        const cols = /SELECT ([\s\S]+?)\s+FROM/.exec(sql)[1].split(',').map((c) => c.trim());
        return [orders
          .filter((o) => o.customer_id === customer && o.email === office && o.closed_at)
          .sort((a, b) => b.closed_at - a.closed_at)
          .slice(0, limit)
          .map((o) => Object.fromEntries(cols.map((c) => [c, o[c]])))];
      }
      if (/FROM epos_order_lines/.test(sql)) {
        if (!lineNumbers && /line_no/.test(sql)) throw noColumn('line_no');
        const [office, ids] = params;
        assert.match(sql, /WHERE o\.email = \?/);
        const theirs = new Set(orders.filter((o) => o.email === office).map((o) => o.id));
        return [lines.filter((l) => ids.includes(l.order_id) && theirs.has(l.order_id))
          .map((l) => (lineNumbers ? l : { order_id: l.order_id, name: l.name, quantity: l.quantity }))];
      }
      throw new Error('unexpected SQL ' + sql.slice(0, 60));
    },
  };
}

const order = (id, day, over = {}) => ({
  id, email: OURS, customer_id: 'rhys', closed_at: new Date(Date.UTC(2026, 11, day, 18, 21)),
  table_number: 7, total_minor: 2460, clerk_pin: '1234', payments: 'card 4242', ...over,
});
const line = (order_id, name, quantity = 1, is_modifier = 0) => ({ order_id, name, quantity, is_modifier });

async function serve(db) {
  guard._resetForTests();
  const app = express();
  // A generous limit, as the real routes sit behind (CodeQL js/missing-rate-limiting).
  app.use(require('express-rate-limit').rateLimit({ windowMs: 60 * 1000, limit: 10000 }));
  app.get('/till/customers/:id/visits', guard.optionalTerminal(SECRET, { pool: db }), V.visitsRoute(db));
  app.use((err, _req, res, _next) => res.status(500).json({ error: err.message }));
  const server = await new Promise((resolve) => { const s = app.listen(0, '127.0.0.1', () => resolve(s)); });
  return {
    server,
    get: async (url, t) => {
      const res = await fetch(`http://127.0.0.1:${server.address().port}${url}`, { headers: t ? { Authorization: `Bearer ${t}` } : {} });
      return { status: res.status, body: await res.json() };
    },
  };
}

async function route() {
  const db = pool({
    orders: [
      order('o1', 9, { table_number: null, total_minor: 1290 }),
      order('o3', 23),
      order('o2', 17, { total_minor: 2340 }),
      order('open', 24, { closed_at: null }),
      order('else', 22, { customer_id: 'sian' }),
      order('theirs', 23, { email: THEIRS }),
    ],
    lines: [
      line('o3', 'Flat white'), line('o3', 'Oat milk', 1, 1), line('o3', 'Toastie'), line('o3', 'Flat white'), line('o3', 'Welsh cakes'),
      line('o2', 'Flat white', 2), line('o2', 'Toastie', 2),
      line('o1', 'Flat white'), line('o1', 'Welsh cakes'),
      line('theirs', 'Secret stew'),
    ],
  });
  const { server, get } = await serve(db);
  try {
    let r = await get(`/till/customers/rhys/visits?office=${THEIRS}`, token(OURS));
    assert.strictEqual(r.status, 200);
    assert.deepStrictEqual(r.body.visits.map((v) => v.id), ['o3', 'o2', 'o1']);
    ok("newest first, closed sales only, and the venue is the token's");

    assert.deepStrictEqual(r.body.visits[0], {
      id: 'o3', closed_at: '2026-12-23T18:21:00.000Z', table_number: 7, total_minor: 2460,
      items: [{ name: 'Flat white', quantity: 2 }, { name: 'Toastie', quantity: 1 }, { name: 'Welsh cakes', quantity: 1 }],
      more_items: 0,
    });
    assert.strictEqual(r.body.visits[2].table_number, null);
    ok('each visit has its table, total and items: the same item once, extras left out');

    assert.strictEqual(r.body.usual, 'Flat white');
    ok('and what they usually have');

    const text = JSON.stringify(r.body);
    assert.ok(!/1234|4242|clerk|pin/i.test(text), text);
    ok("never the clerk's PIN or the card");

    r = await get('/till/customers/rhys/visits', token(THEIRS));
    assert.deepStrictEqual(r.body.visits.map((v) => v.id), ['theirs']);
    r = await get('/till/customers/nobody/visits', token(OURS));
    assert.deepStrictEqual([r.status, r.body], [200, { visits: [], usual: null }]);
    r = await get('/till/customers/rhys/visits');
    assert.strictEqual(r.status, 400);
    r = await get('/till/customers/rhys/visits?office=' + OURS, 'not-a-token');
    assert.strictEqual(r.status, 401);
    ok('another venue sees only its own; no venue is refused, and so is a token that does not verify');
  } finally {
    server.close();
  }
}

async function limits() {
  const orders = Array.from({ length: 30 }, (_, i) => order(`m${i}`, 1, { closed_at: new Date(Date.UTC(2026, 0, 1 + i)) }));
  const lines = orders.flatMap((o) => ['A', 'B', 'C', 'D', 'E', 'F'].map((n) => line(o.id, n)));
  const { visits } = await V.visitsFor(pool({ orders, lines }), OURS, 'rhys');
  assert.strictEqual(visits.length, 20);
  assert.strictEqual(visits[0].id, 'm29');
  assert.deepStrictEqual([visits[0].items.length, visits[0].more_items], [4, 2]);
  ok('at most twenty visits, and four items named on each');
}

async function oldDatabases() {
  assert.deepStrictEqual(await V.visitsFor(pool({ customerColumn: false }), OURS, 'rhys'), { visits: [], usual: null });
  ok('no customer column yet: an empty list, not an error');

  const { visits } = await V.visitsFor(
    pool({ orders: [order('o1', 9)], lines: [line('o1', 'Flat white')], lineNumbers: false }), OURS, 'rhys');
  assert.deepStrictEqual(visits[0].items, [{ name: 'Flat white', quantity: 1 }]);
  ok('no line numbers yet: the items still show');

  await assert.rejects(V.visitsFor(pool({ broken: true }), OURS, 'rhys'), /gone/);
  ok('a database that is away is an error, not "no visits"');
}

function usual() {
  assert.strictEqual(V.usualItem([['Tea'], ['Tea']]), null, 'two visits are not a habit');
  assert.strictEqual(V.usualItem([['Tea'], ['Cake'], ['Pie']]), null, 'one in three is not half');
  assert.strictEqual(V.usualItem([['Cake'], ['Tea'], ['Pie'], ['Tea']]), 'Tea', 'half of four is');
  assert.strictEqual(V.usualItem([['Tea', 'Cake'], ['Cake', 'Tea'], []]), 'Tea', 'level: the one had last');
  assert.strictEqual(V.usualItem([['Tea', 'Tea', 'Tea'], [], []]), null, 'three on one visit count once');
  ok('"usually has": one item, on at least half of three or more visits');
}

function filters() {
  assert.strictEqual(V.showOnly(undefined), '');
  assert.strictEqual(V.showOnly("ended' OR 1=1"), '');
  assert.match(V.showOnly('ended'), /membership_expiry < CURDATE\(\)/);
  assert.match(V.showOnly('members'), /member_no IS NOT NULL/);
  assert.ok(!/member_no/.test(V.showOnly('members', { memberNo: false })), 'a database without member_no');
  assert.match(V.showOnly('no_card'), /NOT \(/);
  ok("the list's filter: three words, and nothing a caller sent reaches the SQL");
}

function wiring() {
  const server = fs.readFileSync(path.join(__dirname, '..', 'src', 'server.js'), 'utf8');
  assert.ok(server.includes("app.get('/till/customers/:id/visits', tillToken, customerVisits.visitsRoute(pool))"));
  assert.ok(server.includes('customerVisits.showOnly(req.query.show, { memberNo })'));
  ok('server.js: the route takes the terminal token, and the list its filter');
}

(async () => {
  console.log("A customer's last visits on the till\n");
  await route();
  await limits();
  await oldDatabases();
  usual();
  filters();
  wiring();
  console.log(`\ncustomer-visits: ${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
