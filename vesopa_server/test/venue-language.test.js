// The venue's language (src/venue_language.js): English by default, Welsh
// once set, anything else refused, and a database that fails reads English.
const assert = require('assert');
const { languageOf, setLanguage, clean } = require('../src/venue_language');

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
  const broken = { query: async () => { throw new Error('down'); } };
  assert.strictEqual(await languageOf(broken, 'bar@example.com'), 'en');
  console.log('venue-language: ok');
})().catch((e) => { console.error(e); process.exit(1); });
