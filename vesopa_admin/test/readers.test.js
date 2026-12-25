/**
 * The Readers pages against the back office's own reader routes
 * (vesopa_server/src/vesopa_reader.js), so what one asks is what the other
 * answers. No database: the admin's session is given, and the audit log kept
 * in a list. SKIPPED when vesopa_server's packages are not installed.
 */
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('crypto');
const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');

const SERVER = path.join(__dirname, '..', '..', 'vesopa_server');
const ready = fs.existsSync(path.join(SERVER, 'node_modules', 'express-rate-limit'));
const KEY = 'k'.repeat(40);
const CSRF = 'c'.repeat(32);
const listen = (app) => new Promise((r) => { const s = http.createServer(app); s.listen(0, '127.0.0.1', () => r(s)); });

test('Readers on admin.vesopa.com, end to end', { skip: !ready && 'vesopa_server is not installed' }, async (t) => {
  // ---- the back office, with one paired reader ----
  const express = require(path.join(SERVER, 'node_modules', 'express'));
  const jwt = require(path.join(SERVER, 'node_modules', 'jsonwebtoken'));
  const { vesopaReaderRoutes } = require(path.join(SERVER, 'src', 'vesopa_reader'));
  const { firmwareStore, signedText } = require(path.join(SERVER, 'src', 'reader_firmware'));
  process.env.ADMIN_SERVICE_KEY = KEY;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'admin-readers-'));
  const keys = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const readers = vesopaReaderRoutes({
    secret: 's', firmware: firmwareStore({ dir, publicKey: keys.publicKey }), customerExists: async () => true, venueName: async () => 'The Vesopa Kitchen',
    findMembers: async (_o, q) => (q === 'ann' ? [{ id: '11111111-2222-3333-4444-555555555555', name: 'Ann <b>Jones</b>', card_number: '105000123', office: 'manager@vesopa.co.uk' }] : []),
  });
  const office = await listen(express().use(readers));
  const reader = async (token, method, url, body) => (await fetch(`http://127.0.0.1:${office.address().port}${url}`, { method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body && JSON.stringify(body) })).json();
  const { token } = await reader(jwt.sign({ scope: 'terminal', office: 'manager@vesopa.co.uk', officeId: 1 }, 's'), 'POST', '/api/go/readers/pair', { reader_id: 'VR-68B340', name: 'Bar' });
  const hello = (fw) => reader(token, 'POST', '/api/reader/hello', { fw, ip: '192.168.1.40', port: 8787, ota: 1, gst: 1, passes: 1, write: 1, board: { chip: 'ESP32-D0WD-V3', mac: '24:6f:28:aa:bb:cc', nfc: true, rssi: -66 } });
  await hello('0.12.0');

  // ---- admin.vesopa.com ----
  process.env.EPOS_API = `http://127.0.0.1:${office.address().port}`;
  process.env.EPOS_SERVICE_KEY = KEY;
  const session = require('../src/session');
  const audit = require('../src/audit');
  const roles = require('../src/roles');
  const said = [];
  let role = 'support';
  audit.record = async (r) => { said.push(r); };
  session.read = async () => ({ ...roles.principal({ email: 'sam@vesopa.com', row: { role, apps: '*', status: 'active' }, ownerEmail: 'x@y' }), csrf: CSRF });
  const adminExpress = require('express');
  const app = adminExpress();
  app.set('view engine', 'ejs');
  app.set('views', path.join(__dirname, '..', 'views'));
  app.use(adminExpress.urlencoded({ extended: true }));
  app.use(require('cookie-parser')());
  app.use(require('../src/routes').router);
  const admin = await listen(app);
  t.after(async () => { readers.close(); for (const s of [office, admin]) { s.closeAllConnections(); await new Promise((r) => s.close(r)); } fs.rmSync(dir, { recursive: true, force: true }); });
  const at = `http://127.0.0.1:${admin.address().port}`;
  const page = async (url) => { const r = await fetch(at + url, { redirect: 'manual' }); return { status: r.status, text: await r.text() }; };
  const form = async (url, fields) => {
    const r = await fetch(at + url, { method: 'POST', redirect: 'manual', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ _csrf: CSRF, ...fields }).toString() });
    const c = (r.headers.getSetCookie() || []).find((x) => x.startsWith('va_flash='));
    return { status: r.status, to: r.headers.get('location'), said: c && JSON.parse(Buffer.from(c.split(';')[0].slice(9), 'base64url').toString()) };
  };
  const json = async (method, url, body, headers = {}) => {
    const raw = Buffer.isBuffer(body);
    const r = await fetch(at + url, { method, headers: { 'X-CSRF-Token': CSRF, 'Content-Type': raw ? 'application/octet-stream' : 'application/json', ...headers }, body: raw ? body : body && JSON.stringify(body) });
    return { status: r.status, body: await r.json().catch(() => null) };
  };

  // Not registered: listed as new, and nothing can be done with it yet.
  let list = (await page('/readers')).text;
  assert.match(list, /New, not registered/);
  assert.match(list, />Register<\/a>/);
  assert.equal((await json('POST', '/readers/VR-68B340/jobs')).status, 409);
  assert.doesNotMatch((await page('/readers/VR-68B340')).text, /id="reader-work"/);
  const done = await form('/readers/VR-68B340/register', { name: 'Bench reader', note: 'Behind the bar' });
  assert.deepEqual([done.to, done.said.kind], ['/readers/VR-68B340', 'ok']);
  list = (await page('/readers')).text;
  assert.doesNotMatch(list, /New, not registered/);
  assert.match(list, /Bench reader/);

  let one = (await page('/readers/VR-68B340')).text;
  for (const want of [/Bench reader/, /The Vesopa Kitchen \(test venue\)/, /192\.168\.1\.40/, /ESP32-D0WD-V3/, /24:6F:28:AA:BB:CC/, /NFC board answers/, /sam@vesopa\.com/, /id="reader-work"/]) assert.match(one, want);
  assert.match((await form('/readers/VR-68B340/settings', { name: 'Door', role: 'kiosk', buzzer: '4', auto_update: '0' })).said.text, /Saved/);
  assert.match((await page('/readers/VR-68B340')).text, /value="kiosk" selected/);
  await form('/readers/VR-68B340/settings', { name: 'Door', role: 'till', buzzer: '', auto_update: '0' });

  // Read a card, and write one.
  const { body: { job } } = await json('POST', '/readers/VR-68B340/jobs');
  await reader(token, 'GET', '/api/reader/jobs');
  await reader(token, 'POST', `/api/reader/jobs/${job.id}/result`, { status: 'read', card: { scheme: 'tag', uid: '04A1B2C3D4E5F6' } });
  assert.equal((await json('GET', `/readers/VR-68B340/jobs/${job.id}`)).body.job.state, 'done');
  const [ann] = (await json('GET', '/readers/VR-68B340/members?q=ann')).body.members;
  assert.equal(ann.card, '•••• 0123');
  const write = (await json('POST', '/readers/VR-68B340/write', { holder_id: ann.id, office: ann.office, name: ann.name })).body.job;
  const asked = (await reader(token, 'GET', '/api/reader/jobs')).job;
  assert.deepEqual([asked.id, asked.kind], [write.id, 'write']);
  await reader(token, 'POST', `/api/reader/jobs/${write.id}/result`, { status: 'written', credential: { type: 'uid', value: '04A1B2C3D4E5F6', tech: 'ntag215' } });
  await new Promise((r) => setTimeout(r, 20));
  const live = (await json('GET', '/readers/VR-68B340/live?after=0')).body;
  assert.deepEqual(live.reads.map((r) => r.kind), ['write', 'card']);
  one = (await page('/readers/VR-68B340')).text;
  assert.match(one, /Card written/);
  assert.ok(!one.includes('<b>Jones</b>') && one.includes('Ann &lt;b&gt;Jones'), 'a name is never markup');

  // A signed version goes up and is given to the reader; an unsigned one is refused in words.
  const data = Buffer.concat([Buffer.from([0xe9]), crypto.randomBytes(1_900_000), Buffer.from('vesopa-reader-fw:0.13.0\0')]);
  const m = { version: '0.13.0', size: data.length, sha256: crypto.createHash('sha256').update(data).digest('hex'), notes: 'Better' };
  m.sig = crypto.sign('sha256', Buffer.from(signedText(m)), keys.privateKey).toString('base64');
  const head = (x) => ({ 'X-Reader-Release': Buffer.from(JSON.stringify(x)).toString('base64url') });
  const no = await json('POST', '/readers/firmware', data, head({ ...m, sig: 'AAAA' }));
  assert.deepEqual([no.status, no.body.error], [400, 'Not signed by Vesopa, so no reader would take it.']);
  assert.equal((await json('POST', '/readers/firmware', data, head(m))).body.firmware.version, '0.13.0');
  assert.match((await page('/readers')).text, /Update all to 0\.13\.0/);
  assert.match((await page('/readers/VR-68B340')).text, /Update over Wi-Fi/);
  assert.match((await form('/readers/VR-68B340/update')).said.text, /Updating to 0\.13\.0/);
  assert.equal((await hello('0.12.0')).update.version, '0.13.0');
  await hello('0.13.0');
  assert.match((await page('/readers/VR-68B340')).text, /This reader has the newest version/);
  assert.match((await form('/readers/update-all')).said.text, /already has the newest/);

  assert.deepEqual([...new Set(said.map((s) => s.action))].sort(), ['reader.firmware', 'reader.register', 'reader.settings', 'reader.update', 'reader.update_all', 'reader.write_card']);
  assert.ok(said.every((s) => s.actor === 'sam@vesopa.com'));
  // No session token on the form, or a role without the permission: refused.
  assert.equal((await fetch(`${at}/readers/VR-68B340/update`, { method: 'POST', redirect: 'manual' })).status, 403);
  role = 'readonly';
  assert.equal((await page('/readers')).status, 403);
  assert.equal((await json('POST', '/readers/VR-68B340/write', { erase: true })).status, 403);
});
