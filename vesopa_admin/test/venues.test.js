/**
 * Activated and not activated venues, kept apart (the owner, 2026-12-25): the
 * rule on its own, then every page that uses it, against a real MariaDB and a
 * fake back office.
 *
 * The pages are SKIPPED when no database is reachable (root, no password, 127.0.0.1).
 */
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const express = require('express');
const mysql = require('mysql2/promise');

const groups = require('../src/venue_groups');

const DB = 'vesopa_admin_venues_selftest';
const KEY = 'v'.repeat(40);
const HOUR = 3600e3;
const DAY = 24 * HOUR;
const ago = (ms) => new Date(Date.now() - ms).toISOString();

/** A venue as admin_overview.js sends it. `used`: how long ago, or null. */
const V = (id, name, used, more = {}) => ({
  id, name, email: `v${id}@pub.test`, status: 'active', plan: null, paused_at: null, pause_reason: null,
  devices: used == null ? {} : { till: { total: 1, online: used < 15 * 60e3 ? 1 : 0 } }, device_count: used == null ? 0 : 1, online: used != null && used < 15 * 60e3 ? 1 : 0,
  last_seen_at: used == null ? null : ago(used), today: { orders: 0, total_minor: 0 }, overdue: { count: 0, amount_minor: 0 }, holds: [],
  device_ever: used != null, sale_ever: false, last_used_at: used == null ? null : ago(used), recent: { orders: 0, total_minor: 0 },
  created_at: ago(100 * DAY), paying: false, paid_ever: false, trial: null, ...more,
});

test('the rule: activated, in use, not active, paused, not activated', () => {
  const now = Date.now();
  const at = (ms) => ({ device_ever: true, last_used_at: new Date(now - ms).toISOString(), status: 'active' });
  assert.strictEqual(groups.groupOf(at(0), now), 'in_use');
  assert.strictEqual(groups.groupOf(at(15 * DAY), now), 'in_use', '15 x 24 hours, to the minute');
  assert.strictEqual(groups.groupOf(at(15 * DAY + 60e3), now), 'not_active');
  assert.strictEqual(groups.groupOf({ device_ever: false, sale_ever: true, last_used_at: ago(HOUR), status: 'active' }), 'in_use', 'a sale with no device');
  assert.strictEqual(groups.groupOf({ sale_ever: true, last_used_at: null, status: 'active' }), 'not_active', 'a sale too long ago to date');
  assert.strictEqual(groups.groupOf({ ...at(0), status: 'paused' }, now), 'paused');
  assert.strictEqual(groups.groupOf({ ...at(0), status: 'archived' }, now), 'not_active');
  assert.strictEqual(groups.groupOf({ device_ever: false, sale_ever: false, status: 'active' }), 'not_activated');
  assert.strictEqual(groups.groupOf({ device_ever: false, sale_ever: false, status: 'paused' }), 'not_activated', 'paused and never started has never started');
  assert.strictEqual(groups.paysUnstarted({ status: 'active', paying: true }), true);
  assert.strictEqual(groups.paysUnstarted({ status: 'archived', paying: true }), false, 'closed: nobody to ring');
});

test('in words: when it was last used and what it is on', () => {
  const now = Date.parse('2026-12-25T10:00:00Z');
  const used = (iso) => groups.lastUsed({ device_ever: true, last_used_at: iso }, now);
  assert.deepStrictEqual(['2026-12-25T00:01:00Z', '2026-12-24T23:59:00Z', '2026-12-22T12:00:00Z', '2026-11-02T12:00:00Z', '2025-11-02T12:00:00Z', null].map(used),
    ['Used today', 'Used yesterday', '3 days ago', 'Last used 2 November', 'Last used 2 November 2025', 'More than a year ago']);
  assert.strictEqual(groups.lastUsed({ last_used_at: null }, now), 'Never used');
  assert.deepStrictEqual(['2026-12-10T10:00:00Z', '2026-12-10T09:59:00Z'].map((at) => [used(at), groups.usedLately({ last_used_at: at }, now)]),
    [['15 days ago', true], ['Last used 10 December', false]], 'the words change where the rule does');
  const plan = (v) => groups.planWords(v, now);
  assert.strictEqual(plan({ paying: true }), 'Paying');
  assert.strictEqual(plan({ trial: { ends_on: '2026-12-30', over: false } }), 'Free trial until 30 December');
  assert.strictEqual(plan({ trial: { ends_on: '2026-12-02', over: true } }), 'Trial ended 2 December');
  assert.strictEqual(plan({}), 'Nothing paid yet');
});

test('the lists: two areas never mixed, busiest first, those who pay first, a search in both', () => {
  const venues = [
    V(1, 'Slow Café', HOUR, { recent: { orders: 1, total_minor: 100 } }), V(2, 'Busy Bar', 14 * DAY, { recent: { orders: 9, total_minor: 9000 } }), V(3, 'Gone Bar', 16 * DAY),
    V(4, 'New Trial', null, { created_at: ago(DAY) }), V(5, 'Older Trial', null, { created_at: ago(9 * DAY) }), V(6, 'Pays Not Started', null, { paying: true, created_at: ago(30 * DAY), overdue: { count: 1, amount_minor: 1 } }),
    V(7, 'Owing Bar', HOUR, { overdue: { count: 2, amount_minor: 2 } }),
  ];
  const ids = (o) => groups.lists(venues, o).lists.map((l) => [l.area, l.rows.map((v) => v.id)]);
  assert.deepStrictEqual(ids({}), [['activated', [2, 1, 7]]]);
  assert.deepStrictEqual(ids({ show: 'not-active' }), [['activated', [3]]]);
  assert.deepStrictEqual(ids({ show: 'not-activated' }), [['not-activated', [6, 4, 5]]]);
  assert.deepStrictEqual(ids({ show: 'owing' }), [['activated', [7]]], 'only a search shows both');
  assert.strictEqual(groups.lists(venues, { show: 'owing' }).others, 1, 'yet an overdue invoice is never hidden');
  assert.deepStrictEqual(ids({ show: 'not-activated', only: 'owing' }), [['not-activated', [6]]]);
  assert.deepStrictEqual(['paused', 'all', 'not-activated'].map((show) => groups.lists(venues, { show }).others), [0, 0, 0]);
  assert.deepStrictEqual(ids({ stars: new Set([1]) }), [['activated', [1, 2, 7]]]);
  assert.deepStrictEqual(ids({ q: 'BAR' }), [['activated', [2, 7, 3]]]);
  assert.deepStrictEqual(ids({ q: 'cafe' }), [['activated', [1]]], 'with or without its accent');
  assert.deepStrictEqual(ids({ q: 'trial new' }), [['not-activated', [4]]]);
  assert.deepStrictEqual(ids({ q: 'v6@pub', show: 'in-use' }), [['not-activated', [6]]], 'every venue, whatever was open');
  assert.deepStrictEqual(groups.lists(venues, {}).chips.map((c) => c.n), [3, 1, 0, 1, 4, 4]);
  assert.deepStrictEqual(groups.lists(venues, {}).counts, { activated: 4, 'not-activated': 3 });
  assert.deepStrictEqual(groups.finder(venues, new Set([4])).map((v) => v.id), [4, 2, 7, 1, 3, 5, 6], 'starred, in use, not active, not activated');
});

test('the logo and the icons are the official files', { skip: !fs.existsSync(path.join(__dirname, '../../vesopa_auth/public/brand')) }, () => {
  const file = (...p) => crypto.createHash('sha256').update(fs.readFileSync(path.join(__dirname, ...p))).digest('hex');
  for (const f of ['favicon.svg', 'favicon.ico', 'icon-192.png', 'icon-512.png', 'apple-touch-icon.png', 'brand/logo-light.svg', 'brand/logo-dark.svg', 'brand/icon-maskable-192.png', 'brand/icon-maskable-512.png']) {
    assert.strictEqual(file('../public', f), file('../../vesopa_auth/public/brand', path.basename(f)), f);
  }
  for (const i of JSON.parse(fs.readFileSync(path.join(__dirname, '../public/manifest.webmanifest'), 'utf8')).icons) assert.ok(fs.existsSync(path.join(__dirname, '../public', i.src.split('?')[0])), i.src);
});

const listen = (app) => new Promise((resolve) => { const s = app.listen(0, '127.0.0.1', () => resolve(s)); });
function call(server, method, url, { cookie, form, headers } = {}) {
  return new Promise((resolve, reject) => {
    const body = form ? new URLSearchParams(form).toString() : null;
    const req = http.request({ host: '127.0.0.1', port: server.address().port, method, path: url, headers: {
      ...(cookie ? { Cookie: cookie } : {}), ...(body ? { 'Content-Type': 'application/x-www-form-urlencoded', 'Content-Length': Buffer.byteLength(body) } : {}), ...headers } },
    (res) => { let text = ''; res.on('data', (c) => { text += c; }); res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, text })); });
    req.on('error', reject);
    if (body) req.write(body);
    req.end();
  });
}

test('the pages', async (t) => {
  let root;
  try { root = await mysql.createConnection({ host: '127.0.0.1', user: 'root', password: '', multipleStatements: true }); } catch (e) { t.skip(`no database reachable (${e.code})`); return; }
  await root.query(`DROP DATABASE IF EXISTS ${DB}; CREATE DATABASE ${DB} CHARACTER SET utf8mb4; USE ${DB};`);
  await root.query(fs.readFileSync(path.join(__dirname, '..', 'schema', 'schema.sql'), 'utf8'));
  await root.end();

  const hold = { item: 'till', state: 'paused', stopped: false, graceUntil: new Date(Date.now() + HOUR).toISOString() };
  const VENUES = [
    V(1, 'In Use Inn', HOUR, { today: { orders: 2, total_minor: 1200 }, recent: { orders: 20, total_minor: 45000 } }),
    V(2, 'Asleep Arms', 20 * DAY, { holds: [hold] }), V(3, 'Asleep Owing', 30 * DAY, { overdue: { count: 1, amount_minor: 4900 } }),
    V(4, 'Paused Pub', 2 * DAY, { status: 'paused' }), V(5, 'Trial Tavern', null, { trial: { ends_on: '2030-01-05', over: false } }),
    V(6, 'Paid Parlour', null, { paying: true, paid_ever: true }), V(7, 'Shut Shop', null, { status: 'paused' }),
  ];
  let old = false; // the back office before 2026-12-25
  let slow = 0; // how long it takes to answer
  let asked = 0; // how often it was
  const added = ['device_ever', 'sale_ever', 'last_used_at', 'recent', 'created_at', 'paying', 'paid_ever', 'trial'];
  const sum = (f) => VENUES.reduce((n, v) => n + f(v), 0);
  const eposApp = express();
  eposApp.use(express.json());
  const put = [];
  eposApp.get('/api/admin/overview', (_req, _res, next) => { asked += 1; setTimeout(next, slow); }, (_req, res) => res.json({
    at: new Date().toISOString(), online_minutes: 15, ...(old ? {} : { recent_days: 15, last_sale_days: 365 }),
    totals: { venues: VENUES.length, active: 5, paused: 2, devices: sum((v) => v.device_count), online: 0, today_minor: 1200, today_orders: 2, overdue_invoices: 1, overdue_minor: 4900, holds_in_grace: 1, holds_stopped: 0 },
    venues: VENUES.map((v) => (old ? Object.fromEntries(Object.entries(v).filter(([k]) => !added.includes(k))) : v)),
  }));
  eposApp.get('/api/admin/app-versions', (_req, res) => res.json({ enabled: true, pins: [], devices: [{ office_id: 1, app: 'till', device_id: 'PC', version: '1.0.0', install: 'direct', last_seen_at: ago(HOUR) }] }));
  eposApp.get('/api/admin/fleet', (_req, res) => res.json({ updates_on: true, defaults: [], venues: [...VENUES.map((v) => ({ office_id: v.id, name: v.name, office: v.email, errors_day: 0, venue_self: false,
    devices: v.device_count ? [{ device_id: `PC-${v.id}`, kind: 'till', name: 'Bar', online: false, last_seen_at: v.last_seen_at, apps: [] }] : [] })),
  { office_id: 90, name: 'Practice Venue', office: 'practice@pub.test', errors_day: 0, devices: [] }] }));
  eposApp.get('/api/admin/offices/:id/licence-limits', (_req, res) => res.json({ limits: { till: null }, keys: [] }));
  eposApp.get('/api/admin/offices/:id/modules', (_req, res) => res.json([]));
  eposApp.get('/api/admin/licences', (_req, res) => res.json({ venues: [] }));
  eposApp.put('/api/admin/offices/:id/holds/:item', (req, res) => { put.push(Number(req.params.id)); res.json({ ok: true, hold: hold }); });
  const eposServer = await listen(eposApp);
  Object.assign(process.env, { DB_HOST: '127.0.0.1', DB_USER: 'root', DB_PASSWORD: '', DB_NAME: DB, EPOS_API: `http://127.0.0.1:${eposServer.address().port}`, EPOS_SERVICE_KEY: KEY,
    GIFT_SERVICE_KEY: '', HOSTING_SERVICE_KEY: '', SMTP_HOST: '', OWNER_EMAIL: 'info@vesopasoftware.com', RELEASES_DIR: require('os').tmpdir(), RELEASES_SECRET: 's'.repeat(40) });
  const db = require('../src/db');
  const server = await listen(require('../src/server').build());
  const signIn = async (email) => {
    const token = crypto.randomBytes(16).toString('hex');
    const csrf = crypto.randomBytes(16).toString('hex');
    await db.run('INSERT INTO adm_sessions (id, email, csrf, expires_at) VALUES (?, ?, ?, DATE_ADD(UTC_TIMESTAMP(), INTERVAL 1 HOUR))', [crypto.createHash('sha256').update(token).digest('hex'), email, csrf]);
    return { cookie: `va_sid=${token}`, csrf };
  };
  const owner = await signIn('info@vesopasoftware.com');
  await db.run("INSERT INTO adm_admins (email, role, apps, status) VALUES ('sam@vesopa.com', 'support', '*', 'active'), ('gina@vesopa.com', 'support', 'gift', 'active')");
  const sam = await signIn('sam@vesopa.com');
  const gina = await signIn('gina@vesopa.com');
  const page = async (url, who = owner) => { const r = await call(server, 'GET', url, who); assert.strictEqual(r.status, 200, `${url} ${r.text.slice(0, 200)}`); return r.text; };
  /** The names in the lists of a page, in order. */
  const listed = (html) => [...html.matchAll(/<td class="name">[\s\S]*?<a href="\/(?:venues|fleet)\/\d+">(?:<b>)?([^<]+)/g)].map((m) => m[1]);

  try {
    await t.test('Venues opens on what is in use; the not activated have a page of their own', async () => {
      const html = await page('/venues');
      assert.deepStrictEqual(listed(html), ['In Use Inn']);
      assert.match(html, /Activated <span class="count">4<\/span>/);
      assert.match(html, /Not activated <span class="count">3<\/span>/);
      assert.match(html, /£450\.00/, 'the last 15 days');
      const fresh = await page('/venues?show=not-activated');
      assert.deepStrictEqual(listed(fresh), ['Paid Parlour', 'Shut Shop', 'Trial Tavern'], 'who pays is first');
      assert.match(fresh, /Paying, not started/);
      assert.match(fresh, /Free trial until 5 January 2030/);
      assert.match(fresh, /action="\/venues\/bulk"/, 'the same tools');
      assert.match(await page('/venues/5'), /class="crumb" href="\/venues\?show=not-activated"/, 'and the way back is to it');
      assert.match(await page('/venues/1'), /class="crumb" href="\/venues"/);
    });

    await t.test('a filter never shows both: a line says how many more there are, and leads to them', async () => {
      const html = await page('/venues?show=paused');
      assert.deepStrictEqual(listed(html), ['Paused Pub', 'Asleep Arms']);
      assert.match(html, /Paused <span class="n">2<\/span>/, 'the chip counts what is on show');
      assert.match(html, /<a href="\/venues\?show=not-activated&only=paused">1 more is paused, but not activated<\/a>/);
      const those = await page('/venues?show=not-activated&only=paused');
      assert.deepStrictEqual(listed(those), ['Shut Shop']);
      assert.match(those, /1 venue paused, or with something paused\.[\s\S]*Show all 3 not activated/);
      assert.match(those, /name="back" value="\/venues\?show=not-activated&amp;only=paused"/);
      assert.doesNotMatch(await page('/venues?show=owing'), /not activated<\/a>/, 'nothing to say, nothing said');
      assert.match(await page('/venues?show=not-activated&only=owing'), /Every venue here is up to date/);
      assert.strictEqual(listed(await page('/venues?show=not-activated&only=constructor')).length, 3);
    });

    await t.test('a slow back office is asked once while somebody types', async () => {
      const typing = (q) => call(server, 'GET', `/venues?q=${q}`, { cookie: owner.cookie, headers: { 'X-Typing': '1' } });
      const change = () => call(server, 'POST', '/venues/1/star', { cookie: owner.cookie, form: { _csrf: owner.csrf, on: '0' } });
      await change(); // forgets the last overview
      asked = 0; slow = 120;
      const pages = await Promise.all(['h', 'pa', 'par'].map(typing));
      assert.deepStrictEqual([asked, listed(pages[2].text)], [1, ['Paid Parlour']]);
      await change();
      const before = typing('a');
      await new Promise((ok) => { setTimeout(ok, 40); });
      await change();
      await Promise.all([before, typing('b')]);
      assert.strictEqual(asked, 3, 'what was asked before a change is not used after it');
      await typing('c');
      assert.strictEqual(asked, 3);
      await page('/venues');
      assert.strictEqual(asked, 4, 'a page that is opened always asks');
      slow = 0;
    });

    await t.test('old addresses still work', async () => {
      assert.deepStrictEqual(listed(await page('/venues?show=all')), ['In Use Inn', 'Paused Pub', 'Asleep Arms', 'Asleep Owing']);
      assert.deepStrictEqual(listed(await page('/venues?show=paused')), ['Paused Pub', 'Asleep Arms']);
      assert.deepStrictEqual(listed(await page('/venues?show=offline')), ['In Use Inn', 'Paused Pub', 'Asleep Arms', 'Asleep Owing']);
      assert.deepStrictEqual(listed(await page('/venues?show=owing')), ['Asleep Owing']);
      for (const odd of ['nonsense', 'constructor']) assert.deepStrictEqual(listed(await page(`/venues?show=${odd}`)), ['In Use Inn']);
      assert.deepStrictEqual(listed(await page('/venues?show=all&q=pa')), ['Paused Pub', 'Paid Parlour'], 'a search looks in both areas');
      assert.deepStrictEqual(listed(await page('/venues?q=trial')), ['Trial Tavern']);
      assert.deepStrictEqual(listed(await page('/venues?show=paused&q=pub')), ['Paused Pub', 'Asleep Arms', 'Shut Shop'], 'and an old address with both still narrows it');
    });

    await t.test('a star is one admin\'s own, and needs the token and the right to see venues', async () => {
      const no = await call(server, 'POST', '/venues/2/star', { cookie: sam.cookie, form: { on: '1' } });
      assert.strictEqual(no.status, 403, 'no token');
      const gift = await call(server, 'POST', '/venues/2/star', { cookie: gina.cookie, form: { on: '1', _csrf: gina.csrf } });
      assert.strictEqual(gift.status, 403, 'cannot see venues');
      const r = await call(server, 'POST', '/venues/2/star', { cookie: sam.cookie, form: { on: '1', _csrf: sam.csrf, back: '/venues?show=all' } });
      assert.deepStrictEqual([r.status, r.headers.location], [303, '/venues?show=all']);
      const away = await call(server, 'POST', '/venues/2/star', { cookie: sam.cookie, form: { on: '1', _csrf: sam.csrf, back: '//elsewhere.test' } });
      assert.strictEqual(away.headers.location, '/venues');
      const json = await call(server, 'POST', '/venues/6/star', { cookie: sam.cookie, form: { on: '1', _csrf: sam.csrf }, headers: { Accept: 'application/json' } });
      assert.deepStrictEqual(JSON.parse(json.text), { on: true });
      assert.strictEqual((await call(server, 'POST', '/venues/99999999999/star', { cookie: sam.cookie, form: { on: '1', _csrf: sam.csrf } })).status, 404);
      assert.strictEqual(listed(await page('/venues?show=all', sam))[0], 'Asleep Arms');
      assert.match(await page('/', sam), /Your venues[\s\S]*Asleep Arms[\s\S]*Paid Parlour[\s\S]*Needs a look/);
      assert.match(await page('/venues/2', sam), /aria-pressed="true" aria-label="Keep Asleep Arms in your venues"/);
      assert.doesNotMatch(await page('/'), /Your venues/, 'nobody else sees it');
      await call(server, 'POST', '/venues/2/star', { cookie: sam.cookie, form: { on: '0', _csrf: sam.csrf } });
      assert.strictEqual(listed(await page('/venues?show=all', sam))[0], 'In Use Inn');
    });

    await t.test('what the top bar looks through: signed in, allowed, never kept, four things about each', async () => {
      assert.strictEqual((await call(server, 'GET', '/venues/find')).headers.location, '/signin');
      assert.strictEqual((await call(server, 'GET', '/venues/find', { cookie: gina.cookie })).status, 403);
      const r = await call(server, 'GET', '/venues/find', { cookie: sam.cookie });
      assert.strictEqual(r.headers['cache-control'], 'no-store');
      const { venues } = JSON.parse(r.text);
      assert.deepStrictEqual(Object.keys(venues[0]), ['id', 'name', 'email', 'group']);
      assert.deepStrictEqual(venues.map((v) => [v.id, v.group]), [[6, 'not_activated'], [1, 'in_use'], [2, 'not_active'], [3, 'not_active'], [4, 'paused'], [7, 'not_activated'], [5, 'not_activated']], 'Sam\'s star first');
      assert.match(await page('/audit', sam), /data-finder="\/venues\/find"/);
      assert.doesNotMatch((await call(server, 'GET', '/venues', { cookie: gina.cookie })).text, /data-finder/);
    });

    await t.test('home counts the activated and leaves the others alone, but for money', async () => {
      const html = await page('/');
      assert.match(html, /Venues<small>1 in use in the last 15 days<\/small><\/span><span class="n">4</);
      assert.match(html, /href="\/venues\?show=not-activated">3 more are not activated/);
      const look = html.slice(html.indexOf('Needs a look'), html.indexOf('Latest changes'));
      assert.match(look, /In Use Inn<\/b>: no device online/);
      assert.match(look, /Paid Parlour<\/b>: pays, but has not started/);
      assert.match(look, /Asleep Owing<\/b>: 1 overdue invoice/);
      assert.doesNotMatch(look, /Asleep Arms|Trial Tavern|Asleep Owing<\/b>: no device/);
    });

    await t.test('Fleet and Versions list the activated, in use first', async () => {
      assert.deepStrictEqual(listed(await page('/fleet')), ['In Use Inn', 'Asleep Arms', 'Asleep Owing', 'Paused Pub']);
      assert.deepStrictEqual(listed(await page('/fleet?show=not-activated')), ['Paid Parlour', 'Practice Venue', 'Shut Shop', 'Trial Tavern']);
      assert.match(await page('/fleet?q=tavern'), /1 venue like that is not activated/);
      const versions = await page('/versions?app=till');
      assert.deepStrictEqual(listed(versions), ['In Use Inn', 'Asleep Arms', 'Asleep Owing', 'Paused Pub']);
      assert.match(versions, /Apply to all 4 shown/);
      assert.doesNotMatch(versions, /name="shown" value="[56]"/, 'and it sends only those');
      assert.match(versions, /For every venue without its own choice, activated or not/);
      assert.deepStrictEqual(listed(await page('/versions?app=till&show=none')), ['Asleep Arms', 'Asleep Owing', 'Paused Pub']);
      assert.deepStrictEqual(listed(await page('/versions?app=till&show=not-activated')), ['Trial Tavern', 'Paid Parlour', 'Shut Shop']);
    });

    await t.test('the bulk bar changes the ticked venues and goes back to the list it was on', async () => {
      const r = await call(server, 'POST', '/venues/bulk', { cookie: owner.cookie, form: { _csrf: owner.csrf, ids: '5', action: 'pause', item: 'till', back: '/venues?show=not-activated' } });
      assert.strictEqual(r.headers.location, '/venues?show=not-activated');
      assert.deepStrictEqual(put, [5]);
    });

    await t.test('a back office that does not say who has started: one list, as before', async () => {
      old = true;
      const html = await page('/venues');
      assert.strictEqual(listed(html).length, 7);
      assert.doesNotMatch(html, /Not activated/);
      assert.match(html, /Devices online/);
      assert.deepStrictEqual(listed(await page('/venues?show=owing')), ['Asleep Owing']);
      assert.match(await page('/'), /5 active · 2 paused/);
      await page('/venues/5');
      assert.strictEqual(listed(await page('/versions?app=till')).length, 7);
      const csrf = { cookie: owner.cookie, form: { _csrf: owner.csrf, on: '0' } };
      await call(server, 'POST', '/venues/1/star', csrf); // forgets the last overview
      assert.strictEqual(listed(await page('/fleet')).length, 8);
      old = false;
    });
  } finally {
    server.close();
    eposServer.close();
    await db.pool.query(`DROP DATABASE IF EXISTS ${DB}`).catch(() => {});
    await db.pool.end();
  }
});
