'use strict';

// A card check on a Vesopa Reader (src/reader_card_check.js): what is on the
// card, then its TEST account in Open Banking's sandbox. No payment, test
// venues only, and the test bank site never hears what the card says.

const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const vm = require('node:vm');
const express = require('express');
const jwt = require('jsonwebtoken');
const { vesopaReaderRoutes } = require('../src/vesopa_reader');
const real = require('../src/reader_card_check');

const SECRET = 'test-secret';
const KEY = 'k'.repeat(40);
const env = { k: process.env.OPENBANKING_DEMO_KEY, u: process.env.OPENBANKING_DEMO_URL };
process.env.OPENBANKING_DEMO_KEY = KEY;
delete process.env.OPENBANKING_DEMO_URL;
test.after(() => { for (const [n, v] of [['OPENBANKING_DEMO_KEY', env.k], ['OPENBANKING_DEMO_URL', env.u]]) if (v === undefined) delete process.env[n]; else process.env[n] = v; });

async function venue(t, { office = 'kitchen@x', enabled = true } = {}) {
  const bank = { answer: { linked: false }, checks: [], links: [], unlinked: [], stripe: 0 };
  const cardCheck = {
    ...real, enabled: () => enabled,
    check: async (code, amount) => { bank.checks.push([code, amount]); if (bank.answer instanceof Error) throw bank.answer; return bank.answer; },
    link: async (code, label) => { bank.links.push([code, label]); return 'https://openbankingdemo.vesopa.com/link/x'; },
    unlink: async (code) => { bank.unlinked.push(code); return { unlinked: true }; },
  };
  const stripeTest = { enabled: () => true, createTestPayment: async () => { bank.stripe++; return { status: 'succeeded', id: 'pi' }; } };
  const app = express();
  const routes = vesopaReaderRoutes({ secret: SECRET, now: () => Date.UTC(2026, 11, 26), officeOf: async (u) => u.email, isTestOffice: (o) => o === 'kitchen@x', venueName: async () => 'Kitchen', cardCheck, stripeTest });
  app.use(routes);
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(async () => { routes.close(); server.closeAllConnections(); await new Promise((r) => server.close(r)); });
  const call = async (token, method, p, body) => {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${p}`, { method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body ? JSON.stringify(body) : undefined });
    return { status: res.status, body: await res.json() };
  };
  const go = jwt.sign({ scope: 'terminal', office, officeId: 1 }, SECRET);
  const user = jwt.sign({ email: office, role: 'manager' }, SECRET);
  const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-CARD01', name: 'Bar', device_id: 'd1' })).body.token;
  await call(reader, 'POST', '/api/reader/hello', { fw: '0.12.4' });
  const at = '/api/backoffice/readers/VR-CARD01/jobs';
  const start = (id = 'chk-0001', amount = 1000) => call(user, 'POST', at, { id, kind: 'check', amount_minor: amount });
  const tap = async (id, card = { scheme: 'visa', last4: '1234', expiry: '09/28' }) => {
    await start(id);
    const job = (await call(reader, 'GET', '/api/reader/jobs')).body.job;
    await call(reader, 'POST', `/api/reader/jobs/${id}/result`, { status: 'approved', message: 'Approved (test): no money taken', card });
    for (let i = 0; i < 50; i++) {
      const j = (await call(user, 'GET', `${at}/${id}`)).body.job;
      if (j.result.check.state !== 'pending') return { job, j };
      await new Promise((r) => setTimeout(r, 5));
    }
    return assert.fail('still pending');
  };
  return { bank, call, go, user, reader, at, start, tap };
}
const LINKED = { linked: true, account: '0102', balance: { amount: '500.50', currency: 'GBP' }, enough: true, funds_check: true };

test('a tap is read as ever, then checked: in date, test balance, enough', async (t) => {
  const v = await venue(t);
  v.bank.answer = LINKED;
  const { job, j } = await v.tap('chk-0001');
  // Any firmware reads it: to the reader it is a training payment.
  assert.deepEqual(job, { id: 'chk-0001', kind: 'pay', amount_minor: 1000, currency: 'GBP', test: true });
  assert.equal(j.kind, 'check');
  assert.equal(j.result.status, 'read');
  assert.deepEqual(j.result.check, { state: 'linked', in_date: true, account: '0102', balance: { amount: '500.50', currency: 'GBP' }, enough: true });
  assert.equal(v.bank.stripe, 0);
  // The site hears a code, the same at every tap, and nothing of the card.
  const [code, amount] = v.bank.checks[0];
  assert.match(code, /^[0-9a-f]{64}$/);
  assert.equal(amount, 1000);
  await v.tap('chk-0002');
  await v.tap('chk-0003', { scheme: 'visa', last4: '1234', expiry: '09/28', wallet: true });
  assert.equal(v.bank.checks[1][0], code);
  assert.notEqual(v.bank.checks[2][0], code);
  const row = (await v.call(v.user, 'GET', '/api/backoffice/readers')).body.readers[0];
  assert.equal(row.card_check, true);
  assert.equal(row.recent[2].result.check.state, 'linked');
});

test('a card not linked yet gets a link page; unlinking is the card\'s own', async (t) => {
  const v = await venue(t);
  const { j } = await v.tap('chk-0001');
  assert.equal(j.result.check.state, 'not_linked');
  assert.equal((await v.call(v.user, 'POST', `${v.at}/chk-0001/link-account`)).body.link, 'https://openbankingdemo.vesopa.com/link/x');
  assert.deepEqual(v.bank.links, [[v.bank.checks[0][0], 'Visa •••• 1234']]);
  v.bank.answer = LINKED;
  await v.tap('chk-0002');
  assert.equal((await v.call(v.user, 'POST', `${v.at}/chk-0002/unlink-account`)).status, 200);
  assert.deepEqual(v.bank.unlinked, [v.bank.checks[0][0]]);
  assert.deepEqual((await v.call(v.user, 'GET', `${v.at}/chk-0002`)).body.job.result.check, { state: 'not_linked', in_date: true });
  assert.equal((await v.call(v.user, 'POST', `${v.at}/none-0001/link-account`)).status, 404);
});

test('out of date, no expiry, access ended, and a bank that does not answer', async (t) => {
  const v = await venue(t);
  v.bank.answer = LINKED;
  assert.equal((await v.tap('chk-old1', { scheme: 'visa', last4: '1234', expiry: '11/26' })).j.result.check.in_date, false);
  assert.equal((await v.tap('chk-now1', { scheme: 'visa', last4: '1234', expiry: '12/26' })).j.result.check.in_date, true);
  const asked = v.bank.checks.length;
  assert.deepEqual((await v.tap('chk-non1', { scheme: 'visa', last4: '1234' })).j.result.check, { state: 'unknown', in_date: null });
  assert.equal(v.bank.checks.length, asked);
  v.bank.answer = { linked: false, ended: true };
  assert.equal((await v.tap('chk-end1')).j.result.check.state, 'ended');
  v.bank.answer = new Error('no network');
  assert.equal((await v.tap('chk-err1')).j.result.check.state, 'error');
});

test('test venues only, with the key only, from the back office only', async (t) => {
  const trading = await venue(t, { office: 'pub@x' });
  assert.equal((await trading.start()).status, 403);
  assert.equal((await trading.call(trading.user, 'GET', '/api/backoffice/readers')).body.readers[0].card_check, false);
  assert.equal((await (await venue(t, { enabled: false })).start()).status, 503);
  const v = await venue(t);
  for (const amount of [0, -1, 1.5]) assert.equal((await v.start('chk-0009', amount)).status, 400);
  assert.equal((await v.call(v.go, 'POST', '/api/go/readers/VR-CARD01/jobs', { id: 'chk-0008', kind: 'check', amount_minor: 100 })).status, 400);
});

test('the test bank site: our key, and only a page of that site', async () => {
  let asked;
  const site = (b, ok = true) => async (url, o) => { asked = { url, auth: o.headers.Authorization, body: String(o.body) }; return { ok, status: ok ? 200 : 502, json: async () => b }; };
  await real.check('c'.repeat(64), 1000, site({ linked: false }));
  assert.deepEqual(asked, { url: 'https://openbankingdemo.vesopa.com/api/cards/check', auth: `Bearer ${KEY}`, body: `card=${'c'.repeat(64)}&amount_minor=1000` });
  await assert.rejects(real.link('c', 'Visa', site({ link: 'https://evil.test/link/x' })), /no link/);
  await assert.rejects(real.check('c', 1, site({ error: 'The test bank did not answer' }, false)), /did not answer/);
  assert.equal(real.codeOf('a', { last4: '1234' }), null);
  assert.notEqual(real.codeOf('a', { last4: '1234', expiry: '01/30' }), real.codeOf('b', { last4: '1234', expiry: '01/30' }));
  assert.equal(real.inDate('13/30'), null);
});

test('the page says it in words', () => {
  const box = {};
  vm.runInNewContext(`${fs.readFileSync(path.join(__dirname, '..', 'public', 'readers.js'), 'utf8')};out.text = readerResultText; out.html = readerCheckHtml;`, { out: box, esc: (s) => String(s), console, document: { addEventListener() {} } });
  const job = (check, card = {}) => ({ id: 'j1', kind: 'check', amount_minor: 1000, result: { status: 'read', card: { scheme: 'visa', last4: '1234', expiry: '09/28', ...card }, check } });
  const linked = { state: 'linked', in_date: true, account: '0102', balance: { amount: '500.50', currency: 'GBP' }, enough: true };
  assert.equal(box.text(job(linked)), 'Visa •••• 1234, expires 09/28 (in date). Test balance £500.50 (test account ending 0102). Enough for £10.00: yes');
  assert.match(box.text(job({ ...linked, enough: false, balance: { amount: '-12.00', currency: 'GBP' } }, { wallet: true })), /on a phone or watch.*Test balance -£12\.00.*£10\.00: NO$/);
  assert.match(box.text(job({ state: 'not_linked', in_date: false })), /OUT OF DATE.*Not linked/);
  assert.match(box.html('VR-1', job({ state: 'not_linked' })), /Link to a test account/);
  assert.match(box.html('VR-1', job(linked)), /data-off="1">Unlink/);
  assert.equal(box.html('VR-1', job({ state: 'pending' })), '');
});
