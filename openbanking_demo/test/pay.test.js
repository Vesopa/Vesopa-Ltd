// The whole payment against a pretend bank: what is asked, and every answer
// that must not lead to a payment.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { createBank } = require('../bank');
const { createServer } = require('../server');

const pair = () => crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const ours = pair(), theirs = pair(), stranger = pair();
const PSS = { padding: crypto.constants.RSA_PKCS1_PSS_PADDING, saltLength: 32 };
const b = (x) => Buffer.from(x).toString('base64url');
const half = (v) => crypto.createHash('sha256').update(v).digest().subarray(0, 16).toString('base64url');
const part = (jwt, i) => JSON.parse(Buffer.from(jwt.split('.')[i], 'base64url'));
const good = (m, sig, key) => crypto.verify('sha256', Buffer.from(m), { key, ...PSS }, Buffer.from(sig, 'base64url'));
const config = {
  client_id: 'client', kid: 'k1', org_id: 'org', software_id: 'soft', bank_id: 'bank', token_url: 'https://as/token',
  pisp_url: 'https://rs/pisp', well_known: 'https://auth/wk', redirect_uri: 'https://demo.test/callback',
  creditor: { SchemeName: 'UK.OBIE.SortCodeAccountNumber', Identification: '00000000000000', Name: 'Shop' },
};

function setup(status = 'ACSP') {
  const calls = [];
  const http = async (method, url, o = {}) => {
    calls.push({ method, url, ...o });
    if (url === config.token_url) return { status: 200, json: { access_token: 't-' + new URLSearchParams(o.body).get('grant_type') } };
    if (url.endsWith('/domestic-payment-consents')) return { status: 201, json: { Data: { ConsentId: 'consent-1', Initiation: JSON.parse(o.body).Data.Initiation } } };
    if (url.endsWith('/domestic-payments')) return { status: 201, json: { Data: { DomesticPaymentId: 'pay-1', Status: status } } };
    if (url === config.well_known) return { status: 200, json: { issuer: 'https://auth', authorization_endpoint: 'https://x.ozoneapi.co.uk/a', jwks_uri: 'https://keystore.openbankingtest.org.uk/j' } };
    if (url.includes('keystore')) return { status: 200, json: { keys: [{ ...theirs.publicKey.export({ format: 'jwk' }), kid: 'bk', use: 'sig' }] } };
    throw new Error('unexpected ' + url);
  };
  const bank = createBank({ config, signingKey: ours.privateKey, http });
  const paid = () => calls.filter((c) => c.url.endsWith('/domestic-payments')).length;
  return { bank, calls, paid };
}
function answer(url, change = {}, key = theirs.privateKey) {
  const q = new URL(url).searchParams, t = Math.floor(Date.now() / 1000), code = 'code-1';
  const m = b(JSON.stringify({ alg: 'PS256', kid: 'bk' })) + '.' + b(JSON.stringify({
    iss: 'https://auth', aud: 'client', exp: t + 300, iat: t, nonce: q.get('nonce'), c_hash: half(code), s_hash: half(q.get('state')),
    openbanking_intent_id: 'consent-1', ...change,
  }));
  return { code, state: q.get('state'), id_token: m + '.' + crypto.sign('sha256', Buffer.from(m), { key, ...PSS }).toString('base64url') };
}

test('an approved payment is made once, for £1.00, signed by us', async () => {
  const { bank, calls, paid } = setup();
  const { sid, url } = await bank.start();
  const req = new URL(url).searchParams.get('request');
  assert.equal(part(req, 1).claims.id_token.openbanking_intent_id.value, 'consent-1');
  assert.ok(good(req.split('.').slice(0, 2).join('.'), req.split('.')[2], ours.publicKey));
  const a = answer(url);
  const r = await bank.finish(sid, a);
  assert.equal(r.ok, true);
  assert.equal(r.reference, 'pay-1');
  const pay = calls.find((c) => c.url.endsWith('/domestic-payments'));
  assert.deepEqual(JSON.parse(pay.body).Data.Initiation.InstructedAmount, { Amount: '1.00', Currency: 'GBP' });
  assert.equal(pay.headers.Authorization, 'Bearer t-authorization_code');
  const [h, none, sig] = pay.headers['x-jws-signature'].split('.');
  assert.equal(none, '');
  assert.ok(good(`${h}.${b(pay.body)}`, sig, ours.publicKey));
  await assert.rejects(bank.finish(sid, a), /already finished/);
  assert.equal(paid(), 1);
});

for (const [name, change] of Object.entries({
  'another nonce': { nonce: 'x' }, 'another code': { c_hash: 'x' }, 'another state': { s_hash: 'x' }, 'another consent': { openbanking_intent_id: 'c2' },
  'another customer of the bank': { aud: 'someone' }, 'another bank': { iss: 'https://evil' }, 'an old answer': { exp: 1 }, 'no nonce': { nonce: undefined },
})) {
  test(`no payment for ${name}`, async () => {
    const { bank, paid } = setup();
    const { sid, url } = await bank.start();
    await assert.rejects(bank.finish(sid, answer(url, change)), /did not match/);
    assert.equal(paid(), 0);
  });
}

test('no payment when the signature, state or cookie is wrong', async () => {
  const { bank, paid } = setup();
  let s = await bank.start();
  await assert.rejects(bank.finish(s.sid, answer(s.url, {}, stranger.privateKey)), /signature/);
  s = await bank.start();
  await assert.rejects(bank.finish(s.sid, { ...answer(s.url), state: 'x' }), /did not match/);
  s = await bank.start();
  await assert.rejects(bank.finish('', answer(s.url)), /expired/);
  s = await bank.start();
  await assert.rejects(bank.finish(s.sid, { ...answer(s.url), id_token: 'nonsense' }), /not complete/);
  assert.equal(paid(), 0);
});

test('refused by the customer, and rejected by the bank', async () => {
  let { bank, paid } = setup();
  let s = await bank.start();
  const r = await bank.finish(s.sid, { error: 'access_denied', state: new URL(s.url).searchParams.get('state') });
  assert.equal(r.ok, false);
  assert.equal(paid(), 0);
  ({ bank } = setup('RJCT'));
  s = await bank.start();
  assert.equal((await bank.finish(s.sid, answer(s.url))).ok, false);
});

test('no more than 40 tests an hour', async () => {
  const { bank } = setup();
  for (let i = 0; i < 40; i++) await bank.start();
  await assert.rejects(bank.start(), /Too many/);
});

test('the site: pages, the cookie, and no other site may start or finish', async (t) => {
  const { bank } = setup();
  const server = createServer({ bank, origin: 'https://demo.test' });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const at = `http://127.0.0.1:${server.address().port}`;
  const go = (p, o) => fetch(at + p, { redirect: 'manual', ...o });
  for (const p of ['/', '/callback', '/callback.js', '/home.js', '/style.css', '/logo.png', '/robots.txt']) assert.equal((await go(p)).status, 200, p);
  for (const p of ['/bank.js', '/server.js', '/../bank.js', '/constructor', '/.env']) assert.equal((await go(p)).status, 404, p);
  assert.equal((await go('/pay', { method: 'POST', headers: { origin: 'https://evil.test' } })).headers.get('location'), '/');
  assert.equal((await go('/finish', { method: 'POST' })).status, 403);
  const start = await go('/pay', { method: 'POST', headers: { origin: 'https://demo.test' } });
  assert.equal(start.status, 303);
  const cookie = start.headers.get('set-cookie');
  assert.match(cookie, /HttpOnly/);
  assert.match(cookie, /Secure/);
  const end = await go('/finish', {
    method: 'POST', headers: { origin: 'https://demo.test', cookie: cookie.split(';')[0] }, body: new URLSearchParams(answer(start.headers.get('location'))),
  });
  assert.equal((await end.json()).ok, true);
});

const KEY = 'k'.repeat(32);
async function site(t, status) {
  const made = setup(status);
  const server = createServer({ bank: made.bank, origin: 'https://demo.test', apiKey: KEY });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const at = `http://127.0.0.1:${server.address().port}`;
  const go = (p, o) => fetch(at + p, { redirect: 'manual', ...o });
  const api = async (p, form) => (await go(p, { method: form ? 'POST' : 'GET', headers: { authorization: `Bearer ${KEY}` }, body: form && new URLSearchParams(form) })).json();
  const pay = (code) => go('/pay', { method: 'POST', headers: { origin: 'https://demo.test' }, body: new URLSearchParams({ p: code }) });
  const back = async (start) => (await go('/finish', {
    method: 'POST', headers: { origin: 'https://demo.test', cookie: start.headers.get('set-cookie').split(';')[0] }, body: new URLSearchParams(answer(start.headers.get('location'))),
  })).json();
  return { ...made, go, api, pay, back };
}

test('a till asks for £12.34 and hears that it is paid, once', async (t) => {
  const { go, api, pay, back, calls, paid } = await site(t);
  const r = await api('/api/requests', { amount_minor: 1234, shop: 'Bar <b>&' });
  assert.match(r.link, /^https:\/\/demo\.test\/p\/[\w-]{22}$/);
  assert.equal((await api(`/api/requests/${r.id}`)).status, 'waiting');
  await go(`/p/${r.id}`, { method: 'HEAD' });
  assert.equal((await api(`/api/requests/${r.id}`)).status, 'waiting');
  const page = await (await go(`/p/${r.id}`)).text();
  assert.match(page, /Pay £12\.34/);
  assert.ok(page.includes('Bar &#60;b&#62;&#38;') && !page.includes('<b>'));
  assert.equal((await api(`/api/requests/${r.id}`)).status, 'opened');
  // Two phones open it: one pays, the other cannot.
  const one = await pay(r.id), two = await pay(r.id);
  assert.equal((await api(`/api/requests/${r.id}`)).status, 'at_bank');
  assert.equal((await back(one)).title, '£12.34 test payment made');
  assert.equal((await back(two)).ok, false);
  assert.equal(paid(), 1);
  assert.equal(JSON.parse(calls.find((c) => c.url.endsWith('/domestic-payments')).body).Data.Initiation.InstructedAmount.Amount, '12.34');
  assert.deepEqual(await api(`/api/requests/${r.id}`), { id: r.id, status: 'paid', reference: 'pay-1', bank_status: 'ACSP' });
  assert.equal((await api(`/api/requests/${r.id}/cancel`, {})).status, 'paid');
  assert.match(await (await go(`/p/${r.id}`)).text(), /Already paid/);
});

test('cancelled at the till: the customer cannot pay it, even from the bank', async (t) => {
  const { go, api, pay, back, paid } = await site(t);
  const r = await api('/api/requests', { amount_minor: 100, shop: 'Bar' });
  const start = await pay(r.id);
  assert.equal((await api(`/api/requests/${r.id}/cancel`, {})).status, 'cancelled');
  assert.match((await back(start)).text, /shop cancelled/);
  assert.equal((await pay(r.id)).headers.get('location'), `/p/${r.id}?problem`);
  assert.match(await (await go(`/p/${r.id}`)).text(), /Cancelled/);
  assert.equal(paid(), 0);
});

test('only the back office may ask, and only for a real amount', async (t) => {
  const { go, api } = await site(t);
  assert.equal((await go('/api/requests', { method: 'POST', body: new URLSearchParams({ amount_minor: 1, shop: 'x' }) })).status, 401);
  for (const authorization of ['Bearer ' + 'x'.repeat(32), `Bearer ${KEY}k`, `Bearer ${KEY.slice(1)}`, KEY]) {
    assert.equal((await go('/api/requests', { method: 'POST', headers: { authorization }, body: new URLSearchParams({ amount_minor: 1, shop: 'x' }) })).status, 401, authorization);
  }
  for (const amount_minor of ['0', '-5', '1.5', 'x', '1000001']) assert.ok((await api('/api/requests', { amount_minor, shop: 'x' })).error, amount_minor);
  assert.equal((await go('/p/' + 'a'.repeat(22))).status, 404);
  const none = createServer({ bank: setup().bank, origin: 'https://demo.test' });
  await new Promise((r) => none.listen(0, '127.0.0.1', r));
  t.after(() => { none.closeAllConnections(); none.close(); });
  assert.equal((await fetch(`http://127.0.0.1:${none.address().port}/api/requests`, { method: 'POST', headers: { authorization: 'Bearer ' } })).status, 401);
});

test('a rejected payment is told to the till', async (t) => {
  const { api, pay, back } = await site(t, 'RJCT');
  const r = await api('/api/requests', { amount_minor: 100, shop: 'Bar' });
  await back(await pay(r.id));
  assert.equal((await api(`/api/requests/${r.id}`)).status, 'refused');
});
