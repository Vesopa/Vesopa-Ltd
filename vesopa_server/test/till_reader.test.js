'use strict';

// The Windows till's Vesopa Reader tab (src/till_reader.js): pairing a Vesopa
// Go by its code, or a reader box by a tap, The Vesopa Kitchen only.

const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');

const { goTerminalRoutes } = require('../src/go_terminal');
const { tillReaderRoutes, vesopaReaderAllowed } = require('../src/till_reader');

const SECRET = 'test-secret';
const KITCHEN = 'manager@vesopa.co.uk';
const tokenFor = (office) => jwt.sign({ scope: 'terminal', office, officeId: 1 }, SECRET);

/** A stand-in for src/vesopa_reader.js's router.api. */
function fakeReaders() {
  const jobs = new Map();
  return {
    jobs,
    api: {
      online: (office) => (office === KITCHEN ? [{ reader_id: 'box1', name: 'Bar reader', live: true }] : []),
      startRead: (office, id) => {
        if (id !== 'box1') return null;
        const jid = `job${jobs.size + 1}`;
        jobs.set(jid, { id: jid, kind: 'read', state: 'pending', result: null });
        return jid;
      },
      job: (office, id, jid) => jobs.get(jid) || null,
      cancel: (office, id, jid) => { const j = jobs.get(jid); if (j && j.state !== 'done') { j.state = 'done'; j.result = { status: 'cancelled' }; } },
      nameOf: () => 'Bar reader',
    },
  };
}

async function withServer(run, extra = {}) {
  let clock = 1_000_000;
  const providers = [];
  const app = express();
  const goTerminal = goTerminalRoutes({ secret: SECRET, now: () => clock });
  const readers = fakeReaders();
  app.use(goTerminal);
  app.use(tillReaderRoutes({
    secret: SECRET,
    goTerminal,
    readers,
    now: () => clock,
    setProvider: async (req, provider) => { providers.push(provider); return true; },
    getProvider: async () => providers[providers.length - 1] || '',
    ...extra,
  }));
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (office, method, path, body) => {
    const res = await fetch(base + path, {
      method,
      headers: { Authorization: `Bearer ${tokenFor(office)}`, 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json() };
  };
  try {
    await run({ call, tick: (ms) => { clock += ms; }, providers, readers });
  } finally {
    await new Promise((r) => server.close(r));
  }
}

test('only The Vesopa Kitchen by default; the list can name others', () => {
  assert.equal(vesopaReaderAllowed(KITCHEN, undefined), true);
  assert.equal(vesopaReaderAllowed('info@vesopa.com', undefined), false);
  assert.equal(vesopaReaderAllowed('Info@Vesopa.com', 'a@b.c, info@vesopa.com'), true);
});

test('another venue sees nothing and cannot pair', async () => {
  await withServer(async ({ call }) => {
    const got = await call('info@vesopa.com', 'GET', '/api/till/vesopa-reader?till_id=till1');
    assert.deepEqual(got.body, { allowed: false });
    const pair = await call('info@vesopa.com', 'POST', '/api/till/vesopa-reader/pair', { till_id: 'till1', kind: 'reader', device_id: 'box1' });
    assert.equal(pair.status, 403);
  });
});

test('a Vesopa Go pairs by the code on its screen, then takes the till\'s amounts', async () => {
  await withServer(async ({ call, providers }) => {
    await call(KITCHEN, 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const list = await call(KITCHEN, 'GET', '/api/till/vesopa-reader?till_id=till1');
    assert.equal(list.body.allowed, true);
    assert.equal(list.body.paired, null);
    assert.deepEqual(list.body.readers.map((r) => `${r.kind}:${r.name}:${r.test_only}`), ['go:Bar phone:false', 'reader:Bar reader:true']);

    const start = await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair', { till_id: 'till1', till_name: 'Till 1', kind: 'go', device_id: 'phone' });
    assert.equal(start.body.step, 'code');

    // The phone shows the code from its next hello.
    const hello = await call(KITCHEN, 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const code = hello.body.pairing.code;
    assert.match(code, /^\d{6}$/);
    assert.equal(hello.body.pairing.till, 'Till 1');

    const wrong = await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair/confirm', { till_id: 'till1', device_id: 'phone', code: code === '000000' ? '111111' : '000000' });
    assert.equal(wrong.status, 400);
    const ok = await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair/confirm', { till_id: 'till1', device_id: 'phone', code });
    assert.equal(ok.status, 200);
    assert.equal(ok.body.paired.kind, 'go');
    assert.deepEqual(providers, ['vesopa']);

    // The code is gone from the phone; the pairing shows on both sides.
    const after = await call(KITCHEN, 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    assert.equal(after.body.pairing, null);
    assert.equal(after.body.config.mode, 'both');
    assert.deepEqual(after.body.config.tills, ['till1']);
    const mine = await call(KITCHEN, 'GET', '/api/till/vesopa-reader?till_id=till1');
    assert.equal(mine.body.paired.device_id, 'phone');
    assert.equal(mine.body.paired.online, true);
    assert.equal(mine.body.active, true);
    assert.equal(mine.body.provider, 'vesopa');
  });
});

test('five wrong codes end the pairing', async () => {
  await withServer(async ({ call }) => {
    await call(KITCHEN, 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair', { till_id: 'till1', kind: 'go', device_id: 'phone' });
    const { body } = await call(KITCHEN, 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const bad = body.pairing.code === '999999' ? '999998' : '999999';
    for (let i = 0; i < 4; i++) {
      assert.equal((await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair/confirm', { till_id: 'till1', device_id: 'phone', code: bad })).status, 400);
    }
    assert.equal((await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair/confirm', { till_id: 'till1', device_id: 'phone', code: bad })).status, 410);
    assert.equal((await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair/confirm', { till_id: 'till1', device_id: 'phone', code: body.pairing.code })).status, 410);
  });
});

test('a reader box pairs when a card is tapped on it; unpair clears it', async () => {
  await withServer(async ({ call, readers, providers, tick }) => {
    const start = await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair', { till_id: 'till1', kind: 'reader', device_id: 'box1' });
    assert.equal(start.body.step, 'tap');
    assert.equal((await call(KITCHEN, 'GET', '/api/till/vesopa-reader/pair/status?till_id=till1&device_id=box1')).body.state, 'waiting');

    const job = readers.jobs.get('job1');
    job.state = 'done';
    job.result = { status: 'read', card: { uid: '04AA' } };
    const done = await call(KITCHEN, 'GET', '/api/till/vesopa-reader/pair/status?till_id=till1&device_id=box1');
    assert.equal(done.body.state, 'paired');
    assert.equal(done.body.paired.test_only, true);
    assert.deepEqual(providers, ['vesopa']);

    await call(KITCHEN, 'DELETE', '/api/till/vesopa-reader', { till_id: 'till1' });
    assert.equal((await call(KITCHEN, 'GET', '/api/till/vesopa-reader?till_id=till1')).body.paired, null);
    assert.deepEqual(providers, ['vesopa', '']);

    // No tap in 30 seconds: it runs out.
    await call(KITCHEN, 'POST', '/api/till/vesopa-reader/pair', { till_id: 'till1', kind: 'reader', device_id: 'box1' });
    tick(31_000);
    const late = await call(KITCHEN, 'GET', '/api/till/vesopa-reader/pair/status?till_id=till1&device_id=box1');
    assert.equal(late.body.state, 'expired');
  });
});

test('a reader named after an iPad that is stored as an iPhone reads iPad, on the till and in the back office', async () => {
  const stored = 'iPhone (Vesopa Go) 0B63 reader';
  const pool = {
    query: async (sql) => {
      if (/FROM epos_go_devices/.test(sql)) return [[{ device_id: 'go-0b63', name: 'iPhone (Vesopa Go) 0B63', platform: 'ios', form: 'tablet' }]];
      if (/SELECT \* FROM epos_till_vesopa_readers/.test(sql)) return [[{ till_id: 'till1', kind: 'reader', reader_id: 'box1', reader_name: stored, till_name: 'Bar' },
        // An iPad that takes its cards on another Vesopa Go.
        { till_id: 'ipad1', kind: 'go', reader_id: 'p1', reader_name: 'Android (Vesopa Go) B2AF', till_name: 'iPhone (Vesopa Go) 0B63' }]];
      return [[]];
    },
  };
  const readers = fakeReaders();
  readers.api.online = () => [{ reader_id: 'box1', name: stored, live: true }];
  const auth = (req, res, next) => { req.user = { email: KITCHEN }; next(); };
  await withServer(async ({ call }) => {
    const till = (await call(KITCHEN, 'GET', '/api/till/vesopa-reader?till_id=till1')).body;
    assert.equal(till.paired.name, 'iPad (Vesopa Go) 0B63 reader');
    assert.equal(till.paired.online, true);
    assert.deepEqual(till.readers.map((r) => r.name), ['iPad (Vesopa Go) 0B63 reader']);
    const page = (await call(KITCHEN, 'GET', '/api/backoffice/vesopa-readers')).body;
    assert.deepEqual(page.links.map((l) => [l.name, l.till_name]), [['iPad (Vesopa Go) 0B63 reader', 'Bar'], ['Android (Vesopa Go) B2AF', 'iPad (Vesopa Go) 0B63']]);
  }, { pool, readers, auth });
});
