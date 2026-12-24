// One card, one Apple Account (src/wallet_account_lock.js), against a made-up
// iPhone that signs as a real one was seen to.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');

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


test('who can be asked to tie a card', () => {
  const ios = (v, rest = 'Version/26.5 Mobile/15E148 Safari/604.1') => `Mozilla/5.0 (iPhone; CPU iPhone OS ${v} like Mac OS X) AppleWebKit/605.1.15 ${rest}`;
  assert.equal(L.canLink(ios('26_5_2')), true); assert.equal(L.canLink(ios('17_0')), true);
  assert.equal(L.canLink(ios('26_5_2', 'CriOS/159.0 Mobile/15E148 Safari/604.1')), true);
  assert.equal(L.canLink(ios('16_7')), false);
  assert.equal(L.canLink('VesopaLoyalty (iPhone)'), false); assert.equal(L.canLink('VesopaLoyalty (iPhone; iOS 26.5)'), false);
  assert.equal(L.canLink('Mozilla/5.0 (Linux; Android 16)'), false); assert.equal(L.canLink(undefined), false);
});

test('an answer that cannot be read is noted by its shape only', () => {
  const s = L.shapeOf({ publicKey: 'SECRETSECRET', list: [1, { a: 'SECRET' }], n: null });
  assert.equal(s, '{publicKey: text 12, list: [number, {a: text 6}], n: null}');
});

// ---- The members' own cards, through the real routes ------------------------------------

const UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_5_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5 Mobile/15E148 Safari/604.1';
const SECRET = 'test-secret';

/** The lock table, and a pass row, as the statements in the code use them. */
function database() {
  const locks = new Map(); const events = []; let now = 1000;
  const pass = { id: 'p1', office: 'club@x', kind: 'loyalty', subject_id: '7', apple_serial: 'serial-1', apple_auth_token: 'tok-1', card_number: '99', apple_updated_at: null, tag: 1 };
  const run = async (sql, a = []) => {
    const q = sql.replace(/\s+/g, ' ').trim();
    const by = (s) => [...locks.values()].find((r) => r.session_id === s);
    if (/^INSERT INTO epos_wallet_account_locks/.test(q)) {
      const k = a.slice(0, 3).join('|'); const r = locks.get(k);
      if (!r) locks.set(k, { office: a[0], kind: a[1], subject_id: a[2], generation: 1, session_id: a[3], until: now + 900, key_hash: null, binding: null, problem: null });
      else if (!r.key_hash) { if (!r.until || r.until < now) { r.session_id = a[3]; r.problem = null; } r.until = now + 900; }
      return [{ affectedRows: 1 }];
    }
    if (/^SELECT \* FROM epos_wallet_account_locks WHERE office/.test(q)) { const r = locks.get(a.join('|')); return [r ? [{ ...r }] : []]; }
    if (/^SELECT \* FROM epos_wallet_account_locks WHERE session_id/.test(q)) { const r = by(a[0]); return [r && r.until >= now ? [{ ...r }] : []]; }
    if (/SET problem = \? WHERE session_id/.test(q)) { const r = by(a[1]); if (r && !r.key_hash) r.problem = a[0]; return [{ affectedRows: 1 }]; }
    if (/SET key_hash = \?/.test(q)) { const r = by(a[2]); if (!r || r.key_hash) return [{ affectedRows: 0 }]; Object.assign(r, { key_hash: a[0], binding: a[1], locked_at: new Date(), problem: null }); return [{ affectedRows: 1 }]; }
    if (/SET generation = generation \+ 1/.test(q)) { const r = locks.get(a.join('|')); if (!r || !r.key_hash) return [{ affectedRows: 0 }]; Object.assign(r, { generation: r.generation + 1, key_hash: null, binding: null, session_id: null, until: 0 }); return [{ affectedRows: 1 }]; }
    assert.doesNotMatch(q, /epos_wallet_account_locks/, 'a statement this test does not know');
    if (/INTO epos_wallet_events/.test(q)) { events.push(a); return [{}]; }
    if (/FROM epos_wallet_events/.test(q)) return [[{ added: 0, fetched: 0 }]];
    if (/FROM epos_wallet_passes/.test(q)) return [[pass]];
    if (/FROM epos_wallet_devices/.test(q)) return [[]];
    return [[]];
  };
  return { pool: { query: run, execute: run }, locks, events, wait: (s) => { now += s; } };
}

async function server(t, { mode, nfc, db = database() }) {
  const was = { build: A.buildPkpass, config: A.cachedConfig, edition: A.nfcEdition, env: process.env.APPLE_WALLET_ACCOUNT_LOCK };
  const built = [];
  A.cachedConfig = () => ({ configured: true, problems: [], teamId: 'G238FR2ZC9', certDir: '.', webServiceUrl: '', nfcType: 'pass.test.nfc', nfcKey: 'k', nfcCer: 'x', nfcKinds: ['loyalty', 'customer'] });
  A.nfcEdition = (c, kind) => nfc && kind === 'loyalty';
  A.buildPkpass = (o) => { built.push(o); return { bytes: Buffer.from('PK'), serial: o.serial, authToken: 'tok-1', passTypeIdentifier: 'pass.test' }; };
  if (mode) process.env.APPLE_WALLET_ACCOUNT_LOCK = mode; else delete process.env.APPLE_WALLET_ACCOUNT_LOCK;
  const { appleWalletRoutes } = require('../src/wallet_apple_service');
  const brand = { office: 'club@x', issuer_name: 'Pontardawe <RFC>', homepage_url: 'https://pontardawerfc.com', apple_enabled: 1 };
  const app = express(); app.use(express.json());
  app.use(appleWalletRoutes({ pool: db.pool, secret: SECRET, core: {
    readBrand: async () => brand, readProgramBrand: async () => brand,
    loadSubject: async (o, k, id) => ({ id, name: 'Test', card_number: '99' }), shortLink: () => 'https://x.test/wallet/s/t',
  } }));
  const s = http.createServer(app); await new Promise((r) => s.listen(0, '127.0.0.1', r));
  t.after(() => { s.close(); A.buildPkpass = was.build; A.cachedConfig = was.config; A.nfcEdition = was.edition; if (was.env === undefined) delete process.env.APPLE_WALLET_ACCOUNT_LOCK; else process.env.APPLE_WALLET_ACCOUNT_LOCK = was.env; });
  const base = `http://127.0.0.1:${s.address().port}`;
  const token = jwt.sign({ scope: 'wallet', office: 'club@x', kind: 'loyalty', sub: '7' }, SECRET);
  const staff = jwt.sign({ email: 'club@x', role: 'owner' }, SECRET);
  const get = (url, ua = UA, headers = {}) => fetch(base + url, { redirect: 'manual', headers: { 'User-Agent': ua, ...headers } });
  const open = (ua, extra = '') => get(`/wallet/c/${token}?apple=1${extra}`, ua);
  const page = async () => {
    const h = await (await open()).text(); const m = /securePassSession#([\w+/=]+)/.exec(h);
    return { html: h, ask: m && JSON.parse(Buffer.from(m[1], 'base64')) };
  };
  const answer = (ask, p) => fetch(`${base}${new URL(ask.callbackURL).pathname}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(p) });
  return { base, db, built, open, page, answer, get, staff, last: () => built[built.length - 1] };
}
const signed = (p) => ({ ...p.proof, keyHash: p.keyHash });

test('off: every card is given out as before, and there is nothing to answer', async (t) => {
  for (const nfc of [false, true]) {
    const s = await server(t, { mode: '', nfc });
    const r = await s.open(); assert.equal(r.headers.get('content-type'), 'application/vnd.apple.pkpass');
    assert.equal(s.last().lock, null); assert.equal(s.last().nfc, nfc);
    assert.equal((await s.get('/wallet/c/lock/status/1')).status, 404);
  }
});

test('the tap card is only given out tied to one Apple Account', async (t) => {
  const s = await server(t, { mode: 'tap', nfc: true });
  const { html, ask } = await s.page();
  assert.ok(ask, 'a browser is given the page'); assert.equal(s.built.length, 0);
  assert.match(html, /Pontardawe &lt;RFC&gt; card/); assert.equal(ask.passTypeIdentifier, 'pass.test.nfc');
  assert.match(new URL(ask.callbackURL).pathname, /^\/wallet\/c\//, "the club's own address lets only /wallet/c/ through");
  // Everybody who cannot tie one gets the standard card, never an untied tap card.
  for (const [ua, extra] of [['VesopaLoyalty (iPhone)', ''], [UA.replace('26_5_2', '16_7'), ''], [UA, '&card=standard'], [UA.replace('iPhone;', 'iPad;').replace('iPhone OS', 'OS'), '']]) {
    assert.equal((await s.open(ua, extra)).headers.get('content-type'), 'application/vnd.apple.pkpass');
    assert.equal(s.last().nfc, false); assert.equal(s.last().lock, null);
  }
  assert.equal((await s.get('/wallet/apple/club%40x/loyalty/7.pkpass')).status, 200); assert.equal(s.last().nfc, false, 'nor from a link built by hand');
  // Safari loads the page again on the way back from Wallet: the same session.
  assert.equal((await s.page()).ask.sessionIdentifier, ask.sessionIdentifier);

  const status = async () => (await (await s.get(`/wallet/c/lock/status/${ask.sessionIdentifier}`)).json()).status;
  assert.equal(await status(), 'waiting');
  assert.equal((await s.answer(ask, { strange: 'thing' })).status, 200); assert.equal(await status(), 'unread');
  const mine = phone(); const theirs = phone();
  assert.equal((await s.answer(ask, signed(mine))).status, 200); assert.equal(await status(), 'locked');
  assert.equal((await s.answer(ask, signed(mine))).status, 200, 'the same phone saying it twice');
  assert.equal((await s.answer(ask, signed(theirs))).status, 409, 'another account is refused');
  // Now the link gives the card, tied, to anybody who asks, the app too.
  for (const ua of [UA, 'VesopaLoyalty (iPhone)']) {
    await s.open(ua); assert.equal(s.last().nfc, true);
    assert.equal(s.last().lock.fidoProfile.keyHash, mine.keyHash); assert.equal(s.last().lock.fidoProfile.accountHash, ask.fidoProfile.accountHash);
    assert.equal(s.last().lock.sharingProhibited, true); assert.equal(s.last().lock.issuerBindingData.learnMoreURL, 'https://pontardawerfc.com');
  }
  assert.ok(!JSON.stringify(s.db.events).includes('thing'), 'what a phone said is not kept in the log');
});

test('staff untie a card: the old phone gets a void one, the next account its own key', async (t) => {
  const s = await server(t, { mode: 'tap', nfc: true });
  const first = (await s.page()).ask; await s.answer(first, signed(phone()));
  const untie = (headers) => fetch(`${s.base}/api/wallet/apple/loyalty/7/lock`, { method: 'DELETE', headers });
  assert.equal((await untie({})).status, 401, 'staff only');
  assert.equal((await untie({ Authorization: `Bearer ${s.staff}` })).status, 200);
  assert.equal((await untie({ Authorization: `Bearer ${s.staff}` })).status, 404, 'nothing left to untie');
  const held = await s.get('/v1/passes/pass.test.nfc/serial-1.nfc', UA, { Authorization: 'ApplePass tok-1' });
  assert.equal(held.status, 200); assert.equal(s.last().nfc, true); assert.equal(s.last().lock.voided, true);
  assert.ok('nfc' in s.last().lock && s.last().lock.nfc === undefined, 'and no tap left on it');
  assert.equal((await s.answer(first, signed(phone()))).status, 404, 'an old session is over');
  const next = (await s.page()).ask;
  assert.notEqual(next.fidoProfile.accountHash, first.fidoProfile.accountHash); assert.notEqual(next.sessionIdentifier, first.sessionIdentifier);
  const p = phone(); await s.answer(next, signed(p)); await s.open(); assert.equal(s.last().lock.fidoProfile.keyHash, p.keyHash);
});

test('a page left open runs out, and no lock table means the standard card', async (t) => {
  const s = await server(t, { mode: 'tap', nfc: true });
  const { ask } = await s.page(); s.db.wait(1000);
  assert.equal((await s.answer(ask, signed(phone()))).status, 404);
  assert.notEqual((await s.page()).ask.sessionIdentifier, ask.sessionIdentifier);
  const db = database(); const run = db.pool.query;
  const none = async (q, a) => { if (/account_locks/.test(q)) throw Object.assign(new Error('no such table'), { code: 'ER_NO_SUCH_TABLE' }); return run(q, a); };
  db.pool = { query: none, execute: none };
  const b = await server(t, { mode: 'tap', nfc: true, db });
  assert.equal((await b.open()).headers.get('content-type'), 'application/vnd.apple.pkpass'); assert.equal(b.last().nfc, false);
});

test('"all" ties the standard card too, for staging', async (t) => {
  const s = await server(t, { mode: 'all', nfc: false });
  const { ask } = await s.page(); assert.ok(ask); const p = phone(); await s.answer(ask, signed(p));
  await s.open(); assert.equal(s.last().nfc, false); assert.equal(s.last().lock.fidoProfile.keyHash, p.keyHash);
});
