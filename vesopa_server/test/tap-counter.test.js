/**
 * Vesopa Go's counter pages, server half (src/tap_counter.js), with the tables
 * kept in memory. No database needed.
 *
 * THE RULES THAT MATTER
 *
 *   1. A receipt is the back office's own PDF, refunds and all, and only ever
 *      this venue's.
 *   2. The drawer adds up as the Windows till's Z does, and a clerk who may not
 *      read the figures is shown none of them. A wrong PIN is refused.
 *   3. A float replaces the one before it and is counted as money by nothing.
 *   4. Only a manager writes a venue screen; the tills are told, and this kind
 *      of device drops its own layout of it.
 */
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const http = require('http');
const zlib = require('zlib');
const express = require('express');

const { issueTerminalToken, requireTerminal } = require('../src/auth');
const { tapRoutes } = require('../src/tap');
const { tapCounterRoutes } = require('../src/tap_counter');
const { resolveRange } = require('../src/reports');

const SECRET = 'tap-counter-test-secret';
const A = 'bar@example.com';
const B = 'other@example.com';
const SALE = '1d5f6761-aaaa-4bbb-8ccc-1234567890ab';
const CARD_SALE = '2d5f6761-aaaa-4bbb-8ccc-1234567890ab';
const MIXED_SALE = '3d5f6761-aaaa-4bbb-8ccc-1234567890ab';

// ---- the venue ----------------------------------------------------------------

/** Minutes after today's midnight, so the test never trips over the clock. */
const at = (m) => new Date(resolveRange('today').from.getTime() + m * 60000);
const yesterday = new Date(resolveRange('today').from.getTime() - 3600e3);

const clerks = [
  { id: 1, email: A, name: 'Meg', pin: '1111', grp: null },
  { id: 2, email: A, name: 'Tom', pin: '2222', grp: 5, is_manager: 0, can_x_report: 0 },
  { id: 3, email: A, name: 'Ann', pin: '3333', grp: 6, is_manager: 0, can_x_report: 1 },
  { id: 4, email: A, name: 'New', pin: null, grp: null }, // no PIN given yet
  { id: 5, email: A, name: 'Old', pin: '', grp: null },
  { id: 9, email: B, name: 'Eve', pin: '9999', grp: null },
];
const order = (id, extra) => ({
  id, email: A, terminal: 'Bar 1', closed_at: at(600), total_minor: 1000, tax_minor: 167, subtotal_minor: 1000,
  discount_minor: 0, covers: 2, table_number: 4, clerk_name: 'Meg', gratuity_minor: 0, service_minor: 0, ...extra,
});
const orders = [
  order(SALE),
  order(CARD_SALE, { terminal: 'Bar 2' }),
  order(MIXED_SALE),
  order('4d5f6761-aaaa-4bbb-8ccc-1234567890ab', { email: B, total_minor: 99900 }),
  order('5d5f6761-aaaa-4bbb-8ccc-1234567890ab', { closed_at: yesterday, total_minor: 7700 }),
];
const lines = [{ name: 'Burger', quantity: 2, unit_price_minor: 500, tax_percentage: 20, is_modifier: 0 }];
const pay = (order_id, method, amount_minor, extra = {}) => ({ order_id, method, amount_minor, applied_minor: null, cashback_minor: 0, taken_at: at(600), reference: null, ...extra });
const payments = [
  pay(SALE, 'cash', 2000, { applied_minor: 1000 }), // a £20 note for £10
  pay(CARD_SALE, 'card', 1000, { reference: 'pi_card', cashback_minor: 300 }),
  pay(MIXED_SALE, 'cash', 400),
  pay(MIXED_SALE, 'card', 600, { reference: 'pi_mixed' }),
  pay(orders[3].id, 'cash', 99900),
  pay(orders[4].id, 'cash', 7700),
];
let events = [];
const ev = (id, kind, amount_minor, m, extra = {}) => ({
  id, office: A, kind, amount_minor, note: null, reason: null, staff_name: 'Meg', terminal: 'Bar 1', order_id: null,
  line_nos: null, at: at(m), created_at: at(m), ...extra,
});
let cardRefunds = [];
let wastage = [];
let goDevices = [];
let screens = [];
let layouts = new Map();
let written = [];
let goOptions = {};
/** Tables and columns this server does not have: [words in the SQL, error code]. */
let lacks = [];

const scoped = (s, args, a) => {
  // The one-device filter is the last parameter when there is one.
  if (s.includes(`${a}.terminal = ?`)) return (r) => r.terminal === args[args.length - 1];
  return () => true;
};
const within = (d, from, to) => {
  const t = (x) => new Date(String(x).replace(' ', 'T')).getTime();
  return d.getTime() >= t(from) && d.getTime() <= t(to);
};

async function query(sql, args = []) {
  const s = sql.replace(/\s+/g, ' ').trim();
  for (const [words, code] of lacks) if (s.includes(words)) throw Object.assign(new Error(code), { code });
  if (s.startsWith('CREATE TABLE')) return [{}];
  if (s.includes('FROM bo_clarks')) {
    const c = clerks.find((x) => x.id === args[0] && x.email === args[1]);
    return [c ? [{ ...c }] : []];
  }
  if (s.startsWith('SELECT options FROM epos_go_options')) return [[{ options: JSON.stringify(goOptions) }]];
  if (s.startsWith('SELECT name FROM offices')) return [[{ name: args[0] === A ? 'The Test Bar' : 'Another Bar' }]];
  if (s.startsWith('SELECT * FROM epos_branding')) return [[]];
  if (s.startsWith('SELECT id, total_minor, closed_at FROM epos_orders')) return [orders.filter((o) => o.email === args[0] && args[1].includes(o.id))];
  if (/^SELECT id, email.* FROM epos_orders WHERE id = \? AND email = \?$/.test(s)) return [orders.filter((o) => o.id === args[0] && o.email === args[1])];
  if (s.includes('FROM epos_order_lines')) return [lines];
  if (s.startsWith('SELECT pay.order_id, COALESCE(SUM')) {
    return [args[1].map((id) => ({
      order_id: id,
      cash_minor: payments.filter((p) => p.order_id === id && p.method === 'cash').reduce((t, p) => t + (p.applied_minor ?? p.amount_minor), 0),
    }))];
  }
  if (s.startsWith('SELECT COALESCE(SUM(CASE WHEN pay.method')) {
    const mine = scoped(s, args, 'o');
    const ids = new Map(orders.filter((o) => o.email === args[0] && within(o.closed_at, args[1], args[2]) && mine(o)).map((o) => [o.id, o]));
    const rows = payments.filter((p) => ids.has(p.order_id));
    return [[{
      cash_minor: rows.filter((p) => p.method === 'cash').reduce((t, p) => t + (p.applied_minor ?? p.amount_minor), 0),
      cashback_minor: rows.reduce((t, p) => t + p.cashback_minor, 0),
    }]];
  }
  if (s.startsWith('SELECT p.order_id, p.method, p.reference')) return [payments.filter((p) => args[1].includes(p.order_id))];
  if (s.includes('FROM epos_payments WHERE order_id = ?')) return [payments.filter((p) => p.order_id === args[0])];
  if (s.includes("FROM epos_till_events WHERE office = ? AND kind = 'refund'")) {
    return [events.filter((e) => e.office === args[0] && e.kind === 'refund' && args[1].includes(e.order_id)).sort((x, y) => x.at - y.at)];
  }
  if (s.includes('FROM epos_till_events e')) {
    const mine = scoped(s, args, 'e');
    return [events.filter((e) => e.office === args[0] && within(e.at, args[1], args[2]) && mine(e)).sort((x, y) => y.at - x.at)];
  }
  if (s.includes('FROM epos_go_devices')) return [goDevices.filter((d) => d.office === args[0])];
  if (s.includes('FROM epos_card_transactions')) return [cardRefunds.filter((c) => c.office === args[0])];
  if (s.includes('FROM epos_gift_card_txns')) return [[]];
  if (s.includes('FROM bo_stock_docs')) {
    const mine = scoped(s, args, 'd');
    return [wastage.filter((w) => w.office === args[0] && within(w.at, args[1], args[2]) && mine(w))];
  }
  if (s.startsWith('SELECT * FROM epos_screens WHERE id = ? AND office = ?')) return [screens.filter((x) => x.id === args[0] && x.office === args[1])];
  if (s.startsWith('DELETE FROM epos_screen_buttons')) { written = []; return [{}]; }
  if (s.startsWith('INSERT INTO epos_screen_buttons')) {
    // By the columns' own names, so a value put under the wrong one is seen.
    const columns = s.match(/\(([^)]*)\) VALUES/)[1].split(',').map((c) => c.trim());
    written.push({ id: written.length + 1, ...Object.fromEntries(columns.map((c, i) => [c, args[i]])) });
    return [{ affectedRows: 1 }];
  }
  if (s.startsWith('SELECT * FROM epos_screen_buttons')) return [written];
  if (s.startsWith('INSERT INTO epos_go_layouts')) { layouts.set(`${args[0]}|${args[1]}|${args[2]}`, args[3]); return [{}]; }
  throw new Error(`The test does not know: ${s.slice(0, 160)}`);
}
const pool = {
  query,
  execute: query,
  getConnection: async () => ({
    query, execute: query, beginTransaction: async () => {}, commit: async () => {}, rollback: async () => {}, release() {},
  }),
};

// ---- the server ----------------------------------------------------------------

const app = express();
app.use(tapRoutes({ pool, secret: SECRET, verifyIdToken: async () => ({}), signInDevice: async () => ({}) }));
app.use((err, _req, res, _next) => { console.error('route error:', err); res.status(500).json({ error: String(err) }); });

const tokenFor = (office) => issueTerminalToken({ officeEmail: office, officeId: 1, email: office }, SECRET);
const TOKEN = tokenFor(A);

let base;
function call(method, url, { body, token = TOKEN, on = base } = {}) {
  return new Promise((resolve, reject) => {
    const data = body === undefined ? null : JSON.stringify(body);
    const u = new URL(on + url);
    const req = http.request({
      host: u.hostname, port: u.port, path: u.pathname + u.search, method,
      headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(data ? { 'content-type': 'application/json', 'content-length': Buffer.byteLength(data) } : {}) },
    }, (res) => {
      const parts = [];
      res.on('data', (c) => parts.push(c));
      res.on('end', () => {
        const raw = Buffer.concat(parts);
        let json = null;
        try { json = JSON.parse(raw.toString('utf8')); } catch { /* a PDF */ }
        resolve({ status: res.statusCode, headers: res.headers, raw, body: json });
      });
    });
    req.on('error', reject);
    req.end(data || undefined);
  });
}

/** The words in a PDF from pdfkit, as receipt-pdf.test.js reads them. */
function pdfText(buf) {
  const raw = buf.toString('latin1');
  let out = '';
  for (const m of raw.matchAll(/stream\r?\n/g)) {
    const start = m.index + m[0].length;
    let body = Buffer.from(raw.slice(start, raw.indexOf('endstream', start)), 'latin1');
    try { body = zlib.inflateSync(body); } catch { continue; }
    for (const arr of body.toString('latin1').matchAll(/\[([^\]]*)\]\s*TJ/g)) {
      out += `${[...arr[1].matchAll(/<([0-9a-fA-F]*)>/g)].map((h) => Buffer.from(h[1], 'hex').toString('latin1')).join('')}\n`;
    }
  }
  return out;
}

let passed = 0;
async function check(name, fn) {
  try { await fn(); passed += 1; console.log(`  ok  ${name}`); } catch (e) { console.error(`  FAIL  ${name}\n`, e); process.exitCode = 1; }
}
const drawer = async (body, opts) => (await call('POST', '/api/tap/drawer', { body: { clerk_id: 1, pin: '1111', ...body }, ...opts }));

(async () => {
  console.log('Vesopa Go counter pages\n');
  const server = await new Promise((r) => { const x = app.listen(0, () => r(x)); });
  base = `http://127.0.0.1:${server.address().port}`;

  // ---- receipts ----

  await check('a receipt is the till\'s own PDF, and only a copy when asked', async () => {
    const res = await call('GET', `/api/tap/receipts/${SALE}/pdf`);
    assert.strictEqual(res.status, 200, res.raw.toString('utf8').slice(0, 200));
    assert.strictEqual(res.headers['content-type'], 'application/pdf');
    assert.strictEqual(res.headers['cache-control'], 'private, no-store');
    assert.strictEqual(res.raw.subarray(0, 4).toString(), '%PDF');
    const text = pdfText(res.raw);
    assert.match(text, /Burger/);
    assert.doesNotMatch(text, /REPRINT/i);
    const copy = await call('GET', `/api/tap/receipts/${SALE}/pdf?reprint=1`);
    assert.match(pdfText(copy.raw), /REPRINT/i);
  });

  await check('a refunded sale\'s receipt says so', async () => {
    events = [ev('r1', 'refund', 1000, 700, { order_id: SALE, note: `Receipt ${SALE} · 2 Burger` })];
    const text = pdfText((await call('GET', `/api/tap/receipts/${SALE}/pdf`)).raw);
    events = [];
    assert.match(text, /REFUND/i);
  });

  await check('another venue\'s sale, a made-up id and no token get no receipt', async () => {
    const theirs = await call('GET', `/api/tap/receipts/${orders[3].id}/pdf`);
    assert.strictEqual(theirs.status, 404);
    assert.ok(theirs.body.error);
    assert.strictEqual((await call('GET', '/api/tap/receipts/not%20an%20id/pdf')).status, 404);
    assert.strictEqual((await call('GET', `/api/tap/receipts/${SALE}/pdf`, { token: null })).status, 401);
  });

  await check('a server that keeps no refunds still draws the receipt', async () => {
    lacks = [['FROM epos_till_events', 'ER_NO_SUCH_TABLE']];
    const res = await call('GET', `/api/tap/receipts/${SALE}/pdf`);
    lacks = [];
    assert.strictEqual(res.status, 200, res.raw.toString('utf8').slice(0, 200));
    assert.match(pdfText(res.raw), /Burger/);
  });

  // ---- the drawer ----

  await check('a server without the events, stock or staff columns still answers', async () => {
    lacks = [['FROM epos_till_events', 'ER_NO_SUCH_TABLE'], ['FROM bo_stock_docs', 'ER_NO_SUCH_TABLE'], ['COALESCE(active', 'ER_BAD_FIELD_ERROR'], ['g.can_x_report', 'ER_BAD_FIELD_ERROR']];
    const res = await drawer({});
    lacks = [];
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    assert.strictEqual(res.body.cash_sales_minor, 1400);
    assert.deepStrictEqual(res.body.events, []);
  });

  await check('the drawer adds up as the till\'s Z does', async () => {
    events = [
      ev('f1', 'float', 10000, 500),
      ev('f2', 'float', 15000, 510), // counted again: replaces, never adds
      ev('f3', 'float', 5000, 505, { terminal: 'Bar 2' }),
      ev('p1', 'paid_in', 2000, 520, { reason: 'Change from the bank' }),
      ev('x1', 'expense', 1200, 530, { note: 'Window cleaner', reason: 'Windows' }),
      ev('n1', 'no_sale', 0, 540, { reason: 'Change' }),
      ev('c1', 'cashback', 500, 545),
      ev('old', 'float', 77700, 0, { at: yesterday }),
      ev('b1', 'paid_in', 88800, 520, { office: B }),
    ];
    const res = await drawer({});
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    const d = res.body;
    assert.strictEqual(d.figures, true);
    assert.strictEqual(d.since, resolveRange('today').from.toISOString());
    assert.strictEqual(d.float_minor, 20000, 'the newest float of each till');
    // £10 of the £20 note, and the £4 cash of the mixed bill; not yesterday's.
    assert.strictEqual(d.cash_sales_minor, 1400);
    assert.strictEqual(d.paid_in_minor, 2000);
    assert.strictEqual(d.paid_out_minor, 1200);
    assert.strictEqual(d.cash_refunds_minor, 0);
    assert.strictEqual(d.cashback_minor, 800);
    assert.strictEqual(d.expected_minor, 20000 + 1400 + 2000 - 1200 - 800);
    assert.strictEqual(d.can_float, true);
    assert.deepStrictEqual(d.events.map((e) => e.id), ['n1', 'x1', 'p1', 'f2', 'f3', 'f1']);
    const cleaner = d.events.find((e) => e.id === 'x1');
    assert.strictEqual(cleaner.what, 'Window cleaner');
    assert.strictEqual(cleaner.at, at(530).toISOString());
  });

  await check('an iPad set up as an iPhone is read as an iPad in the log, and its name is as it was', async () => {
    const before = events;
    goDevices = [{ office: A, device_id: 'go-1', name: 'iPhone (Vesopa Go) 0B63', platform: 'ios', form: 'tablet' }];
    events = [ev('i1', 'no_sale', 0, 541, { terminal: 'iPhone (Vesopa Go) 0B63' }), ev('i2', 'no_sale', 0, 540, { terminal: 'iPhone (Vesopa Go) 51B0' })];
    const [pad, phone] = (await drawer({})).body.events;
    events = before;
    goDevices = [];
    assert.deepStrictEqual([pad.terminal, pad.terminal_label], ['iPhone (Vesopa Go) 0B63', 'iPad (Vesopa Go) 0B63']);
    assert.strictEqual(phone.terminal, 'iPhone (Vesopa Go) 51B0');
    assert.ok(!('terminal_label' in phone), 'only where it differs');
  });

  await check('one device\'s drawer is its own', async () => {
    const d = (await drawer({ terminal: 'Bar 2' })).body;
    assert.strictEqual(d.float_minor, 5000);
    assert.strictEqual(d.cash_sales_minor, 0);
    assert.strictEqual(d.cashback_minor, 300);
    assert.strictEqual(d.expected_minor, 4700);
    assert.deepStrictEqual(d.events.map((e) => e.id), ['f3']);
  });

  await check('no float today is null, not nought', async () => {
    events = [];
    const d = (await drawer({ terminal: 'Bar 1' })).body;
    assert.strictEqual(d.float_minor, null);
    assert.strictEqual(d.expected_minor, 1400);
  });

  await check('only what went back in cash comes off the drawer', async () => {
    events = [
      ev('g1', 'refund', 700, 600, { note: 'Receipt 12 (cash)', order_id: SALE }),
      ev('g2', 'refund', 200, 601, { note: 'No receipt (machine)' }),
      ev('g3', 'refund', 50, 602, { note: 'No receipt (cash)' }),
      ev('w1', 'refund', 1000, 603, { order_id: CARD_SALE, note: `Receipt ${CARD_SALE} · 2 Burger` }), // paid by card
      ev('w2', 'refund', 1000, 604, { order_id: MIXED_SALE, note: `Receipt ${MIXED_SALE} · 2 Burger` }), // £6 card, £4 cash
      ev('w3', 'refund', 90, 605, { note: 'No receipt · Cold food' }), // the till gives these from the drawer
    ];
    cardRefunds = [{ office: A, order_id: MIXED_SALE, intent_id: 'pi_mixed', amount_minor: 600, at: at(604) }];
    const d = (await drawer({})).body;
    const cash = Object.fromEntries(d.events.map((e) => [e.id, e.cash_minor]));
    assert.deepStrictEqual(cash, { g1: 700, g2: 0, g3: 50, w1: 0, w2: 400, w3: 90 });
    assert.strictEqual(d.cash_refunds_minor, 1240);
    assert.strictEqual(d.events.find((e) => e.id === 'w2').what, 'Receipt 3D5F6761');
    cardRefunds = [];
    events = [];
  });

  await check('wastage rung on a till is in the log, with what went', async () => {
    wastage = [{ office: A, id: 'd1', notes: 'Spilled', staff_name: 'Tom', terminal: 'Bar 1', at: at(610), product_name: 'Carling', quantity: 2, unit_cost_minor: 164, reason: 'Spilled' }];
    const d = (await drawer({})).body;
    assert.deepStrictEqual(d.events, [{
      id: 'd1', kind: 'wastage', amount_minor: 328, reason: 'Spilled', staff_name: 'Tom', terminal: 'Bar 1', at: at(610).toISOString(), what: '2 × Carling',
    }]);
    assert.strictEqual(d.expected_minor, 1400 - 300, 'wastage is stock, not cash');
    // A whole fridge thrown out is one line in the log, not a page of it.
    wastage = Array.from({ length: 40 }, (_, i) => ({ office: A, id: 'd2', notes: null, staff_name: 'Tom', terminal: 'Bar 1', at: at(620), product_name: `Yoghurt ${i}`, quantity: 1, unit_cost_minor: 10, reason: null }));
    const [fridge] = (await drawer({})).body.events;
    assert.strictEqual(fridge.what, '1 × Yoghurt 0, 1 × Yoghurt 1, 1 × Yoghurt 2 +37');
    assert.strictEqual(fridge.amount_minor, 400);
    wastage = [];
  });

  await check('the log stops at 100, and the figures do not', async () => {
    events = Array.from({ length: 130 }, (_, i) => ev(`m${i}`, 'paid_in', 100, 100 + i));
    const d = (await drawer({})).body;
    assert.strictEqual(d.events.length, 100);
    assert.strictEqual(d.events[0].id, 'm129');
    assert.strictEqual(d.paid_in_minor, 13000);
    events = [];
  });

  await check('a clerk who may not read the figures counts blind', async () => {
    events = [ev('p1', 'paid_in', 2000, 520)];
    const res = await drawer({ clerk_id: 2, pin: '2222' });
    assert.strictEqual(res.status, 200);
    assert.deepStrictEqual(Object.keys(res.body).sort(), ['can_float', 'events', 'figures', 'since']);
    assert.strictEqual(res.body.figures, false);
    assert.strictEqual(res.body.events[0].amount_minor, 2000);
    // The X report permission is enough, and so is the venue's own option.
    assert.strictEqual((await drawer({ clerk_id: 3, pin: '3333' })).body.figures, true);
    goOptions = { reports_clerks: true };
    assert.strictEqual((await drawer({ clerk_id: 2, pin: '2222' })).body.figures, true);
    goOptions = {};
    events = [];
  });

  await check('a wrong PIN, another venue\'s clerk and no token are refused', async () => {
    assert.strictEqual((await drawer({ pin: '0000' })).status, 403);
    assert.strictEqual((await drawer({ clerk_id: 2, pin: '1111' })).status, 403);
    assert.strictEqual((await drawer({ clerk_id: 9, pin: '9999' })).status, 403);
    assert.strictEqual((await drawer({}, { token: null })).status, 401);
    // Somebody with no PIN is not let in by sending none, nor by the word null.
    for (const clerk_id of [4, 5]) {
      for (const pin of ['null', '', undefined, null]) assert.strictEqual((await drawer({ clerk_id, pin })).status, 403, `${clerk_id} with ${pin}`);
    }
  });

  // ---- a float on /till/events ----

  await check('the till events take a float, and no report counts one as money', async () => {
    const src = (f) => fs.readFileSync(path.join(__dirname, '..', 'src', f), 'utf8');
    assert.match(src('server.js'), /\['refund', 'no_sale', 'expense', 'cashback', 'paid_in', 'float'\]\.includes\(ev\.kind\)/);
    for (const f of fs.readdirSync(path.join(__dirname, '..', 'src')).filter((x) => x.endsWith('.js') && x !== 'tap_counter.js')) {
      for (const m of src(f).matchAll(/FROM epos_till_events[^`]*`/g)) {
        // The Financial Summary's grid reads every kind, then picks three by name.
        if (f === 'report_builders_sales.js' && !/kind = /.test(m[0])) continue;
        assert.match(m[0], /kind\s*(=|IN)/, `${f} reads the till events without saying which kind`);
        assert.doesNotMatch(m[0], /'float'/, `${f} counts the float`);
      }
    }
    assert.doesNotMatch(src('report_builders_sales.js'), /'float'/);
  });

  // ---- the venue's screens ----

  const told = [];
  const counter = express();
  class TapError extends Error { constructor(status, message) { super(message); this.status = status; } }
  counter.use(tapCounterRoutes({
    pool, secret: SECRET, terminal: requireTerminal(SECRET), TapError, broadcast: (m, o) => told.push([m, o]),
    send: (res, e, next) => (e instanceof TapError ? res.status(e.status).json({ error: e.message }) : next(e)),
    managerOf: async (office, b) => (office === A && b.clerk_id === 1 && b.pin === '1111' ? { name: 'Meg', pin: '1111' } : null),
    reportReader: async () => ({}),
  }));
  counter.use((err, _req, res, _next) => { console.error('route error:', err); res.status(500).json({ error: String(err) }); });
  const second = await new Promise((r) => { const x = counter.listen(0, () => r(x)); });
  const on = `http://127.0.0.1:${second.address().port}`;
  const KEYS = [
    { row: 0, col: 0, kind: 'product', pluId: 101 },
    { row: 0, col: 1, kind: 'function', functionKey: 'covers', label: 'Covers' },
    { row: 0, col: 2, kind: 'page', targetScreenId: 8 },
    { row: 40, col: 0, kind: 'product', pluId: 102 }, // off the grid
  ];
  const save = (body, opts = {}) => call('PUT', `/api/tap/screens/${opts.id || 7}/buttons`, { body: { form: 'tablet', clerk_id: 1, pin: '1111', buttons: KEYS, ...body }, ...opts });
  const fresh = () => {
    screens = [{ id: 7, office: A, name: 'Drinks', surface: 'sale', grid_rows: 5, grid_cols: 6 }, { id: 70, office: B, name: 'Theirs', surface: 'sale', grid_rows: 5, grid_cols: 6 }];
    written = [{ id: 1, screen_id: 7, grid_row: 0, grid_col: 0, kind: 'product', plu_id: 55 }];
    layouts = new Map([[`${A}|tablet|7`, '[]'], [`${A}|phone|7`, '[]']]);
    told.length = 0;
  };

  await check('a manager saves the venue\'s screen, the tills are told, and this form\'s layout goes', async () => {
    fresh();
    const res = await save({}, { on });
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    assert.strictEqual(res.body.ok, true);
    assert.deepStrictEqual(res.body.buttons.map((b) => [b.row, b.col, b.kind, b.pluId ?? b.functionKey ?? b.targetScreenId]),
      [[0, 0, 'product', 101], [0, 1, 'function', 'covers'], [0, 2, 'page', 8]]);
    assert.deepStrictEqual(written.map((b) => b.office), [A, A, A]);
    assert.strictEqual(layouts.get(`${A}|tablet|7`), null, 'the iPads go back to the venue\'s screen');
    assert.strictEqual(layouts.get(`${A}|phone|7`), '[]', 'the phones keep theirs');
    assert.deepStrictEqual(told, [[{ type: 'screens', office: A }, { office: A }]]);
  });

  await check('every part of a key is kept, and comes back as it was sent', async () => {
    fresh();
    const full = {
      row: 1, col: 0, rowSpan: 2, colSpan: 3, kind: 'page', targetScreenId: 8, label: 'Wine', fill: '#112233', ink: '#FFFFFF', emoji: '\u{1F377}',
      imageUrl: '/uploads/wine.jpg', imageFit: 'contain', imageScale: 120, imageX: 10, imageY: -10, showLabel: true,
      fontFamily: 'oswald', fontSize: 20, hereFill: '#A5C715', hereBar: '#000000',
    };
    const question = { row: 0, col: 1, kind: 'modifier', modifierGroupId: 12, label: 'Mixer?' };
    const space = { row: 0, col: 4, rowSpan: 1, colSpan: 2, kind: 'blank' };
    const res = await save({ buttons: [question, space, full] }, { on });
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    const holds = (got, sent) => { for (const [k, v] of Object.entries(sent)) assert.deepStrictEqual(String(got[k]).toLowerCase(), String(v).toLowerCase(), k); };
    holds(res.body.buttons[0], question);
    holds(res.body.buttons[1], space);
    holds(res.body.buttons[2], full);
    // And sent again as it came back, nothing is lost the second time.
    const again = await save({ buttons: res.body.buttons }, { on });
    assert.deepStrictEqual(again.body.buttons.map(({ id, ...k }) => k), res.body.buttons.map(({ id, ...k }) => k));
  });

  await check('a function the tills cannot use there is said, not saved as a dead key', async () => {
    fresh();
    const res = await save({ buttons: [KEYS[0], { row: 1, col: 1, kind: 'function', functionKey: 'pay' }, { row: 1, col: 2, kind: 'function', functionKey: 'save_table', label: 'Park it' }] }, { on });
    assert.strictEqual(res.status, 400);
    assert.match(res.body.error, /pay, Park it/);
    assert.strictEqual(written[0].plu_id, 55, 'nothing is written');
    assert.strictEqual(layouts.get(`${A}|tablet|7`), '[]');
    assert.deepStrictEqual(told, []);
    // On a bar the same key is right, and one already dead does not stop a save.
    screens[0].surface = 'bottombar';
    assert.strictEqual((await save({ buttons: [{ row: 0, col: 0, kind: 'function', functionKey: 'pay' }] }, { on })).body.buttons[0].functionKey, 'pay');
    screens[0].surface = 'sale';
    assert.strictEqual((await save({ buttons: [{ row: 0, col: 0, kind: 'function', functionKey: null }] }, { on })).status, 200);
  });

  await check('a clerk, a wrong PIN and another venue\'s screen change nothing', async () => {
    fresh();
    // Through tap.js, so its own check of the manager is the one tested.
    assert.strictEqual((await save({ clerk_id: 2, pin: '2222' })).status, 403);
    assert.strictEqual((await save({ clerk_id: 3, pin: '3333' })).status, 403);
    assert.strictEqual((await save({ pin: '0000' })).status, 403);
    for (const clerk_id of [4, 5]) for (const pin of ['null', '', undefined]) assert.strictEqual((await save({ clerk_id, pin })).status, 403, `${clerk_id} with ${pin}`);
    assert.strictEqual((await save({}, { id: 70 })).status, 404);
    assert.strictEqual((await save({}, { token: null })).status, 401);
    assert.strictEqual(written[0].plu_id, 55);
    assert.strictEqual(layouts.get(`${A}|tablet|7`), '[]');
  });

  await check('a request with no keys in it does not empty the screen', async () => {
    fresh();
    assert.strictEqual((await save({ buttons: undefined })).status, 400);
    assert.strictEqual((await save({ buttons: {} })).status, 400);
    assert.strictEqual((await save({ form: 'watch' })).status, 400);
    assert.strictEqual((await save({ buttons: [null, { kind: 'product', pluId: 101 }, { row: 40, col: 0, kind: 'product', pluId: 101 }] })).status, 400);
    assert.strictEqual(written[0].plu_id, 55);
    assert.strictEqual((await save({})).status, 200);
    assert.strictEqual(written.length, 3);
  });

  await check('the server gives the route the push that tells the tills', async () => {
    const src = (f) => fs.readFileSync(path.join(__dirname, '..', 'src', f), 'utf8');
    assert.match(src('server.js'), /tapRoutes\(\{[^}]*\bbroadcast\b/, 'server.js does not pass broadcast to tapRoutes');
    assert.match(src('tap.js'), /function tapRoutes\(\{[^}]*\bbroadcast\b/, 'tap.js does not take broadcast');
    assert.match(src('tap.js'), /tapCounterRoutes\(\{[^}]*\bbroadcast\b/, 'tap.js does not hand it to tap_counter.js');
  });

  server.close();
  second.close();
  console.log(`\n${passed} passed${process.exitCode ? ', some failed' : ''}`);
})();
