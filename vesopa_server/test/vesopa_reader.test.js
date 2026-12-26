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
// A back-office user signed in to a venue: no scope.
const userToken = (email) => jwt.sign({ email, role: 'manager' }, SECRET);

async function withServer(run, limit, extra = {}) {
  let clock = 1_000_000;
  const app = express();
  const routes = vesopaReaderRoutes({ secret: SECRET, now: () => clock, limit, officeOf: async (u) => u.email, ...extra });
  app.use(routes);
  const server = http.createServer(app);
  server.on('upgrade', (req, socket, head) => { if (!routes.upgrade(req, socket, head)) socket.destroy(); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}`;
  withServer.base = base;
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
    routes.close();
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
  await withServer(async (call) => {
    const a = tillToken('a@x');
    const b = tillToken('b@x');
    for (let i = 0; i < 3; i++) assert.equal((await call(a, 'GET', '/api/go/readers')).status, 200);
    assert.equal((await call(a, 'GET', '/api/go/readers')).status, 429);
    assert.equal((await call(b, 'GET', '/api/go/readers')).status, 200);
  }, { max: 3 });
});

test('the back office gives a code, the reader claims it over USB, then its live log and a test read', async () => {
  await withServer(async (call, pass) => {
    const bo = userToken('manager@vesopa.co.uk');
    const code = (await call(bo, 'POST', '/api/backoffice/readers/code')).body.code;
    assert.match(code, /^\d{6}$/);

    // Wrong code, then the right one, then the same one again.
    assert.equal((await call('', 'POST', '/api/reader/claim', { code: '000000', reader_id: 'VR-68B340' })).status, 403);
    const claimed = await call('', 'POST', '/api/reader/claim', { code, reader_id: 'VR-68B340', name: 'Bench reader' });
    assert.equal(claimed.status, 200);
    assert.equal(jwt.verify(claimed.body.token, SECRET).office, 'manager@vesopa.co.uk');
    assert.equal((await call('', 'POST', '/api/reader/claim', { code, reader_id: 'VR-OTHER1' })).status, 403);

    const reader = claimed.body.token;
    await call(reader, 'POST', '/api/reader/hello', { fw: '0.2.0' });
    await call(reader, 'POST', '/api/reader/logs', { lines: ['[reader] on Wi-Fi Office', 'card 4111 1111 1111 1111', '[reader] PN532 found'] });
    const list = await call(bo, 'GET', '/api/backoffice/readers');
    assert.deepEqual(list.body.readers.map((r) => [r.reader_id, r.name, r.online, r.fw]), [['VR-68B340', 'Bench reader', true, '0.2.0']]);
    const logs = await call(bo, 'GET', '/api/backoffice/readers/VR-68B340/logs?after=0');
    assert.deepEqual(logs.body.logs.map((l) => l.line), ['[reader] on Wi-Fi Office', '[reader] PN532 found']);
    assert.equal((await call(bo, 'GET', `/api/backoffice/readers/VR-68B340/logs?after=${logs.body.seq}`)).body.logs.length, 0);

    // Another venue sees none of it; a till token is not a back-office login.
    assert.equal((await call(userToken('other@x'), 'GET', '/api/backoffice/readers')).body.readers.length, 0);
    assert.equal((await call(tillToken('manager@vesopa.co.uk'), 'GET', '/api/backoffice/readers')).status, 401);

    // A test read from the back office reaches the reader.
    const job = await call(bo, 'POST', '/api/backoffice/readers/VR-68B340/jobs', { id: 'bo-read-1', kind: 'read' });
    assert.equal(job.status, 200);
    assert.equal((await call(reader, 'GET', '/api/reader/jobs')).body.job.id, 'bo-read-1');
    await call(reader, 'POST', '/api/reader/jobs/bo-read-1/result', { status: 'read', card: { scheme: 'tag', uid: 'C5D2748E' } });
    assert.equal((await call(bo, 'GET', '/api/backoffice/readers/VR-68B340/jobs/bo-read-1')).body.job.result.card.uid, 'C5D2748E');

    // Codes run out.
    const late = (await call(bo, 'POST', '/api/backoffice/readers/code')).body.code;
    pass(16 * 60 * 1000);
    assert.equal((await call('', 'POST', '/api/reader/claim', { code: late, reader_id: 'VR-LATE01' })).status, 403);
  });
});


// ---- The live link (WebSocket, /api/reader/ws) -------------------------------

const WebSocket = require('ws');

/** A reader's live link: resolves once open, with a queue of what the server sent. */
function openLink(token) {
  return new Promise((resolve, reject) => {
    const url = withServer.base.replace('http', 'ws') + '/api/reader/ws';
    const ws = new WebSocket(url, { headers: token ? { Authorization: `Bearer ${token}` } : {} });
    const inbox = [];
    const waiting = [];
    ws.on('message', (raw) => {
      const m = JSON.parse(raw.toString());
      const w = waiting.shift();
      if (w) w(m); else inbox.push(m);
    });
    ws.next = () => (inbox.length ? Promise.resolve(inbox.shift()) : new Promise((r) => waiting.push(r)));
    ws.say = (m) => ws.send(JSON.stringify(m));
    ws.on('open', () => resolve(ws));
    ws.on('unexpected-response', (_req, res) => reject(new Error(`HTTP ${res.statusCode}`)));
    ws.on('error', reject);
  });
}

test('live link: no token, no link', async () => {
  await withServer(async () => {
    await assert.rejects(openLink(null), /HTTP 401/);
    await assert.rejects(openLink(tillToken('kitchen@x')), /HTTP 401/);
  });
});

test('live link: a job is pushed at once, the result comes back up the same link', async () => {
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const { body: { token } } = await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-LIVE01', name: 'Bar' });
    const ws = await openLink(token);
    try {
      ws.say({ t: 'hello', fw: '0.3.0', ip: '192.168.1.65', port: 8787 });
      assert.deepEqual(await ws.next(), { t: 'hello', cancel: [] });
      const list = await call(go, 'GET', '/api/go/readers');
      assert.equal(list.body.readers[0].live, true);
      assert.equal(list.body.readers[0].fw, '0.3.0');

      const t0 = Date.now();
      const made = await call(go, 'POST', '/api/go/readers/VR-LIVE01/jobs', { id: 'job-live-1', kind: 'pay', amount_minor: 499 });
      assert.equal(made.status, 200);
      const pushed = await ws.next();
      assert.ok(Date.now() - t0 < 1000, 'pushed, not polled');
      assert.deepEqual(pushed, { t: 'job', id: 'job-live-1', kind: 'pay', amount_minor: 499, currency: 'GBP', test: true });

      // A whole card number is refused, and nothing is kept.
      ws.say({ t: 'result', id: 'job-live-1', status: 'approved', card: { scheme: 'visa', last4: '4242' }, message: '4111 1111 1111 1111' });
      assert.equal((await ws.next()).t, 'error');

      ws.say({ t: 'result', id: 'job-live-1', status: 'approved', card: { scheme: 'visa', last4: '4242', expiry: '12/29' } });
      assert.deepEqual(await ws.next(), { t: 'ack', id: 'job-live-1' });
      const done = await call(go, 'GET', '/api/go/readers/VR-LIVE01/jobs/job-live-1');
      assert.equal(done.body.job.state, 'done');
      assert.deepEqual(done.body.job.result.card, { scheme: 'visa', last4: '4242', expiry: '12/29' });
    } finally {
      ws.close();
    }
  });
});

test('live link: a cancel reaches the reader at once; logs come up it', async () => {
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const { body: { token } } = await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-LIVE02' });
    const ws = await openLink(token);
    try {
      ws.say({ t: 'hello', fw: '0.3.0' });
      await ws.next();
      await call(go, 'POST', '/api/go/readers/VR-LIVE02/jobs', { id: 'job-live-2', kind: 'read' });
      assert.equal((await ws.next()).t, 'job');
      await call(go, 'POST', '/api/go/readers/VR-LIVE02/jobs/job-live-2/cancel');
      assert.deepEqual(await ws.next(), { t: 'cancel', id: 'job-live-2' });

      ws.say({ t: 'log', lines: ['12s card read started', 'pan 5555 5555 5555 4444'] });
      ws.say({ t: 'hello', fw: '0.3.0' });
      await ws.next();
      const logs = await call(userToken('kitchen@x'), 'GET', '/api/backoffice/readers/VR-LIVE02/logs');
      assert.deepEqual(logs.body.logs.map((l) => l.line), ['12s card read started']);
    } finally {
      ws.close();
    }
  });
});

test('Cancel is over at once, the reader is told until it answers, and a new job waits for that', async () => {
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const at = '/api/go/readers/VR-CANCEL';
    const { body: { token } } = await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-CANCEL' });
    const job = (id) => call(go, 'POST', `${at}/jobs`, { id, kind: 'read' });
    const cancel = async (id) => (await call(go, 'POST', `${at}/jobs/${id}/cancel`)).body.job;
    const state = async (id) => { const j = (await call(go, 'GET', `${at}/jobs/${id}`)).body.job; return [j.state, j.result.status]; };
    const ws = await openLink(token);
    try {
      ws.say({ t: 'hello', fw: '0.12.0' });
      await ws.next();
      await job('job-can-1');
      assert.equal((await ws.next()).id, 'job-can-1');
      const c = await cancel('job-can-1');
      assert.deepEqual([c.state, c.result.status], ['done', 'cancelled'], 'the clerk has the answer before the reader');
      assert.deepEqual(await ws.next(), { t: 'cancel', id: 'job-can-1' });
      // The reader missed it: every hello says it again.
      ws.say({ t: 'hello', fw: '0.12.0' });
      assert.deepEqual((await ws.next()).cancel, ['job-can-1']);

      // Started again straight away: held back until the reader has let go, then sent at once.
      await job('job-can-2');
      const early = await Promise.race([ws.next().then((m) => m.t), new Promise((r) => setTimeout(() => r('nothing yet'), 300))]);
      assert.equal(early, 'nothing yet');
      ws.say({ t: 'result', id: 'job-can-1', status: 'read', card: { scheme: 'tag', uid: '04A1B2C3D4E5F6' } });
    } finally {
      ws.close();
    }
    assert.deepEqual(await state('job-can-1'), ['done', 'cancelled'], 'a card read as it was cancelled does not undo it');
  });

  // The same again, reading every message: the new job follows the reader's answer.
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const { body: { token } } = await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-CANCE2' });
    const at = '/api/go/readers/VR-CANCE2/jobs';
    const ws = await openLink(token);
    try {
      ws.say({ t: 'hello', fw: '0.12.0' });
      await ws.next();
      await call(go, 'POST', at, { id: 'job-can-3', kind: 'read' });
      await ws.next();
      await call(go, 'POST', `${at}/job-can-3/cancel`);
      assert.equal((await ws.next()).t, 'cancel');
      await call(go, 'POST', at, { id: 'job-can-4', kind: 'read' });
      ws.say({ t: 'result', id: 'job-can-3', status: 'cancelled' });
      const two = [await ws.next(), await ws.next()].map((m) => [m.t, m.id]).sort();
      assert.deepEqual(two, [['ack', 'job-can-3'], ['job', 'job-can-4']]);
      ws.say({ t: 'hello', fw: '0.12.0' });
      assert.deepEqual((await ws.next()).cancel, [], 'it has heard');
      // A reader that never answers does not hold the next job for ever.
      await call(go, 'POST', `${at}/job-can-4/cancel`);
      await ws.next();
      await call(go, 'POST', at, { id: 'job-can-5', kind: 'read' });
      const next = await ws.next();
      assert.deepEqual([next.t, next.id], ['job', 'job-can-5']);
    } finally {
      ws.close();
    }
  });
});

test('live link: another venue cannot see or drive the reader', async () => {
  await withServer(async (call) => {
    const { body: { token } } = await call(tillToken('kitchen@x'), 'POST', '/api/go/readers/pair', { reader_id: 'VR-LIVE03' });
    const ws = await openLink(token);
    try {
      ws.say({ t: 'hello', fw: '0.3.0' });
      await ws.next();
      const other = await call(tillToken('other@y'), 'POST', '/api/go/readers/VR-LIVE03/jobs', { id: 'job-x-0001', kind: 'read' });
      assert.equal(other.status, 404);
    } finally {
      ws.close();
    }
  });
});

test('readers are kept: rename, recent results, cancel from the back office, the phone flag', async () => {
  await withServer(async (call) => {
    const bo = userToken('manager@vesopa.co.uk');
    const code = (await call(bo, 'POST', '/api/backoffice/readers/code')).body.code;
    const reader = (await call('', 'POST', '/api/reader/claim', { code, reader_id: 'VR-68B340' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', { fw: '0.3.0' });

    assert.equal((await call(bo, 'PATCH', '/api/backoffice/readers/VR-68B340', { name: 'Bar reader' })).status, 200);
    let list = (await call(bo, 'GET', '/api/backoffice/readers')).body.readers;
    assert.deepEqual(list.map((r) => [r.reader_id, r.name, r.online]), [['VR-68B340', 'Bar reader', true]]);

    // A phone's random id comes back marked as a phone.
    await call(bo, 'POST', '/api/backoffice/readers/VR-68B340/jobs', { id: 'read-phone', kind: 'read' });
    await call(reader, 'GET', '/api/reader/jobs');
    await call(reader, 'POST', '/api/reader/jobs/read-phone/result', { status: 'read', card: { scheme: 'tag', uid: '08899963', phone: true } });

    // A waiting job cancelled from the back office before the reader takes it.
    await call(bo, 'POST', '/api/backoffice/readers/VR-68B340/jobs', { id: 'pay-cancel', kind: 'pay', amount_minor: 100 });
    list = (await call(bo, 'GET', '/api/backoffice/readers')).body.readers;
    assert.deepEqual(list[0].waiting.map((j) => j.id), ['pay-cancel']);
    const c = await call(bo, 'POST', '/api/backoffice/readers/VR-68B340/jobs/pay-cancel/cancel');
    assert.equal(c.body.job.result.status, 'cancelled');

    list = (await call(bo, 'GET', '/api/backoffice/readers')).body.readers;
    assert.deepEqual(list[0].waiting, []);
    assert.deepEqual(list[0].recent.map((h) => [h.id, h.result.status]), [['pay-cancel', 'cancelled'], ['read-phone', 'read']]);
    assert.equal(list[0].recent[1].result.card.phone, true);
  });
});

test('a removed reader is refused, and a token from before it was paired again is too', async () => {
  await withServer(async (call) => {
    const bo = userToken('manager@vesopa.co.uk');
    const first = (await call('', 'POST', '/api/reader/claim', { code: (await call(bo, 'POST', '/api/backoffice/readers/code')).body.code, reader_id: 'VR-GONE01' })).body.token;
    assert.equal((await call(first, 'POST', '/api/reader/hello', {})).status, 200);

    assert.equal((await call(bo, 'DELETE', '/api/backoffice/readers/VR-GONE01')).status, 200);
    assert.equal((await call(first, 'POST', '/api/reader/hello', {})).status, 401);
    assert.equal((await call(bo, 'GET', '/api/backoffice/readers')).body.readers.length, 0);
    assert.equal((await call(bo, 'DELETE', '/api/backoffice/readers/VR-GONE01')).status, 404);

    // Paired again (a second later, as tokens count in seconds): the new token works, the old one stays refused.
    await new Promise((r) => setTimeout(r, 2100));
    const again = (await call('', 'POST', '/api/reader/claim', { code: (await call(bo, 'POST', '/api/backoffice/readers/code')).body.code, reader_id: 'VR-GONE01' })).body.token;
    assert.equal((await call(again, 'POST', '/api/reader/hello', {})).status, 200);
    assert.equal((await call(first, 'POST', '/api/reader/hello', {})).status, 401);
  });
});

test('an approved test payment runs again in Stripe test mode, and can be refunded; Wi-Fi payments too', async () => {
  const made = [];
  const refunds = [];
  const stripeTest = {
    enabled: () => true,
    createTestPayment: async (p) => {
      made.push(p);
      return { id: `pi_test_${made.length}`, status: 'succeeded', amount: p.amountMinor, currency: 'gbp' };
    },
    refundTestPayment: async (id) => { refunds.push(id); return { id: 're_test_1', status: 'succeeded' }; },
  };
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-STRIPE1', name: 'Bar', device_id: 'p1' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', { fw: '0.6.2' });

    // Through the server: the result goes to Stripe's sandbox by itself.
    await call(go, 'POST', '/api/go/readers/VR-STRIPE1/jobs', { id: 'job-s-0001', kind: 'pay', amount_minor: 150 });
    await call(reader, 'GET', '/api/reader/jobs');
    await call(reader, 'POST', '/api/reader/jobs/job-s-0001/result', { status: 'approved', card: { scheme: 'mastercard', last4: '5454', wallet: true } });
    await new Promise((r) => setImmediate(r));
    let job = (await call(go, 'GET', '/api/go/readers/VR-STRIPE1/jobs/job-s-0001')).body.job;
    assert.equal(job.result.stripe.state, 'succeeded');
    assert.equal(job.result.stripe.id, 'pi_test_1');
    assert.match(job.result.stripe.dashboard, /dashboard\.stripe\.com\/test\/payments\/pi_test_1/);
    assert.deepEqual(
      { office: made[0].office, readerId: made[0].readerId, jobId: made[0].jobId, amountMinor: made[0].amountMinor, scheme: made[0].card.scheme, last4: made[0].card.last4 },
      { office: 'kitchen@x', readerId: 'VR-STRIPE1', jobId: 'job-s-0001', amountMinor: 150, scheme: 'mastercard', last4: '5454' });

    // A read, a decline and a second report of the same result make nothing more.
    await call(go, 'POST', '/api/go/readers/VR-STRIPE1/jobs', { id: 'job-s-0002', kind: 'pay', amount_minor: 99 });
    await call(reader, 'GET', '/api/reader/jobs');
    await call(reader, 'POST', '/api/reader/jobs/job-s-0002/result', { status: 'declined', message: 'Card not read' });
    await new Promise((r) => setImmediate(r));
    assert.equal(made.length, 1);

    // Refund from the back office; twice is still one refund.
    const bo = userToken('kitchen@x');
    let r = await call(bo, 'POST', '/api/backoffice/readers/VR-STRIPE1/jobs/job-s-0001/refund');
    assert.equal(r.status, 200);
    assert.equal(r.body.job.result.stripe.state, 'refunded');
    r = await call(bo, 'POST', '/api/backoffice/readers/VR-STRIPE1/jobs/job-s-0001/refund');
    assert.equal(r.status, 200);
    assert.deepEqual(refunds, ['pi_test_1']);
    // Another venue cannot refund it.
    r = await call(userToken('other@x'), 'POST', '/api/backoffice/readers/VR-STRIPE1/jobs/job-s-0001/refund');
    assert.equal(r.status, 404);

    // Over the Wi-Fi: Go reports it and gets the same.
    r = await call(go, 'POST', '/api/go/readers/VR-STRIPE1/stripe-test', { job_id: 'job-w-0001', amount_minor: 120, card: { scheme: 'visa', last4: '4242' } });
    assert.equal(r.status, 200);
    await new Promise((r2) => setImmediate(r2));
    job = (await call(go, 'GET', '/api/go/readers/VR-STRIPE1/jobs/job-w-0001')).body.job;
    assert.equal(job.result.stripe.id, 'pi_test_2');
    // A card number is refused there too, and another venue's reader is not found.
    r = await call(go, 'POST', '/api/go/readers/VR-STRIPE1/stripe-test', { job_id: 'job-w-0002', amount_minor: 120, card: { label: '4111 1111 1111 1111' } });
    assert.equal(r.status, 400);
    r = await call(tillToken('other@x'), 'POST', '/api/go/readers/VR-STRIPE1/stripe-test', { job_id: 'job-w-0003', amount_minor: 120 });
    assert.equal(r.status, 404);
    assert.equal(made.length, 2);
  }, undefined, { stripeTest });
});

test('Stripe test payments: only a test key is ever used', async () => {
  const st = require('../src/reader_stripe_test');
  const keep = process.env.STRIPE_SECRET_KEY;
  try {
    process.env.STRIPE_SECRET_KEY = 'sk_live_abc';
    assert.equal(st.enabled(), false);
    await assert.rejects(st.createTestPayment({ office: 'o', readerId: 'VR-1', jobId: 'j1', amountMinor: 100 }, async () => { throw new Error('must not call Stripe'); }));
    process.env.STRIPE_SECRET_KEY = 'sk_test_abc';
    let seen;
    await st.createTestPayment({ office: 'o', readerId: 'VR-1', jobId: 'j1', amountMinor: 100, card: { scheme: 'amex', last4: '0005' } }, async (m, path, o) => { seen = { m, path, o }; return { id: 'pi_1' }; });
    assert.equal(seen.path, '/v1/payment_intents');
    assert.equal(seen.o.key, 'sk_test_abc');
    assert.equal(seen.o.body.payment_method, 'pm_card_amex');
    assert.equal(seen.o.body.amount, 100);
    assert.equal(seen.o.body.metadata.read_last4, '0005');
    assert.ok(!JSON.stringify(seen.o.body).includes('"o"'), 'the venue is only a hash');
    // The reader's own test key wins over the venues' one; a live one never counts.
    process.env.STRIPE_READER_TEST_KEY = 'sk_test_reader';
    await st.createTestPayment({ office: 'o', readerId: 'VR-1', jobId: 'j2', amountMinor: 100 }, async (m, path, o) => { seen = { o }; return { id: 'pi_2' }; });
    assert.equal(seen.o.key, 'sk_test_reader');
    process.env.STRIPE_READER_TEST_KEY = 'sk_live_reader';
    await st.createTestPayment({ office: 'o', readerId: 'VR-1', jobId: 'j3', amountMinor: 100 }, async (m, path, o) => { seen = { o }; return { id: 'pi_3' }; });
    assert.equal(seen.o.key, 'sk_test_abc');
  } finally {
    if (keep === undefined) delete process.env.STRIPE_SECRET_KEY; else process.env.STRIPE_SECRET_KEY = keep;
    delete process.env.STRIPE_READER_TEST_KEY;
  }
});

test('identify: enrol a card to a member, then a tap names them; blocked and phone taps do not', async () => {
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const bo = userToken('kitchen@x');
    const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-ID0001' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', { fw: '0.7.0' });
    const member = '11111111-2222-3333-4444-555555555555';
    const tap = async (jid, purpose, credential) => {
      const made = await call(go, 'POST', '/api/go/readers/VR-ID0001/jobs', { id: jid, kind: 'identify', purpose, prompt: 'Tap member card' });
      assert.equal(made.status, 200);
      const next = await call(reader, 'GET', '/api/reader/jobs');
      assert.deepEqual(next.body.job, { id: jid, kind: 'identify', amount_minor: 0, currency: 'GBP', test: true, purpose, prompt: 'Tap member card' });
      // An all-digit 7-byte id is a tag id, not a card number.
      assert.equal((await call(reader, 'POST', `/api/reader/jobs/${jid}/result`, { status: 'read', credential })).status, 200);
      return (await call(go, 'GET', `/api/go/readers/VR-ID0001/jobs/${jid}`)).body.job.result;
    };
    const card = { type: 'uid', value: '04123456789012', tech: 'ntag215' };

    let r = await tap('job-id-01', 'enrol', card);
    assert.equal(r.outcome, 'unknown');
    assert.deepEqual(r.credential, { type: 'uid', tech: 'ntag215' });
    assert.ok(!JSON.stringify(r).includes('04123456789012'), 'the value never goes back out');
    const linked = await call(bo, 'POST', '/api/backoffice/readers/VR-ID0001/jobs/job-id-01/link', { holder_kind: 'member', holder_id: member });
    assert.equal(linked.status, 200);
    const ref = linked.body.credential.ref;

    r = await tap('job-id-02', 'member', card);
    assert.equal(r.outcome, 'ok');
    assert.equal(r.holder.id, member);
    assert.equal(r.holder.kind, 'member');

    // Someone else: asks before moving it.
    r = await tap('job-id-03', 'enrol', card);
    const other = '99999999-2222-3333-4444-555555555555';
    const clash = await call(go, 'POST', '/api/go/readers/VR-ID0001/jobs/job-id-03/link', { holder_kind: 'member', holder_id: other });
    assert.equal(clash.status, 409);
    assert.equal(clash.body.holder.holder_id, member);
    const moved = await call(go, 'POST', '/api/go/readers/VR-ID0001/jobs/job-id-03/link', { holder_kind: 'member', holder_id: other, move: true });
    assert.equal(moved.status, 200);
    assert.equal(moved.body.moved, true);
    assert.equal((await call(bo, 'GET', `/api/backoffice/credentials?holder_kind=member&holder_id=${member}`)).body.credentials.length, 0);
    assert.equal((await call(bo, 'GET', `/api/backoffice/credentials?holder_kind=member&holder_id=${other}`)).body.credentials.length, 1);

    // Blocked: refused on every reader at once.
    assert.equal((await call(bo, 'POST', `/api/backoffice/credentials/${moved.body.credential.ref}/status`, { status: 'blocked' })).status, 200);
    r = await tap('job-id-04', 'member', card);
    assert.equal(r.outcome, 'refused');
    assert.equal(r.reason, 'blocked');

    // A phone: never names anyone, never linked.
    r = await tap('job-id-05', 'enrol', { type: 'phone', value: '08AABBCC', tech: 'phone' });
    assert.equal(r.outcome, 'unknown');
    assert.equal(r.reason, 'phone');
    assert.equal((await call(go, 'POST', '/api/go/readers/VR-ID0001/jobs/job-id-05/link', { holder_kind: 'member', holder_id: member })).status, 400);

    // Another venue knows nothing of it.
    assert.equal((await call(userToken('other@x'), 'GET', `/api/backoffice/credentials?holder_kind=member&holder_id=${other}`)).body.credentials.length, 0);
    assert.equal((await call(userToken('other@x'), 'POST', `/api/backoffice/credentials/${ref}/status`, { status: 'active' })).status, 404);
  });
});

test('identify: a reader before 0.7.0 answers with a plain read, still used', async () => {
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-ID0002' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', { fw: '0.6.2' });
    await call(go, 'POST', '/api/go/readers/VR-ID0002/jobs', { id: 'job-old-1', kind: 'identify', purpose: 'member' });
    await call(reader, 'GET', '/api/reader/jobs');
    await call(reader, 'POST', '/api/reader/jobs/job-old-1/result', { status: 'read', card: { scheme: 'tag', uid: '04A1B2C3D4E5F6' } });
    const r = (await call(go, 'GET', '/api/go/readers/VR-ID0002/jobs/job-old-1')).body.job.result;
    assert.deepEqual(r.credential, { type: 'uid', tech: 'tag' });
    assert.equal(r.outcome, 'unknown');
    assert.equal(r.card, undefined);
    assert.equal((await call(go, 'POST', '/api/go/readers/VR-ID0002/jobs', { id: 'job-old-2', kind: 'identify', purpose: 'nope' })).status, 400);
  });
});

test('staff cards: the back office card names them; clock in and out; a manager approves, a server does not', async () => {
  const { memoryStaff } = require('../src/reader_staff');
  const staff = memoryStaff([
    { office: 'kitchen@x', id: 7, name: 'Mo Manager', card: '04:AA:BB:CC:DD:EE:01', group: 1, keys: { is_manager: 1 } },
    { office: 'kitchen@x', id: 8, name: 'Sam Server', card: '04AABBCCDDEE02', group: 2, keys: { is_manager: 0, can_refund: 0 } },
  ]);
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-ST0001' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', { fw: '0.7.0' });
    const tap = async (jid, purpose, value) => {
      await call(go, 'POST', '/api/go/readers/VR-ST0001/jobs', { id: jid, kind: 'identify', purpose });
      await call(reader, 'GET', '/api/reader/jobs');
      await call(reader, 'POST', `/api/reader/jobs/${jid}/result`, { status: 'read', credential: { type: 'uid', value, tech: 'ntag215' } });
      for (let i = 0; i < 20; i++) {
        const j = (await call(go, 'GET', `/api/go/readers/VR-ST0001/jobs/${jid}`)).body.job;
        if (j.state === 'done') return j.result;
        await new Promise((r) => setTimeout(r, 10));
      }
      throw new Error('never resolved');
    };
    let r = await tap('job-st-01', 'staff', '04AABBCCDDEE01');
    assert.equal(r.outcome, 'ok');
    assert.deepEqual([r.holder.kind, r.holder.id, r.holder.name], ['staff', '7', 'Mo Manager']);
    // A member tap does not look at staff cards.
    assert.equal((await tap('job-st-02', 'member', '04AABBCCDDEE01')).outcome, 'unknown');

    let c = await call(go, 'POST', '/api/go/readers/VR-ST0001/jobs/job-st-01/clock', {});
    assert.equal(c.body.state, 'in');
    assert.equal((await call(go, 'POST', '/api/go/readers/VR-ST0001/jobs/job-st-01/clock', {})).status, 409, 'one tap, one use');
    await tap('job-st-03', 'staff', '04AABBCCDDEE01');
    c = await call(go, 'POST', '/api/go/readers/VR-ST0001/jobs/job-st-03/clock', {});
    assert.equal(c.body.state, 'out');

    await tap('job-st-04', 'staff', '04AABBCCDDEE02');
    const no = await call(go, 'POST', '/api/go/readers/VR-ST0001/jobs/job-st-04/approve', { action: 'refund', asked_by: 'Sam Server' });
    assert.equal(no.status, 403);
    await tap('job-st-05', 'staff', '04AABBCCDDEE01');
    const yes = await call(go, 'POST', '/api/go/readers/VR-ST0001/jobs/job-st-05/approve', { action: 'refund', asked_by: 'Sam Server', detail: 'Refund £4.50' });
    assert.equal(yes.status, 200);
    assert.equal(yes.body.approver.name, 'Mo Manager');
    const audit = (await call(userToken('kitchen@x'), 'GET', '/api/backoffice/reader-audit')).body.audit;
    assert.deepEqual(audit.map((a) => [a.action, a.asked_by, a.approved_by, a.via]), [['refund', 'Sam Server', 'Mo Manager', 'card']]);
    // A member card cannot approve anything.
    assert.equal((await call(go, 'POST', '/api/go/readers/VR-ST0001/jobs/job-st-02/approve', { action: 'void' })).status, 404);
  }, undefined, { staff });
});

test('always-on roles: check-in, staff clock and kiosk taps over the live link, queued taps in order', async () => {
  const { memoryStaff } = require('../src/reader_staff');
  const creds = require('../src/reader_credentials');
  const roles = require('../src/reader_roles');
  const staff = memoryStaff([{ office: 'kitchen@x', id: 7, name: 'Mo Manager', card: '04AABBCCDDEE01' }]);
  const credentials = creds.credentialStore(null, { now: () => Date.now() });
  const checkins = roles.checkinStore(null);
  const member = '11111111-2222-3333-4444-555555555555';
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const bo = userToken('kitchen@x');
    const { body: { token } } = await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-ROLE01' });
    const memberCard = { type: 'uid', value: '04CCDDEEFF0011', tech: 'ntag215' };
    await credentials.link('kitchen@x', creds.credentialOf(memberCard), { holderKind: 'member', holderId: member, by: 'test' });
    const ws = await openLink(token);
    try {
      // An older reader (no "roles" in its hello) gets no config.
      ws.say({ t: 'hello', fw: '0.7.0' });
      assert.deepEqual(await ws.next(), { t: 'hello', cancel: [] });
      ws.say({ t: 'hello', fw: '0.8.0', roles: 1 });
      await ws.next();
      assert.deepEqual(await ws.next(), { t: 'config', role: 'till', buzzer: -1 });

      // Till (the default): a tap on its own is not taken.
      ws.say({ t: 'tap', id: 'a1', credential: memberCard, ts: 0 });
      assert.equal((await ws.next()).reason, 'till');

      // The back office sets the role and a buzzer; the reader hears at once.
      assert.equal((await call(bo, 'PATCH', '/api/backoffice/readers/VR-ROLE01', { role: 'door' })).status, 400);
      assert.equal((await call(bo, 'PATCH', '/api/backoffice/readers/VR-ROLE01', { buzzer: 21 })).status, 400, 'the PN532 is on 21');
      const set = await call(bo, 'PATCH', '/api/backoffice/readers/VR-ROLE01', { role: 'checkin', buzzer: 4 });
      assert.deepEqual(set.body, { ok: true, name: 'Vesopa Reader', role: 'checkin', buzzer: 4 });
      assert.deepEqual(await ws.next(), { t: 'config', role: 'checkin', buzzer: 4 });

      ws.say({ t: 'tap', id: 'b1', credential: memberCard, ts: Date.now() / 1000 });
      let r = await ws.next();
      assert.deepEqual([r.t, r.id, r.outcome], ['tap_result', 'b1', 'ok']);
      // The same tap again (its answer lost): answered, not checked in twice.
      ws.say({ t: 'tap', id: 'b1', credential: memberCard, ts: Date.now() / 1000 });
      assert.equal((await ws.next()).outcome, 'ok');
      assert.equal(checkins.list.length, 1);
      assert.equal(checkins.list[0].customerId, member);
      ws.say({ t: 'tap', id: 'b2', credential: { type: 'uid', value: '04AABBCCDDEE01', tech: 'classic' } });
      assert.equal((await ws.next()).outcome, 'unknown', 'a staff swipe card is not a member');
      ws.say({ t: 'tap', id: 'b3', credential: { type: 'phone', value: '08112233' } });
      assert.equal((await ws.next()).reason, 'phone');
      const recent = (await call(bo, 'GET', '/api/backoffice/reader-checkins')).body.checkins;
      assert.equal(recent.length, 1);

      // Staff clock: two taps made offline come later, in order, with the time they were made.
      await call(bo, 'PATCH', '/api/backoffice/readers/VR-ROLE01', { role: 'clock', buzzer: null });
      assert.deepEqual(await ws.next(), { t: 'config', role: 'clock', buzzer: -1 });
      const staffCard = { type: 'uid', value: '04AABBCCDDEE01', tech: 'classic' };
      const t1 = Math.floor(Date.now() / 1000) - 3600;
      ws.say({ t: 'tap', id: 'c1', credential: staffCard, ts: t1, queued: true });
      ws.say({ t: 'tap', id: 'c2', credential: staffCard, ts: t1 + 1800, queued: true });
      r = await ws.next();
      assert.deepEqual([r.id, r.outcome, r.message], ['c1', 'ok', 'Mo Manager clocked in.']);
      r = await ws.next();
      assert.deepEqual([r.id, r.message], ['c2', 'Mo Manager clocked out.']);
      assert.deepEqual(staff.clocks.map((c) => c.at), [t1 * 1000, (t1 + 1800) * 1000]);
      ws.say({ t: 'tap', id: 'c3', credential: memberCard });
      assert.equal((await ws.next()).reason, 'not_staff');
      ws.say({ t: 'tap', id: 'c4', credential: staffCard, ts: t1 - 30 * 24 * 3600, queued: true });
      assert.equal((await ws.next()).reason, 'too_old');

      // Kiosk: known or not; a blocked card is refused.
      await call(bo, 'PATCH', '/api/backoffice/readers/VR-ROLE01', { role: 'kiosk' });
      await ws.next();
      ws.say({ t: 'tap', id: 'd1', credential: memberCard });
      assert.equal((await ws.next()).outcome, 'ok');
      await credentials.setStatus('kitchen@x', credentials.list('kitchen@x', 'member', member)[0].ref, 'blocked');
      ws.say({ t: 'tap', id: 'd2', credential: memberCard });
      assert.equal((await ws.next()).outcome, 'refused');
      ws.say({ t: 'tap', id: 'd3', credential: { type: 'uid', value: '04000000000000' } });
      assert.equal((await ws.next()).outcome, 'unknown');

      const row = (await call(bo, 'GET', '/api/backoffice/readers')).body.readers[0];
      assert.equal(row.role, 'kiosk');
      assert.equal(row.taps[0].outcome, 'unknown');
      // Another venue cannot set it.
      assert.equal((await call(userToken('other@x'), 'PATCH', '/api/backoffice/readers/VR-ROLE01', { role: 'till' })).status, 404);
    } finally {
      ws.close();
    }
  }, undefined, { staff, credentials, checkins, now: () => Date.now() });
});

test('secure tags (NTAG 424 DNA): keys set in the back office, an identify tap checked, linked, a copy refused', async () => {
  const crypto = require('node:crypto');
  const { cmac } = require('../src/reader_sun');
  const meta = crypto.randomBytes(16);
  const file = crypto.randomBytes(16);
  const uid = '04A1B2C3D4E5F6';
  const sunUrl = (ctr) => {
    const u = Buffer.from(uid, 'hex');
    const cb = Buffer.from([ctr, 0, 0]);
    const c = crypto.createCipheriv('aes-128-cbc', meta, Buffer.alloc(16));
    c.setAutoPadding(false);
    const picc = Buffer.concat([c.update(Buffer.concat([Buffer.from([0xc7]), u, cb, Buffer.alloc(5)])), c.final()]);
    const full = cmac(cmac(file, Buffer.concat([Buffer.from([0x3c, 0xc3, 0, 1, 0, 0x80]), u, cb])), Buffer.alloc(0));
    return `https://t.example/?picc_data=${picc.toString('hex')}&cmac=${Buffer.from([1, 3, 5, 7, 9, 11, 13, 15].map((i) => full[i])).toString('hex')}`;
  };
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    const bo = userToken('kitchen@x');
    const reader = (await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-SUN001' })).body.token;
    await call(reader, 'POST', '/api/reader/hello', { fw: '0.8.0' });
    const tap = async (jid, ctr) => {
      await call(go, 'POST', '/api/go/readers/VR-SUN001/jobs', { id: jid, kind: 'identify', purpose: 'member' });
      await call(reader, 'GET', '/api/reader/jobs');
      await call(reader, 'POST', `/api/reader/jobs/${jid}/result`, { status: 'read', credential: { type: 'sun', value: sunUrl(ctr), uid, tech: 'ntag424' } });
      for (let i = 0; i < 20; i++) {
        const j = (await call(go, 'GET', `/api/go/readers/VR-SUN001/jobs/${jid}`)).body.job;
        if (j.state === 'done') return j.result;
        await new Promise((r) => setTimeout(r, 10));
      }
      throw new Error('never resolved');
    };
    // No keys yet: the tag's plain id.
    assert.deepEqual((await tap('job-sun-01', 1)).credential, { type: 'uid', tech: 'ntag424' });
    assert.deepEqual((await call(bo, 'GET', '/api/backoffice/reader-sun-keys')).body, { set: false });
    assert.equal((await call(bo, 'PUT', '/api/backoffice/reader-sun-keys', { meta_key: 'nope', file_key: 'nope' })).status, 400);
    const set = await call(bo, 'PUT', '/api/backoffice/reader-sun-keys', { meta_key: meta.toString('hex'), file_key: file.toString('hex') });
    assert.equal(set.body.set, true);
    assert.equal(JSON.stringify(set.body).includes(meta.toString('hex')), false, 'never sent back');

    let r = await tap('job-sun-02', 2);
    assert.deepEqual([r.credential.type, r.outcome], ['sun', 'unknown']);
    const member = '11111111-2222-3333-4444-555555555555';
    assert.equal((await call(go, 'POST', '/api/go/readers/VR-SUN001/jobs/job-sun-02/link', { holder_kind: 'member', holder_id: member })).status, 200);
    r = await tap('job-sun-03', 3);
    assert.deepEqual([r.outcome, r.holder.id], ['ok', member]);
    r = await tap('job-sun-04', 3);
    assert.deepEqual([r.outcome, r.reason], ['refused', 'replayed']);
    assert.equal((await call(go, 'POST', '/api/go/readers/VR-SUN001/jobs/job-sun-04/link', { holder_kind: 'member', holder_id: member })).status >= 400, true);
    assert.equal((await call(userToken('other@x'), 'GET', '/api/backoffice/reader-sun-keys')).body.set, false);
  });
});

test('test cards: a test venue\'s reader lists its cards; a trading venue and a till token get nothing', async () => {
  const testCards = async (office) => ({ prefixes: { gift: '9878' }, cards: [{ kind: 'gift', number: '98780001', balance_minor: 1250 }], office });
  const isTestOffice = (office) => office === 'kitchen@x';
  await withServer(async (call) => {
    const kitchen = (await call(tillToken('kitchen@x'), 'POST', '/api/go/readers/pair', { reader_id: 'VR-SIM001', name: 'Sim' })).body.token;
    const club = (await call(tillToken('club@x'), 'POST', '/api/go/readers/pair', { reader_id: 'VR-SIM002', name: 'Sim' })).body.token;
    const ok = await call(kitchen, 'GET', '/api/reader/test-cards');
    assert.equal(ok.status, 200);
    assert.equal(ok.body.venue, 'kitchen@x');
    assert.deepEqual(ok.body.cards, [{ kind: 'gift', number: '98780001', balance_minor: 1250 }]);
    assert.equal((await call(club, 'GET', '/api/reader/test-cards')).status, 403);
    assert.equal((await call(tillToken('kitchen@x'), 'GET', '/api/reader/test-cards')).status, 401);
  }, undefined, { testCards, isTestOffice });
});

test('test cards: only the named test venues, The Vesopa Kitchen by default', () => {
  const { isTestOffice } = require('../src/reader_test_cards');
  assert.equal(isTestOffice('manager@vesopa.co.uk', {}), true);
  assert.equal(isTestOffice('Manager@Vesopa.co.uk', {}), true);
  assert.equal(isTestOffice('info@vesopa.com', {}), false);
  assert.equal(isTestOffice('a@b', { READER_TEST_OFFICES: 'x@y, a@b' }), true);
});

test('a reader named after an iPad from before Go knew it from an iPhone reads iPad; the stored name stays', async () => {
  const saved = [];
  const pool = {
    query: async (sql, args) => {
      if (/INSERT INTO bo_vesopa_readers/.test(sql)) saved.push(args[2]);
      return /FROM epos_go_devices/.test(sql)
        ? [[{ device_id: 'go-0b63', name: 'iPhone (Vesopa Go) 0B63', platform: 'ios', form: 'tablet' }]] : [[]];
    },
  };
  await withServer(async (call) => {
    const go = tillToken('kitchen@x');
    await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-IPAD01', name: 'iPhone (Vesopa Go) 0B63 reader', device_id: 'go-0b63' });
    await call(go, 'POST', '/api/go/readers/pair', { reader_id: 'VR-BAR001', name: 'Bar reader', device_id: 'go-0b63' });
    const names = (list) => list.body.readers.map((r) => r.name).sort();
    assert.deepEqual(names(await call(go, 'GET', '/api/go/readers')), ['Bar reader', 'iPad (Vesopa Go) 0B63 reader']);
    assert.deepEqual(names(await call(userToken('kitchen@x'), 'GET', '/api/backoffice/readers')), ['Bar reader', 'iPad (Vesopa Go) 0B63 reader']);
    assert.deepEqual(saved, ['iPhone (Vesopa Go) 0B63 reader', 'Bar reader']);
  }, undefined, { pool });
});
