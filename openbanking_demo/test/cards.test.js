// A card linked to a test account, and what each tap then says, against a
// pretend bank: two approvals, tokens renewed, and every way it can be refused.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { createCards } = require('../cards');
const { createServer } = require('../server');

const pair = () => crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const ours = pair(), theirs = pair();
const PSS = { padding: crypto.constants.RSA_PKCS1_PSS_PADDING, saltLength: 32 };
const b = (x) => Buffer.from(x).toString('base64url');
const half = (v) => crypto.createHash('sha256').update(v).digest().subarray(0, 16).toString('base64url');
const KEY = 'k'.repeat(32), CARD = 'a'.repeat(64), OTHER = 'b'.repeat(64), ORIGIN = 'https://demo.test';
const config = {
  client_id: 'payments', kid: 'k1', org_id: 'org', software_id: 'soft', bank_id: 'bank', token_url: 'https://as/token', pisp_url: 'https://rs/v4/pisp',
  well_known: 'https://auth/wk', redirect_uri: `${ORIGIN}/callback`, creditor: {}, cards: { client_id: 'cards', software_id: 'soft2' },
};

function setup(t, over = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'obcards-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const bank = {
    calls: [], n: 0, refreshed: 0, dead: new Set(), funds: 500, life: 3600, refreshOk: true,
    accounts: [
      { AccountId: 'eur', Currency: 'EUR', Account: [{ SchemeName: 'UK.OBIE.IBAN', Identification: 'DE1' }] },
      { AccountId: 'acc1', Currency: 'GBP', Account: [{ SchemeName: 'UK.OBIE.SortCodeAccountNumber', Identification: '10000109010102', Name: 'Luigi' }] },
    ],
    balances: [
      { Type: 'CLBD', CreditDebitIndicator: 'Credit', Amount: { Amount: '9.99', Currency: 'GBP' } },
      { Type: 'ITAV', CreditDebitIndicator: 'Credit', Amount: { Amount: '500.5', Currency: 'GBP' } },
    ], ...over,
  };
  const http = async (method, url, o = {}) => {
    bank.calls.push({ method, url, ...o });
    const bearer = (o.headers?.Authorization || '').slice(7);
    if (url === config.token_url) {
      const f = new URLSearchParams(o.body);
      if (f.get('grant_type') === 'refresh_token') {
        if (!bank.refreshOk) return { status: 400, json: { error: 'invalid_grant' } };
        bank.refreshed++;
      }
      const id = `${f.get('grant_type')}-${++bank.n}`;
      return { status: 200, json: { access_token: id, expires_in: bank.life, ...(f.get('grant_type') === 'client_credentials' ? {} : { refresh_token: `r${bank.n}` }) } };
    }
    if (bank.dead.has(bearer)) return { status: 401, json: {} };
    if (url.endsWith('/account-access-consents')) return { status: 201, json: { Data: { ConsentId: 'aac-1' } } };
    if (url.endsWith('/funds-confirmation-consents')) return { status: 201, json: { Data: { ConsentId: 'fcc-1' } } };
    if (url.endsWith('/accounts')) return { status: 200, json: { Data: { Account: bank.accounts } } };
    if (url.endsWith('/accounts/acc1/balances')) return { status: 200, json: { Data: { Balance: bank.balances } } };
    if (url.endsWith('/funds-confirmations')) return { status: 201, json: { Data: { FundsAvailableResult: { FundsAvailable: Number(JSON.parse(o.body).Data.InstructedAmount.Amount) <= bank.funds } } } };
    if (url === config.well_known) return { status: 200, json: { issuer: 'https://auth', authorization_endpoint: 'https://x.ozoneapi.co.uk/a', jwks_uri: 'https://keystore.openbankingtest.org.uk/j' } };
    if (url.includes('keystore')) return { status: 200, json: { keys: [{ ...theirs.publicKey.export({ format: 'jwk' }), kid: 'bk', use: 'sig' }] } };
    throw new Error('unexpected ' + url);
  };
  const file = path.join(dir, 'cards.json');
  const make = () => createCards({ config, signingKey: ours.privateKey, http, file });
  return { bank, file, make, cards: make() };
}
function answer(url, consent, change = {}) {
  const q = new URL(url).searchParams, t = Math.floor(Date.now() / 1000), code = 'code-1';
  const m = b(JSON.stringify({ alg: 'PS256', kid: 'bk' })) + '.' + b(JSON.stringify({
    iss: 'https://auth', aud: 'cards', exp: t + 300, iat: t, nonce: q.get('nonce'), c_hash: half(code), s_hash: half(q.get('state')), openbanking_intent_id: consent, ...change,
  }));
  return { code, state: q.get('state'), id_token: m + '.' + crypto.sign('sha256', Buffer.from(m), { key: theirs.privateKey, ...PSS }).toString('base64url') };
}
const no = (url) => ({ error: 'access_denied', state: new URL(url).searchParams.get('state') });
async function link(cards, card = CARD) {
  const one = await cards.start(cards.offer(card, 'Visa 1234'));
  const two = await cards.finish(one.sid, answer(one.url, 'aac-1'));
  return { one, two, end: await cards.finish(two.sid, answer(two.next, 'fcc-1')) };
}

test('two approvals link a card; a tap then says the balance and whether there is enough', async (t) => {
  const { cards, bank, make, file } = setup(t);
  assert.deepEqual(await cards.check(CARD, 1000), { linked: false });
  const { one, two, end } = await link(cards);
  assert.equal(new URL(one.url).searchParams.get('scope'), 'openid accounts');
  assert.equal(new URL(two.next).searchParams.get('scope'), 'openid fundsconfirmations');
  assert.equal(new URL(one.url).searchParams.get('client_id'), 'cards');
  assert.equal(end.title, 'Visa 1234 is linked');
  const asked = JSON.parse(bank.calls.find((c) => c.url.endsWith('/funds-confirmation-consents')).body);
  assert.equal(asked.Data.DebtorAccount.Identification, '10000109010102');
  const all = { linked: true, account: '0102', balance: { amount: '500.50', currency: 'GBP' }, enough: true, funds_check: true };
  assert.deepEqual(await cards.check(CARD, 1000), all);
  assert.deepEqual(await cards.check(CARD, 50001), { ...all, enough: false });
  assert.deepEqual(await cards.check(OTHER, 1000), { linked: false });
  // Kept over a restart, for this app only, and gone when unlinked.
  assert.deepEqual(await make().check(CARD, 1000), all);
  if (process.platform !== 'win32') assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  assert.equal(cards.unlink(CARD), true);
  assert.deepEqual(await make().check(CARD, 1000), { linked: false });
  assert.ok(!bank.calls.some((c) => /payment/.test(c.url)));
});

test('a token that has run out is renewed once for taps at the same time, and kept', async (t) => {
  const { cards, bank, make } = setup(t, { life: 1 });
  await link(cards);
  bank.life = 3600;
  const [x, y] = await Promise.all([cards.check(CARD, 100), cards.check(CARD, 100)]);
  assert.ok(x.enough && y.enough);
  assert.equal(bank.refreshed, 2);  // the balance's and the funds check's, one each
  await make().check(CARD, 100);
  assert.equal(bank.refreshed, 2);
  // Refused though it should still work: renewed, and asked again.
  const used = bank.calls.filter((c) => c.url.endsWith('/balances')).pop().headers.Authorization.slice(7);
  bank.dead.add(used);
  assert.equal((await make().check(CARD, 100)).balance.amount, '500.50');
});

test('access ended at the bank: link again, never an old balance', async (t) => {
  const { cards, bank } = setup(t, { life: 1 });
  await link(cards);
  bank.refreshOk = false;
  assert.deepEqual(await cards.check(CARD, 100), { linked: false, ended: true });
});

test('money owed, no balance, and a bank that does not answer', async (t) => {
  const { cards, bank } = setup(t);
  await link(cards);
  bank.balances = [{ Type: 'ITAV', CreditDebitIndicator: 'Debit', Amount: { Amount: '12.00', Currency: 'GBP' } }];
  assert.equal((await cards.check(CARD, 100)).balance.amount, '-12.00');
  bank.balances = [];
  await assert.rejects(cards.check(CARD, 100), /no balance/);
});

test('refused: the first links nothing, the second leaves the balance', async (t) => {
  const { cards } = setup(t);
  const one = await cards.start(cards.offer(CARD, 'Visa 1234'));
  assert.equal((await cards.finish(one.sid, no(one.url))).ok, false);
  assert.deepEqual(await cards.check(CARD, 100), { linked: false });
  const again = await cards.start(cards.offer(CARD, 'Visa 1234'));
  const two = await cards.finish(again.sid, answer(again.url, 'aac-1'));
  assert.equal((await cards.finish(two.sid, no(two.next))).title, 'Only the balance is linked');
  const r = await cards.check(CARD, 100);
  assert.deepEqual([r.balance.amount, r.enough, r.funds_check], ['500.50', null, false]);
});

test('an answer for something else links nothing, and no page works twice', async (t) => {
  const { cards } = setup(t);
  for (const change of [{ nonce: 'x' }, { openbanking_intent_id: 'aac-2' }, { aud: 'payments' }]) {
    const one = await cards.start(cards.offer(CARD, 'Visa 1234'));
    await assert.rejects(cards.finish(one.sid, answer(one.url, 'aac-1', change)), /did not match/);
    await assert.rejects(cards.finish(one.sid, answer(one.url, 'aac-1')), /expired/);
  }
  await assert.rejects(cards.start('a'.repeat(22)), /run out/);
  assert.deepEqual(await cards.check(CARD, 100), { linked: false });
});

test('the site: only the back office may ask, and the pages lead through both approvals', async (t) => {
  const { cards } = setup(t);
  const server = createServer({ bank: { finish: async () => { throw new Error('not a payment'); } }, cards, origin: ORIGIN, apiKey: KEY });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const go = (p, o) => fetch(`http://127.0.0.1:${server.address().port}${p}`, { redirect: 'manual', ...o });
  const api = (p, form, key = KEY) => go(p, { method: 'POST', headers: { authorization: `Bearer ${key}` }, body: new URLSearchParams(form) });
  for (const key of ['', 'x'.repeat(32), KEY + 'k', KEY.slice(1)]) assert.equal((await api('/api/cards/check', { card: CARD, amount_minor: 100 }, key)).status, 401);
  assert.equal((await api('/api/cards/check', { card: '4242424242424242', amount_minor: 100 })).status, 400);
  for (const amount_minor of ['0', '-1', '1.5', 'x']) assert.equal((await api('/api/cards/check', { card: CARD, amount_minor })).status, 400);

  const { link: page } = await (await api('/api/cards/link', { card: CARD, label: 'Visa <1234>' })).json();
  assert.match(page, /^https:\/\/demo\.test\/link\/[\w-]{22}$/);
  const html = await (await go(new URL(page).pathname)).text();
  assert.ok(html.includes('Link Visa &#60;1234&#62;') && !html.includes('{{'));
  const post = (p, form, cookie) => go(p, { method: 'POST', headers: { origin: ORIGIN, ...(cookie ? { cookie } : {}) }, body: new URLSearchParams(form) });
  assert.equal((await go('/link', { method: 'POST', headers: { origin: 'https://evil.test' }, body: new URLSearchParams({ code: page.slice(-22) }) })).headers.get('location'), '/');
  const first = await post('/link', { code: page.slice(-22) });
  let cookie = first.headers.get('set-cookie').split(';')[0];
  const mid = await post('/finish', answer(first.headers.get('location'), 'aac-1'), cookie);
  const said = await mid.json();
  assert.equal(said.sid, undefined);
  assert.match(said.next, /ozoneapi/);
  cookie = mid.headers.get('set-cookie').split(';')[0];
  assert.equal((await (await post('/finish', answer(said.next, 'fcc-1'), cookie)).json()).ok, true);
  assert.equal((await (await api('/api/cards/check', { card: CARD, amount_minor: 100 })).json()).enough, true);
  // Used: the page is gone.
  assert.equal((await go(new URL(page).pathname)).status, 404);
  assert.equal((await (await api('/api/cards/unlink', { card: CARD })).json()).unlinked, true);
});
