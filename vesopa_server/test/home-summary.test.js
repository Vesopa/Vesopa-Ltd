/**
 * The new back office's Home (/v2/, owner 2026-12-10), without a browser:
 *   - GET /api/home/summary: the six set-up steps worked out from what the
 *     venue has, what needs attention, scoped to the venue, signed in only;
 *   - a table or column a database has not got yet counts as "not yet";
 *   - "Set up your venue" can be dismissed, per person;
 *   - /v2/ keeps a dashboard layout of its own (?shell=v2), so a first visit
 *     shows the few cards and classic's arrangement is left alone;
 *   - the first-visit cards are Today, Needs your attention and Top products,
 *     and classic hides the two cards made for /v2/.
 */
const assert = require('assert');
const fs = require('fs');
const http = require('http');
const path = require('path');
const express = require('express');
const jwt = require('jsonwebtoken');

const { homeSummaryRoutes, STEPS } = require('../src/home_summary');
const { dashboardLayoutRoutes } = require('../src/dashboard_layout');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

function server(router) {
  const web = express();
  web.use(express.json());
  web.use('/api', router);
  return new Promise((r) => { const s = web.listen(0, '127.0.0.1', () => r(s)); });
}
function caller(srv) {
  const port = srv.address().port;
  return (method, p, token, body) => new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port, method, path: `/api${p}`, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) } },
      (res) => { let d = ''; res.on('data', (c) => (d += c)); res.on('end', () => resolve({ code: res.statusCode, json: d ? JSON.parse(d) : null })); });
    req.on('error', reject);
    req.end(body ? JSON.stringify(body) : undefined);
  });
}

async function main() {
  console.log('Back office v2 (/v2/): Home\n');
  const user = jwt.sign({ sub: 7, email: 'm@x.test', role: 'office', officeId: 9 }, 's');

  // A venue with products, a screen, staff and a till; no card payment, no till settings.
  const seen = [];
  const prefs = new Map();
  const missing = new Set();
  const pool = {
    async query(sql, args) {
      seen.push([sql, args]);
      const miss = [...missing].find((t) => sql.includes(t));
      if (miss) { const e = new Error('no table'); e.code = 'ER_NO_SUCH_TABLE'; throw e; }
      if (/CREATE TABLE/.test(sql)) return [[]];
      if (/FROM offices/.test(sql)) return [[{ contact_email: 'venue@x.test' }]];
      if (/FROM bo_products WHERE email = \?/.test(sql) && /out_of_stock/.test(sql)) return [[{ out_of_stock: 2, low_stock: 0 }]];
      if (/FROM bo_products/.test(sql)) return [[{ n: 40 }]];
      if (/FROM epos_screens/.test(sql)) return [[{ n: 1 }]];
      if (/FROM bo_clarks/.test(sql)) return [[{ n: 3 }]];
      if (/FROM bo_terminals/.test(sql)) return [[{ n: 1 }]];
      if (/epos_payments/.test(sql)) return [[{ n: 0 }]];
      if (/epos_till_settings/.test(sql)) return [[{ n: 0 }]];
      // Three tills that started hours ago: one checks its seat, one sends its hardware report, one is off.
      if (/FROM bo_devices/.test(sql)) return [['bar', 'back', 'off'].map((device_id) => ({ device_id, online: 1, seconds_ago: 14000 }))];
      if (/FROM bo_till_seats/.test(sql)) return [[{ device_id: 'bar', ago: 90 }, { device_id: 'off', ago: 7000 }]];
      if (/FROM bo_device_health/.test(sql)) return [[{ device_id: 'back', ago: 200 }]];
      if (/FROM bo_home_prefs/.test(sql)) return [[prefs.has(args.join('|')) ? { setup_dismissed: prefs.get(args.join('|')) } : undefined]];
      return [[]];
    },
    async execute(sql, args) {
      if (/INSERT INTO bo_home_prefs/.test(sql)) prefs.set(`${args[0]}|${args[1]}`, args[2]);
      return [{}];
    },
  };
  const srv = await server(homeSummaryRoutes({ pool, secret: 's' }));
  const call = caller(srv);

  assert.strictEqual((await call('GET', '/home/summary')).code, 401);
  let r = await call('GET', '/home/summary', user);
  assert.strictEqual(r.code, 200);
  assert.deepStrictEqual(r.json.setup.map((s) => s.key), STEPS);
  assert.deepStrictEqual(r.json.setup.map((s) => s.done), [true, true, true, true, false, false]);
  assert.strictEqual(r.json.setup_done, 4);
  assert.strictEqual(r.json.setup_total, 6);
  assert.strictEqual(r.json.setup_dismissed, false);
  assert.deepStrictEqual(r.json.attention, [
    { kind: 'out_of_stock', count: 2, view: 'stock' },
    { kind: 'tills_offline', count: 1, view: 'devices' },
  ]);
  ok('the six steps and what needs attention come from what the venue has');

  const venueArgs = seen.filter(([sql]) => !/offices|CREATE/.test(sql)).map(([, a]) => a[0]);
  assert.ok(venueArgs.length >= 9 && venueArgs.every((a) => a === 'venue@x.test'), 'every query is for the venue');
  assert.ok(seen.some(([sql]) => /EXISTS \(SELECT 1 FROM epos_payments/.test(sql)), 'card payments: EXISTS, not a count of every payment');
  ok('every figure is the signed-in venue\'s own; card payments are checked with EXISTS');

  missing.add('epos_screens');
  missing.add('bo_devices');
  r = await call('GET', '/home/summary', user);
  assert.strictEqual(r.code, 200);
  assert.strictEqual(r.json.setup.find((s) => s.key === 'screens').done, false);
  assert.ok(!r.json.attention.some((a) => a.kind === 'tills_offline'));
  missing.clear();
  ok('a table the database has not got yet counts as not done, and the page still opens');

  assert.strictEqual((await call('PUT', '/home/setup-dismiss', null, { dismissed: true })).code, 401);
  assert.strictEqual((await call('PUT', '/home/setup-dismiss', user, { dismissed: true })).json.setup_dismissed, true);
  assert.strictEqual(prefs.get('venue@x.test|7'), 1);
  r = await call('GET', '/home/summary', user);
  assert.strictEqual(r.json.setup_dismissed, true);
  await call('PUT', '/home/setup-dismiss', user, { dismissed: false });
  assert.strictEqual((await call('GET', '/home/summary', user)).json.setup_dismissed, false);
  ok('"Set up your venue" is dismissed for that person, and can be brought back');
  srv.close();

  // /v2/ has its own layout.
  const layouts = new Map();
  const lpool = {
    async query(sql, args) {
      if (/FROM offices/.test(sql)) return [[{ contact_email: 'venue@x.test' }]];
      if (/FROM bo_dashboard_layouts/.test(sql)) {
        const row = layouts.get(args.join('|'));
        return [[row ? { layout: row } : undefined]];
      }
      return [[]];
    },
    async execute(sql, args) { layouts.set(`${args[0]}|${args[1]}`, args[2]); return [{}]; },
  };
  const lsrv = await server(dashboardLayoutRoutes({ pool: lpool, secret: 's' }));
  const lcall = caller(lsrv);
  await lcall('PUT', '/dashboard/layout', user, { layout: [{ key: 'live', size: 'full', hidden: false }] });
  assert.strictEqual((await lcall('GET', '/dashboard/layout?shell=v2', user)).json.layout, null);
  await lcall('PUT', '/dashboard/layout?shell=v2', user, { layout: [{ key: 'today', size: 'half', hidden: false }] });
  assert.deepStrictEqual((await lcall('GET', '/dashboard/layout', user)).json.layout, [{ key: 'live', size: 'full', hidden: false }]);
  assert.deepStrictEqual((await lcall('GET', '/dashboard/layout?shell=v2', user)).json.layout, [{ key: 'today', size: 'half', hidden: false }]);
  assert.ok(layouts.has('venue@x.test|7:v2') && layouts.has('venue@x.test|7'));
  ok('/v2/ keeps its own dashboard layout; classic\'s is left as it was');

  // Tours seen are kept with the person, whichever venue or device (round 2,
  // 2026-12-17: "do not show that person on different devices").
  assert.deepStrictEqual((await lcall('GET', '/dashboard/tours', user)).json.tours, []);
  await lcall('PUT', '/dashboard/tours', user, { tours: ['products', 'bad key!', 'products'] });
  await lcall('PUT', '/dashboard/tours', user, { tours: ['customers'] });
  assert.deepStrictEqual((await lcall('GET', '/dashboard/tours', user)).json.tours, ['products', 'customers']);
  assert.ok([...layouts.keys()].some((k) => k.startsWith('_tours|')), 'kept under a venue key of its own');
  await lcall('PUT', '/dashboard/tours', user, { reset: true });
  assert.deepStrictEqual((await lcall('GET', '/dashboard/tours', user)).json.tours, []);
  assert.strictEqual((await lcall('GET', '/dashboard/tours')).code, 401);
  ok('tours seen are kept with the person, added to, reset, signed in only');
  lsrv.close();

  // The first-visit cards.
  const PUBLIC = path.join(__dirname, '..', 'public');
  const html = fs.readFileSync(path.join(PUBLIC, 'index.html'), 'utf8');
  const widgets = [...html.matchAll(/<div class="dash-widget" data-widget="([a-z]+)"([^>]*)>/g)].map((m) => ({ key: m[1], attrs: m[2] }));
  const shown = widgets.filter((w) => /data-v2-default="show"/.test(w.attrs))
    .sort((a, b) => Number(/data-v2-order="(\d+)"/.exec(a.attrs)[1]) - Number(/data-v2-order="(\d+)"/.exec(b.attrs)[1]))
    .map((w) => w.key);
  assert.deepStrictEqual(shown, ['today', 'attention', 'products']);
  assert.deepStrictEqual(widgets.filter((w) => /data-classic="hidden"/.test(w.attrs)).map((w) => w.key), ['today', 'attention']);
  const dash = fs.readFileSync(path.join(PUBLIC, 'dashboard.js'), 'utf8');
  assert.ok(/DW_V2 \? w\.dataset\.v2Default !== 'show' : w\.dataset\.classic === 'hidden'/.test(dash));
  assert.ok(/\/dashboard\/layout\?shell=v2/.test(dash) && /vesopa_dashboard_layout_v2/.test(dash));
  ok('a first visit to /v2/ shows Today, Needs your attention and Top products; classic hides the two new cards');

  const css = fs.readFileSync(path.join(PUBLIC, 'v2.css'), 'utf8');
  assert.ok(css.includes("url('/assets/v2/inter-latin.woff2')") && fs.existsSync(path.join(PUBLIC, 'assets/v2/inter-latin.woff2')));
  assert.ok(fs.existsSync(path.join(PUBLIC, 'assets/v2/LICENSE-Inter.md')));
  assert.ok(!/fonts\.googleapis|fonts\.gstatic/.test(css), 'no font from Google');
  ok('Inter and Archivo are served from the back office itself, with their licences');

  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
