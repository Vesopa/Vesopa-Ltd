'use strict';

// Pay by bank on a Vesopa Reader (src/reader_bank.js, src/vesopa_reader.js):
// sandbox only, at a test venue only. The link goes to a reader that can offer
// it and shows as a QR code; it ends as the bank site says, once.

const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');
const { vesopaReaderRoutes } = require('../src/vesopa_reader');
const readerBank = require('../src/reader_bank');

const SECRET = 'test-secret';
const LINK = 'https://openbankingdemo.vesopa.com/p/abcdefghijklmnopqrstuv';

async function venue(t, { fw = '0.13.0', office = 'kitchen@x', enabled = true } = {}) {
  const site = { status: { status: 'waiting' }, made: [], cancelled: 0 };
  const bank = {
    enabled: () => enabled,
    create: async (o) => { site.made.push(o); return { id: 'r1', link: LINK }; },
    status: async () => { if (site.status instanceof Error) throw site.status; return site.status; },
    cancel: async () => { site.cancelled++; if (['waiting', 'opened', 'at_bank'].includes(site.status.status)) site.status = { status: 'cancelled' }; return site.status; },
  };
  const app = express();
  const routes = vesopaReaderRoutes({ secret: SECRET, officeOf: async (u) => u.email, isTestOffice: (o) => o === 'kitchen@x', venueName: async () => 'The Vesopa Kitchen', bank, bankPollMs: 10 });
  app.use(routes);
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(async () => { routes.close(); server.closeAllConnections(); await new Promise((r) => server.close(r)); });
  const call = async (token, method, path, body) => {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
      method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json() };
  };
  const go = jwt.sign({ scope: 'terminal', office, officeId: 1 }, SECRET);
  const user = jwt.sign({ email: office, role: 'manager' }, SECRET);
  const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-BANK01', name: 'Bar', device_id: 'd1' })).body.token;
  await call(reader, 'POST', '/api/reader/hello', { fw });
  const at = '/api/backoffice/readers/VR-BANK01/jobs';
  const start = (id = 'bank-0001', amount = 250) => call(user, 'POST', at, { id, kind: 'bank', amount_minor: amount });
  const job = async (id = 'bank-0001') => (await call(user, 'GET', `${at}/${id}`)).body.job;
  const until = async (ok, id) => { for (let i = 0; i < 100; i++) { const j = await job(id); if (ok(j)) return j; await new Promise((r) => setTimeout(r, 10)); } assert.fail(JSON.stringify(await job(id))); };
  return { site, call, go, user, reader, at, start, job, until };
}

test('the reader gets the link, lets go of it when a phone has it, and the payment ends paid', async (t) => {
  const v = await venue(t);
  const s = await v.start();
  assert.equal(s.status, 200);
  assert.deepEqual(v.site.made, [{ amountMinor: 250, shop: 'The Vesopa Kitchen' }]);
  assert.deepEqual((await v.call(v.reader, 'GET', '/api/reader/jobs')).body.job, { id: 'bank-0001', kind: 'link', url: LINK, amount_minor: 250, currency: 'GBP', test: true });
  assert.match((await v.call(v.user, 'GET', `${v.at}/bank-0001/qr`)).body.svg, /<svg/);
  assert.equal((await v.job()).tap, 'on');

  v.site.status = { status: 'opened' };
  assert.equal((await v.until((j) => j.step === 'opened')).tap, 'off');
  assert.deepEqual((await v.call(v.reader, 'POST', '/api/reader/hello', { fw: '0.13.0' })).body.cancel, ['bank-0001']);
  // The reader saying it let go is not the payment being cancelled.
  assert.equal((await v.call(v.reader, 'POST', '/api/reader/jobs/bank-0001/result', { status: 'cancelled' })).status, 200);
  assert.notEqual((await v.job()).state, 'done');

  v.site.status = { status: 'paid', reference: 'pay-9', bank_status: 'PDNG' };
  const j = await v.until((x) => x.state === 'done');
  assert.deepEqual(j.result, { test: true, status: 'approved', bank: { reference: 'pay-9', status: 'PDNG' } });
  const row = (await v.call(v.user, 'GET', '/api/backoffice/readers')).body.readers[0];
  assert.equal(row.pay_by_bank, true);
  assert.deepEqual(row.recent.map((h) => h.id), ['bank-0001']);
});

test('an older reader, or one that cannot offer it, leaves the QR code', async (t) => {
  const old = await venue(t, { fw: '0.12.4' });
  const s = await old.start();
  assert.equal(s.body.job.tap, 'off');
  assert.match(s.body.job.tap_note, /0\.13\.0/);
  assert.equal((await old.call(old.reader, 'GET', '/api/reader/jobs')).body.job, null);
  old.site.status = { status: 'paid', reference: 'p' };
  assert.equal((await old.until((j) => j.state === 'done')).result.status, 'approved');

  const v = await venue(t);
  await v.start();
  await v.call(v.reader, 'GET', '/api/reader/jobs');
  await v.call(v.reader, 'POST', '/api/reader/jobs/bank-0001/result', { status: 'error', message: 'NFC board' });
  const j = await v.job();
  assert.equal(j.tap_note, 'NFC board');
  assert.notEqual(j.state, 'done');
});

test('cancel: over at once, but a customer who had already paid is told as paid', async (t) => {
  const v = await venue(t);
  await v.start();
  assert.equal((await v.call(v.user, 'POST', `${v.at}/bank-0001/cancel`)).body.job.result.status, 'cancelled');
  assert.equal(v.site.cancelled, 1);
  v.site.status = { status: 'waiting' };
  await v.start('bank-0002');
  v.site.status = { status: 'paying' };
  await v.call(v.user, 'POST', `${v.at}/bank-0002/cancel`);
  v.site.status = { status: 'paid', reference: 'late' };
  assert.equal((await v.until((j) => j.result.status === 'approved', 'bank-0002')).result.bank.reference, 'late');
});

test('refused, run out, forgotten, and no answer for a moment', async (t) => {
  const v = await venue(t);
  for (const [status, want] of [['refused', 'declined'], ['expired', 'timeout'], ['unsure', 'error']]) {
    v.site.status = { status: 'waiting' };
    await v.start(`job-${status}`);
    v.site.status = { status };
    assert.equal((await v.until((j) => j.state === 'done', `job-${status}`)).result.status, want);
  }
  v.site.status = new Error('no network');
  await v.start('job-net');
  await new Promise((r) => setTimeout(r, 40));
  assert.notEqual((await v.job('job-net')).state, 'done');
  v.site.status = Object.assign(new Error('No such payment'), { status: 404 });
  assert.equal((await v.until((j) => j.state === 'done', 'job-net')).result.status, 'timeout');
});

test('not at a trading venue, not without the key, not from Vesopa Go, not for nothing', async (t) => {
  const trading = await venue(t, { office: 'pub@x' });
  assert.equal((await trading.start()).status, 403);
  assert.equal((await trading.call(trading.user, 'GET', '/api/backoffice/readers')).body.readers[0].pay_by_bank, false);
  const none = await venue(t, { enabled: false });
  assert.equal((await none.start()).status, 503);
  const v = await venue(t);
  for (const amount of [0, -1, 1.5, 1000001]) assert.equal((await v.start('bank-0009', amount)).status, 400);
  assert.equal((await v.call(v.go, 'POST', '/api/go/readers/VR-BANK01/jobs', { id: 'bank-0008', kind: 'bank', amount_minor: 100 })).status, 400);
  assert.deepEqual([trading, none, v].map((x) => x.site.made.length), [0, 0, 0]);
});

test('the bank site: our key, and only a link to that site', async (t) => {
  const env = { k: process.env.OPENBANKING_DEMO_KEY, u: process.env.OPENBANKING_DEMO_URL };
  t.after(() => { for (const [n, v] of [['OPENBANKING_DEMO_KEY', env.k], ['OPENBANKING_DEMO_URL', env.u]]) if (v === undefined) delete process.env[n]; else process.env[n] = v; });
  delete process.env.OPENBANKING_DEMO_KEY;
  delete process.env.OPENBANKING_DEMO_URL;
  assert.equal(readerBank.enabled(), false);
  process.env.OPENBANKING_DEMO_KEY = 'k'.repeat(40);
  assert.equal(readerBank.enabled(), true);
  let asked;
  const site = (link) => async (url, o) => { asked = { url, auth: o.headers.Authorization, body: String(o.body) }; return { ok: true, json: async () => ({ id: 'x', link }) }; };
  assert.equal((await readerBank.create({ amountMinor: 250, shop: 'A & B' }, site(LINK))).link, LINK);
  assert.deepEqual(asked, { url: 'https://openbankingdemo.vesopa.com/api/requests', auth: `Bearer ${'k'.repeat(40)}`, body: 'amount_minor=250&shop=A+%26+B' });
  await assert.rejects(readerBank.create({ amountMinor: 250, shop: 'A' }, site('https://evil.test/p/x')), /no link/);
});
