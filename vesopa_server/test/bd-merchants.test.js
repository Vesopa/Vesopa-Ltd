/**
 * Bangladesh merchants on Vesopa Go (2026-12-09): money in taka, the address
 * by district, BosheBoshe's signature, the Bangladesh sign-up steps (no
 * Stripe Connect, no Stripe licence, payout details, Vesopa's approval), and
 * a QR payment through BosheBoshe settled once by its IPN and written to the
 * ledger. Against fake databases; nothing leaves the machine.
 */
const assert = require('assert');
const express = require('express');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.STRIPE_SECRET_KEY = 'sk_test_fake';
process.env.STRIPE_PUBLISHABLE_KEY = 'pk_test_fake';
process.env.STRIPE_LIVE_SECRET_KEY = 'sk_live_fake';
process.env.STRIPE_LIVE_PUBLISHABLE_KEY = 'pk_live_fake';
process.env.BOSHEBOSHE_API_KEY = 'bb_key_fake';
process.env.BOSHEBOSHE_API_SECRET = 'bb_secret_fake';
process.env.PUBLIC_BASE_URL = 'https://menu.vesopa.test';

const { formatMoney, checkAddress, BD_DISTRICTS } = require('../src/region');
const bb = require('../src/bosheboshe');
const { goOnboardingRoutes } = require('../src/go_onboarding');
const { qrPayRoutes } = require('../src/qr_pay');
const { bdMerchantRoutes } = require('../src/bd_merchants');

const SECRET = 'test-secret-not-a-real-one';
const OFFICE = 'owner@dhakacafe.test';
let passed = 0;
const ok = (cond, what) => { assert.ok(cond, what); passed += 1; };

/** Enough MySQL for go_onboarding, the QR payments and the ledger. */
function fakePool() {
  const onboarding = new Map();
  const qr = new Map();
  const ledger = [];
  const payouts = [];
  const offices = new Map([[OFFICE, { id: 7, name: 'Dhaka Cafe', contact_email: OFFICE }]]);
  const q = async (sql, p = []) => {
    const s = sql.replace(/\s+/g, ' ').trim();
    if (/^(CREATE|ALTER)/.test(s)) return [{}, []];
    if (/^SELECT \* FROM go_onboarding WHERE office = \?/.test(s)) return [[onboarding.get(p[0])].filter(Boolean), []];
    if (/^SELECT approval_status FROM go_onboarding/.test(s)) return [[onboarding.get(p[0])].filter(Boolean), []];
    let m = s.match(/^INSERT INTO go_onboarding \(office, ([^)]+)\)/);
    if (m) {
      const row = onboarding.get(p[0]) || { office: p[0], created_at: new Date() };
      m[1].split(', ').forEach((c, i) => { row[c] = p[i + 1]; });
      onboarding.set(p[0], row);
      return [{ affectedRows: 1 }, []];
    }
    if (/FROM go_onboarding g LEFT JOIN offices/.test(s)) {
      return [[...onboarding.values()].filter((r) => r.country === 'BD').map((r) => ({ ...r, venue_name: offices.get(r.office)?.name, office_id: 7 })), []];
    }
    if (/FROM offices WHERE contact_email/.test(s)) return [[offices.get(p[0])].filter(Boolean), []];
    if (/^SELECT \* FROM epos_qr_pay_settings/.test(s)) return [[], []];
    if (/FROM dinein_venue/.test(s)) return [[], []];
    if (/^INSERT INTO epos_qr_payments/.test(s)) {
      const [id, office, code, billRef, billName, customer, amount, intent, environment, terminal, items, currency, url] = p;
      qr.set(id, { id, office, code, bill_ref: billRef, bill_name: billName, customer_name: customer, amount_minor: amount, intent_id: intent,
        environment, terminal, items, provider: 'bosheboshe', currency, gateway_url: url, status: 'waiting', paid_at: null });
      return [{ affectedRows: 1 }, []];
    }
    if (/^SELECT \* FROM epos_qr_payments WHERE id = \? AND office = \?/.test(s)) return [[[...qr.values()].find((r) => r.id === p[0] && r.office === p[1])].filter(Boolean), []];
    if (/^SELECT \* FROM epos_qr_payments WHERE code = \?/.test(s)) return [[[...qr.values()].find((r) => r.code === p[0])].filter(Boolean), []];
    if (/^SELECT \* FROM epos_qr_payments WHERE provider = 'bosheboshe'/.test(s)) return [[[...qr.values()].find((r) => r.intent_id === p[0] || r.code === p[1])].filter(Boolean), []];
    if (/^UPDATE epos_qr_payments SET status = \?, paid_at = IF\(\? = 'paid', NOW\(\), paid_at\), method = \?/.test(s)) {
      const r = qr.get(p[3]);
      if (!r || r.status !== 'waiting') return [{ affectedRows: 0 }, []];
      Object.assign(r, { status: p[0], method: p[2], paid_at: p[0] === 'paid' ? new Date() : null });
      return [{ affectedRows: 1 }, []];
    }
    if (/^INSERT IGNORE INTO bo_bd_ledger/.test(s)) {
      if (ledger.find((l) => l.qr_id === p[1])) return [{ affectedRows: 0 }, []];
      const [office, qrId, tranId, environment, gross, gw, fee, net, method, source] = p;
      ledger.push({ id: ledger.length + 1, office, qr_id: qrId, tran_id: tranId, environment, gross_minor: gross, gateway_fee_minor: gw, vesopa_fee_minor: fee, net_minor: net, method, source, payout_id: null });
      return [{ affectedRows: 1 }, []];
    }
    if (/^SELECT \* FROM bo_bd_ledger/.test(s)) return [ledger.slice(), []];
    if (/^SELECT COUNT\(\*\) AS n, COALESCE\(SUM\(net_minor\), 0\) AS total FROM bo_bd_ledger/.test(s)) {
      const open = ledger.filter((l) => l.office === p[0] && l.payout_id == null && l.environment === 'live');
      return [[{ n: open.length, total: open.reduce((t, l) => t + l.net_minor, 0) }], []];
    }
    if (/^INSERT INTO bo_bd_payouts/.test(s)) {
      payouts.push({ id: payouts.length + 1, office: p[0], amount_minor: p[1], payments: p[2], method: p[3], payout_hint: p[4], status: 'pending' });
      return [{ insertId: payouts.length }, []];
    }
    if (/^UPDATE bo_bd_ledger SET payout_id/.test(s)) {
      ledger.filter((l) => l.office === p[1] && l.payout_id == null && l.environment === 'live').forEach((l) => { l.payout_id = p[0]; });
      return [{ affectedRows: 1 }, []];
    }
    if (/^SELECT \* FROM bo_bd_payouts WHERE id = \?/.test(s)) return [[payouts.find((x) => x.id === p[0])].filter(Boolean), []];
    if (/^UPDATE bo_bd_payouts SET status = 'paid'/.test(s)) {
      const x = payouts.find((y) => y.id === p[2] && y.status === 'pending');
      if (!x) return [{ affectedRows: 0 }, []];
      Object.assign(x, { status: 'paid', reference: p[0] });
      return [{ affectedRows: 1 }, []];
    }
    return [[], []];
  };
  const conn = { query: q, execute: q, beginTransaction: async () => {}, commit: async () => {}, rollback: async () => {}, release: () => {} };
  return { onboarding, qr, ledger, payouts, query: q, execute: q, getConnection: async () => conn };
}

const bdRegion = { regionFor: async () => ({ country: 'BD', currency: 'BDT', timezone: 'Asia/Dhaka', locale: 'en-BD', symbol: '৳', district: 'Dhaka', area: 'Gulshan', qr_provider: 'bosheboshe' }) };

const listen = (app) => new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
async function call(server, method, path, { body, token, form } = {}) {
  const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
    method,
    redirect: 'manual',
    headers: { 'Content-Type': form ? 'application/x-www-form-urlencoded' : 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: form ? new URLSearchParams(form).toString() : body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json = {};
  try { json = JSON.parse(text); } catch (_) { json = { text }; }
  return { status: res.status, body: json, location: res.headers.get('location') };
}

(async () => {
  // ---- Money, address and signatures ----
  ok(formatMoney(12345050, 'BDT') === '৳1,23,450.50', 'taka grouped in lakh');
  ok(formatMoney(99, 'BDT') === '৳0.99', 'small taka');
  ok(formatMoney(123450, 'GBP') === '£1,234.50', 'pounds unchanged');
  ok(BD_DISTRICTS.length === 64, 'all 64 districts');
  ok(checkAddress({ country: 'BD', district: 'dhaka', area: 'Gulshan 2' }).district === 'Dhaka', 'district matched');
  ok(checkAddress({ country: 'BD', district: 'Nowhere', area: 'x' }).error, 'unknown district refused');
  ok(checkAddress({ postcode: 'sa8 4eg' }).postcode === 'SA8 4EG', 'UK unchanged');
  const signedOk = bb.sign({ tran_id: 'T1', status: 'VALID', cus_name: 'A Rahman ~x' });
  ok(bb.verifySignature(signedOk), 'signature checks (PHP encoding)');
  ok(!bb.verifySignature({ ...signedOk, status: 'VALID ' }), 'changed field refused');
  ok(!bb.verifySignature({ tran_id: 'T1', status: 'VALID' }), 'unsigned refused');

  // ---- The Bangladesh sign-up ----
  const pool = fakePool();
  const mail = [];
  const identity = { refuse: false };
  const go = goOnboardingRoutes({
    pool, secret: SECRET, sweepEveryHours: 0, regions: bdRegion,
    stripeSettings: { settingsFor: async () => null, save: async () => {}, refresh: async (o, r) => r },
    stripeClient: { configuredFor: () => true, environment: () => 'sandbox', keyFor: (e) => `sk_${e}_fake`, publishableFor: (e) => `pk_${e}_fake` },
    client: {
      createIdentitySession: async () => {
        if (identity.refuse) { const { StripeError } = require('../src/stripe_client'); throw new StripeError(400, 'x', 'please see https://docs.stripe.com/identity/use-cases'); }
        return { id: 'vs_bd', status: 'requires_input', client_secret: 'vs_bd_secret' };
      },
      retrieveIdentitySession: async () => ({ id: 'vs_bd', status: 'verified' }),
      identityEphemeralKey: async () => ({ secret: 'ek_bd' }),
    },
    sendWelcome: async (m) => { mail.push(m); },
  });
  const qrPay = qrPayRoutes({ pool, secret: SECRET, regions: bdRegion, broadcast: () => {}, fetchImpl: async () => { throw new Error('no network in tests'); } });
  const app = express();
  app.use(express.json());
  app.use('/api', go);
  app.use('/api', bdMerchantRoutes({ pool, secret: SECRET, onboarding: go, regions: bdRegion }));
  app.use(qrPay);
  app.use((err, _req, res, _next) => res.status(500).json({ error: String(err && err.stack) }));
  const server = await listen(app);
  const phone = jwt.sign({ scope: 'terminal', office: OFFICE }, SECRET);
  const adminTok = jwt.sign({ role: 'admin', email: 'ops@vesopa.test' }, SECRET);
  const userTok = jwt.sign({ role: 'office', email: OFFICE }, SECRET);

  try {
    let r = await call(server, 'GET', '/api/go/onboarding', { token: phone });
    ok(r.body.country === 'BD' && r.body.steps_order.join() === 'business,identity,payout,approval,pin', 'Bangladesh steps');
    ok(r.body.business_types.map((b) => b.id).includes('proprietorship'), 'Bangladesh business kinds');
    ok((await call(server, 'PUT', '/api/go/onboarding/business', { token: phone, body: { business_type: 'company', legal_name: 'X Ltd', expected_monthly_minor: 10000000, average_sale_minor: 50000 } })).status === 400, 'UK kind refused');
    r = await call(server, 'PUT', '/api/go/onboarding/business', { token: phone, body: { business_type: 'proprietorship', legal_name: 'Abdur Rahman', trade_licence: 'TRAD/DNCC/1234', expected_monthly_minor: 50000000, average_sale_minor: 40000 } });
    ok(r.status === 200 && r.body.next === 'identity' && r.body.licence.ok && r.body.licence.status === 'test_free', 'business saved, licence free');
    ok((await call(server, 'POST', '/api/go/onboarding/stripe', { token: phone })).status === 409, 'no Stripe Connect in Bangladesh');
    ok((await call(server, 'POST', '/api/go/onboarding/licence', { token: phone })).status === 409, 'no Stripe licence in Bangladesh');

    identity.refuse = true;
    r = await call(server, 'POST', '/api/go/onboarding/identity', { token: phone, body: { mobile: true } });
    ok(r.status === 200 && r.body.manual_review && r.body.next === 'payout', 'ID refused by Stripe: manual review, payout next');

    ok((await call(server, 'PUT', '/api/go/onboarding/payout', { token: phone, body: { method: 'bkash', account_name: 'Abdur Rahman', wallet_number: '12345' } })).status === 400, 'bad wallet number refused');
    ok((await call(server, 'PUT', '/api/go/onboarding/payout', { token: phone, body: { method: 'bank', account_name: 'A R', bank_name: 'BRAC Bank', branch: 'Gulshan', routing_number: '12', account_number: '1' } })).status === 400, 'bad bank refused');
    r = await call(server, 'PUT', '/api/go/onboarding/payout', { token: phone, body: { method: 'bkash', account_name: 'Abdur Rahman', wallet_number: '+880 1712-345678' } });
    ok(r.status === 200 && r.body.payout.hint === 'bKash ••••••••678' && r.body.next === null && r.body.complete, 'payout saved, masked, sign-up complete');
    ok(r.body.approval.status === 'pending' && r.body.mode === 'test' && r.body.pending.includes('approval'), 'waits for approval in practice mode');
    ok(!JSON.stringify(pool.onboarding.get(OFFICE).payout_details).includes('1712345678'), 'payout details sealed at rest');
    ok(mail.some((m) => /Welcome to Vesopa Go/.test(m.subject) && /স্বাগতম/.test(m.text) && !/£29/.test(m.text)), 'Bangladesh welcome, no £29');

    // ---- A practice QR payment before approval ----
    r = await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_practice_1', amount_minor: 50000, bill_name: 'Table 4' } });
    ok(r.status === 200 && r.body.provider === 'bosheboshe' && r.body.currency === 'BDT' && r.body.environment === 'sandbox', 'practice QR before approval');
    ok((await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_tiny_1', amount_minor: 500 } })).status === 400, 'under ৳10 refused');
    const practice = pool.qr.get('qr_practice_1');
    r = await call(server, 'GET', `/pay/${practice.code}`);
    ok(r.status === 200 && r.body.text.includes('৳500.00') && r.body.text.includes('bKash'), 'customer page in taka with bKash');
    r = await call(server, 'GET', `/pay/${practice.code}/go`);
    ok(r.status === 303 && r.location.endsWith(`/pay/${practice.code}/practice`), 'practice venue goes to the practice page');
    r = await call(server, 'POST', `/pay/${practice.code}/practice`, { form: { r: 'ok' } });
    ok(r.status === 303 && pool.qr.get('qr_practice_1').status === 'paid', 'practice payment settles');
    ok(pool.ledger.length === 1 && pool.ledger[0].environment === 'sandbox', 'practice money is in the ledger as sandbox');

    // ---- Vesopa approves ----
    ok((await call(server, 'GET', '/api/admin/bd/merchants', { token: userTok })).status === 403, 'venue user cannot see the admin list');
    r = await call(server, 'GET', '/api/admin/bd/merchants?status=pending', { token: adminTok });
    ok(r.status === 200 && r.body.merchants.length === 1 && r.body.merchants[0].identity === 'manual_review', 'pending list for admin');
    r = await call(server, 'GET', `/api/admin/bd/merchants/${encodeURIComponent(OFFICE)}`, { token: adminTok });
    ok(r.body.payout_details.wallet_number === '01712345678', 'admin sees the payout number to pay');
    ok((await call(server, 'POST', `/api/admin/bd/merchants/${encodeURIComponent(OFFICE)}/reject`, { token: adminTok, body: {} })).status === 400, 'reject needs a reason');
    r = await call(server, 'POST', `/api/admin/bd/merchants/${encodeURIComponent(OFFICE)}/approve`, { token: adminTok, body: {} });
    ok(r.status === 200 && r.body.mode === 'live' && r.body.approval.status === 'approved', 'approved, live');
    ok(mail.some((m) => /is approved on Vesopa Go/.test(m.subject)), 'approval email');

    // ---- A real QR payment, settled by the IPN ----
    r = await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0001', amount_minor: 125000 } });
    ok(r.status === 502, 'live payment tries BosheBoshe (no network here)');
    // BosheBoshe answers through the injected fetch on a second server.
    const answers = [];
    const live = qrPayRoutes({ pool, secret: SECRET, regions: bdRegion, broadcast: (m) => answers.push(m), fetchImpl: async (url, init) => {
      ok(url === 'https://bosheboshe.com/payment_proceed' && init.body.includes('amount=1250.00') && init.body.includes('currency=BDT'), 'initiate in taka');
      return { ok: true, status: 200, text: async () => JSON.stringify({ tran_id: 'SSL123', redirect_url: 'https://bosheboshe.com/pay/SSL123' }) };
    } });
    const app2 = express(); app2.use(express.json()); app2.use(live);
    const s2 = await listen(app2);
    r = await call(s2, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0001', amount_minor: 125000 } });
    ok(r.status === 200 && r.body.environment === 'live', 'live QR after approval');
    const liveRow = pool.qr.get('qr_live_0001');
    r = await call(s2, 'GET', `/pay/${liveRow.code}/go`);
    ok(r.location === 'https://bosheboshe.com/pay/SSL123', 'customer sent to BosheBoshe');
    ok((await call(s2, 'POST', '/pay/bosheboshe/ipn', { form: { tran_id: 'SSL123', status: 'VALID', amount: '1250.00' } })).status === 401, 'unsigned IPN refused');
    ok((await call(s2, 'POST', '/pay/bosheboshe/ipn', { form: bb.sign({ tran_id: 'SSL123', status: 'VALID', amount: '12.50' }) })).status === 200
      && pool.qr.get('qr_live_0001').status === 'waiting', 'wrong amount not settled');
    const ipn = bb.sign({ tran_id: 'SSL123', status: 'VALID', amount: '1250.00', store_amount: '1218.75', card_brand: 'bKash' });
    ok((await call(s2, 'POST', '/pay/bosheboshe/ipn', { form: ipn })).status === 200 && pool.qr.get('qr_live_0001').status === 'paid', 'signed IPN settles');
    await call(s2, 'POST', '/pay/bosheboshe/ipn', { form: ipn });
    ok(answers.filter((a) => a.type === 'qrpay.updated').length === 1, 'Go told once, though the IPN came twice');
    const entry = pool.ledger.find((l) => l.qr_id === 'qr_live_0001');
    ok(entry && entry.gross_minor === 125000 && entry.gateway_fee_minor === 3125 && entry.net_minor === 121875 && entry.method === 'bKash', 'ledger: gross, gateway fee, net');
    s2.close();

    // ---- The venue's own dashboard: QR Pay only ----
    r = await call(server, 'GET', '/api/venue/region', { token: userTok });
    ok(r.status === 200 && r.body.country === 'BD' && r.body.currency === 'BDT' && r.body.payments.qr === 'bosheboshe'
      && r.body.payments.tap_to_pay === false && r.body.payments.cards === false && r.body.payments.approval === 'approved', 'back office told: QR Pay only');

    // ---- Paying the venue ----
    r = await call(server, 'POST', '/api/admin/bd/payouts', { token: adminTok, body: { office: OFFICE } });
    ok(r.status === 201 && r.body.payout.amount_minor === 121875 && r.body.payout.payments === 1, 'payout batches the live takings only');
    ok((await call(server, 'POST', '/api/admin/bd/payouts', { token: adminTok, body: { office: OFFICE } })).status === 409, 'nothing owed twice');
    ok((await call(server, 'POST', `/api/admin/bd/payouts/${r.body.payout.id}/paid`, { token: adminTok, body: { reference: 'BKASH-TRX-9XK2' } })).status === 200, 'payout marked paid');
  } finally {
    server.close();
  }
  console.log(`bd-merchants.test.js: ${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
