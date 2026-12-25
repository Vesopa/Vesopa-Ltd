'use strict';

// Vesopa Readers on admin.vesopa.com (src/reader_admin.js, reader_devices.js) and the cards a
// reader writes (src/reader_tags.js).

const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const express = require('express');
const jwt = require('jsonwebtoken');

const { vesopaReaderRoutes } = require('../src/vesopa_reader');
const { firmwareStore, signedText } = require('../src/reader_firmware');
const { deviceStore, masked, boardOf } = require('../src/reader_devices');
const creds = require('../src/reader_credentials');
const tags = require('../src/reader_tags');

const KITCHEN = 'manager@vesopa.co.uk';  // the test venue (reader_test_cards.js)
const MEMBER = '11111111-2222-3333-4444-555555555555';
const OTHER = '22222222-2222-3333-4444-555555555555';
const till = (office) => jwt.sign({ scope: 'terminal', office, officeId: 1 }, 's');
const ADMIN = jwt.sign({ email: 'info@vesopasoftware.com', role: 'admin' }, 's');
const MANAGER = jwt.sign({ email: KITCHEN, role: 'manager' }, 's');
const keys = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });

function release(version, { key = keys.privateKey, mark = version } = {}) {
  const data = Buffer.concat([Buffer.from([0xe9]), crypto.randomBytes(3000), Buffer.from(`vesopa-reader-fw:${mark}\0`)]);
  const m = { version, size: data.length, sha256: crypto.createHash('sha256').update(data).digest('hex'), notes: 'Google Wallet' };
  m.sig = crypto.sign('sha256', Buffer.from(signedText(m)), key).toString('base64');
  return { m, data };
}

async function start(t, extra = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'reader-admin-'));
  const app = express();
  const routes = vesopaReaderRoutes({
    secret: 's', officeOf: async (u) => u.email, firmware: firmwareStore({ dir, publicKey: keys.publicKey }), venueName: async (o) => ({ [KITCHEN]: 'The Vesopa Kitchen' }[o] || 'Pontardawe RFC'),
    findMembers: async (office, q) => [{ id: MEMBER, name: 'Ann Jones', card_number: '105000123', office: KITCHEN }, { id: OTHER, name: 'Dai Jones', card_number: '500777', office: 'club@p' }]
      .filter((m) => (!office || m.office === office) && m.name.toLowerCase().includes(q.toLowerCase())),
    ...extra,
  });
  app.use(routes);
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(async () => { routes.close(); server.closeAllConnections?.(); await new Promise((r) => server.close(r)); fs.rmSync(dir, { recursive: true, force: true }); });
  const call = async (token, method, url, body, headers = {}) => {
    const raw = Buffer.isBuffer(body);
    const res = await fetch(`http://127.0.0.1:${server.address().port}${url}`, {
      method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': raw ? 'application/octet-stream' : 'application/json', ...headers }, body: raw ? body : body ? JSON.stringify(body) : undefined,
    });
    const text = await res.text();
    return { status: res.status, body: text.startsWith('{') ? JSON.parse(text) : text };
  };
  const pair = async (office, id) => (await call(till(office), 'POST', '/api/go/readers/pair', { reader_id: id, name: 'Bar' })).body.token;
  return { call, pair, dir };
}

const HELLO = { fw: '0.12.0', ip: '192.168.1.40', port: 8787, ota: 1, gst: 1, passes: 1, write: 1, board: { chip: 'ESP32-D0WD-V3', mac: '24:6f:28:aa:bb:cc', flash_kb: 4096, rssi: -66, ota_key: '0123456789abcdef' } };

test('what a reader says of itself is cleaned; a card number shows its last four', () => {
  assert.deepEqual(boardOf({ chip: 'ESP32\u0000<b>', mac: 'nope', flash_kb: 4096, rssi: -66, extra: 1 }), { chip: 'ESP32<b>', flash_kb: 4096, rssi: -66 });
  assert.equal(boardOf('x'), null);
  assert.deepEqual([masked('105000123'), masked('123'), masked('')], ['•••• 0123', '••••', null]);
});

test('only the platform admin; a device appears by itself, is registered once and stays registered', async (t) => {
  const { call, pair } = await start(t);
  for (const who of [MANAGER, till(KITCHEN)]) assert.ok([401, 403].includes((await call(who, 'GET', '/api/admin/readers')).status));
  const token = await pair(KITCHEN, 'VR-68B340');
  assert.equal((await call(token, 'GET', '/api/admin/readers')).status, 401, 'nor a reader');
  assert.equal((await call(ADMIN, 'GET', '/api/admin/readers')).body.readers.length, 0);

  await call(token, 'POST', '/api/reader/hello', HELLO);
  let [d] = (await call(ADMIN, 'GET', '/api/admin/readers')).body.readers;
  assert.deepEqual([d.reader_id, d.registered_at, d.venue, d.online, d.fw, d.ip, d.board.mac], ['VR-68B340', null, 'The Vesopa Kitchen', true, '0.12.0', '192.168.1.40', '24:6F:28:AA:BB:CC']);
  assert.match((await call(ADMIN, 'POST', '/api/admin/readers/VR-68B340/jobs', { kind: 'read' })).body.error, /Register/);
  assert.equal((await call(ADMIN, 'POST', '/api/admin/readers/VR-NOBODY/register', {})).status, 404);

  d = (await call(ADMIN, 'POST', '/api/admin/readers/VR-68B340/register', { name: 'Bench reader', note: 'Behind the bar' })).body.reader;
  assert.equal(d.registered_by, 'info@vesopasoftware.com');
  // It moves to another venue, says hello again, is renamed: the same one registration.
  const moved = await pair('club@p', 'VR-68B340');
  await call(moved, 'POST', '/api/reader/hello', { ...HELLO, fw: '0.12.1' });
  await call(ADMIN, 'PATCH', '/api/admin/readers/VR-68B340', { name: 'Door reader' });
  const { readers } = (await call(ADMIN, 'GET', '/api/admin/readers')).body;
  assert.equal(readers.length, 1);
  assert.deepEqual([readers[0].registered_at, readers[0].name, readers[0].venue, readers[0].fw], [d.registered_at, 'Door reader', 'Pontardawe RFC', '0.12.1']);
  assert.equal((await call(ADMIN, 'PATCH', '/api/admin/readers/VR-68B340', { role: 'door' })).status, 400);
  assert.equal((await call(ADMIN, 'PATCH', '/api/admin/readers/VR-68B340', { role: 'kiosk', buzzer: 4, auto_update: true })).body.reader.role, 'kiosk');
});

test('what it read last: the whole number at the test venue, four digits anywhere else, never a bank card number', async (t) => {
  const passes = { enabled: true, hashes: [], describe: () => ({ types: ['pass.x.y'], keys: [] }), check: async () => ({ outcome: 'ok', identity: '105000123', holder: { holder_kind: 'member', holder_id: MEMBER, status: 'active', ref: null } }) };
  const { call, pair } = await start(t, { passes });
  for (const [office, id, shown] of [[KITCHEN, 'VR-000001', '105000123'], ['club@p', 'VR-000002', '•••• 0123']]) {
    const token = await pair(office, id);
    await call(token, 'POST', '/api/reader/hello', HELLO);
    await call(ADMIN, 'POST', `/api/admin/readers/${id}/register`, {});
    const { job } = (await call(ADMIN, 'POST', `/api/admin/readers/${id}/jobs`, { kind: 'read' })).body;
    await call(token, 'GET', '/api/reader/jobs');
    await call(token, 'POST', `/api/reader/jobs/${job.id}/result`, { status: 'read', credential: { type: 'vas', value: 'ab'.repeat(80), tech: 'applepass' } });
    await new Promise((r) => setTimeout(r, 20));
    const done = (await call(ADMIN, 'GET', `/api/admin/readers/${id}/jobs/${job.id}`)).body.job;
    assert.deepEqual([done.state, done.result.outcome], ['done', 'ok']);
    const one = (await call(ADMIN, 'GET', `/api/admin/readers/${id}`)).body;
    assert.deepEqual([one.reads[0].kind, one.reads[0].card, one.reads[0].outcome, one.reader.read_count], ['apple', shown, 'ok', 1]);
    assert.equal(one.reader.last_read.card, shown);
    assert.deepEqual(one.keys.apple_types, ['pass.x.y']);
    assert.equal(one.keys.update.matches, false, 'it reported a different update key');
  }
});

test('what goes on a card is the number, encrypted: only its own venue\'s key opens it', () => {
  const key = crypto.randomBytes(32);
  for (const number of ['1', '0012', '105000123', '9999999999999999999']) {
    const token = tags.seal(key, number);
    assert.match(token, tags.TOKEN);
    assert.equal(tags.unseal(key, token), number);
    assert.notEqual(tags.seal(key, number), token, 'no two writes look alike');
    assert.equal(tags.unseal(crypto.randomBytes(32), token), null, 'another key');
    const bytes = Buffer.from(token, 'base64url');
    for (let i = 0; i < 128; i++) { const b = Buffer.from(bytes); b[i >> 3] ^= 1 << (i & 7); assert.equal(tags.unseal(key, b.toString('base64url')), null, 'one bit changed'); }
  }
  for (const no of [null, '', 'A12', '12345678901234567890', '11111111-2222-3333-4444-555555555555']) assert.equal(tags.seal(key, no), null);
  for (let i = 0; i < 200; i++) assert.equal(tags.unseal(key, tags.newToken()), null, 'an older card has only random bits');
  assert.equal(tags.unseal(key, 'short'), null);

  const store = creds.credentialStore(null);
  const token = store.seal('club@a', '105000123');
  const cred = creds.credentialOf({ type: 'tag', value: token, uid: '04A1B2C3D4E5F6' });
  assert.equal(store.unseal('club@a', cred), '105000123');
  assert.equal(store.unseal('club@b', cred), null);
  store.seal('club@b', '1');
  assert.equal(store.unseal('club@b', cred), null, 'each venue has its own key');
});

test('writing a card: named on the next tap, a copy refused, written again for someone else, wiped', async (t) => {
  const credentials = creds.credentialStore(null);
  const { call, pair } = await start(t, { credentials, customerExists: async (_o, id) => id === MEMBER || id === OTHER, numberOf: async (_o, id) => ({ [MEMBER]: '105000123', [OTHER]: '500777' }[id] || null) });
  const token = await pair(KITCHEN, 'VR-WRITE1');
  await call(token, 'POST', '/api/reader/hello', { ...HELLO, write: undefined });
  await call(ADMIN, 'POST', '/api/admin/readers/VR-WRITE1/register', {});
  const api = '/api/admin/readers/VR-WRITE1';
  assert.match((await call(ADMIN, 'POST', `${api}/write`, { holder_id: MEMBER })).body.error, /0\.12\.0/);
  await call(token, 'POST', '/api/reader/hello', HELLO);
  assert.equal((await call(ADMIN, 'POST', `${api}/write`, { holder_id: 'nobody' })).status, 404);

  // A test reader finds every venue's members, with the number masked.
  const found = (await call(ADMIN, 'GET', `${api}/members?q=jones`)).body.members;
  assert.deepEqual(found.map((m) => [m.name, m.card, m.venue]), [['Ann Jones', '•••• 0123', 'The Vesopa Kitchen'], ['Dai Jones', '•••• 0777', 'Pontardawe RFC']]);

  const UID = '04A1B2C3D4E5F6';
  const write = async (body, old) => {
    const { job } = (await call(ADMIN, 'POST', `${api}/write`, body)).body;
    const asked = (await call(token, 'GET', '/api/reader/jobs')).body.job;
    assert.deepEqual([asked.kind, asked.id], ['write', job.id]);
    await call(token, 'POST', `/api/reader/jobs/${job.id}/result`, { status: 'written', old, credential: { type: 'uid', value: UID, tech: 'ntag215' } });
    await new Promise((r) => setTimeout(r, 20));
    const { result } = (await call(ADMIN, 'GET', `${api}/jobs/${job.id}`)).body.job;
    return { url: asked.url, token: asked.url.split('/mc/')[1], result };
  };
  let n = 0;
  const tap = async (value, uid = UID) => {
    const id = `job-t${n += 1}00`;
    await call(till(KITCHEN), 'POST', '/api/go/readers/VR-WRITE1/jobs', { id, kind: 'identify', purpose: 'member' });
    await call(token, 'GET', '/api/reader/jobs');
    await call(token, 'POST', `/api/reader/jobs/${id}/result`, { status: 'read', credential: { type: 'tag', value, uid, tech: 'ntag215' } });
    await new Promise((r) => setTimeout(r, 20));
    return (await call(till(KITCHEN), 'GET', `/api/go/readers/VR-WRITE1/jobs/${id}`)).body.job.result;
  };

  const first = await write({ holder_id: MEMBER, name: 'Ann Jones' });
  assert.match(first.url, /^https:\/\/go\.vesopaepos\.com\/mc\/[A-Za-z0-9_-]{22}$/);
  assert.equal(first.result.outcome, 'ok');
  assert.match(first.result.message, /Written for Ann Jones, encrypted\./);
  assert.ok(!Buffer.from(first.token, 'base64url').includes(Buffer.from('105000123')) && !first.url.includes('105000123'));
  let r = await tap(first.token);
  assert.deepEqual([r.outcome, r.holder.id, r.credential.type, r.sealed], ['ok', MEMBER, 'tag', true]);
  // The number that came off the card, in admin's list (a test venue: all of it), and for Vesopa Go's own read.
  const last = async () => (await call(ADMIN, 'GET', `${api}/live`)).body.reads[0];
  assert.deepEqual([(await last()).kind, (await last()).card], ['written', '105000123']);
  await call(till(KITCHEN), 'POST', '/api/go/readers/VR-WRITE1/jobs', { id: 'job-go01', kind: 'read' });
  await call(token, 'GET', '/api/reader/jobs');
  await call(token, 'POST', '/api/reader/jobs/job-go01/result', { status: 'read', card: { scheme: 'tag', uid: UID }, credential: { type: 'tag', value: first.token, uid: UID, tech: 'ntag215' } });
  await new Promise((done) => setTimeout(done, 20));
  const go = (await call(till(KITCHEN), 'GET', '/api/go/readers/VR-WRITE1/jobs/job-go01')).body.job.result;
  assert.deepEqual([go.card.uid, go.sealed], ['105000123', true]);
  assert.match(go.message, /on an NFC card, decrypted: a member of this venue/);
  r = await tap(first.token, '04FFFFFFFFFFFF');
  assert.deepEqual([r.outcome, r.reason], ['unknown', 'tag_unknown'], 'the same code on another chip is a copy');
  assert.match(r.message, /a copy/);
  assert.notEqual((await last()).card, '105000123', 'a copy gives no number');

  // For another venue's member: this test reader says whose it is, and does not name them.
  const second = await write({ holder_id: OTHER, office: 'club@p', name: 'Dai Jones' }, first.token);
  assert.equal((await tap(first.token)).reason, 'tag_unknown', 'what was on it before is gone');
  r = await tap(second.token);
  assert.deepEqual([r.reason, r.venue, r.holder, r.sealed], ['other_venue', 'Pontardawe RFC', undefined, true]);
  assert.match(r.message, /decrypted and read correctly/);
  assert.equal((await last()).card, '500777');

  // Cancelled, but the reader was already writing: the card is known all the same.
  const { job: late } = (await call(ADMIN, 'POST', `${api}/write`, { holder_id: MEMBER, name: 'Ann Jones' })).body;
  const lateUrl = (await call(token, 'GET', '/api/reader/jobs')).body.job.url;
  assert.equal((await call(ADMIN, 'POST', `${api}/jobs/${late.id}/cancel`)).body.job.result.status, 'cancelled');
  await call(token, 'POST', `/api/reader/jobs/${late.id}/result`, { status: 'written', old: second.token, credential: { type: 'uid', value: UID, tech: 'ntag215' } });
  await new Promise((done) => setTimeout(done, 20));
  assert.equal((await call(ADMIN, 'GET', `${api}/jobs/${late.id}`)).body.job.result.status, 'written');
  const lateToken = lateUrl.split('/mc/')[1];
  assert.equal((await tap(lateToken)).outcome, 'ok');

  const wiped = await write({ erase: true }, lateToken);
  assert.match(wiped.result.message, /wiped/);
  assert.equal((await tap(lateToken)).reason, 'tag_unknown');
  // A reader cannot answer an ordinary job with "written".
  await call(till(KITCHEN), 'POST', '/api/go/readers/VR-WRITE1/jobs', { id: 'job-rd99', kind: 'read' });
  await call(token, 'GET', '/api/reader/jobs');
  assert.equal((await call(token, 'POST', '/api/reader/jobs/job-rd99/result', { status: 'written' })).status, 400);
  const page = await call('', 'GET', `/mc/${second.token}`);
  assert.equal(page.status, 200);
  assert.match(page.body, /This is a member card/);
});

test('a reader at a trading venue never writes another venue\'s member', async (t) => {
  const { call, pair } = await start(t, { customerExists: async () => true });
  const token = await pair('club@p', 'VR-CLUB01');
  await call(token, 'POST', '/api/reader/hello', HELLO);
  await call(ADMIN, 'POST', '/api/admin/readers/VR-CLUB01/register', {});
  assert.deepEqual((await call(ADMIN, 'GET', '/api/admin/readers/VR-CLUB01/members?q=jones')).body.members.map((m) => m.name), ['Dai Jones']);
  assert.equal((await call(ADMIN, 'POST', '/api/admin/readers/VR-CLUB01/write', { holder_id: MEMBER, office: KITCHEN })).status, 403);
  assert.equal((await call(ADMIN, 'POST', '/api/admin/readers/VR-CLUB01/write', { holder_id: OTHER })).status, 200);
});

test('a signed release goes up from admin, is offered over the Wi-Fi, and nothing else is taken', async (t) => {
  const { call, pair, dir } = await start(t);
  const send = ({ m, data }, who = ADMIN) => call(who, 'POST', '/api/admin/readers-firmware', data, { 'X-Reader-Release': Buffer.from(JSON.stringify(m)).toString('base64url') });
  const token = await pair(KITCHEN, 'VR-OTA001');
  await call(token, 'POST', '/api/reader/hello', HELLO);
  await call(ADMIN, 'POST', '/api/admin/readers/VR-OTA001/register', {});

  const good = release('0.13.0');
  assert.ok([401, 403].includes((await send(good, MANAGER)).status));
  assert.match((await send({ ...good, m: { ...good.m, version: '0.14.0' } })).body.error, /Not signed/);
  assert.match((await send(release('0.13.0', { key: crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey }))).body.error, /Not signed/);
  assert.match((await send({ m: good.m, data: release('0.13.0').data })).body.error, /belong together/);
  assert.match((await send(release('0.13.0', { mark: '0.12.0' }))).body.error, /not version 0\.13\.0/);
  assert.match((await send({ m: null, data: good.data })).body.error, /latest\.json/);
  assert.deepEqual(fs.readdirSync(dir), [], 'nothing kept');

  assert.deepEqual([(await send(good)).body.firmware.version, fs.readdirSync(dir).sort()], ['0.13.0', ['latest.json', 'vesopa-reader-0.13.0.bin', 'vesopa-reader-0.13.0.json']]);
  assert.equal((await send(release('0.12.5'))).status, 409, 'never an older one');

  const started = (await call(ADMIN, 'POST', '/api/admin/readers-update')).body;
  assert.deepEqual([started.started, started.readers[0].reader_id], [1, 'VR-OTA001']);
  const offer = (await call(token, 'POST', '/api/reader/hello', HELLO)).body.update;
  assert.equal(offer.version, '0.13.0');
  const file = await call(token, 'GET', '/api/reader/firmware/0.13.0');
  assert.equal(file.status, 200);
  assert.equal((await call(token, 'GET', '/api/reader/firmware/0.12.0')).status, 404, 'only the newest');
  await call(token, 'POST', '/api/reader/hello', { ...HELLO, fw: '0.13.0' });
  const { reader } = (await call(ADMIN, 'GET', '/api/admin/readers/VR-OTA001')).body;
  assert.deepEqual([reader.fw, reader.update.state, reader.update.available], ['0.13.0', 'done', false]);
});

test('kept in the database: registered, moved and read with the right statements', async () => {
  const asked = [];
  const pool = { query: async (sql, args) => { asked.push([sql.replace(/\s+/g, ' ').trim(), args]); return [/SELECT \* FROM bo_reader_devices/.test(sql) ? [{ reader_id: 'VR-A', name: 'Bar', registered_at: '2026-12-25T10:00:00Z', first_seen_at: '2026-12-24T10:00:00Z', board: '{"chip":"ESP32"}', last_read: 'broken', read_count: 3 }] : []]; } };
  let clock = Date.UTC(2026, 11, 26);
  const s = deviceStore(pool, { now: () => clock });
  await s.ready;
  assert.deepEqual([s.get('VR-A').name, s.get('VR-A').board.chip, s.get('VR-A').lastRead, s.get('VR-A').readCount], ['Bar', 'ESP32', null, 3]);
  asked.length = 0;
  s.hello('VR-A', { office: 'o', fw: '1.0.0', ip: '10.0.0.2' });
  clock += 5000;
  s.hello('VR-A', { office: 'o', fw: '1.0.0', ip: '10.0.0.2' });
  assert.equal(asked.length, 1, 'a hello every ten seconds is not a write every ten seconds');
  clock += 60000;
  s.hello('VR-A', { office: 'o', fw: '1.0.0', ip: '10.0.0.2' });
  assert.equal(asked.length, 2);
  await s.register('VR-A', { name: 'Door', by: 'x@y' });
  assert.equal(s.get('VR-A').registeredAt, Date.UTC(2026, 11, 25, 10), 'the first registration stands');
  s.noteRead('VR-A', { office: 'o', source: 'read', kind: 'google', outcome: 'ok', card: '•••• 0123' });
  assert.ok(asked.some(([sql]) => sql.startsWith('INSERT INTO bo_reader_reads')));
  assert.ok(asked.some(([sql]) => sql.startsWith('DELETE FROM bo_reader_reads')));
});
