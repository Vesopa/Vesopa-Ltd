/**
 * Xero's webhooks (src/xero.js /webhooks/xero):
 *   - "Intent to receive": a wrong or missing signature is 401, a right one
 *     200 with no body;
 *   - an invoice of ours voided in Xero marks its day 'removed'; our own
 *     updates (still AUTHORISED) change nothing.
 */
'use strict';

process.env.XERO_WEBHOOK_KEY = 'test-webhook-key';

const assert = require('assert');
const crypto = require('crypto');
const http = require('http');
const express = require('express');
const { xeroPublicRoutes } = require('../src/xero');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

(async () => {
  const handled = [];
  const app = express();
  app.use(express.json({ verify: (req, _res, buf) => { req.rawBody = buf; } }));
  app.use(xeroPublicRoutes({ svc: { handleWebhook: async (ev) => handled.push(...ev) }, secret: 's' }));
  const server = http.createServer(app).listen(0);
  const port = server.address().port;
  const post = (body, sig) => new Promise((resolve) => {
    const req = http.request({ port, method: 'POST', path: '/webhooks/xero', headers: { 'Content-Type': 'application/json', ...(sig ? { 'x-xero-signature': sig } : {}) } },
      (res) => { let t = ''; res.on('data', (c) => { t += c; }); res.on('end', () => resolve({ status: res.statusCode, text: t })); });
    req.end(body);
  });
  const sign = (body) => crypto.createHmac('sha256', 'test-webhook-key').update(body).digest('base64');

  const intent = '{"events":[],"firstEventSequence":0,"lastEventSequence":0,"entropy":"ABC"}';
  assert.strictEqual((await post(intent, 'wrong')).status, 401);
  assert.strictEqual((await post(intent)).status, 401);
  const good = await post(intent, sign(intent));
  assert.deepStrictEqual([good.status, good.text], [200, '']);
  ok('intent to receive: 401 for a bad signature, 200 and no body for a good one');

  const body = JSON.stringify({ events: [{ resourceId: 'INV1', tenantId: 'T1', eventCategory: 'INVOICE', eventType: 'UPDATE' }] });
  assert.strictEqual((await post(body, sign(body))).status, 200);
  await new Promise((r) => setTimeout(r, 20));
  assert.deepStrictEqual(handled.map((e) => e.resourceId), ['INV1']);
  ok('a signed event is handed on after the answer');
  server.close();

  // handleWebhook against a fake pool and Xero.
  process.env.EXPRESS_SECRET_KEY = 'k';
  const { createXero } = require('../src/xero');
  const { seal } = require('../src/express_kiosk');
  const marks = [];
  let invoiceStatus = 'AUTHORISED';
  const pool = { async query(sql, a) {
    if (/CREATE TABLE/.test(sql)) return [[]];
    if (/SELECT d\.\* FROM epos_xero_days d/.test(sql)) return [a[0] === 'INV1' && a[1] === 'T1' ? [{ office: 'v@x', site_id: 0, day: '2026-12-14', doc_id: 'INV1', doc_type: 'ACCREC', status: 'sent' }] : []];
    if (/FROM epos_xero_connections WHERE office/.test(sql)) return [[{ office: 'v@x', tenant_id: 'T1', status: 'connected', access_enc: seal('AT'), refresh_enc: seal('RT'), access_until: new Date(Date.now() + 3600e3) }]];
    if (/INSERT INTO epos_xero_days/.test(sql)) { marks.push(a); return [{}]; }
    throw new Error(sql);
  } };
  const svc = createXero({ pool, log: { warn() {} }, client: { ...require('../src/xero_client'), api: async ({ path }) => {
    assert.strictEqual(path, '/api.xro/2.0/Invoices/INV1');
    return { Invoices: [{ Status: invoiceStatus }] };
  } } });
  const ev = [{ resourceId: 'INV1', tenantId: 'T1', eventCategory: 'INVOICE', eventType: 'UPDATE' }];
  await svc.handleWebhook(ev);
  assert.strictEqual(marks.length, 0);
  invoiceStatus = 'VOIDED';
  await svc.handleWebhook([...ev, { resourceId: 'OTHER', tenantId: 'T1', eventCategory: 'INVOICE', eventType: 'UPDATE' }]);
  assert.strictEqual(marks.length, 1);
  assert.ok(marks[0].includes('removed') && marks[0].some((v) => /Voided in Xero/.test(String(v))));
  ok('our invoice voided in Xero: day marked removed; our own updates ignored');

  console.log(`\n${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
