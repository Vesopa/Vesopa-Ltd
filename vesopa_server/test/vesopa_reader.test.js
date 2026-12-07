'use strict';

// Vesopa Reader (src/vesopa_reader.js): Go pairs a reader, the reader asks
// for jobs with its own token, a TEST payment comes back with the card's
// scheme and last four only, and nothing crosses between venues.

const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');

const { vesopaReaderRoutes, cardOf } = require('../src/vesopa_reader');

const SECRET = 'test-secret';
const tillToken = (office) => jwt.sign({ scope: 'terminal', office, officeId: 1 }, SECRET);

async function withServer(run, limit) {
  let clock = 1_000_000;
  const app = express();
  app.use(vesopaReaderRoutes({ secret: SECRET, now: () => clock, limit }));
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (token, method, path, body) => {
    const res = await fetch(base + path, {
      method,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json() };
  };
  try {
    await run(call, (ms) => { clock += ms; });
  } finally {
    server.closeAllConnections?.();
    await new Promise((r) => server.close(r));
  }
}

test('pair, hello, a test payment out and its result back', async () => {
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const paired = await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-A1B2C3', name: 'Bar reader', device_id: 'phone1' });
    assert.equal(paired.status, 200);
    const reader = paired.body.token;
    assert.equal(jwt.verify(reader, SECRET).scope, 'reader');

    // Not online until it says hello.
    let job = await call(go, 'POST', '/api/go/readers/VR-A1B2C3/jobs', { id: 'job-0001', kind: 'pay', amount_minor: 250 });
    assert.equal(job.status, 404);

    await call(reader, 'POST', '/api/reader/hello', { fw: '0.1.0', ip: '192.168.1.40', port: 8787 });
    const list = await call(go, 'GET', '/api/go/readers');
    assert.deepEqual(list.body.readers.map((r) => [r.reader_id, r.name, r.online, r.local.ip]), [['VR-A1B2C3', 'Bar reader', true, '192.168.1.40']]);

    job = await call(go, 'POST', '/api/go/readers/VR-A1B2C3/jobs', { id: 'job-0001', kind: 'pay', amount_minor: 250 });
    assert.equal(job.status, 200);
    assert.equal(job.body.job.test, true);

    const next = await call(reader, 'GET', '/api/reader/jobs');
    assert.deepEqual(next.body.job, { id: 'job-0001', kind: 'pay', amount_minor: 250, currency: 'GBP', test: true });

    const done = await call(reader, 'POST', '/api/reader/jobs/job-0001/result', {
      status: 'approved', card: { scheme: 'visa', last4: '4242', expiry: '12/29', wallet: true, label: 'Apple Pay' },
    });
    assert.equal(done.status, 200);
    const seen = await call(go, 'GET', '/api/go/readers/VR-A1B2C3/jobs/job-0001');
    assert.equal(seen.body.job.state, 'done');
    assert.deepEqual(seen.body.job.result.card, { scheme: 'visa', last4: '4242', expiry: '12/29', wallet: true, label: 'Apple Pay' });
    assert.equal(seen.body.job.result.test, true);
  });
});

test('a whole card number is refused and never kept', async () => {
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-000001' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', {});
    await call(go, 'POST', '/api/go/readers/VR-000001/jobs', { id: 'job-0002', kind: 'pay', amount_minor: 100 });
    await call(reader, 'GET', '/api/reader/jobs');
    const bad = await call(reader, 'POST', '/api/reader/jobs/job-0002/result', { status: 'approved', card: { pan: '4111 1111 1111 1111' } });
    assert.equal(bad.status, 400);
    const seen = await call(go, 'GET', '/api/go/readers/VR-000001/jobs/job-0002');
    assert.equal(seen.body.job.result, null);
    assert.equal(cardOf({ last4: '41111111', scheme: 'visa' }).last4, undefined);
  });
});

test('readers and jobs stay inside their venue; a till token is not a reader token', async () => {
  await withServer(async (call) => {
    const a = tillToken('a@x');
    const reader = (await call(a, 'POST', '/api/go/readers/pair', { reader_id: 'VR-AAAA01' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', {});
    const other = await call(tillToken('b@x'), 'POST', '/api/go/readers/VR-AAAA01/jobs', { id: 'job-0003', kind: 'read' });
    assert.equal(other.status, 404);
    assert.equal((await call(tillToken('b@x'), 'GET', '/api/go/readers')).body.readers.length, 0);
    assert.equal((await call(a, 'GET', '/api/reader/jobs')).status, 401);
  });
});

test('the reader waits for a job and gets it as soon as Go asks; cancel before it is taken', async () => {
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-WAIT01' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', {});
    const waiting = call(reader, 'GET', '/api/reader/jobs?wait=5');
    await new Promise((r) => setTimeout(r, 50));
    await call(go, 'POST', '/api/go/readers/VR-WAIT01/jobs', { id: 'job-read1', kind: 'read' });
    assert.equal((await waiting).body.job.id, 'job-read1');

    await call(go, 'POST', '/api/go/readers/VR-WAIT01/jobs', { id: 'job-pay02', kind: 'pay', amount_minor: 999 });
    const c = await call(go, 'POST', '/api/go/readers/VR-WAIT01/jobs/job-pay02/cancel');
    assert.equal(c.body.job.result.status, 'cancelled');
    assert.equal((await call(reader, 'GET', '/api/reader/jobs')).body.job, null);
  });
});

test('a reader that has gone quiet is offline', async () => {
  await withServer(async (call, pass) => {
    const go = tillToken('kitchen@x');
    const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-QUIET1' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', {});
    pass(31 * 1000);
    assert.equal((await call(go, 'GET', '/api/go/readers')).body.readers[0].online, false);
    assert.equal((await call(go, 'POST', '/api/go/readers/VR-QUIET1/jobs', { id: 'job-late1', kind: 'read' })).status, 404);
  });
});

test('a runaway client is slowed down, and only that client', async () => {
  await withServer(async (call, pass) => {
    const a = tillToken('a@x');
    const b = tillToken('b@x');
    for (let i = 0; i < 3; i++) assert.equal((await call(a, 'GET', '/api/go/readers')).status, 200);
    assert.equal((await call(a, 'GET', '/api/go/readers')).status, 429);
    assert.equal((await call(b, 'GET', '/api/go/readers')).status, 200);
    pass(61 * 1000);
    assert.equal((await call(a, 'GET', '/api/go/readers')).status, 200);
  }, { max: 3 });
});
