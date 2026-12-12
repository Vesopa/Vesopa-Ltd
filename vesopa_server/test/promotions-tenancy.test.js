/**
 * A manager can only change and delete their own venue's promotions.
 *
 * The product list of a promotion is keyed by the promotion's id alone, and
 * PUT and DELETE used to rewrite it, and PUT to read the row back, with no
 * check that the id was this office's. Found while debugging the till's
 * promotions on The Vesopa Kitchen, 2026-12-08.
 */

const assert = require('assert');
const express = require('express');
const jwt = require('jsonwebtoken');

const { commerceRoutes } = require('../src/commerce');

const SECRET = 'promotions-tenancy-secret';
const OURS = 'manager@vesopa.co.uk';

/** Promotion 5 is ours; promotion 9 belongs to the venue next door. */
function fakePool({ productCount = 2 } = {}) {
  const asked = [];
  const answer = (sql, params = []) => {
    const flat = sql.replace(/\s+/g, ' ').trim();
    asked.push({ sql: flat, params });
    if (flat.startsWith('SELECT contact_email FROM offices')) {
      return [[{ contact_email: OURS }], []];
    }
    if (flat.startsWith('SELECT id FROM epos_promotions WHERE id = ? AND office = ?')) {
      const mine = String(params[0]) === '5' && params[1] === OURS;
      return [mine ? [{ id: 5 }] : [], []];
    }
    if (flat.startsWith('SELECT * FROM epos_promotions')) {
      return [[{ id: Number(params[0]), office: OURS }], []];
    }
    if (flat.startsWith('SELECT scope FROM epos_promotions')) {
      return [[{ scope: 'product' }], []];
    }
    if (flat.startsWith('SELECT COUNT(*) AS n FROM epos_promotion_products')) {
      return [[{ n: productCount }], []];
    }
    return [{ affectedRows: 1 }, []];
  };
  return {
    asked,
    query: async (sql, params) => answer(sql, params),
    execute: async (sql, params) => answer(sql, params),
  };
}

const token = jwt.sign(
  { sub: 3, email: OURS, role: 'manager', officeId: 7 },
  SECRET
);

async function call(pool, method, path, body) {
  const app = express();
  app.use(express.json());
  app.use('/api', commerceRoutes({ pool, broadcast: () => {}, secret: SECRET }));
  app.use((err, _req, res, _next) => res.status(500).json({ error: String(err) }));
  const server = await new Promise((r) => { const s = app.listen(0, () => r(s)); });
  try {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
      method,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    return res.status;
  } finally {
    server.close();
  }
}

const touchesProducts = (pool) =>
  pool.asked.some((q) => /epos_promotion_products/.test(q.sql));

(async () => {
  let pool = fakePool();
  assert.strictEqual(await call(pool, 'PUT', '/api/promotions/9', { name: 'x', products: [1, 2] }), 404);
  assert.ok(!touchesProducts(pool), "PUT changed another venue's promotion products");

  pool = fakePool();
  assert.strictEqual(await call(pool, 'DELETE', '/api/promotions/9'), 404);
  assert.ok(!touchesProducts(pool), "DELETE removed another venue's promotion products");

  pool = fakePool();
  assert.strictEqual(await call(pool, 'PUT', '/api/promotions/5', { name: 'x', products: [1] }), 200);
  assert.ok(touchesProducts(pool), 'our own promotion could not be edited');

  pool = fakePool();
  assert.strictEqual(await call(pool, 'DELETE', '/api/promotions/5'), 204);

  // An offer on named products with none named never applies on the till, so
  // it is refused with a message the editor shows (plan phase 2, item 8).
  const writes = (p) => p.asked.some((q) => /^(INSERT|UPDATE|DELETE)/.test(q.sql));
  pool = fakePool();
  assert.strictEqual(await call(pool, 'POST', '/api/promotions', { name: 'x', scope: 'product', products: [] }), 400);
  assert.ok(!writes(pool), 'nothing saved');
  pool = fakePool();
  assert.strictEqual(await call(pool, 'POST', '/api/promotions', { name: 'x', products: [0] }), 400,
    'the editor sends 0 for an empty box; no scope reads as product');
  pool = fakePool();
  assert.strictEqual(await call(pool, 'POST', '/api/promotions', { name: 'x', scope: 'order', products: [] }), 201,
    'a whole-bill offer needs no products');
  pool = fakePool();
  assert.strictEqual(await call(pool, 'POST', '/api/promotions', { name: 'x', scope: 'product', products: [12] }), 201);
  pool = fakePool();
  assert.strictEqual(await call(pool, 'PUT', '/api/promotions/5', { name: 'x', products: [] }), 400);
  assert.ok(!writes(pool), 'nothing changed');
  pool = fakePool({ productCount: 0 });
  assert.strictEqual(await call(pool, 'PUT', '/api/promotions/5', { name: 'x' }), 400,
    'renaming an offer that has no products asks for them');
  pool = fakePool({ productCount: 3 });
  assert.strictEqual(await call(pool, 'PUT', '/api/promotions/5', { name: 'x' }), 200);
  pool = fakePool({ productCount: 0 });
  assert.strictEqual(await call(pool, 'PUT', '/api/promotions/5', { scope: 'department', scope_value: 'Food' }), 200);

  console.log('promotions-tenancy: 12 passed');
})().catch((e) => { console.error(e); process.exit(1); });
