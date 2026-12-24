/**
 * Vesopa's control of Bangladesh merchants (owner, 2026-12-10):
 *   - paid online is permanent: a venue cannot refund, cancel or merge away a
 *     sale a customer paid by QR (src/bd_lock.js);
 *   - the QR starter set: everything else is locked until the venue requests
 *     it from the back office and Vesopa approves (src/venue_features.js);
 *   - UK venues are never touched by either.
 * Against a fake database; nothing leaves the machine.
 */
const assert = require('assert');
const express = require('express');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
delete process.env.SUPPORT_MAIL_TO;

const { paidOnlineLock, lockedAction } = require('../src/bd_lock');
const { featureGate, venueFeatureRoutes, featureForPath, FEATURES } = require('../src/venue_features');

const SECRET = 'test-secret-not-a-real-one';
const BD = 'owner@dhakacafe.test';
const UK = 'owner@pontardawe.test';
let passed = 0;
const ok = (cond, what) => { assert.ok(cond, what); passed += 1; };

function fakePool() {
  const offices = new Map([[7, { id: 7, contact_email: BD }], [8, { id: 8, contact_email: UK }]]);
  const qr = [{ office: BD, bill_ref: 'bill-qr-paid', status: 'paid' }, { office: BD, bill_ref: 'bill-qr-waiting', status: 'waiting' }];
  const payments = [{ order_id: 'sale-online', entry_mode: 'online' }, { order_id: 'sale-cash', entry_mode: null }, { order_id: 'uk-online', entry_mode: 'online' }];
  const requests = [];
  const audit = [];
  const q = async (sql, p = []) => {
    const s = sql.replace(/\s+/g, ' ').trim();
    if (/^(CREATE|ALTER)/.test(s)) return [{}, []];
    if (/^SELECT contact_email FROM offices WHERE id = \?/.test(s)) return [[offices.get(p[0])].filter(Boolean), []];
    if (/^SELECT id FROM offices WHERE contact_email = \?/.test(s)) return [[...offices.values()].filter((o) => o.contact_email === p[0]), []];
    if (/FROM epos_qr_payments WHERE office = \? AND bill_ref = \? AND status = 'paid'/.test(s)) {
      return [qr.filter((r) => r.office === p[0] && r.bill_ref === p[1] && r.status === 'paid').map(() => ({ hit: 1 })), []];
    }
    if (/FROM epos_payments WHERE order_id = \? AND entry_mode = 'online'/.test(s)) {
      return [payments.filter((r) => r.order_id === p[0] && r.entry_mode === 'online').map(() => ({ hit: 1 })), []];
    }
    if (/^INSERT INTO bo_bd_audit/.test(s)) { audit.push({ office: p[0], actor: p[1], action: p[2], note: p[4] }); return [{ affectedRows: 1 }, []]; }
    if (/^SELECT feature, status FROM bo_venue_feature_requests WHERE office = \?/.test(s)) return [requests.filter((r) => r.office === p[0]), []];
    if (/^INSERT INTO bo_venue_feature_requests/.test(s)) {
      const had = requests.find((r) => r.office === p[0] && r.feature === p[1]);
      if (had) { if (had.status !== 'approved') had.status = 'requested'; had.note = p[2]; }
      else requests.push({ id: requests.length + 1, office: p[0], feature: p[1], status: 'requested', note: p[2], requested_by: p[3] });
      return [{ affectedRows: 1 }, []];
    }
    if (/^SELECT \* FROM bo_venue_feature_requests WHERE id = \?/.test(s)) return [requests.filter((r) => r.id === p[0]), []];
    if (/^UPDATE bo_venue_feature_requests SET status = \?/.test(s)) {
      const r = requests.find((x) => x.id === p[3]);
      if (r) Object.assign(r, { status: p[0], decided_by: p[1] });
      return [{ affectedRows: r ? 1 : 0 }, []];
    }
    if (/FROM bo_venue_feature_requests r LEFT JOIN offices/.test(s)) return [requests.filter((r) => !p.length || r.status === p[0]), []];
    return [[], []];
  };
  return { requests, audit, query: q, execute: q };
}

const regions = {
  regionFor: async (office) => (String(office).toLowerCase() === BD
    ? { country: 'BD', currency: 'BDT', qr_provider: 'bosheboshe' }
    : { country: 'GB', currency: 'GBP', qr_provider: 'dojo' }),
};

const listen = (app) => new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
async function call(server, method, path, { body, token } = {}) {
  const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
    method,
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  let json = {};
  try { json = await res.json(); } catch (_) { json = {}; }
  return { status: res.status, body: json };
}

(async () => {
  // ---- The catalogue ----
  ok(featureForPath('/stock/products').key === 'stock' && featureForPath('/Customers').key === 'customers', 'paths map to features, any case');
  ok(!featureForPath('/products') && !featureForPath('/sales') && !featureForPath('/qr-pay/settings') && !featureForPath('/staff') && !featureForPath('/reports/run'), 'the QR starter set is never gated');
  ok(FEATURES.every((f) => f.key && f.label && f.summary && Array.isArray(f.views)), 'every feature says what it is');
  ok(lockedAction({ method: 'POST', path: '/till/events', body: { kind: 'no_sale' }, query: {} }) === null, 'a no-sale is not locked');
  ok(lockedAction({ method: 'DELETE', path: '/till/open-bills/x', query: { reason: 'settled' } }) === null, 'settling a bill is not locked');

  const pool = fakePool();
  const app = express();
  app.use(express.json());
  app.use(require('../src/bd_lock').lockLimit({ max: 1000 }), paidOnlineLock({ pool, secret: SECRET, regions }));
  app.use('/api', featureGate({ pool, secret: SECRET, regions }));
  app.use(venueFeatureRoutes({ pool, secret: SECRET, regions }));
  const okRoute = (req, res) => res.status(200).json({ ok: true });
  app.post('/till/events', okRoute);
  app.delete('/till/open-bills/:id', okRoute);
  app.post('/api/tap/payments/:id/refund', okRoute);
  app.post('/api/till/stripe/refunds', okRoute);
  app.get('/api/stock/products', okRoute);
  app.get('/api/products', okRoute);
  app.get('/api/customers', okRoute);
  const server = await listen(app);

  const bdPhone = jwt.sign({ scope: 'terminal', office: BD }, SECRET);
  const ukPhone = jwt.sign({ scope: 'terminal', office: UK }, SECRET);
  const bdUser = jwt.sign({ role: 'office', officeId: 7, email: 'manager@dhakacafe.test' }, SECRET);
  const ukUser = jwt.sign({ role: 'office', officeId: 8, email: 'manager@pontardawe.test' }, SECRET);
  const admin = jwt.sign({ role: 'admin', email: 'ops@vesopa.test' }, SECRET);

  try {
    // ---- Paid online is permanent ----
    let r = await call(server, 'POST', '/till/events', { body: { id: 'e1', kind: 'refund', office: BD, order_id: 'bill-qr-paid', amount_minor: 500, staff_name: 'Rahim' } });
    ok(r.status === 403 && r.body.paid_online && /only Vesopa/.test(r.body.error), 'refund of a QR-paid sale refused');
    ok(pool.audit.some((a) => a.action === 'refused_refund' && a.office === BD && a.actor === 'Rahim'), 'the attempt is in Vesopa\'s audit trail');
    ok((await call(server, 'POST', '/till/events', { body: { id: 'e2', kind: 'refund', office: BD, order_id: 'sale-online', amount_minor: 500 } })).status === 403, 'refund of a sale uploaded as paid online refused');
    ok((await call(server, 'POST', '/till/events', { body: { id: 'e3', kind: 'refund', office: BD, order_id: 'sale-cash', amount_minor: 500 } })).status === 200, 'a cash sale can still be refunded');
    ok((await call(server, 'POST', '/till/events', { body: { id: 'e4', kind: 'refund', office: BD, order_id: 'bill-qr-waiting', amount_minor: 500 } })).status === 200, 'a QR not yet paid is not locked');
    ok((await call(server, 'POST', '/till/events', { body: { id: 'e5', kind: 'refund', office: UK, order_id: 'uk-online', amount_minor: 500 } })).status === 200, 'a UK venue is untouched');
    ok((await call(server, 'DELETE', '/till/open-bills/bill-qr-paid?reason=cancelled', { token: bdPhone })).status === 403, 'cancelling a QR-paid bill refused');
    ok((await call(server, 'DELETE', '/till/open-bills/bill-qr-paid?reason=merged', { token: bdPhone })).status === 403, 'merging a QR-paid bill away refused');
    ok((await call(server, 'DELETE', '/till/open-bills/bill-qr-paid?reason=settled', { token: bdPhone })).status === 200, 'settling it is fine');
    ok((await call(server, 'DELETE', '/till/open-bills/bill-other?reason=cancelled', { token: bdPhone })).status === 200, 'a bill with no QR payment can be cancelled');
    ok((await call(server, 'POST', '/api/tap/payments/pi_1/refund', { token: bdPhone })).status === 403, 'card refunds refused at a Bangladesh venue');
    ok((await call(server, 'POST', '/api/till/stripe/refunds', { token: bdPhone })).status === 403, 'Stripe refunds refused at a Bangladesh venue');
    ok((await call(server, 'POST', '/api/tap/payments/pi_1/refund', { token: ukPhone })).status === 200, 'card refunds unchanged in the UK');
    ok((await call(server, 'DELETE', '/till/open-bills/bill-qr-paid?reason=cancelled', { token: admin })).status === 200, 'Vesopa\'s admin is not locked');

    // ---- The QR starter set ----
    ok((await call(server, 'GET', '/api/products', { token: bdUser })).status === 200, 'products are in the starter set');
    r = await call(server, 'GET', '/api/stock/products', { token: bdUser });
    ok(r.status === 403 && r.body.feature === 'stock' && r.body.requestable, 'stock is locked until requested');
    ok((await call(server, 'GET', '/api/customers', { token: bdUser })).status === 403, 'customers are locked');
    ok((await call(server, 'GET', '/api/stock/products', { token: ukUser })).status === 200, 'a UK venue has everything');
    ok((await call(server, 'GET', '/api/stock/products', { token: admin })).status === 200, 'the admin is not gated');
    ok((await call(server, 'GET', '/api/stock/products', { token: bdPhone })).status === 200, 'devices are not gated (a till\'s sync never breaks)');

    r = await call(server, 'GET', '/api/venue/features', { token: bdUser });
    ok(r.status === 200 && r.body.starter === 'qr' && r.body.locked_views.includes('stock') && r.body.locked_go.includes('tables'), 'the venue sees what is locked');
    ok((await call(server, 'GET', '/api/venue/features', { token: ukUser })).body.starter === null, 'a UK venue has no starter set');
    ok((await call(server, 'POST', '/api/venue/features/nonsense/request', { token: bdUser, body: {} })).status === 404, 'no such feature');
    r = await call(server, 'POST', '/api/venue/features/stock/request', { token: bdUser, body: { note: 'We want to count our stock' } });
    ok(r.status === 201 && r.body.features.find((f) => f.key === 'stock').status === 'requested', 'the venue requests stock');
    r = await call(server, 'POST', '/api/tap/features/tables/request', { token: bdPhone, body: {} });
    ok(r.status === 201 && pool.requests.length === 2, 'Vesopa Go can request too');
    ok((await call(server, 'GET', '/api/stock/products', { token: bdUser })).status === 403, 'still locked while waiting');
    ok((await call(server, 'GET', '/api/admin/bd/feature-requests', { token: bdUser })).status === 403, 'only Vesopa sees the requests');
    r = await call(server, 'GET', '/api/admin/bd/feature-requests?status=requested', { token: admin });
    ok(r.status === 200 && r.body.requests.length === 2 && r.body.requests[0].label, 'Vesopa lists the requests');
    const stock = pool.requests.find((x) => x.feature === 'stock');
    ok((await call(server, 'POST', `/api/admin/bd/feature-requests/${stock.id}/approve`, { token: admin, body: {} })).status === 200, 'Vesopa approves stock');
    ok((await call(server, 'GET', '/api/stock/products', { token: bdUser })).status === 200, 'stock is open once approved');
    ok((await call(server, 'GET', '/api/customers', { token: bdUser })).status === 403, 'the rest stays locked');
    const tables = pool.requests.find((x) => x.feature === 'tables');
    ok((await call(server, 'POST', `/api/admin/bd/feature-requests/${tables.id}/decline`, { token: admin, body: { note: 'Not yet' } })).status === 200, 'Vesopa declines tables');
    r = await call(server, 'GET', '/api/tap/features', { token: bdPhone });
    ok(r.body.features.find((f) => f.key === 'stock').status === 'on' && r.body.features.find((f) => f.key === 'tables').status === 'declined'
      && !r.body.locked_go.includes('stock') && r.body.locked_go.includes('tables'), 'Go sees stock on and tables declined');
    ok(pool.audit.some((a) => a.action === 'feature_request') && pool.audit.some((a) => a.action === 'feature_approved'), 'requests and decisions are audited');
  } finally {
    server.close();
  }
  console.log(`bd-control.test.js: ${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
