'use strict';

// A member's card in Apple Wallet on a Vesopa Reader (src/reader_apple_pass.js).

const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');

const { applePasses, readConfig, openPass, FRESH_MS } = require('../src/reader_apple_pass');
const { vesopaReaderRoutes } = require('../src/vesopa_reader');
const roles = require('../src/reader_roles');
const creds = require('../src/reader_credentials');

// PassKit's public demo card and its published reader key, and what a real iPhone answered
// (github.com/kormax/apple-vas, examples/traces/VASONLY.READ.log; key: proxmark3 vas.passkit.der).
const DEMO_TYPE = 'pass.com.passkit.pksamples.nfcdemo';
const DEMO_KEY = 'MHcCAQEEID0VR/I814rQUqWIYPEhno+3kexN/jN2n1ub+mJ6ZWyhoAoGCCqGSM49AwEHoUQDQgAEwKMBv29ByaSLiGF0FctuyB+Hs2oZ1kDIYhTVllPexNGudAlm8IWOH0e+Exc97/zBdawu7Yl+XytQONszGzAK7w==';
const DEMO_TAP = 'c0b77375d3f37956d84a538f28ac2a04b38ddc1a67d3647a4dd30abd736ea1cea8038388692e89db99e4746d872de782395640c536e79a75c47a9343da0af3937f06eeca7a865c4ad05a2c543ad2';

const TYPE = 'pass.com.vesopa.memberships';
const MEMBER = '11111111-2222-3333-4444-555555555555';
const pair = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
const env = { APPLE_WALLET_NFC_READER_KEY: pair.privateKey.export({ type: 'pkcs8', format: 'pem' }).replace(/\n/g, '\\n'), APPLE_WALLET_NFC_TYPE: TYPE };
const sha = (b) => crypto.createHash('sha256').update(b).digest();

/** What an iPhone holding our card would send at `at`. */
function tap(message, at, { type = TYPE, key = pair.publicKey, second = false } = {}) {
  const x = Buffer.from(key.export({ format: 'jwk' }).x, 'base64url');
  const once = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const secret = crypto.diffieHellman({ privateKey: once.privateKey, publicKey: key });
  const label = 'ApplePay encrypted VAS data';
  const info = second ? Buffer.from(label) : Buffer.concat([Buffer.from([13]), Buffer.from('id-aes256-GCM' + label), sha(type)]);
  const c = crypto.createCipheriv('aes-256-gcm', sha(Buffer.concat([secret, Buffer.from([0, 0, 0, 1]), info])), Buffer.alloc(16));
  if (second) c.setAAD(sha(type));
  const time = Buffer.alloc(4);
  time.writeUInt32BE(Math.floor((at - Date.UTC(2001, 0, 1)) / 1000));
  const body = Buffer.concat([c.update(Buffer.concat([time, Buffer.from(message)])), c.final()]);
  return Buffer.concat([sha(x).subarray(0, 4), Buffer.from(once.publicKey.export({ format: 'jwk' }).x, 'base64url'), body, c.getAuthTag()]).toString('hex');
}

test('a real iPhone\'s answer opens with the reader key it was made for', () => {
  const config = readConfig({ APPLE_WALLET_NFC_READER_KEY: DEMO_KEY, READER_APPLE_PASS_TYPES: DEMO_TYPE });
  assert.equal(config.enabled, true);
  assert.equal(config.types[0].hash.toString('hex'), '03b57cdb3eca0984ba9abdc2fb45d86626d87b39d33c5c6dbbc313a6347a3146');
  const p = openPass(Buffer.from(DEMO_TAP, 'hex'), config);
  assert.equal(p.message, '6d1UlFpnOc50iVKRaboDOK');
  assert.equal(new Date(p.at).toISOString().slice(0, 10), '2023-07-09');
  // The same answer, asked about another pass type, or with one bit changed: nothing.
  assert.deepEqual(openPass(Buffer.from(DEMO_TAP, 'hex'), readConfig({ APPLE_WALLET_NFC_READER_KEY: DEMO_KEY, READER_APPLE_PASS_TYPES: TYPE })), { error: 'damaged' });
  const bent = Buffer.from(DEMO_TAP, 'hex');
  bent[50] ^= 1;
  assert.deepEqual(openPass(bent, config), { error: 'damaged' });
  assert.deepEqual(openPass(Buffer.from(DEMO_TAP, 'hex'), readConfig(env)), { error: 'other_key' });
});

test('off without a key or a pass type', () => {
  assert.equal(readConfig({}).enabled, false);
  assert.equal(readConfig({ APPLE_WALLET_NFC_TYPE: TYPE }).enabled, false);
  assert.equal(readConfig({ ...env, APPLE_WALLET_NFC_TYPE: '' }).enabled, false);
  assert.deepEqual(applePasses({ env: {} }).hashes, []);
});

test('our card names its member, once, and only while it is fresh', async () => {
  const t = Date.UTC(2026, 11, 23, 12);
  const p = applePasses({ env, now: () => t, findMember: async (office, m) => (office === 'club@x' && m === '105000123' ? MEMBER : null) });
  for (const second of [false, true]) {
    const card = tap('105000123', t, { second });
    const who = await p.check('club@x', card);
    assert.deepEqual([who.outcome, who.holder.holder_kind, who.holder.holder_id], ['ok', 'member', MEMBER]);
    assert.equal((await p.check('club@x', card)).reason, 'replayed');
  }
  assert.equal((await p.check('other@x', tap('105000123', t))).reason, 'pass_no_member');
  assert.equal((await p.check('club@x', tap('105000123', t - FRESH_MS - 2000))).reason, 'pass_old');
  assert.equal((await p.check('club@x', tap('105000123', t + FRESH_MS + 2000))).reason, 'pass_old');
  assert.equal((await p.check('club@x', 'zz')).reason, 'pass_damaged');
});

test('on a reader: asked for by config, an identify job, Read a card, and the check-in role', async (t) => {
  const passes = applePasses({ env, findMember: async (o, m) => (m === '105000123' ? MEMBER : null) });
  const app = express();
  const routes = vesopaReaderRoutes({ secret: 's', officeOf: async (u) => u.email, passes });
  app.use(routes);
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(async () => { routes.close(); server.closeAllConnections?.(); await new Promise((r) => server.close(r)); });
  const call = async (token, method, path, body) => {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, { method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body ? JSON.stringify(body) : undefined });
    return { status: res.status, body: await res.json() };
  };
  const go = jwt.sign({ scope: 'terminal', office: 'club@x', officeId: 1 }, 's');
  const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-PASS01' })).body.token;

  assert.equal((await call(reader, 'POST', '/api/reader/hello', { fw: '0.10.0' })).body.config.passes, undefined, 'an older reader is left as it was');
  assert.deepEqual((await call(reader, 'POST', '/api/reader/hello', { fw: '0.11.0', passes: 1 })).body.config.passes, [sha(TYPE).toString('hex')]);

  const office = jwt.sign({ id: 1, email: 'club@x' }, 's');
  const job = async (id, kind, value, by = 'go') => {
    const [token, jobs] = by === 'go' ? [go, '/api/go/readers/VR-PASS01/jobs'] : [office, '/api/backoffice/readers/VR-PASS01/jobs'];
    assert.equal((await call(token, 'POST', jobs, { id, kind, purpose: 'loyalty' })).status, 200);
    await call(reader, 'GET', '/api/reader/jobs');
    assert.equal((await call(reader, 'POST', `/api/reader/jobs/${id}/result`, { status: 'read', credential: { type: 'vas', value, tech: 'applepass' } })).status, 200);
    await new Promise((r) => setTimeout(r, 20));
    const j = await call(token, 'GET', `${jobs}/${id}`);
    // Vesopa Go's own read gets what the member's QR code says; nobody else gets a number.
    if (by !== 'go' || kind !== 'read') assert.equal(JSON.stringify(j.body).includes('105000123'), false);
    assert.equal(j.body.job.state, 'done');
    return j.body.job.result;
  };
  const who = await job('job-id01', 'identify', tap('105000123', Date.now()));
  assert.deepEqual([who.outcome, who.holder.kind, who.holder.id, who.credential.type], ['ok', 'member', MEMBER, 'vas']);
  const link = await call(go, 'POST', '/api/go/readers/VR-PASS01/jobs/job-id01/link', { holder_id: MEMBER });
  assert.match(link.body.error, /by itself/);
  const read = await job('job-rd01', 'read', tap('105000123', Date.now()));
  assert.deepEqual([read.status, read.outcome, read.holder.id, read.card.uid], ['read', 'ok', MEMBER, '105000123']);
  const shown = await job('job-rd02', 'read', tap('105000123', Date.now()), 'office');
  assert.deepEqual([shown.status, shown.outcome, shown.holder.id, shown.card], ['read', 'ok', MEMBER, null]);
  const stranger = await job('job-rd03', 'read', tap('999', Date.now()));
  assert.deepEqual([stranger.status, stranger.card], ['error', null], 'Go says why, not a number it cannot use');
  assert.match(stranger.message, /not a member of this venue/);
  const strange = await job('job-id02', 'identify', tap('999', Date.now()));
  assert.equal(strange.outcome, 'unknown');
  assert.match(strange.message, /not a member/);

  const checkins = roles.checkinStore(null);
  const base = { office: 'club@x', readerId: 'VR-PASS01', role: 'checkin', at: Date.now(), queued: false, credentials: creds.credentialStore(null), staff: null, checkins, sun: null, passes, now: () => Date.now() };
  const ok = await roles.roleTap({ ...base, credential: { type: 'vas', value: tap('105000123', Date.now()) } });
  assert.equal(ok.outcome, 'ok');
  assert.equal(checkins.list[0].customerId, MEMBER);
  assert.equal((await roles.roleTap({ ...base, credential: { type: 'vas', value: tap('999', Date.now()) } })).outcome, 'unknown');
});
