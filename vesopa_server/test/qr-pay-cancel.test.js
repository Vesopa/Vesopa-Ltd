/**
 * Calling off a QR payment (src/qr_pay.js, 2026-12-26): it is called off at
 * Dojo first. While Dojo will not close it the customer may be paying, so it
 * is never said to be cancelled or expired; it is asked about again.
 */
'use strict';

const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');

require('../src/memberships').paymentKeyFor = async () => 'sk_test_key';
const { qrPayRoutes } = require('../src/qr_pay');

const SECRET = 'test-secret';
const token = jwt.sign({ scope: 'terminal', office: 'arms@x', officeId: 1 }, SECRET);

/** One waiting payment, 45 minutes old, and Dojo as [dojo] has it. */
async function setUp(run) {
  const row = { id: 'q1', office: 'arms@x', code: 'c'.repeat(24), amount_minor: 2500, currency: 'GBP', provider: 'dojo', intent_id: 'pi_1', environment: 'live', status: 'waiting', created_at: new Date() };
  const dojo = { status: 'Created', closes: true, asked: 0 };
  const answer = async (sql, args = []) => {
    if (/^\s*UPDATE epos_qr_payments SET status/.test(sql)) {
      const next = /status = '(\w+)' WHERE/.exec(sql);
      if (row.status !== 'waiting') return [{ affectedRows: 0 }];
      row.status = next ? next[1] : args[0];
      return [{ affectedRows: 1 }];
    }
    if (/TIMESTAMPDIFF/.test(sql)) return [[{ m: 45 }]];
    if (/WHERE status = 'waiting' AND created_at/.test(sql)) return [row.status === 'waiting' ? [{ ...row }] : []];
    if (/FROM epos_qr_payments WHERE id = \? AND office/.test(sql)) return [args[0] === row.id ? [{ ...row }] : []];
    return [[]];
  };
  const router = qrPayRoutes({
    pool: { query: answer, execute: answer },
    secret: SECRET,
    fetchImpl: async (url, init = {}) => {
      if (init.method === 'DELETE') {
        dojo.asked++;
        if (dojo.closes) { dojo.status = 'Canceled'; return new Response('{}', { status: 200 }); }
        return new Response('{"title":"Conflict"}', { status: 409 });
      }
      return new Response(JSON.stringify({ id: 'pi_1', status: dojo.status, amount: { value: 2500, currencyCode: 'GBP' } }), { status: 200 });
    },
  });
  const server = http.createServer(express().use(router));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const cancel = async () => {
    const res = await fetch(`http://127.0.0.1:${server.address().port}/api/tap/qr/q1/cancel`, { method: 'POST', headers: { Authorization: `Bearer ${token}` } });
    return { status: res.status, body: await res.json() };
  };
  try { await run({ row, dojo, cancel, sweep: router.sweep }); } finally { await new Promise((r) => server.close(r)); }
}

test('Cancel while the customer is paying: not said to be cancelled, and paid once it is', () => setUp(async ({ row, dojo, cancel }) => {
  dojo.closes = false;
  const first = await cancel();
  assert.equal(first.status, 409, 'Dojo would not close it');
  assert.equal(row.status, 'waiting', 'so it is still looked at');
  dojo.status = 'Captured';
  const then = await cancel();
  assert.equal(then.body.status, 'paid');
}));

test('Cancel that Dojo takes: off, and it cannot be paid', () => setUp(async ({ row, cancel }) => {
  const r = await cancel();
  assert.equal(r.status, 200);
  assert.notEqual(r.body.status, 'waiting');
  assert.notEqual(row.status, 'waiting');
}));

test('A code past its time that Dojo will not close is asked again, not called expired', () => setUp(async ({ row, dojo, sweep }) => {
  dojo.closes = false;
  await sweep();
  assert.equal(dojo.asked, 1);
  assert.equal(row.status, 'waiting');
  dojo.status = 'Captured';
  await sweep();
  assert.equal(row.status, 'paid', 'the customer had paid');
}));

test('A code past its time that Dojo closes is expired', () => setUp(async ({ row, sweep }) => {
  await sweep();
  assert.equal(row.status, 'expired');
}));
