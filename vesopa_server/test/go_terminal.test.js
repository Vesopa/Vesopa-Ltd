'use strict';

// Vesopa Go as a card terminal (src/go_terminal.js): the wire between a till
// that asks and the phone that takes the card.

const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');

const { goTerminalRoutes } = require('../src/go_terminal');

const SECRET = 'test-secret';
const tokenFor = (office) => jwt.sign({ scope: 'terminal', office, officeId: 1 }, SECRET);

async function withServer(run) {
  let clock = 1_000_000;
  const app = express();
  app.use(goTerminalRoutes({ secret: SECRET, now: () => clock }));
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
    await run(call, (ms) => { clock += ms; });
  } finally {
    await new Promise((r) => server.close(r));
  }
}

test('a till sends an amount, the terminal takes it, the till hears paid', async () => {
  await withServer(async (call) => {
    const hello = await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    assert.equal(hello.body.request, null);

    const list = await call('kitchen@x', 'GET', '/api/go/terminals?device_id=ipad');
    assert.deepEqual(list.body.terminals.map((t) => t.name), ['Bar phone']);
    assert.equal(list.body.terminals[0].busy, false);

    const sent = await call('kitchen@x', 'POST', '/api/go/terminal/pay', {
      device_id: 'phone', amount_minor: 1250, reference: 'bill-1', from: 'Counter iPad', clerk: 'Sam',
    });
    assert.equal(sent.status, 201);
    assert.equal(sent.body.status, 'waiting');

    // The terminal picks it up on its next hello.
    const next = await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    assert.equal(next.body.request.id, sent.body.id);
    assert.equal(next.body.request.amount_minor, 1250);
    assert.equal(next.body.request.from, 'Counter iPad');

    await call('kitchen@x', 'POST', `/api/go/terminal/requests/${sent.body.id}/update`, {
      device_id: 'phone', status: 'started', step: 'waitingForCard',
    });
    const mid = await call('kitchen@x', 'GET', `/api/go/terminal/requests/${sent.body.id}`);
    assert.equal(mid.body.status, 'started');
    assert.equal(mid.body.step, 'waitingForCard');

    await call('kitchen@x', 'POST', `/api/go/terminal/requests/${sent.body.id}/update`, {
      device_id: 'phone', status: 'paid', payment_id: 'pi_123', gateway: 'stripe',
    });
    const end = await call('kitchen@x', 'GET', `/api/go/terminal/requests/${sent.body.id}`);
    assert.equal(end.body.status, 'paid');
    assert.equal(end.body.payment_id, 'pi_123');

    // A verdict is never rewritten.
    const late = await call('kitchen@x', 'POST', `/api/go/terminal/requests/${sent.body.id}/update`, {
      device_id: 'phone', status: 'declined',
    });
    assert.equal(late.body.status, 'paid');
  });
});

test('one venue never sees or pays on another venue\'s terminal', async () => {
  await withServer(async (call) => {
    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const other = await call('club@y', 'GET', '/api/go/terminals');
    assert.deepEqual(other.body.terminals, []);
    const sent = await call('club@y', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    assert.equal(sent.status, 409);

    const mine = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    const peek = await call('club@y', 'GET', `/api/go/terminal/requests/${mine.body.id}`);
    assert.equal(peek.status, 404);
  });
});

test('a terminal that is asleep, busy or not ready refuses, and nothing is sent', async () => {
  await withServer(async (call, pass) => {
    const none = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    assert.equal(none.status, 409);
    assert.equal(none.body.asleep, true);

    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone', ready: false, why: 'NFC is off' });
    const off = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    assert.equal(off.status, 409);
    assert.equal(off.body.error, 'NFC is off');

    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const first = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    assert.equal(first.status, 201);
    const second = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 700 });
    assert.equal(second.status, 409);
    assert.equal(second.body.busy, true);

    const bad = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: -5 });
    assert.equal(bad.status, 400);

    // Thirty seconds without a hello: it has gone to sleep.
    pass(30_000);
    const list = await call('kitchen@x', 'GET', '/api/go/terminals');
    assert.deepEqual(list.body.terminals, []);
  });
});

test('never picked up: expired, nothing taken. Started then silent: uncertain', async () => {
  await withServer(async (call, pass) => {
    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const a = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    pass(46_000);
    const expired = await call('kitchen@x', 'GET', `/api/go/terminal/requests/${a.body.id}`);
    assert.equal(expired.body.status, 'expired');
    assert.equal(expired.body.uncertain, false);

    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const b = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    await call('kitchen@x', 'POST', `/api/go/terminal/requests/${b.body.id}/update`, { device_id: 'phone', status: 'started' });
    pass(6 * 60_000);
    const lost = await call('kitchen@x', 'GET', `/api/go/terminal/requests/${b.body.id}`);
    assert.equal(lost.body.status, 'failed');
    assert.equal(lost.body.uncertain, true);
  });
});

test('cancel: before pick-up it is cancelled; once started the terminal is asked', async () => {
  await withServer(async (call) => {
    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const a = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    const stopped = await call('kitchen@x', 'POST', `/api/go/terminal/requests/${a.body.id}/cancel`);
    assert.equal(stopped.body.status, 'cancelled');

    const b = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    await call('kitchen@x', 'POST', `/api/go/terminal/requests/${b.body.id}/update`, { device_id: 'phone', status: 'started' });
    const asked = await call('kitchen@x', 'POST', `/api/go/terminal/requests/${b.body.id}/cancel`);
    assert.equal(asked.body.status, 'started');
    assert.equal(asked.body.cancel, true);
    const hello = await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    assert.equal(hello.body.request.cancel, true);

    // Another device cannot answer for this terminal.
    const wrong = await call('kitchen@x', 'POST', `/api/go/terminal/requests/${b.body.id}/update`, { device_id: 'ipad', status: 'paid' });
    assert.equal(wrong.status, 403);
  });
});

test('no token, no terminal routes', async () => {
  const app = express();
  app.use(goTerminalRoutes({ secret: SECRET }));
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  try {
    const res = await fetch(`http://127.0.0.1:${server.address().port}/api/go/terminals`);
    assert.equal(res.status, 401);
  } finally {
    await new Promise((r) => server.close(r));
  }
});

// ---- 2026-12-15: LAN-safe ids, card details, push, pairings -----------------

async function withPush(run) {
  const pushed = [];
  const app = express();
  app.use(goTerminalRoutes({ secret: SECRET, broadcast: (m, o) => pushed.push({ ...m, office: o.office }) }));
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
    await run(call, pushed);
  } finally {
    await new Promise((r) => server.close(r));
  }
}

test('the same request id sent twice (LAN, then the cloud) is one payment', async () => {
  await withPush(async (call, pushed) => {
    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const id = '3f1c2a9e-0000-4000-8000-000000000001';
    const a = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { id, device_id: 'phone', amount_minor: 900 });
    assert.equal(a.status, 201);
    assert.equal(a.body.id, id);
    const b = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { id, device_id: 'phone', amount_minor: 900 });
    assert.equal(b.status, 200);
    assert.equal(b.body.id, id);
    // Another venue cannot reach it by guessing the id.
    const c = await call('club@y', 'POST', '/api/go/terminal/pay', { id, device_id: 'phone', amount_minor: 900 });
    assert.equal(c.status, 409);

    await call('kitchen@x', 'POST', `/api/go/terminal/requests/${id}/update`, {
      device_id: 'phone', status: 'paid', payment_id: 'pi_9', gateway: 'stripe', card_brand: 'visa', card_last4: '4242', auth_code: 'A1B2',
    });
    const end = await call('kitchen@x', 'GET', `/api/go/terminal/requests/${id}`);
    assert.equal(end.body.card_brand, 'visa');
    assert.equal(end.body.card_last4, '4242');
    assert.equal(end.body.auth_code, 'A1B2');

    // Pushed to the venue only, without the amount.
    const mine = pushed.filter((p) => p.type === 'go-terminal.request' && p.id === id);
    assert.ok(mine.length >= 2);
    assert.ok(mine.every((p) => p.office === 'kitchen@x' && p.amount_minor === undefined));
    assert.equal(mine[mine.length - 1].status, 'paid');
  });
});

test('pairings: a till uses one terminal, the terminal hears its mode in hello', async () => {
  await withPush(async (call) => {
    const none = await call('kitchen@x', 'GET', '/api/go/terminal/links');
    assert.deepEqual(none.body.links, []);

    await call('kitchen@x', 'PUT', '/api/go/terminal/links/phone-a/till', { till_id: 'till-1' });
    let links = (await call('kitchen@x', 'GET', '/api/go/terminal/links')).body.links;
    assert.deepEqual(links.map((l) => [l.device_id, l.tills]), [['phone-a', ['till-1']]]);
    assert.equal(links[0].mode, 'integrated');

    // Moving the till to another terminal takes it off the first.
    await call('kitchen@x', 'PUT', '/api/go/terminal/links/phone-b/till', { till_id: 'till-1' });
    links = (await call('kitchen@x', 'GET', '/api/go/terminal/links')).body.links;
    const by = Object.fromEntries(links.map((l) => [l.device_id, l.tills]));
    assert.deepEqual(by['phone-a'], []);
    assert.deepEqual(by['phone-b'], ['till-1']);

    await call('kitchen@x', 'PUT', '/api/go/terminal/links/phone-b/till', { till_id: 'till-1', use: false });
    links = (await call('kitchen@x', 'GET', '/api/go/terminal/links')).body.links;
    assert.ok(links.every((l) => l.tills.length === 0));

    const hello = await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone-b', name: 'B' });
    assert.equal(hello.body.config.mode, 'integrated');
    assert.equal(hello.body.config.receipt, 'ask');

    // Another venue sees none of it.
    const other = await call('club@y', 'GET', '/api/go/terminal/links');
    assert.deepEqual(other.body.links, []);
  });
});

test('a payment sent over the local link is registered by its terminal, and only by it', async () => {
  await withPush(async (call) => {
    const id = '7b2d0c11-0000-4000-8000-0000000000aa';
    const unknown = await call('kitchen@x', 'GET', `/api/go/terminal/requests/${id}`);
    assert.equal(unknown.status, 404);
    // An update without create still knows nothing of it.
    const plain = await call('kitchen@x', 'POST', `/api/go/terminal/requests/${id}/update`, { device_id: 'phone', status: 'started' });
    assert.equal(plain.status, 404);

    const made = await call('kitchen@x', 'POST', `/api/go/terminal/requests/${id}/update`, {
      device_id: 'phone', status: 'started', step: 'waitingForCard', create: true, amount_minor: 650, from: 'Till 1',
    });
    assert.equal(made.status, 200);
    assert.equal(made.body.amount_minor, 650);
    assert.equal(made.body.status, 'started');

    // The till, its local link gone, follows it here.
    const seen = await call('kitchen@x', 'GET', `/api/go/terminal/requests/${id}`);
    assert.equal(seen.body.step, 'waitingForCard');
    // Its till sending the same id through the server is still one payment.
    const again = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { id, device_id: 'phone', amount_minor: 650 });
    assert.equal(again.status, 200);

    // Another device cannot answer for it once it exists.
    const wrong = await call('kitchen@x', 'POST', `/api/go/terminal/requests/${id}/update`, { device_id: 'ipad', status: 'paid' });
    assert.equal(wrong.status, 403);
    // Nor can another venue see it.
    const other = await call('club@y', 'GET', `/api/go/terminal/requests/${id}`);
    assert.equal(other.status, 404);
  });
});

test('an iPad set up as an iPhone is called an iPad in the pairings, on the till and in the back office', async () => {
  const pool = {
    query: async (sql) => {
      if (sql.includes('FROM epos_go_devices')) return [[{ device_id: 'go-pad', name: 'iPhone (Vesopa Go) 0B63', platform: 'ios', form: 'tablet' }]];
      if (sql.includes('FROM epos_go_terminal_links')) return [[{ device_id: 'pad', mode: 'integrated', tills: '[]', tips: 0, receipt: 'ask' }]];
      if (sql.includes('FROM bo_till_seats')) return [[{ device_id: 'pad', device_name: 'iPhone (Vesopa Go) 0B63', kind: 'go' }, { device_id: 'phone', device_name: 'iPhone (Vesopa Go) 51B0', kind: 'go' }]];
      return [[]];
    },
  };
  const app = express();
  app.use(goTerminalRoutes({ secret: SECRET, pool, auth: (req, _res, next) => { req.user = { email: 'kitchen@x' }; next(); } }));
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const get = async (path) => (await fetch(`http://127.0.0.1:${server.address().port}${path}`, { headers: { Authorization: `Bearer ${tokenFor('kitchen@x')}` } })).json();
  try {
    assert.deepEqual((await get('/api/go/terminal/links')).links.map((l) => l.name), ['iPad (Vesopa Go) 0B63']);
    assert.deepEqual((await get('/api/go/terminal-links')).tills.map((t) => t.name), ['iPad (Vesopa Go) 0B63', 'iPhone (Vesopa Go) 51B0']);
  } finally {
    await new Promise((r) => server.close(r));
  }
});

test('the terminal\'s own answer settles "we do not know", and nothing else', async () => {
  await withServer(async (call, pass) => {
    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const sent = await call('kitchen@x', 'POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 });
    const at = `/api/go/terminal/requests/${sent.body.id}`;
    await call('kitchen@x', 'POST', `${at}/update`, { device_id: 'phone', status: 'started' });
    pass(6 * 60 * 1000);
    assert.equal((await call('kitchen@x', 'GET', at)).body.uncertain, true);
    // Out of a dead spot: it had been paid.
    await call('kitchen@x', 'POST', `${at}/update`, { device_id: 'phone', status: 'paid', payment_id: 'pi_9' });
    const end = (await call('kitchen@x', 'GET', at)).body;
    assert.deepEqual([end.status, end.payment_id, end.uncertain], ['paid', 'pi_9', false]);
    await call('kitchen@x', 'POST', `${at}/update`, { device_id: 'phone', status: 'declined' });
    assert.equal((await call('kitchen@x', 'GET', at)).body.status, 'paid');
  });
});

test('the payment at Stripe is still known after a restart, for the till to look up', async () => {
  let row = null;
  const pool = {
    query: async (sql, v) => {
      if (sql.includes('INSERT INTO epos_go_terminal_requests')) {
        row = { id: v[0], office: v[1], device_id: v[2], amount_minor: v[3], from_name: v[5], status: v[7], payment_id: v[9], uncertain: v[15], created_at: new Date() };
      }
      return [sql.startsWith('SELECT * FROM epos_go_terminal_requests') && row ? [row] : []];
    },
  };
  // Each call on a server that has only just started.
  const call = async (method, path, body) => {
    const app = express();
    app.use(goTerminalRoutes({ secret: SECRET, pool }));
    const server = http.createServer(app);
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    const send = async (m, p, b) => (await fetch(`http://127.0.0.1:${server.address().port}${p}`, {
      method: m, headers: { Authorization: `Bearer ${tokenFor('kitchen@x')}`, 'Content-Type': 'application/json' }, body: b ? JSON.stringify(b) : undefined,
    })).json();
    try {
      return await (typeof method === 'function' ? method(send) : send(method, path, body));
    } finally {
      await new Promise((r) => server.close(r));
    }
  };
  let id;
  await call(async (send) => {
    await send('POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    id = (await send('POST', '/api/go/terminal/pay', { device_id: 'phone', amount_minor: 500 })).id;
    await send('POST', `/api/go/terminal/requests/${id}/update`, { device_id: 'phone', status: 'started' });
    await send('POST', `/api/go/terminal/requests/${id}/update`, { device_id: 'phone', status: 'started', payment_id: 'pi_7' });
  });
  const back = await call('GET', `/api/go/terminal/requests/${id}`);
  assert.deepEqual([back.status, back.uncertain, back.payment_id], ['failed', true, 'pi_7']);
});

test('a till that gave up on a payment never has it taken late', async () => {
  await withServer(async (call) => {
    await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' });
    const id = 'ask-0001-abcd';
    const pay = () => call('kitchen@x', 'POST', '/api/go/terminal/pay', { id, device_id: 'phone', amount_minor: 500 });
    // Only asking after it changes nothing (a Windows till on the local link).
    assert.equal((await call('kitchen@x', 'GET', `/api/go/terminal/requests/${id}2`)).body.known, undefined);
    const gone = await call('kitchen@x', 'GET', `/api/go/terminal/requests/${id}?lost=1`);
    assert.deepEqual([gone.status, gone.body.known], [404, false]);
    const late = await pay();
    assert.deepEqual([late.status, late.body.started], [409, false]);
    assert.equal((await call('kitchen@x', 'POST', '/api/go/terminal/hello', { device_id: 'phone', name: 'Bar phone' })).body.request, null);
  });
});
