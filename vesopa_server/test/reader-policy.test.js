'use strict';

// Which version the Vesopa Readers run and the working hours they update outside of
// (src/reader_policy.js), as chosen in admin.vesopa.com > Readers.

const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const express = require('express');
const jwt = require('jsonwebtoken');

const { readerPolicy, working, clockIn } = require('../src/reader_policy');
const { firmwareStore, signedText } = require('../src/reader_firmware');
const { vesopaReaderRoutes } = require('../src/vesopa_reader');

const HOUR = 3600 * 1000;
const keys = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
const ADMIN = jwt.sign({ email: 'info@vesopasoftware.com', role: 'admin' }, 's');

test('working hours: a day, past midnight, and none', () => {
  const day = { from: '09:00', to: '23:00' };
  assert.deepEqual(['08:59', '09:00', '22:59', '23:00', '03:00'].map((t) => working(t, day)), [false, true, true, false, false]);
  const bar = { from: '18:00', to: '03:00' };
  assert.deepEqual(['17:59', '18:00', '23:59', '02:59', '03:00'].map((t) => working(t, bar)), [false, true, true, true, false]);
  assert.equal(working('12:00', { from: '10:00', to: '10:00' }), false);
});

test('the clock is the venue\'s own, summer time included', () => {
  assert.equal(clockIn('Europe/London', Date.UTC(2026, 11, 25, 22, 30)), '22:30');
  assert.equal(clockIn('Europe/London', Date.UTC(2026, 6, 1, 22, 30)), '23:30');
  assert.equal(clockIn('Asia/Dhaka', Date.UTC(2026, 11, 25, 22, 30)), '04:30');
  assert.equal(clockIn('Nowhere/Land', Date.UTC(2026, 11, 25, 0, 5)), '00:05');
});

test('kept in the database, and refused when it makes no sense', async () => {
  const asked = [];
  const pool = { query: async (sql, args) => { asked.push([sql.replace(/\s+/g, ' '), args]); return [/^SELECT v/.test(sql.trim()) ? [{ v: '{"version":"newest","from":"10:00","to":"22:00"}', set_at: '2026-12-25T10:00:00Z', set_by: 'a@b' }] : []]; } };
  const p = readerPolicy({ pool, now: () => Date.UTC(2026, 11, 26), zoneOf: async () => 'Europe/London' });
  await p.ready;
  assert.deepEqual([p.get().version, p.get().from, p.get().to, p.get().setBy], ['newest', '10:00', '22:00', 'a@b']);
  for (const bad of [{ version: 'latest', from: '09:00', to: '10:00' }, { version: 'newest', from: '9:00', to: '10:00' }, { version: 'newest', from: '09:00', to: '24:00' }, {}]) assert.ok(await p.set(bad, 'x'));
  assert.equal(p.get().from, '10:00', 'left as it was');
  assert.equal(await p.set({ version: '0.12.0', from: '08:00', to: '23:30' }, 'c@d'), null);
  assert.match(asked.at(-1)[0], /^INSERT INTO bo_reader_settings/);
  assert.equal(p.get().version, '0.12.0');
});

/** A venue with one registered reader on 0.11.0, and 0.12.0 and 0.13.0 released. */
async function setUp(t, { zone = 'Europe/London', at = Date.UTC(2026, 11, 28, 12), register = true } = {}) {
  let clock = at;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'reader-policy-'));
  const firmware = firmwareStore({ dir, publicKey: keys.publicKey, now: () => clock });
  for (const version of ['0.12.0', '0.13.0']) {
    const data = Buffer.concat([Buffer.from([0xe9]), crypto.randomBytes(2000), Buffer.from(`vesopa-reader-fw:${version}\0`)]);
    const m = { version, size: data.length, sha256: crypto.createHash('sha256').update(data).digest('hex'), notes: `what ${version} brings` };
    m.sig = crypto.sign('sha256', Buffer.from(signedText(m)), keys.privateKey).toString('base64');
    assert.equal(firmware.put(m, data).ok, true);
  }
  const app = express();
  const now = () => clock;
  const routes = vesopaReaderRoutes({ secret: 's', now, officeOf: async (u) => u.email, firmware, venueName: async () => 'The Arms', policy: readerPolicy({ now, zoneOf: async () => zone }) });
  app.use(routes);
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(async () => { routes.close(); server.closeAllConnections?.(); await new Promise((r) => server.close(r)); fs.rmSync(dir, { recursive: true, force: true }); });
  const call = async (token, method, url, body) => {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${url}`, { method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body && JSON.stringify(body) });
    return { status: res.status, body: res.headers.get('content-type').includes('json') ? await res.json() : null };
  };
  const { token } = (await call(jwt.sign({ scope: 'terminal', office: 'arms@x', officeId: 1 }, 's'), 'POST', '/api/go/readers/pair', { reader_id: 'VR-ARMS01' })).body;
  const hello = async (fw = '0.11.0') => (await call(token, 'POST', '/api/reader/hello', { fw, ota: 1 })).body.update || null;
  await hello();
  if (register) await call(ADMIN, 'POST', '/api/admin/readers/VR-ARMS01/register', { name: 'Bar' });
  return { call, token, hello, to: (ms) => { clock = ms; }, policy: (p) => call(ADMIN, 'PUT', '/api/admin/readers-policy', p), view: async () => (await call(ADMIN, 'GET', '/api/admin/readers/VR-ARMS01')).body };
}
const DAY = Date.UTC(2026, 11, 28);

test('nothing by itself until it is chosen; then only outside working hours, in the venue\'s own time', async (t) => {
  const v = await setUp(t);
  v.to(DAY + 23.5 * HOUR);
  assert.equal(await v.hello(), null, 'nobody has chosen a version');
  assert.equal((await v.policy({ version: 'newest', from: '09:00', to: '23:00' })).status, 200);
  v.to(DAY + 24 * HOUR + 12 * HOUR);
  await v.hello();
  assert.equal(await v.hello(), null, 'midday is working hours');
  assert.equal((await v.view()).reader.update.by_itself, 'all');
  v.to(DAY + 24 * HOUR + 22.9 * HOUR);
  assert.equal(await v.hello(), null);
  v.to(DAY + 24 * HOUR + 23 * HOUR);
  await v.hello();
  v.to(DAY + 24 * HOUR + 23 * HOUR + 1000);
  const offer = await v.hello();
  const got = offer || (await v.view()).reader.update;
  assert.equal(got.version, '0.13.0');

  // The same moment in Dhaka is the early morning, and 11:00 UK is their teatime.
  const d = await setUp(t, { zone: 'Asia/Dhaka' });
  await d.policy({ version: 'newest', from: '09:00', to: '23:00' });
  d.to(DAY + 24 * HOUR + 11 * HOUR);
  await d.hello();
  assert.equal(await d.hello(), null);
  d.to(DAY + 24 * HOUR + 18 * HOUR);
  await d.hello();
  assert.equal((await d.view()).reader.update.version, '0.13.0', 'midnight there');
});

test('a named version is as far as they go, and Update never waits', async (t) => {
  const v = await setUp(t);
  assert.equal((await v.policy({ version: '0.99.0', from: '09:00', to: '23:00' })).status, 400);
  await v.policy({ version: '0.12.0', from: '09:00', to: '23:00' });
  const list = (await v.call(ADMIN, 'GET', '/api/admin/readers')).body;
  assert.deepEqual([list.releases.map((r) => r.version), list.policy.version], [['0.13.0', '0.12.0'], '0.12.0']);
  assert.equal((await v.view()).reader.update.latest, '0.12.0');
  assert.equal((await v.call(ADMIN, 'POST', '/api/admin/readers/VR-ARMS01/update')).status, 200, 'midday, pressed');
  assert.equal((await v.hello()).version, '0.12.0');
  assert.equal((await v.call(v.token, 'GET', '/api/reader/firmware/0.12.0')).status, 200);
  assert.equal((await v.call(v.token, 'GET', '/api/reader/firmware/0.13.0')).status, 404, 'not the version chosen');
  await v.hello('0.12.0');
  assert.deepEqual([(await v.view()).reader.update.state, (await v.view()).reader.update.available], ['done', false]);
  // A reader already past the version chosen stays where it is.
  await v.hello('0.13.0');
  assert.equal((await v.view()).reader.update.available, false);
});

test('"Update automatically" on one reader: any time until hours are saved, then outside them', async (t) => {
  const v = await setUp(t);
  await v.call(ADMIN, 'PATCH', '/api/admin/readers/VR-ARMS01', { auto_update: true });
  await v.policy({ version: 'none', from: '09:00', to: '23:00' });
  v.to(DAY + 24 * HOUR + 12 * HOUR);
  await v.hello();
  assert.equal(await v.hello(), null, 'midday');
  assert.equal((await v.view()).reader.update.by_itself, 'reader');
  v.to(DAY + 24 * HOUR + 23.5 * HOUR);
  await v.hello();
  assert.equal((await v.view()).reader.update.version, '0.13.0');

  const before = await setUp(t);
  await before.call(ADMIN, 'PATCH', '/api/admin/readers/VR-ARMS01', { auto_update: true });
  assert.equal((await before.hello()).version, '0.13.0', 'midday, and no hours saved');
});

test('a reader nobody has registered is left alone, and only an admin sets this', async (t) => {
  const v = await setUp(t, { register: false });
  await v.policy({ version: 'newest', from: '09:00', to: '23:00' });
  v.to(DAY + 24 * HOUR + 3 * HOUR);
  await v.hello();
  assert.equal(await v.hello(), null);
  const manager = jwt.sign({ email: 'arms@x', role: 'manager' }, 's');
  assert.equal((await v.call(manager, 'PUT', '/api/admin/readers-policy', { version: 'newest', from: '00:00', to: '00:00' })).status, 403);
});
