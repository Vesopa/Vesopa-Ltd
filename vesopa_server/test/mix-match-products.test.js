/**
 * A live Mix & Match deal with no products is refused (plan phase 2, item 8):
 * it listed as active and never fired on the till. A deal that is switched
 * off may have none, so a venue can still park one.
 *
 *   node test/mix-match-products.test.js
 */
const assert = require('assert');
const express = require('express');
const jwt = require('jsonwebtoken');
const { programmingRoutes } = require('../src/programming');

const SECRET = 'mix-match-secret';
const token = jwt.sign({ sub: 3, email: 'm@venue.example', role: 'manager', officeId: 7 }, SECRET);

function fakePool({ active = 1, catalogue = [11, 12] } = {}) {
  const asked = [];
  const answer = async (sql, params = []) => {
    const flat = sql.replace(/\s+/g, ' ').trim();
    asked.push(flat);
    if (flat.startsWith('SELECT contact_email FROM offices')) return [[{ contact_email: 'm@venue.example' }]];
    if (flat.startsWith('SELECT id FROM bo_mix_match WHERE id = ?')) return [[{ id: Number(params[0]) }]];
    if (flat.startsWith('SELECT DISTINCT pluid FROM bo_products')) {
      return [params.slice(1).filter((p) => catalogue.includes(p)).map((pluid) => ({ pluid }))];
    }
    if (flat.startsWith('SELECT active FROM bo_mix_match')) return [[{ active }]];
    if (/^SELECT .*MAX\(sort_order\)/i.test(flat)) return [[{ next: 1 }]];
    return [{ affectedRows: 1, insertId: 9 }];
  };
  const conn = {
    query: answer, execute: answer,
    beginTransaction: async () => {}, commit: async () => {}, rollback: async () => {}, release() {},
  };
  return { asked, query: answer, execute: answer, getConnection: async () => conn };
}

async function call(pool, method, path, body) {
  const app = express();
  app.use(express.json());
  app.use('/api', programmingRoutes({ pool, broadcast: () => {}, secret: SECRET }));
  app.use((err, _req, res, _next) => res.status(500).json({ error: String(err) }));
  const server = await new Promise((r) => { const s = app.listen(0, () => r(s)); });
  try {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
      method,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json().catch(() => null) };
  } finally {
    server.close();
  }
}

const wrote = (pool) => pool.asked.some((q) => /^(INSERT|DELETE) /.test(q) && /bo_mix_match_products/.test(q));

(async () => {
  let pool = fakePool();
  let r = await call(pool, 'PUT', '/api/mix-match/4/products', { plu_ids: [] });
  assert.strictEqual(r.status, 400);
  assert.match(r.body.error, /at least one product/);
  assert.ok(!wrote(pool), 'the products were left as they were');

  pool = fakePool();
  r = await call(pool, 'PUT', '/api/mix-match/4/products', { plu_ids: [99] });
  assert.strictEqual(r.status, 400, 'none of them in the catalogue');
  assert.match(r.body.error, /catalogue/);

  pool = fakePool({ active: 0 });
  r = await call(pool, 'PUT', '/api/mix-match/4/products', { plu_ids: [] });
  assert.strictEqual(r.status, 200, 'a deal that is off may have none');

  pool = fakePool();
  r = await call(pool, 'PUT', '/api/mix-match/4/products', { plu_ids: [11, 99] });
  assert.strictEqual(r.status, 200);
  assert.deepStrictEqual(r.body.dropped, [99]);

  pool = fakePool();
  r = await call(pool, 'POST', '/api/mix-match', { name: 'Two for £8', trigger_qty: 2, deal_price_minor: 800, active: 1, plu_ids: [] });
  assert.strictEqual(r.status, 400, 'a new live deal sent with no products');
  pool = fakePool();
  r = await call(pool, 'POST', '/api/mix-match', { name: 'Two for £8', trigger_qty: 2, deal_price_minor: 800, active: 0, plu_ids: [] });
  assert.notStrictEqual(r.status, 400, 'switched off, it may be saved');

  console.log('mix-match-products: 6 passed');
})().catch((e) => { console.error(e); process.exit(1); });
