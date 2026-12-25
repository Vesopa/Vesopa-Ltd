/**
 * The site filter every dashboard query is narrowed by (src/till_sites.js).
 */
'use strict';

const assert = require('assert');
const { siteScope, tillSitesRoutes } = require('../src/till_sites');

(async () => {
  const office = 'venue@example.com';
  const all = await siteScope(null, office, {}, 'o.');
  assert.strictEqual(all.sql, '');
  assert.deepStrictEqual(all.params, []);

  const site = await siteScope(null, office, { site: '7' }, 'o.');
  assert.match(site.sql, /o\.terminal IN \(SELECT terminal FROM bo_till_names WHERE office = \? AND site_id = \?\)/);
  assert.deepStrictEqual(site.params, [office, 7]);

  const till = await siteScope(null, office, { till: 'DESKTOP-1' }, '');
  assert.strictEqual(till.sql, ' AND terminal = ?');
  assert.deepStrictEqual(till.params, ['DESKTOP-1']);

  const none = await siteScope(null, office, { site: 'none' }, 'o.');
  assert.match(none.sql, /o\.terminal IS NULL OR o\.terminal NOT IN/);
  assert.deepStrictEqual(none.params, [office]);

  // Anything else is ignored, never interpolated.
  const odd = await siteScope(null, office, { site: "1 OR 1=1" }, 'o.');
  assert.strictEqual(odd.sql, '');

  // An iPad stored as an iPhone: Sites and the takings board say iPad, and
  // still name and choose it by what its sales are stored under.
  const stored = 'iPhone (Vesopa Go) 0B63';
  const query = async (sql) => {
    if (/FROM epos_go_devices/.test(sql)) return [[{ device_id: 'go-0b63', name: stored, platform: 'ios', form: 'tablet' }]];
    if (/FROM epos_orders/.test(sql) && /GROUP BY terminal/.test(sql)) {
      return [[{ terminal: stored, sales: 3, gross_minor: 900, sales_30d: 3 }, { terminal: 'BAR-PC', sales: 1, gross_minor: 100, sales_30d: 1 }]];
    }
    return [[]];
  };
  const app = require('express')();
  app.use(tillSitesRoutes({ pool: { query, execute: query, escape: (s) => `'${s}'` }, broadcast: () => {}, secret: 'x' }));
  const server = app.listen(0);
  const session = require('jsonwebtoken').sign({ email: office }, 'x');
  const get = async (path) => (await fetch(`http://127.0.0.1:${server.address().port}${path}`, { headers: { Authorization: `Bearer ${session}` } })).json();
  const setup = await get('/till-sites');
  assert.deepStrictEqual(setup.tills.map((t) => [t.terminal, t.label, t.suggested]), [['BAR-PC', null, null], [stored, null, 'iPad (Vesopa Go) 0B63']]);
  const board = await get('/analytics/sites');
  assert.deepStrictEqual(board.sites[0].tills.map((t) => [t.terminal, t.label]), [[stored, 'iPad (Vesopa Go) 0B63'], ['BAR-PC', null]]);
  server.close();

  console.log('till-sites: 7 checks passed');
})().catch((e) => { console.error(e); process.exit(1); });
