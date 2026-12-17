/**
 * The new back office at /v2/ (2026-12-09), without a browser:
 *   - every page in the classic menu has exactly one place in the new one
 *     (owner: "not removing any features");
 *   - the /v2 page is the classic page plus v2.css and v2.js;
 *   - the server's /v2 route catches the pages and not the files;
 *   - feedback is checked, stored and exported safely.
 */
const assert = require('assert');
const fs = require('fs');
const http = require('http');
const path = require('path');
const vm = require('vm');
const express = require('express');
const jwt = require('jsonwebtoken');

const { toV2, SPLASH } = require('../src/v2_shell');
const { feedbackRoutes, csvCell } = require('../src/feedback');

const PUBLIC = path.join(__dirname, '..', 'public');
let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

function loadV2() {
  const sandbox = {
    window: { fetch: async () => ({}) },
    document: { addEventListener() {}, getElementById() { return null; }, querySelector() { return null; } },
    location: { search: '', pathname: '/v2/' },
    localStorage: { setItem() {}, getItem() { return null; } },
    sessionStorage: { setItem() {}, getItem() { return null; } },
    setTimeout, clearTimeout, console,
  };
  sandbox.window.window = sandbox.window;
  vm.createContext(sandbox);
  vm.runInContext(fs.readFileSync(path.join(PUBLIC, 'v2.js'), 'utf8'), sandbox);
  const { GROUPS, TABS, QUICK_JOBS } = sandbox.window.VESOPA_V2;
  return JSON.parse(JSON.stringify({ GROUPS, TABS, QUICK_JOBS })); // out of the sandbox's realm
}

async function main() {
  console.log('Back office v2 (/v2/): structure\n');
  const html = fs.readFileSync(path.join(PUBLIC, 'index.html'), 'utf8');
  const nav = html.slice(html.indexOf('<nav>'), html.indexOf('</nav>'));
  const classic = [...nav.matchAll(/data-view="([a-z0-9_]+)"/g)].map((m) => m[1]);
  const v2 = loadV2();
  const placed = v2.GROUPS.flatMap((g) => g.sections.flatMap((s) => s.views));

  const twice = placed.filter((v, i) => placed.indexOf(v) !== i);
  assert.deepStrictEqual(twice, [], `placed twice: ${twice}`);
  const missing = classic.filter((v) => !placed.includes(v));
  assert.deepStrictEqual(missing, [], `pages with no place in /v2/: ${missing}`);
  const unknown = placed.filter((v) => !classic.includes(v));
  assert.deepStrictEqual(unknown, [], `pages in /v2/ that do not exist: ${unknown}`);
  for (const v of classic) assert.ok(html.includes(`<section id="view-${v}"`), `no section for ${v}`);
  ok(`all ${classic.length} pages of the classic menu have one place in the new menu`);

  assert.strictEqual(v2.GROUPS.length, 11);
  for (const [, view] of v2.QUICK_JOBS) assert.ok(classic.includes(view), view);
  for (const view of Object.keys(v2.TABS)) assert.ok(classic.includes(view), view);
  ok('eleven areas; quick jobs and tabbed pages are real pages');

  const page = toV2(html);
  assert.ok(page.includes('<html data-shell="v2"'));
  assert.ok(page.includes('<link rel="stylesheet" href="/v2.css" />'));
  assert.ok(page.indexOf('/v2.js') > 0 && page.indexOf('/v2.js') < page.indexOf('<script src="/app.js">'));
  const back = page
    .replace(' data-shell="v2"', '')
    .replace(SPLASH, '')
    .replace('    <link rel="stylesheet" href="/v2.css" />\n', '')
    .replace('    <link rel="stylesheet" href="/v2-narrow.css" />\n', '')
    .replace('<script src="/v2.js"></script>\n    ', '')
    .replace('href="/manifest-v2.webmanifest"', 'href="/manifest.webmanifest"')
    .replace('<link rel="apple-touch-icon" sizes="180x180" href="/assets/v2/icon-180.png" />\n'
      + '    <meta name="apple-mobile-web-app-capable" content="yes" />\n'
      + '    <meta name="mobile-web-app-capable" content="yes" />\n'
      + '    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent" />',
    '<link rel="apple-touch-icon" href="/assets/favicon.png" />');
  assert.ok(page.includes('href="/manifest-v2.webmanifest"'), 'its own app manifest');
  assert.ok(page.includes('href="/assets/v2/icon-180.png"') && page.includes('apple-mobile-web-app-capable'), 'an iPhone Home Screen app');
  assert.strictEqual(back, html);
  assert.ok(page.includes('id="v2-splash-css"'), 'the opening splash');
  ok('the /v2 page is the classic page plus v2.css, v2.js, its own app manifest, Home Screen tags and the opening, nothing else changed');

  const server = fs.readFileSync(path.join(__dirname, '..', 'src', 'server.js'), 'utf8');
  const m = server.match(/app\.get\((\/\^\\\/v2[^,]+), sendShellV2\)/);
  assert.ok(m, 'the /v2 route');
  const route = eval(m[1]); // eslint-disable-line no-eval
  for (const p of ['/v2', '/v2/', '/v2/products', '/v2/stock/orders', '/v2/idle-screen']) assert.ok(route.test(p), p);
  for (const p of ['/v2.js', '/v2.css', '/v2x', '/products', '/api/v2']) assert.ok(!route.test(p), p);
  assert.ok(server.indexOf('sendShellV2);') < server.indexOf('(?!(?:api|till|orders'), 'the /v2 route comes before the catch-all');
  ok('the server answers /v2 and its pages, not v2.js or v2.css');

  const app = fs.readFileSync(path.join(PUBLIC, 'app.js'), 'utf8');
  assert.ok(/feedback: '\/feedback'/.test(app) && /feedback: loadFeedback/.test(app));
  ok('Administration > Feedback has its address and loader');

  // Feedback
  assert.strictEqual(csvCell('=HYPERLINK("x")'), '"\'=HYPERLINK(""x"")"');
  assert.strictEqual(csvCell('plain'), 'plain');
  const rows = [];
  const pool = {
    async query(sql, args) {
      if (/CREATE TABLE/.test(sql)) return [[]];
      if (/FROM offices/.test(sql)) return [[{ contact_email: 'v@x.test', name: 'Test Venue' }]];
      if (/INSERT INTO bo_feedback/.test(sql)) { rows.push(args); return [{}]; }
      if (/GROUP BY view/.test(sql)) return [[]];
      return [rows.map((a, i) => ({ id: i + 1, office: a[0], view: a[4], rating: a[6], comment: a[7], created_at: new Date() }))];
    },
  };
  const web = express();
  web.use(express.json());
  web.use('/api', feedbackRoutes({ pool, secret: 's' }));
  const srv = await new Promise((r) => { const s = web.listen(0, '127.0.0.1', () => r(s)); });
  const port = srv.address().port;
  const call = (method, p, token, body) => new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port, method, path: `/api${p}`, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) } },
      (res) => { let d = ''; res.on('data', (c) => (d += c)); res.on('end', () => resolve({ code: res.statusCode, body: d })); });
    req.on('error', reject);
    req.end(body ? JSON.stringify(body) : undefined);
  });
  const user = jwt.sign({ sub: 1, email: 'm@x.test', role: 'office', officeId: 9 }, 's');
  const admin = jwt.sign({ sub: 2, email: 'a@x.test', role: 'admin' }, 's');
  assert.strictEqual((await call('POST', '/feedback', null, { rating: 4 })).code, 401);
  assert.strictEqual((await call('POST', '/feedback', user, {})).code, 400);
  assert.strictEqual((await call('POST', '/feedback', user, { view: 'bad view!', rating: 3 })).code, 400);
  assert.strictEqual((await call('POST', '/feedback', user, { view: 'idle', rating: 9 })).code, 400);
  assert.strictEqual((await call('POST', '/feedback', user, { view: 'idle', rating: 4, comment: 'Tabs are better', trigger: 'saved' })).code, 201);
  assert.strictEqual(rows.length, 1);
  assert.deepStrictEqual([rows[0][0], rows[0][1], rows[0][4], rows[0][5], rows[0][6], rows[0][7]], ['v@x.test', 'Test Venue', 'idle', 'saved', 4, 'Tabs are better']);
  ok('feedback needs a sign-in and a rating or comment, and is kept with its venue and page');
  assert.strictEqual((await call('GET', '/admin/feedback', user)).code, 403);
  const list = await call('GET', '/admin/feedback', admin);
  assert.strictEqual(list.code, 200);
  assert.strictEqual(JSON.parse(list.body).rows.length, 1);
  const csv = await call('GET', '/admin/feedback.csv', admin);
  assert.ok(csv.body.startsWith('id,when,venue') && csv.body.includes('Tabs are better'));
  ok('only the platform admin reads it, as a list or a CSV');
  srv.close();

  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
