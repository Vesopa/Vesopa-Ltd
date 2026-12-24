// One card, one Apple Account (src/wallet_account_lock.js), against a made-up
// iPhone that signs as a real one was seen to.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const express = require('express');

const L = require('../src/wallet_account_lock');
const A = require('../src/wallet_apple');

const sha = (b) => crypto.createHash('sha256').update(b).digest();

function phone({ rp = L.RELYING_PARTY, flags = 0x1d, type = 'webauthn.get' } = {}) {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const { x, y } = publicKey.export({ format: 'jwk' });
  const raw = Buffer.concat([Buffer.from([4]), Buffer.from(x, 'base64url'), Buffer.from(y, 'base64url')]);
  const client = Buffer.from(JSON.stringify({ type, challenge: Buffer.from(crypto.randomUUID().toUpperCase()).toString('base64url'), origin: rp }));
  const auth = Buffer.concat([sha(rp), Buffer.from([flags, 0, 0, 0, 0])]);
  const signature = crypto.sign('sha256', Buffer.concat([auth, sha(client)]), privateKey);
  return {
    raw, keyHash: sha(raw).toString('hex'), spki: publicKey.export({ type: 'spki', format: 'der' }),
    proof: { clientDataJSON: client.toString('base64url'), authenticatorData: auth.toString('base64url'), signature: signature.toString('base64') },
  };
}

test('the proof is found however the phone wraps it, and is passed on as written', () => {
  for (let i = 0; i < 12; i += 1) { // signatures vary in length
    const p = phone();
    const hex = Buffer.from(JSON.stringify(p.proof)).toString('hex');
    for (const body of [
      { ...p.proof, keyHash: p.keyHash },
      { fidoProfile: { keyHash: p.keyHash.toUpperCase() }, issuerBindingData: hex },
      { assertion: { response: p.proof }, publicKey: p.spki.toString('base64') },
      { data: Buffer.from(JSON.stringify({ response: p.proof, key: p.raw.toString('base64url') })).toString('base64') },
      JSON.stringify([{ response: p.proof }, { publicKey: p.raw.toString('hex') }]),
    ]) {
      const got = L.readProof(body);
      assert.equal(got.problem, undefined);
      assert.equal(got.keyHash, p.keyHash);
      assert.deepEqual(JSON.parse(Buffer.from(got.binding, 'hex')), p.proof);
    }
  }
});

test('a wrong proof locks nothing', () => {
  const p = phone(); const other = phone();
  const no = (body, why) => assert.match(L.readProof(body).problem, why);
  no({}, /no signed proof/); no('hello', /no signed proof/); no(null, /no signed proof/);
  no({ ...p.proof }, /does not name the key/);
  no({ ...p.proof, keyHash: other.keyHash }, /does not name the key/);
  no({ ...p.proof, signature: other.proof.signature, keyHash: p.keyHash }, /does not name the key/);
  no({ ...p.proof, signature: 'AAAA', keyHash: p.keyHash }, /does not name the key/);
  const elsewhere = phone({ rp: 'com.passkit' }); no({ ...elsewhere.proof, keyHash: elsewhere.keyHash }, /somebody else/);
  const silent = phone({ flags: 0x19 }); no({ ...silent.proof, keyHash: silent.keyHash }, /Face ID/);
  const local = phone({ flags: 0x05 }); no({ ...local.proof, keyHash: local.keyHash }, /iCloud/);
  const made = phone({ type: 'webauthn.create' }); no({ ...made.proof, keyHash: made.keyHash }, /sign-in/);
  let deep = p.proof; for (let i = 0; i < 5000; i += 1) deep = { deep };
  no(deep, /no signed proof/);
});

test('the link and the account number', () => {
  const link = L.sessionLink({
    account: 'abc', session: '123', callbackURL: 'https://x.test/r', passTypeIdentifier: 'pass.t', teamIdentifier: 'T',
    name: 'Clwb Pontardawe ŵ', now: new Date('2026-12-24T01:56:40.123Z'),
  });
  const [address, ask] = link.split('#');
  assert.equal(address, 'https://wallet.apple.com/securePassSession');
  assert.deepEqual(JSON.parse(Buffer.from(ask, 'base64')), {
    fidoProfile: { relyingPartyIdentifier: 'com.vesopa', accountHash: 'abc' }, creationTimestamp: '2026-12-24T01:56:40Z',
    sessionIdentifier: '123', callbackURL: 'https://x.test/r', passTypeIdentifier: 'pass.t', teamIdentifier: 'T', displayableName: 'Clwb Pontardawe ŵ',
  });
  const one = L.accountHash('s', 'club@x', '7');
  assert.match(one, /^[0-9A-Za-z]{22}$/);
  assert.equal(one, L.accountHash('s', 'club@x', '7'));
  assert.notEqual(one, L.accountHash('s', 'club@x', '8'));
  assert.notEqual(one, L.accountHash('s', 'other@x', '7'));
  assert.match(L.newSession(), /^\d{1,39}$/);
});

test('the trial page: one phone, one card, nothing without the key', async (t) => {
  const logDir = fs.mkdtempSync(path.join(os.tmpdir(), 'lock-'));
  const KEY = 'trial_key_for_tests_only';
  let now = Date.now(); const asked = [];
  const real = A.buildPkpass;
  A.buildPkpass = (o) => { asked.push(o); return { bytes: Buffer.from('PK') }; }; // signing has its own tests
  t.after(() => { A.buildPkpass = real; });
  const config = { configured: true, teamId: 'G238FR2ZC9', types: {}, passTypes: {}, webServiceUrl: 'https://live.test', nfcKinds: [] };
  const serve = async (env) => {
    const app = express(); app.use(express.json());
    app.use(L.trialRoutes({ config, secret: 's', assetsDir: '.', env, logDir, clock: () => now }));
    const s = http.createServer(app); await new Promise((r) => s.listen(0, '127.0.0.1', r)); t.after(() => s.close());
    return `http://127.0.0.1:${s.address().port}`;
  };
  for (const env of [{}, { APPLE_WALLET_LOCK_TRIAL: 'short' }]) {
    assert.equal((await fetch(`${await serve(env)}/wallet/lock/try/${KEY}`)).status, 404);
  }
  const base = await serve({ APPLE_WALLET_LOCK_TRIAL: KEY });
  assert.equal((await fetch(`${base}/wallet/lock/try/wrong_key_wrong_key_wr`)).status, 404);
  const page = await (await fetch(`${base}/wallet/lock/try/${KEY}`)).text();
  const ask = JSON.parse(Buffer.from(/securePassSession#([\w+/=]+)/.exec(page)[1], 'base64'));
  const id = ask.sessionIdentifier; const card = `${base}/wallet/lock/card/${id}.pkpass`;
  const say = (body) => fetch(`${base}/wallet/lock/reply/${id}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  const status = async () => (await (await fetch(`${base}/wallet/lock/status/${id}`)).json()).status;
  assert.ok(ask.callbackURL.endsWith(`/wallet/lock/reply/${id}`));
  assert.equal((await fetch(card)).status, 404); assert.equal(await status(), 'waiting');
  await say({ hello: 1 }); assert.equal(await status(), 'unread'); assert.equal((await fetch(card)).status, 404);
  const p = phone();
  assert.equal((await say({ ...p.proof, keyHash: p.keyHash })).status, 200); assert.equal(await status(), 'locked');
  const q = phone(); assert.equal((await say({ ...q.proof, keyHash: q.keyHash })).status, 409, 'a second account is refused');
  assert.equal((await fetch(card)).status, 200);
  assert.equal(asked[0].lock.fidoProfile.keyHash, p.keyHash);
  assert.equal(asked[0].lock.fidoProfile.accountHash, ask.fidoProfile.accountHash);
  assert.equal(asked[0].lock.sharingProhibited, true);
  assert.equal(asked[0].config.webServiceUrl, '');
  assert.equal(fs.readdirSync(logDir).length > 0, true);
  const code = await fetch(`${base}/wallet/lock/second/${id}.svg`);
  assert.equal(code.status, 200); assert.match(await code.text(), /<svg/);
  now += 11 * 60000; assert.equal(await status(), 'locked', 'a day for the second phone');
  now += 24 * 3600000; assert.equal(await status(), 'ended'); assert.equal((await say({})).status, 404);
});
