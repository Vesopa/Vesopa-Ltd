// The venue's language (src/venue_language.js): English by default, Welsh
// once set, anything else refused, and a database that fails reads English.
const assert = require('assert');
const { languageOf, setLanguage, clean, venueLanguageRoutes } = require('../src/venue_language');

const rows = new Map();
const pool = {
  async query(sql, args) {
    if (/^CREATE TABLE/.test(sql)) return [[]];
    if (/^SELECT language/.test(sql)) return [[rows.has(args[0]) ? { language: rows.get(args[0]) } : undefined]];
    if (/^INSERT INTO bo_venue_language/.test(sql.trim())) { rows.set(args[0], args[1]); return [{}]; }
    throw new Error('unexpected ' + sql);
  },
};

(async () => {
  assert.strictEqual(clean('CY'), 'cy');
  assert.strictEqual(clean('fr'), null);
  assert.strictEqual(await languageOf(pool, 'bar@example.com'), 'en');
  assert.strictEqual(await setLanguage(pool, 'bar@example.com', 'cy', 'manager@example.com'), 'cy');
  assert.strictEqual(await languageOf(pool, 'bar@example.com'), 'cy');
  assert.strictEqual(await languageOf(pool, 'other@example.com'), 'en');
  await assert.rejects(setLanguage(pool, 'bar@example.com', 'xx'), (e) => e.status === 400);

  // A kitchen screen, customer display or kiosk asks with its own token.
  const express = require('express');
  const as = (ok) => (req, res, next) => {
    if (req.get('authorization') !== ok) return res.status(401).json({ error: 'no' });
    req.office = 'bar@example.com';
    next();
  };
  const app = express().use(venueLanguageRoutes({
    pool, terminal: as('Bearer till'), device: as('Bearer kiosk'), guard: () => [(q, r) => r.status(403).end()], officeOf: async () => '',
  }));
  const server = await new Promise((done) => { const s = app.listen(0, () => done(s)); });
  const ask = (path, token) => fetch(`http://127.0.0.1:${server.address().port}${path}`, { headers: { authorization: token } });
  const answer = await ask('/api/device/language', 'Bearer kiosk');
  assert.strictEqual((await answer.json()).language, 'cy');
  assert.strictEqual((await ask('/api/device/language', 'Bearer nobody')).status, 401);
  assert.strictEqual((await ask('/api/tap/language', 'Bearer till')).status, 200);
  await new Promise((done) => server.close(done));

  const broken = { query: async () => { throw new Error('down'); } };
  assert.strictEqual(await languageOf(broken, 'bar@example.com'), 'en');
  console.log('venue-language: ok');
})().catch((e) => { console.error(e); process.exit(1); });
