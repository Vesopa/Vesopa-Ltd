'use strict';

// Vesopa Reader updates over the Wi-Fi (src/reader_firmware.js): only a release
// signed by Vesopa is offered, only to a reader that can take it and is not in
// use; it is retried when the network failed, never when the reader went back.

const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const express = require('express');
const jwt = require('jsonwebtoken');
const { WebSocket } = require('ws');

const { vesopaReaderRoutes } = require('../src/vesopa_reader');
const { firmwareStore, newer, signedText, PUBLIC_KEY } = require('../src/reader_firmware');

const SECRET = 'test-secret';
const goToken = (office) => jwt.sign({ scope: 'terminal', office, officeId: 1 }, SECRET);
const userToken = (email) => jwt.sign({ email, role: 'manager' }, SECRET);
const ID = 'VR-A1B2C3';
const FILE = crypto.randomBytes(5000);

const keys = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
const publicKey = keys.publicKey.export({ type: 'spki', format: 'pem' });

function release(dir, version, { data = FILE, key = keys.privateKey, change = {} } = {}) {
  const m = { version, size: data.length, sha256: crypto.createHash('sha256').update(data).digest('hex'), file: `r-${version}.bin`, notes: 'New things' };
  m.sig = crypto.sign('sha256', Buffer.from(signedText(m)), key).toString('base64');
  fs.writeFileSync(path.join(dir, m.file), data);
  fs.writeFileSync(path.join(dir, 'latest.json'), JSON.stringify({ ...m, ...change }));
  return m;
}
const tempDir = (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'reader-fw-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};

async function venue(t, { version = '0.10.1' } = {}) {
  let clock = 1_000_000_000;
  const dir = tempDir(t);
  if (version) release(dir, version);
  const app = express();
  const routes = vesopaReaderRoutes({
    secret: SECRET, now: () => clock, officeOf: async (u) => u.email, limit: { max: 10000 },
    firmware: firmwareStore({ dir, publicKey, now: () => clock }),
  });
  app.use(routes);
  const server = http.createServer(app);
  server.on('upgrade', (req, socket, head) => { if (!routes.upgrade(req, socket, head)) socket.destroy(); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}`;
  t.after(async () => { routes.close(); server.closeAllConnections?.(); await new Promise((r) => server.close(r)); });
  const call = async (token, method, p, body) => {
    const res = await fetch(base + p, { method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body ? JSON.stringify(body) : undefined });
    return { status: res.status, body: await res.json() };
  };
  const go = goToken('kitchen@x');
  const bo = userToken('kitchen@x');
  const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: ID, name: 'Bar reader' })).body.token;
  return {
    dir, base, call, go, bo, reader,
    pass: (ms) => { clock += ms; },
    hello: (b) => call(reader, 'POST', '/api/reader/hello', { fw: '0.10.0', ota: 1, ...b }),
    update: async () => (await call(bo, 'GET', '/api/backoffice/readers')).body.readers[0].update,
    press: () => call(bo, 'POST', `/api/backoffice/readers/${ID}/update`),
  };
}

test('versions are compared as numbers', () => {
  assert.equal(newer('0.10.0', '0.9.2'), true);
  assert.equal(newer('0.10.0', '0.10.0'), false);
  assert.equal(newer('0.9.9', '0.10.0'), false);
  assert.equal(newer('1.0', '0.1.0'), false);
  assert.equal(newer('1.0.0', null), false);
});

test('the server and the firmware hold the same key', () => {
  const h = fs.readFileSync(path.join(__dirname, '../../vesopa_go/vesopa_reader/firmware/vesopa_reader/ota_sign.h'), 'utf8');
  const lines = [...h.matchAll(/^ {4}"([^"]+)\\n"/gm)].map((m) => m[1]);
  assert.equal(`${lines.join('\n')}\n`, PUBLIC_KEY);
});

test('a release that is damaged, unsigned or signed by someone else is never offered', (t) => {
  const dir = tempDir(t);
  const latest = () => firmwareStore({ dir, publicKey }).latest();
  assert.equal(latest(), null);
  release(dir, '0.10.1');
  assert.equal(latest().version, '0.10.1');
  release(dir, '0.10.2', { change: { version: '0.10.3' } });
  assert.equal(latest(), null);
  release(dir, '0.10.2', { key: crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey });
  assert.equal(latest(), null);
  release(dir, '0.10.2');
  fs.appendFileSync(path.join(dir, 'r-0.10.2.bin'), 'x');
  assert.equal(latest(), null);
  release(dir, '0.10.2', { change: { file: '../r-0.10.2.bin' } });
  assert.equal(latest(), null);
});

test('Update pressed: offered over HTTPS, downloaded, and done when the reader is back on it', async (t) => {
  const v = await venue(t);
  await v.hello();
  let u = await v.update();
  assert.deepEqual([u.available, u.over_wifi, u.latest, u.state, u.auto], [true, true, '0.10.1', null, false]);
  assert.equal((await v.hello()).body.update, undefined, 'nothing is offered until someone asks');

  assert.equal((await v.press()).body.update.state, 'wanted');
  const offer = (await v.hello()).body.update;
  assert.equal(offer.version, '0.10.1');
  assert.equal(crypto.verify('sha256', Buffer.from(signedText(offer)), publicKey, Buffer.from(offer.sig, 'base64')), true);
  assert.equal((await v.update()).state, 'sent');
  assert.equal((await v.call(v.go, 'POST', `/api/go/readers/${ID}/jobs`, { id: 'job-0001', kind: 'read' })).status, 409);

  const file = await fetch(`${v.base}/api/reader/firmware/0.10.1`, { headers: { Authorization: `Bearer ${v.reader}` } });
  assert.equal(file.headers.get('content-length'), String(FILE.length));
  assert.ok(Buffer.from(await file.arrayBuffer()).equals(FILE));

  // A download that broke off: the rest of it only.
  const part = (range) => fetch(`${v.base}/api/reader/firmware/0.10.1`, { headers: { Authorization: `Bearer ${v.reader}`, Range: range } });
  const rest = await part('bytes=4000-');
  assert.deepEqual([rest.status, rest.headers.get('content-length'), rest.headers.get('content-range')], [206, String(FILE.length - 4000), `bytes 4000-${FILE.length - 1}/${FILE.length}`]);
  assert.ok(Buffer.from(await rest.arrayBuffer()).equals(FILE.subarray(4000)));
  assert.equal((await part(`bytes=${FILE.length}-`)).status, 416);
  assert.equal((await part('bytes=-5')).status, 200, 'anything else: all of it');

  v.pass(60 * 1000);
  await v.hello({ fw: '0.10.1' });
  u = await v.update();
  assert.deepEqual([u.available, u.state, u.note], [false, 'done', null]);
  assert.equal((await v.press()).status, 409);
});

test('the file is for paired readers only', async (t) => {
  const v = await venue(t);
  for (const token of ['nobody', v.go, v.bo]) assert.equal((await v.call(token, 'GET', '/api/reader/firmware/0.10.1')).status, 401);
  assert.equal((await v.call(v.reader, 'GET', '/api/reader/firmware/0.9.0')).status, 404);
});

test('an old reader needs a cable, an offline one or another venue\'s cannot be updated', async (t) => {
  const v = await venue(t);
  await v.hello({ fw: '0.9.2', ota: undefined });
  const u = await v.update();
  assert.deepEqual([u.available, u.over_wifi], [true, false]);
  const r = await v.press();
  assert.equal(r.status, 409);
  assert.match(r.body.error, /USB/);
  assert.equal((await v.call(userToken('other@x'), 'POST', `/api/backoffice/readers/${ID}/update`)).status, 404);
  assert.equal((await v.call(goToken('other@x'), 'POST', `/api/go/readers/${ID}/auto-update`, { on: true })).status, 404);
  v.pass(31 * 1000);
  assert.match((await v.press()).body.error, /not online/);
});

test('a dropped download is tried three times, then says so', async (t) => {
  const v = await venue(t);
  await v.hello();
  await v.press();
  for (let i = 1; i <= 3; i++) {
    assert.ok((await v.hello()).body.update, `try ${i}`);
    assert.equal((await v.hello({ ota_error: 'The download stopped part way', ota_retry: true })).body.update, undefined, 'not at once');
    assert.equal((await v.update()).state, i < 3 ? 'wanted' : 'failed');
    v.pass(31 * 1000);
  }
  assert.equal((await v.hello()).body.update, undefined);
  assert.equal((await v.update()).note, 'The download stopped part way');
  // Pressed again: a fresh start.
  assert.equal((await v.press()).status, 200);
  assert.ok((await v.hello()).body.update);
});

test('a reader that went back to its old version is not tried again by itself', async (t) => {
  const v = await venue(t);
  await v.hello();
  assert.equal((await v.call(v.go, 'POST', `/api/go/readers/${ID}/auto-update`, { on: true })).body.update.auto, true);
  assert.ok((await v.hello()).body.update);
  v.pass(6 * 60 * 1000);
  await v.hello({ ota_error: 'Version 0.10.1 did not reach the Vesopa server', ota_retry: false });
  assert.equal((await v.update()).state, 'failed');
  v.pass(60 * 60 * 1000);
  assert.equal((await v.hello()).body.update, undefined);
  // The next version is a new chance.
  release(v.dir, '0.10.2');
  v.pass(11 * 1000);
  assert.equal((await v.hello()).body.update.version, '0.10.2');
});

test('Update automatically waits until the reader has been unused for ten minutes', async (t) => {
  const v = await venue(t);
  await v.hello();
  await v.call(v.go, 'POST', `/api/go/readers/${ID}/jobs`, { id: 'job-0001', kind: 'read' });
  await v.call(v.reader, 'GET', '/api/reader/jobs');
  assert.equal((await v.call(v.bo, 'PATCH', `/api/backoffice/readers/${ID}`, { auto_update: true })).body.auto_update, true);
  assert.equal((await v.hello()).body.update, undefined, 'a card is awaited');
  await v.call(v.reader, 'POST', '/api/reader/jobs/job-0001/result', { status: 'read', card: { uid: '04A1B2C3' } });
  assert.equal((await v.hello()).body.update, undefined, 'just used');
  v.pass(10 * 60 * 1000);
  assert.ok((await v.hello()).body.update);
});

test('a reader that never comes back is shown as failed', async (t) => {
  const v = await venue(t);
  await v.hello();
  await v.press();
  await v.hello();
  v.pass(11 * 60 * 1000);
  const u = await v.update();
  assert.equal(u.state, 'failed');
  assert.match(u.note, /not come back/);
});

test('on the live link the offer goes at once; a waiting reader is left alone; an interrupted one is offered it again', async (t) => {
  const v = await venue(t);
  const open = async () => {
    const ws = new WebSocket(`${v.base.replace('http', 'ws')}/api/reader/ws`, { headers: { Authorization: `Bearer ${v.reader}` } });
    const got = [];
    ws.on('message', (m) => got.push(JSON.parse(m)));
    await new Promise((ok, no) => { ws.on('open', ok); ws.on('error', no); });
    const until = async (f) => { for (let i = 0; i < 100; i++) { if (await f()) return; await new Promise((r) => setTimeout(r, 10)); } assert.fail('timed out'); };
    const hello = async (b) => { const n = got.length; ws.send(JSON.stringify({ t: 'hello', fw: '0.10.0', ota: 1, ...b })); await until(() => got.length > n); };
    return { ws, got, hello, until };
  };
  const a = await open();
  await a.hello();
  await v.press();
  await a.until(() => a.got.some((m) => m.t === 'update'));
  await a.hello({ ota_wait: true });
  await a.hello();
  assert.equal((await v.update()).state, 'sent', 'the same connection: it has not started yet');
  a.ws.terminate();
  const b = await open();
  await b.hello();
  assert.equal((await v.update()).state, 'wanted');
  assert.match((await v.update()).note, /did not finish/);
  v.pass(31 * 1000);
  await b.hello();
  await b.until(() => b.got.some((m) => m.t === 'update'));
  b.ws.terminate();
});
