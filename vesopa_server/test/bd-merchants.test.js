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
const { bdMerchantRoutes, tickPayouts, dayBefore } = require('../src/bd_merchants');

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
  const audit = [];
  const alerts = [];
  const runs = new Map();
  const events = [];
  const links = [];
  const offices = new Map([[OFFICE, { id: 7, name: 'Dhaka Cafe', contact_email: OFFICE }]]);
  const q = async (sql, p = []) => {
    const s = sql.replace(/\s+/g, ' ').trim();
    if (/^(CREATE|ALTER)/.test(s)) return [{}, []];
    if (/^SELECT code FROM bo_bd_pay_links WHERE office = \?/.test(s)) return [[links.find((l) => l.office === p[0])].filter(Boolean), []];
    if (/^SELECT office FROM bo_bd_pay_links WHERE code = \?/.test(s)) return [[links.find((l) => l.code === p[0])].filter(Boolean), []];
    if (/^INSERT INTO bo_bd_pay_links/.test(s)) {
      if (links.some((l) => l.code === p[0] || l.office === p[1])) throw Object.assign(new Error('dup'), { code: 'ER_DUP_ENTRY' });
      links.push({ code: p[0], office: p[1], created_by: p[2] });
      return [{ affectedRows: 1 }, []];
    }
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
        environment, terminal, items, provider: /'stripe'/.test(s) ? 'stripe' : 'bosheboshe', currency, gateway_url: url, status: 'waiting', paid_at: null });
      return [{ affectedRows: 1 }, []];
    }
    if (/^SELECT \* FROM epos_qr_payments WHERE id = \? AND office = \?/.test(s)) return [[[...qr.values()].find((r) => r.id === p[0] && r.office === p[1])].filter(Boolean), []];
    if (/^SELECT \* FROM epos_qr_payments WHERE code = \?/.test(s)) return [[[...qr.values()].find((r) => r.code === p[0])].filter(Boolean), []];
    if (/^SELECT \* FROM epos_qr_payments WHERE provider = 'bosheboshe'/.test(s)) return [[[...qr.values()].find((r) => r.intent_id === p[0] || r.code === p[1])].filter(Boolean), []];
    if (/^UPDATE epos_qr_payments SET status = 'cancelled' WHERE id = \? AND status = 'waiting'/.test(s)) {
      const r = qr.get(p[0]);
      if (!r || r.status !== 'waiting') return [{ affectedRows: 0 }, []];
      r.status = 'cancelled';
      return [{ affectedRows: 1 }, []];
    }
    if (/^UPDATE epos_qr_payments SET status = 'paid', paid_at = NOW\(\), method = \? WHERE id = \? AND status = \?/.test(s)) {
      const r = qr.get(p[1]);
      if (!r || r.status !== p[2]) return [{ affectedRows: 0 }, []];
      Object.assign(r, { status: 'paid', method: p[0] });
      return [{ affectedRows: 1 }, []];
    }
    if (/^UPDATE epos_qr_payments SET status = \?, paid_at = IF\(\? = 'paid', NOW\(\), paid_at\), method = \?/.test(s)) {
      const r = qr.get(p[3]);
      if (!r || r.status !== 'waiting') return [{ affectedRows: 0 }, []];
      Object.assign(r, { status: p[0], method: p[2], paid_at: p[0] === 'paid' ? new Date() : null });
      return [{ affectedRows: 1 }, []];
    }
    if (/^INSERT IGNORE INTO bo_bd_ledger/.test(s)) {
      if (ledger.find((l) => l.qr_id === p[1])) return [{ affectedRows: 0 }, []];
      const cols = ['office', 'qr_id', 'tran_id', 'environment', 'gross_minor', 'gateway_fee_minor', 'vesopa_fee_minor', 'net_minor', 'method', 'source',
        'fee_bps', 'international', 'issuer_country', 'kind', 'verification', 'verify_note', 'ref_entry_id', 'reason', 'reference', 'created_by'];
      const row = { id: ledger.length + 1, payout_id: null, created_at: new Date() };
      cols.forEach((c, i) => { row[c] = p[i]; });
      ledger.push(row);
      return [{ affectedRows: 1, insertId: row.id }, []];
    }
    if (/^SELECT id, qr_id, .* FROM bo_bd_ledger WHERE office = \? AND kind <> 'test'/.test(s)) return [ledger.filter((l) => l.office === p[0] && l.kind !== 'test'), []];
    if (/FROM bo_bd_payouts WHERE office = \?/.test(s)) return [payouts.filter((x) => x.office === p[0]), []];
    if (/^SELECT \* FROM bo_bd_ledger WHERE id = \?/.test(s)) return [ledger.filter((l) => l.id === p[0]), []];
    if (/^SELECT \* FROM bo_bd_ledger WHERE office = \? AND kind = 'test'/.test(s)) return [ledger.filter((l) => l.office === p[0] && l.kind === 'test'), []];
    if (/^SELECT id FROM bo_bd_ledger WHERE office = \? AND kind = 'test'/.test(s)) {
      return [ledger.filter((l) => l.office === p[0] && l.kind === 'test' && l.environment === 'live' && l.verification === 'verified'), []];
    }
    if (/^SELECT COALESCE\(SUM\(gross_minor\), 0\) AS refunded FROM bo_bd_ledger WHERE ref_entry_id = \?/.test(s)) {
      return [[{ refunded: ledger.filter((l) => l.ref_entry_id === p[0] && l.gross_minor < 0).reduce((t, l) => t + l.gross_minor, 0) }], []];
    }
    if (/^SELECT \* FROM bo_bd_ledger WHERE qr_id = \?/.test(s)) return [ledger.filter((l) => l.qr_id === p[0]), []];
    if (/^SELECT \* FROM bo_bd_ledger/.test(s)) {
      return [ledger.filter((l) => (!/held/.test(s) || l.verification === 'held') && (!/payout_id IS NULL/.test(s) || l.payout_id == null)), []];
    }
    const owed = (office, cutoff) => ledger.filter((l) => l.office === office && l.payout_id == null && l.environment === 'live'
      && ['sale', 'adjustment'].includes(l.kind) && l.verification === 'verified' && l.created_at <= cutoff);
    if (/^SELECT COUNT\(\*\) AS n, COALESCE\(SUM\(net_minor\), 0\) AS total FROM bo_bd_ledger/.test(s)) {
      const open = owed(p[0], p[1]);
      return [[{ n: open.length, total: open.reduce((t, l) => t + l.net_minor, 0) }], []];
    }
    if (/^INSERT INTO bo_bd_payouts/.test(s)) {
      payouts.push({ id: payouts.length + 1, office: p[0], amount_minor: p[1], payments: p[2], method: p[3], payout_hint: p[4], created_by: p[5], run_date: p[6], status: 'pending' });
      return [{ insertId: payouts.length }, []];
    }
    if (/^UPDATE bo_bd_ledger SET payout_id/.test(s)) {
      owed(p[1], p[2]).forEach((l) => { l.payout_id = p[0]; });
      return [{ affectedRows: 1 }, []];
    }
    if (/^UPDATE bo_bd_ledger SET verification = 'verified', verified_by = \?, verify_note = \?/.test(s)) {
      const l = ledger.find((x) => x.qr_id === p[2] && x.verification === 'held' && x.source === 'return');
      if (!l) return [{ affectedRows: 0 }, []];
      Object.assign(l, { verification: 'verified', verified_by: p[0], verify_note: p[1] });
      return [{ affectedRows: 1 }, []];
    }
    if (/FROM epos_qr_payments q JOIN bo_bd_ledger l ON l.qr_id = q.id AND l.verification = 'held' AND l.source = 'return'/.test(s)) {
      return [[...qr.values()].filter((r) => r.provider === 'bosheboshe' && r.environment === 'live' && r.status === 'paid' && r.intent_id
        && ledger.some((l) => l.qr_id === r.id && l.verification === 'held' && l.source === 'return')), []];
    }
    if (/^UPDATE bo_bd_ledger SET verification = 'verified', verify_note = \?/.test(s)) {
      const l = ledger.find((x) => x.id === p[2] && x.verification === 'held');
      if (!l) return [{ affectedRows: 0 }, []];
      Object.assign(l, { verification: 'verified', verify_note: p[0], verified_by: p[1] });
      return [{ affectedRows: 1 }, []];
    }
    if (/^DELETE/.test(s)) throw new Error('nothing deletes here: ' + s);
    if (/^INSERT INTO bo_bd_audit/.test(s)) { audit.push({ office: p[0], actor: p[1], action: p[2], entry_id: p[3], note: p[4] }); return [{ affectedRows: 1 }, []]; }
    if (/^SELECT \* FROM bo_bd_audit/.test(s)) return [audit.filter((a) => !p.length || a.office === p[0]), []];
    if (/^INSERT INTO bo_bd_alerts/.test(s)) { alerts.push({ id: alerts.length + 1, office: p[0], qr_id: p[1], kind: p[2], detail: p[3] }); return [{ affectedRows: 1 }, []]; }
    if (/^SELECT \* FROM bo_bd_alerts/.test(s)) return [alerts.slice(), []];
    if (/^SELECT \* FROM bo_bd_payouts WHERE id = \?/.test(s)) return [[payouts.find((x) => x.id === p[0])].filter(Boolean), []];
    if (/^UPDATE bo_bd_payouts SET status = 'paid'/.test(s)) {
      const x = payouts.find((y) => y.id === p[2] && y.status === 'pending');
      if (!x) return [{ affectedRows: 0 }, []];
      Object.assign(x, { status: 'paid', reference: p[0] });
      return [{ affectedRows: 1 }, []];
    }
    if (/^INSERT IGNORE INTO bo_bd_payout_runs/.test(s)) {
      if (runs.has(p[0])) return [{ affectedRows: 0 }, []];
      runs.set(p[0], { run_date: p[0], started_at: p[1], finished_at: null });
      return [{ affectedRows: 1 }, []];
    }
    if (/^SELECT MAX\(run_date\) AS last FROM bo_bd_payout_runs/.test(s)) return [[{ last: [...runs.keys()].sort().pop() || null }], []];
    if (/^UPDATE bo_bd_payout_runs SET started_at = \? WHERE run_date = \? AND finished_at IS NULL AND started_at < \?/.test(s)) {
      const r = runs.get(p[1]);
      if (!r || r.finished_at || !(r.started_at < p[2])) return [{ affectedRows: 0 }, []];
      r.started_at = p[0];
      return [{ affectedRows: 1 }, []];
    }
    if (/^UPDATE bo_bd_payout_runs SET finished_at/.test(s)) { Object.assign(runs.get(p[3]) || {}, { finished_at: p[0], batches: p[1], total_minor: p[2] }); return [{ affectedRows: 1 }, []]; }
    if (/^SELECT bill_ref FROM epos_qr_payments WHERE id = \?/.test(s)) return [[qr.get(p[0])].filter(Boolean), []];
    if (/^INSERT IGNORE INTO epos_till_events/.test(s)) {
      events.push({ id: p[0], office: p[1], amount_minor: p[2], note: p[3], reason: p[4], order_id: p[5] });
      return [{ affectedRows: 1 }, []];
    }
    return [[], []];
  };
  const conn = { query: q, execute: q, beginTransaction: async () => {}, commit: async () => {}, rollback: async () => {}, release: () => {} };
  return { onboarding, qr, ledger, payouts, audit, alerts, runs, events, query: q, execute: q, getConnection: async () => conn };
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
  // BosheBoshe answers through this, one tran_id per payment; no network.
  const answers = [];
  let bbFetch = async () => { throw new Error('no network in tests'); };
  const qrPay = qrPayRoutes({ pool, secret: SECRET, regions: bdRegion, broadcast: (m) => answers.push(m), fetchImpl: (url, init) => bbFetch(url, init) });
  const bbAnswers = (tranId, check) => async (url, init) => {
    if (check) check(url, init);
    return { ok: true, status: 200, text: async () => JSON.stringify({ tran_id: tranId, redirect_url: `https://bosheboshe.com/pay/${tranId}` }) };
  };
  const app = express();
  app.use(express.json());
  app.use('/api', go);
  app.use('/api', bdMerchantRoutes({ pool, secret: SECRET, onboarding: go, regions: bdRegion, qrPay }));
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

    // ---- Vesopa approves, after its own test payment ----
    const enc = encodeURIComponent(OFFICE);
    ok((await call(server, 'GET', '/api/admin/bd/merchants', { token: userTok })).status === 403, 'venue user cannot see the admin list');
    r = await call(server, 'GET', '/api/admin/bd/merchants?status=pending', { token: adminTok });
    ok(r.status === 200 && r.body.merchants.length === 1 && r.body.merchants[0].identity === 'manual_review', 'pending list for admin');
    r = await call(server, 'GET', `/api/admin/bd/merchants/${enc}`, { token: adminTok });
    ok(r.body.payout_details.wallet_number === '01712345678' && r.body.test_passed === false, 'admin sees the payout number; no test payment yet');
    ok((await call(server, 'POST', `/api/admin/bd/merchants/${enc}/reject`, { token: adminTok, body: {} })).status === 400, 'reject needs a reason');
    r = await call(server, 'POST', `/api/admin/bd/merchants/${enc}/approve`, { token: adminTok, body: {} });
    ok(r.status === 409 && /test payment/.test(r.body.error), 'no approval before a verified test payment');
    ok((await call(server, 'POST', `/api/admin/bd/merchants/${enc}/test-payment`, { token: userTok, body: {} })).status === 403, 'only Vesopa makes test payments');
    ok((await call(server, 'POST', `/api/admin/bd/merchants/${enc}/test-payment`, { token: adminTok, body: { amount_minor: 500 } })).status === 400, 'test payment from ৳10');
    bbFetch = bbAnswers('SSLTEST1');
    r = await call(server, 'POST', `/api/admin/bd/merchants/${enc}/test-payment`, { token: adminTok, body: { amount_minor: 1000 } });
    ok(r.status === 201 && r.body.environment === 'live' && /\/pay\//.test(r.body.url), 'a live test payment before approval, with its pay link');
    ok((await call(server, 'POST', '/pay/bosheboshe/ipn', { form: bb.sign({ tran_id: 'SSLTEST1', status: 'VALID', amount: '10.00', card_type: 'bKash-bKash' }) })).status === 200, 'Vesopa pays it');
    const test = pool.ledger.find((l) => l.kind === 'test');
    ok(test && test.verification === 'verified' && test.environment === 'live', 'the test payment is verified');
    r = await call(server, 'POST', `/api/admin/bd/merchants/${enc}/approve`, { token: adminTok, body: {} });
    ok(r.status === 200 && r.body.mode === 'live' && r.body.approval.status === 'approved', 'approved, live');
    ok(mail.some((m) => /is approved on Vesopa Go/.test(m.subject)), 'approval email');
    ok(pool.audit.some((a) => a.action === 'test_payment') && pool.audit.some((a) => a.action === 'approve'), 'test payment and approval in the audit trail');

    // ---- The pay sticker: a permanent link, its page, and a payment from it ----
    r = await call(server, 'GET', `/api/admin/bd/merchants/${enc}/sticker`, { token: adminTok });
    ok(r.status === 200 && /^[A-HJ-NP-Z2-9]{8}$/.test(r.body.code) && r.body.url.endsWith(`/m/${r.body.code}`) && /^<svg/.test(r.body.svg), 'sticker: a code, its link and the SVG');
    const stickerCode = r.body.code;
    r = await call(server, 'GET', `/api/admin/bd/merchants/${enc}/sticker?format=pdf`, { token: adminTok });
    ok(r.status === 200 && r.body.code === stickerCode && Buffer.from(r.body.pdf, 'base64').slice(0, 5).toString() === '%PDF-', 'the same code again, and a PDF');
    ok(pool.audit.filter((a) => a.action === 'pay_link').length === 1, 'the link made once, in the audit trail');
    ok((await call(server, 'GET', `/api/admin/bd/merchants/${enc}/sticker`)).status === 401, 'sticker needs Vesopa admin');
    r = await call(server, 'GET', `/m/${stickerCode}`);
    ok(r.status === 200 && /Pay Dhaka Cafe/.test(r.body.text) && /aria-label="Amount in taka"/.test(r.body.text) && /class="pad"/.test(r.body.text) && /id="actEmi"/.test(r.body.text), 'the pay page names the venue and asks the amount');
    ok(/name="via" value="card"/.test(r.body.text) && /name="via" value="mobile"/.test(r.body.text) && /name="via" value="emi"/.test(r.body.text), 'card, mobile banking and EMI offered');
    ok(!/id="ece"/.test(r.body.text) && /js\.stripe\.com\/v3/.test(r.body.text) && /id="cardView"/.test(r.body.text), 'card form on the page; no Apple Pay or Google Pay on a host not set up for them');
    ok(/id="actMobile"/.test(r.body.text) && /class="fader"/.test(r.body.text) && /dbbl\.png/.test(r.body.text) && /id="actEmi"/.test(r.body.text), 'one mobile and bank button with fading logos, and EMI');
    ok((await call(server, 'GET', '/m/ZZZZZZZZ')).status === 404, 'an unknown code is not found');
    r = await call(server, 'POST', `/m/${stickerCode}`, { form: { amount: '5' } });
    ok(r.status === 400 && /from/.test(r.body.text), 'under ৳10 refused');
    bbFetch = bbAnswers('SSLSTICK', () => {});
    r = await call(server, 'POST', `/m/${stickerCode}`, { form: { amount: '450.50' } });
    const fromSticker = [...pool.qr.values()].find((q) => q.terminal === `sticker:${stickerCode}`);
    ok(r.status === 303 && r.location === 'https://bosheboshe.com/pay/SSLSTICK' && fromSticker && fromSticker.amount_minor === 45050 && fromSticker.environment === 'live',
      'a payment from the sticker: live, to BosheBoshe, the amount typed');

    // ---- The same link by Apple Pay / Google Pay / card: Stripe Checkout ----
    const iphone = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
    let res = await fetch(`http://127.0.0.1:${server.address().port}/m/${stickerCode}`, { headers: { 'User-Agent': iphone } });
    ok(!/Apple Pay or card/.test(await res.text()), 'no home-made Apple Pay button (Apple: only its own button, and only where it opens Apple Pay)');
    process.env.BD_WALLET_HOSTS = '127.0.0.1';
    res = await fetch(`http://127.0.0.1:${server.address().port}/m/${stickerCode}`, { headers: { 'User-Agent': iphone } });
    let html = await res.text();
    ok(/id="ece"/.test(html) && /js\.stripe\.com\/v3/.test(html) && /"pk":"pk_live_fake"/.test(html), 'on a wallet host: Stripe Express Checkout (Apple Pay, Google Pay) with the live key');
    res = await fetch(`http://127.0.0.1:${server.address().port}/.well-known/apple-developer-merchantid-domain-association`).catch(() => null);
    process.env.BD_PAY_HOST = 'go.vesopa.test';
    res = await fetch(`http://127.0.0.1:${server.address().port}/m/${stickerCode}`, { redirect: 'manual' });
    ok(res.status === 302 && res.headers.get('location') === `https://go.vesopa.test/m/${stickerCode}`, 'the sticker address moves to the pay host');
    delete process.env.BD_PAY_HOST;
    r = await call(server, 'POST', `/m/${stickerCode}`, { form: { amount: '50', via: 'stripe' } });
    ok(r.status === 400 && /৳100/.test(r.body.text), 'cards and wallets from ৳100');
    const stripeCalls = [];
    bbFetch = async (url, init = {}) => {
      stripeCalls.push([init.method, url, String(init.body || '')]);
      if (/\/v1\/checkout\/sessions$/.test(url)) return { ok: true, status: 200, text: async () => JSON.stringify({ id: 'cs_test_1', url: 'https://checkout.stripe.com/c/pay/cs_test_1' }) };
      if (/\/v1\/checkout\/sessions\/cs_test_1\?/.test(url)) {
        return { ok: true, status: 200, text: async () => JSON.stringify({ id: 'cs_test_1', status: 'complete', payment_status: 'paid', amount_total: 120000, currency: 'bdt',
          payment_intent: { id: 'pi_test_1', latest_charge: { payment_method_details: { card: { brand: 'visa', country: 'BD', wallet: { type: 'apple_pay' } } } } } }) };
      }
      return { ok: false, status: 404, text: async () => '{}' };
    };
    r = await call(server, 'POST', `/m/${stickerCode}`, { form: { amount: '1200', via: 'stripe' } });
    const viaStripe = [...pool.qr.values()].find((q) => q.provider === 'stripe');
    const made = stripeCalls.find((c) => /checkout\/sessions$/.test(c[1]));
    ok(r.status === 303 && r.location === 'https://checkout.stripe.com/c/pay/cs_test_1' && viaStripe && viaStripe.amount_minor === 120000 && viaStripe.intent_id === 'cs_test_1',
      'Apple Pay / card: to Stripe Checkout, the amount typed');
    ok(made && /currency%5D=bdt/.test(made[2]) && /unit_amount%5D=120000/.test(made[2]) && /name%5D=Dhaka\+Cafe/.test(made[2]) && /statement_descriptor_suffix%5D=Dhaka\+Cafe/.test(made[2]),
      'in taka, the venue named on the page and the statement');
    r = await call(server, 'GET', `/pay/${viaStripe.code}?status=ok`);
    const stripeEntry = pool.ledger.find((l) => l.qr_id === viaStripe.id);
    ok(r.status === 200 && pool.qr.get(viaStripe.id).status === 'paid' && pool.qr.get(viaStripe.id).method === 'Apple Pay · Visa', 'paid, by Apple Pay on a Visa');
    ok(stripeEntry && stripeEntry.gross_minor === 120000 && stripeEntry.vesopa_fee_minor === 2400 && stripeEntry.verification === 'verified' && stripeEntry.created_by === 'Stripe',
      'in the ledger: 2% on a Bangladesh card, verified, from Stripe');
    r = await call(server, 'GET', `/pay/${viaStripe.code}`);
    ok(r.status === 200 && /Payment successful/.test(r.body.text) && /Apple Pay · Visa/.test(r.body.text), 'the success page names the method');
    ok(/cancel_url=https%3A%2F%2Fmenu\.vesopa\.test%2Fpay%2F[0-9a-f]+%2Fcancel/.test(made[2]), "Stripe Checkout's back button leads to our cancelled page");

    // ---- Apple Pay / Google Pay on the page itself: a PaymentIntent ----
    bbFetch = async (url, init = {}) => {
      stripeCalls.push([init.method, url, String(init.body || '')]);
      if (/\/v1\/payment_intents$/.test(url)) return { ok: true, status: 200, text: async () => JSON.stringify({ id: 'pi_wallet_1', client_secret: 'pi_wallet_1_secret_x' }) };
      if (/\/v1\/payment_intents\/pi_wallet_1\?/.test(url)) {
        return { ok: true, status: 200, text: async () => JSON.stringify({ id: 'pi_wallet_1', status: 'succeeded', amount: 30000, amount_received: 30000, currency: 'bdt',
          latest_charge: { payment_method_details: { card: { brand: 'mastercard', country: 'GB', wallet: { type: 'google_pay' } } } } }) };
      }
      return { ok: false, status: 404, text: async () => '{}' };
    };
    let rr = await fetch(`http://127.0.0.1:${server.address().port}/m/${stickerCode}/intent`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ amount: '50' }) });
    ok(rr.status === 400, 'wallets from ৳100 too');
    rr = await fetch(`http://127.0.0.1:${server.address().port}/m/${stickerCode}/intent`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ amount: '300' }) });
    const intentAnswer = await rr.json();
    const viaWallet = [...pool.qr.values()].find((q) => q.intent_id === 'pi_wallet_1');
    ok(rr.status === 200 && intentAnswer.client_secret === 'pi_wallet_1_secret_x' && viaWallet && viaWallet.amount_minor === 30000 && viaWallet.provider === 'stripe'
      && intentAnswer.return_url.endsWith(`/pay/${viaWallet.code}?status=ok`), 'a PaymentIntent in taka for the phone\'s own sheet');
    const piMade = stripeCalls.find((c) => /payment_intents$/.test(c[1]));
    ok(piMade && /currency=bdt/.test(piMade[2]) && /amount=30000/.test(piMade[2]), 'the intent is in taka');
    r = await call(server, 'GET', `/pay/${viaWallet.code}?status=ok`);
    ok(pool.qr.get(viaWallet.id).status === 'paid' && pool.qr.get(viaWallet.id).method === 'Google Pay · Mastercard', 'settled by asking Stripe: Google Pay on a Mastercard');
    const walletEntry = pool.ledger.find((l) => l.qr_id === viaWallet.id);
    ok(walletEntry && walletEntry.vesopa_fee_minor === 900 && walletEntry.created_by === 'Stripe', 'in the ledger: 3% on a foreign card');
    delete process.env.BD_WALLET_HOSTS;

    // ---- Cancelled at Stripe Checkout ----
    bbFetch = async (url, init = {}) => {
      if (/\/v1\/checkout\/sessions$/.test(url)) return { ok: true, status: 200, text: async () => JSON.stringify({ id: 'cs_test_2', url: 'https://checkout.stripe.com/c/pay/cs_test_2' }) };
      if (/\/v1\/checkout\/sessions\/cs_test_2\/expire$/.test(url)) return { ok: true, status: 200, text: async () => JSON.stringify({ id: 'cs_test_2', status: 'expired' }) };
      if (/\/v1\/checkout\/sessions\/cs_test_2\?/.test(url)) return { ok: true, status: 200, text: async () => JSON.stringify({ id: 'cs_test_2', status: 'open', payment_status: 'unpaid' }) };
      return { ok: false, status: 404, text: async () => '{}' };
    };
    await call(server, 'POST', `/m/${stickerCode}`, { form: { amount: '700', via: 'card' } });
    const toCancel = [...pool.qr.values()].find((q) => q.intent_id === 'cs_test_2');
    r = await call(server, 'GET', `/pay/${toCancel.code}/cancel`);
    ok(r.status === 303 && r.location === `/pay/${toCancel.code}?status=cancel` && pool.qr.get(toCancel.id).status === 'cancelled', 'cancelled at Stripe: closed there and here');
    r = await call(server, 'GET', `/pay/${toCancel.code}?status=cancel`);
    ok(/Payment cancelled/.test(r.body.text) && r.body.text.includes(`href="/m/${stickerCode}"`), 'the cancelled page, with a way back to pay');

    // ---- Card EMI through BosheBoshe ----
    r = await call(server, 'POST', `/m/${stickerCode}`, { form: { amount: '1000', via: 'emi' } });
    ok(r.status === 400 && /EMI/.test(r.body.text), 'EMI from ৳5,000');
    bbFetch = bbAnswers('SSLEMI', (url, init) => ok(init.body.includes('emi_option=1') && init.body.includes('amount=6000.00'), 'EMI asked of BosheBoshe'));
    r = await call(server, 'POST', `/m/${stickerCode}`, { form: { amount: '6000', via: 'emi' } });
    ok(r.status === 303 && r.location === 'https://bosheboshe.com/pay/SSLEMI', 'EMI goes to the gateway');
    r = await call(server, 'GET', `/pay/${[...pool.qr.values()].find((q) => q.intent_id === 'SSLEMI').code}?status=fail`);
    ok(/Payment failed/.test(r.body.text) && /Try again/.test(r.body.text), 'a failed payment says so, with Try again');

    // ---- A real QR payment, settled by the IPN: 2% all-in ----
    bbFetch = async () => { throw new Error('no network in tests'); };
    r = await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0000', amount_minor: 125000 } });
    ok(r.status === 502, 'live payment tries BosheBoshe (no answer here)');
    bbFetch = bbAnswers('SSL123', (url, init) => ok(url === 'https://bosheboshe.com/payment_proceed' && init.body.includes('amount=1250.00') && init.body.includes('currency=BDT'), 'initiate in taka'));
    r = await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0001', amount_minor: 125000, bill_ref: 'order-1' } });
    ok(r.status === 200 && r.body.environment === 'live', 'live QR after approval');
    const liveRow = pool.qr.get('qr_live_0001');
    r = await call(server, 'GET', `/pay/${liveRow.code}/go`);
    ok(r.location === 'https://bosheboshe.com/pay/SSL123', 'customer sent to BosheBoshe');
    ok((await call(server, 'POST', '/pay/bosheboshe/ipn', { form: { tran_id: 'SSL123', status: 'VALID', amount: '1250.00' } })).status === 401, 'unsigned IPN refused');
    ok((await call(server, 'POST', '/pay/bosheboshe/ipn', { form: bb.sign({ tran_id: 'SSL123', status: 'VALID', amount: '12.50' }) })).status === 200
      && pool.qr.get('qr_live_0001').status === 'waiting', 'wrong amount not settled');
    ok(pool.alerts.some((a) => a.kind === 'amount_mismatch' && a.qr_id === 'qr_live_0001'), 'a wrong amount raises an alert');
    const before = answers.filter((a) => a.type === 'qrpay.updated').length;
    const ipn = bb.sign({ tran_id: 'SSL123', status: 'VALID', amount: '1250.00', store_amount: '1218.75', card_brand: 'bKash', card_type: 'bKash-bKash' });
    const multipart = new FormData();
    for (const [k, v] of Object.entries(ipn)) multipart.append(k, v);
    const mp = await fetch(`http://127.0.0.1:${server.address().port}/pay/bosheboshe/ipn`, { method: 'POST', body: multipart });
    ok(mp.status === 200 && pool.qr.get('qr_live_0001').status === 'paid', 'signed IPN settles, sent as multipart/form-data as BosheBoshe\'s PHP sends it');
    ok((await call(server, 'POST', '/pay/bosheboshe/ipn', { form: ipn })).status === 200, 'and the same IPN as a plain form is fine too');
    await call(server, 'POST', '/pay/bosheboshe/ipn', { form: ipn });
    ok(answers.filter((a) => a.type === 'qrpay.updated').length === before + 1, 'Go told once, though the IPN came twice');
    const entry = pool.ledger.find((l) => l.qr_id === 'qr_live_0001');
    ok(entry && entry.gross_minor === 125000 && entry.vesopa_fee_minor === 2500 && entry.net_minor === 122500 && entry.fee_bps === 200
      && entry.gateway_fee_minor === 3125 && /^bKash/.test(entry.method) && entry.verification === 'verified' && !entry.international, 'ledger: 2% all-in, merchant gets 98%');

    // ---- An international card: 3% ----
    bbFetch = bbAnswers('SSL456');
    await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0002', amount_minor: 100000 } });
    await call(server, 'POST', '/pay/bosheboshe/ipn', { form: bb.sign({ tran_id: 'SSL456', status: 'VALID', amount: '1000.00', card_type: 'VISA-Dutch Bangla', card_issuer_country_code: 'US' }) });
    const intl = pool.ledger.find((l) => l.qr_id === 'qr_live_0002');
    ok(intl && intl.international === 1 && intl.issuer_country === 'US' && intl.vesopa_fee_minor === 3000 && intl.net_minor === 97000, 'international card: 3%, merchant gets 97%');

    // ---- Settled by the return page only: held until checked ----
    bbFetch = bbAnswers('SSL789');
    await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0003', amount_minor: 20000 } });
    const back = pool.qr.get('qr_live_0003');
    await call(server, 'POST', `/pay/${back.code}/back?r=ok`, { form: bb.sign({ tran_id: 'SSL789', status: 'VALID', amount: '200.00', card_type: 'NAGAD-Nagad' }) });
    const held = pool.ledger.find((l) => l.qr_id === 'qr_live_0003');
    ok(held && held.verification === 'held' && pool.alerts.some((a) => a.kind === 'held' && a.qr_id === 'qr_live_0003'), 'return page only: held, with an alert');
    // A card with no issuer country is held too, then Vesopa verifies it by hand.
    bbFetch = bbAnswers('SSL790');
    await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0004', amount_minor: 30000 } });
    await call(server, 'POST', '/pay/bosheboshe/ipn', { form: bb.sign({ tran_id: 'SSL790', status: 'VALID', amount: '300.00', card_type: 'MASTER-City Bank' }) });
    const unknown = pool.ledger.find((l) => l.qr_id === 'qr_live_0004');
    ok(unknown && unknown.verification === 'held' && /issuer country/.test(unknown.verify_note), 'card without an issuer country: held');
    r = await call(server, 'GET', '/api/admin/bd/ledger?held=1', { token: adminTok });
    ok(r.status === 200 && r.body.entries.length === 2, 'admin lists the held payments');

    // ---- The venue's own dashboard: QR Pay only (7 entries: 5 till QR payments, the pay link's Stripe Checkout one and its Google Pay one) ----
    r = await call(server, 'GET', '/api/venue/region', { token: userTok });
    ok(r.status === 200 && r.body.country === 'BD' && r.body.currency === 'BDT' && r.body.payments.qr === 'bosheboshe'
      && r.body.payments.tap_to_pay === false && r.body.payments.cards === false && r.body.payments.approval === 'approved'
      && r.body.payments.fees.domestic_bps === 200 && r.body.payments.fees.international_bps === 300, 'back office told: QR Pay only, 2% / 3%');
    r = await call(server, 'GET', '/api/venue/payouts', { token: userTok });
    ok(r.status === 200 && r.body.entries.length === 7 && !r.body.entries.some((e) => e.kind === 'test') && r.body.entries.every((e) => 'vesopa_fee_minor' in e), 'the venue sees its payments and fees, not Vesopa\'s test');

    // ---- Paying the venue: verified money only ----
    r = await call(server, 'POST', '/api/admin/bd/payouts', { token: adminTok, body: { office: OFFICE } });
    ok(r.status === 201 && r.body.payout.amount_minor === 122500 + 97000 + 117600 + 29100 && r.body.payout.payments === 4, 'payout takes verified live sales only (not practice, test or held), the pay link\'s Stripe Checkout and Google Pay ones included');
    ok((await call(server, 'POST', '/api/admin/bd/payouts', { token: adminTok, body: { office: OFFICE } })).status === 409, 'nothing owed twice');
    ok((await call(server, 'POST', `/api/admin/bd/payouts/${r.body.payout.id}/paid`, { token: userTok, body: { reference: 'BKASH-TRX-9XK2' } })).status === 403, 'only Vesopa marks a payout paid');
    ok((await call(server, 'POST', `/api/admin/bd/payouts/${r.body.payout.id}/paid`, { token: adminTok, body: { reference: 'BKASH-TRX-9XK2' } })).status === 200, 'payout marked paid');

    // BosheBoshe's IPN now arrives for the return-only one; Vesopa checks the card by hand.
    await call(server, 'POST', '/pay/bosheboshe/ipn', { form: bb.sign({ tran_id: 'SSL789', status: 'VALID', amount: '200.00', card_type: 'NAGAD-Nagad' }) });
    ok(pool.ledger.find((l) => l.qr_id === 'qr_live_0003').verification === 'verified', 'a later signed IPN verifies the held entry');
    ok((await call(server, 'POST', `/api/admin/bd/ledger/${unknown.id}/verify`, { token: adminTok, body: {} })).status === 400, 'verify needs a note');
    r = await call(server, 'POST', `/api/admin/bd/ledger/${unknown.id}/verify`, { token: adminTok, body: { note: 'Checked in BosheBoshe: City Bank, Bangladesh' } });
    ok(r.status === 200 && r.body.entry.verification === 'verified', 'Vesopa verifies a held entry');

    ok((await call(server, 'POST', `/api/admin/bd/ledger/${unknown.id}/verify`, { token: adminTok, body: { note: 'again' } })).status === 409, 'only a held entry is verified');

    // ---- Only Vesopa refunds, and nothing is deleted ----
    ok((await call(server, 'POST', `/api/admin/bd/ledger/${entry.id}/refund`, { token: userTok, body: { amount_minor: 50000, reason: 'Wrong order', reference: 'BB-R1' } })).status === 403, 'a venue cannot refund');
    ok((await call(server, 'POST', `/api/admin/bd/ledger/${entry.id}/refund`, { token: adminTok, body: { amount_minor: 50000, reason: 'Wrong order' } })).status === 400, 'a refund needs BosheBoshe\'s reference');
    ok((await call(server, 'POST', `/api/admin/bd/ledger/${entry.id}/refund`, { token: adminTok, body: { amount_minor: 200000, reason: 'Wrong order', reference: 'BB-R1' } })).status === 400, 'not more than was paid');
    r = await call(server, 'POST', `/api/admin/bd/ledger/${entry.id}/refund`, { token: adminTok, body: { amount_minor: 25000, reason: 'Wrong order', reference: 'BB-R1' } });
    ok(r.status === 201 && r.body.entry.kind === 'adjustment' && r.body.entry.gross_minor === -25000 && r.body.entry.net_minor === -24500 && r.body.entry.ref_entry_id === entry.id, 'refund: a negative adjustment, the original kept');
    ok(pool.events.some((e) => e.order_id === 'order-1' && e.amount_minor === 25000), 'the receipt shows as refunded on the venue\'s devices');
    ok(pool.ledger.find((l) => l.id === entry.id).gross_minor === 125000, 'the paid entry is unchanged');

    // ---- The daily payout at 23:00 UK time ----
    const sent = [];
    const send = async (m) => { sent.push(m); };
    process.env.SUPPORT_MAIL_TO = 'ops@vesopa.test';
    let run = await tickPayouts({ pool, now: new Date('2030-01-15T22:59:00Z'), send, canSend: () => true });
    ok(!run.ran, 'not before 23:00 UK (GMT)');
    run = await tickPayouts({ pool, now: new Date('2030-01-15T23:00:30Z'), send, canSend: () => true });
    ok(run.ran && run.date === '2030-01-15' && run.payouts.length === 1 && run.total === 19600 + 29400 - 24500, 'the 23:00 run pays verified entries, less the refund');
    ok(sent.length === 1 && /Bangladesh payouts 2030-01-15/.test(sent[0].subject) && sent[0].to === 'ops@vesopa.test', 'the day\'s summary is emailed');
    run = await tickPayouts({ pool, now: new Date('2030-01-15T23:30:00Z'), send, canSend: () => true });
    ok(!run.ran && sent.length === 1, 'once a day only');
    // The server was down through 2030-07-14's run: caught up before the next.
    run = await tickPayouts({ pool, now: new Date('2030-07-15T08:00:00Z'), send, canSend: () => true });
    ok(run.ran && run.date === '2030-07-14' && /2030-07-14/.test(sent[1].subject), 'a day missed while the server was down is run the next morning');
    ok(!(await tickPayouts({ pool, now: new Date('2030-07-15T21:59:00Z'), send, canSend: () => true })).ran, 'not before 23:00 UK (BST)');
    run = await tickPayouts({ pool, now: new Date('2030-07-15T22:00:00Z'), send, canSend: () => true });
    ok(run.ran && run.date === '2030-07-15' && run.payouts.length === 0 && /nothing to pay/.test(sent[2].subject), '23:00 BST is 22:00 GMT; nothing owed, said so');
    // A run claimed by a process that stopped mid-run is taken over after half an hour.
    pool.runs.set('2030-07-16', { run_date: '2030-07-16', started_at: new Date('2030-07-16T22:00:00Z'), finished_at: null });
    ok(!(await tickPayouts({ pool, now: new Date('2030-07-16T22:10:00Z'), send, canSend: () => true })).ran, 'a run in progress is left alone');
    ok((await tickPayouts({ pool, now: new Date('2030-07-16T22:45:00Z'), send, canSend: () => true })).ran, 'an unfinished run is taken over');
    // ---- Corrections never touch money that was never counted ----
    ok((await call(server, 'POST', `/api/admin/bd/ledger/${test.id}/refund`, { token: adminTok, body: { amount_minor: 1000, reason: 'test', reference: 'BB-T' } })).status === 409, 'a test payment is never refunded against a payout');
    bbFetch = bbAnswers('SSL800');
    await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0008', amount_minor: 20000 } });
    await call(server, 'POST', `/pay/${pool.qr.get('qr_live_0008').code}/back?r=ok`, { form: bb.sign({ tran_id: 'SSL800', status: 'VALID', amount: '200.00', card_type: 'VISA-Brac' }) });
    const late = pool.ledger.find((l) => l.qr_id === 'qr_live_0008');
    ok(late.verification === 'held' && (await call(server, 'POST', `/api/admin/bd/ledger/${late.id}/adjust`, { token: adminTok, body: { amount_minor: -500, reason: 'too early' } })).status === 409, 'a held payment is not adjusted until verified');
    // Its IPN says the card is from abroad: verified, and the 1% more is its own line.
    await call(server, 'POST', '/pay/bosheboshe/ipn', { form: bb.sign({ tran_id: 'SSL800', status: 'VALID', amount: '200.00', card_type: 'VISA-Brac', card_issuer_country_code: 'GB' }) });
    const feeFix = pool.ledger.find((l) => l.qr_id === `fee-${late.id}`);
    ok(late.verification === 'verified' && late.net_minor === 19600 && feeFix && feeFix.net_minor === -200 && feeFix.vesopa_fee_minor === 200 && feeFix.kind === 'adjustment', 'the IPN sets the fee: 3% for a card from abroad');
    // ---- Paid after the QR was cancelled: counted, and Vesopa is told ----
    bbFetch = bbAnswers('SSL801');
    await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0009', amount_minor: 15000 } });
    pool.qr.get('qr_live_0009').status = 'cancelled';
    ok((await call(server, 'POST', '/pay/bosheboshe/ipn', { form: bb.sign({ tran_id: 'SSL801', status: 'VALID', amount: '150.00', card_type: 'bKash-bKash' }) })).status === 200
      && pool.qr.get('qr_live_0009').status === 'paid' && pool.ledger.some((l) => l.qr_id === 'qr_live_0009' && l.verification === 'verified')
      && pool.alerts.some((a) => a.kind === 'paid_after_close' && a.qr_id === 'qr_live_0009'), 'money paid after a cancel is recorded, with an alert');
    // ---- A ledger write that fails: 500, so BosheBoshe sends the IPN again ----
    bbFetch = bbAnswers('SSL802');
    await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0010', amount_minor: 10000 } });
    const realExecute = pool.execute;
    pool.execute = async (sql, params) => { if (/^INSERT IGNORE INTO bo_bd_ledger/.test(String(sql).trim())) throw new Error('disk full'); return realExecute(sql, params); };
    const again = bb.sign({ tran_id: 'SSL802', status: 'VALID', amount: '100.00', card_type: 'bKash-bKash' });
    ok((await call(server, 'POST', '/pay/bosheboshe/ipn', { form: again })).status === 500 && pool.alerts.some((a) => a.kind === 'ledger_failed' && a.qr_id === 'qr_live_0010'), 'a failed ledger write answers 500, with an alert');
    pool.execute = realExecute;
    ok((await call(server, 'POST', '/pay/bosheboshe/ipn', { form: again })).status === 200 && pool.ledger.some((l) => l.qr_id === 'qr_live_0010'), 'the retried IPN records it');
    ok(dayBefore('2030-03-31') === '2030-03-30' && dayBefore('2030-03-01') === '2030-02-28', 'the day before is a calendar day');

    // ---- No IPN at all: SSLCommerz's own answer settles it (owner, 2026-12-12) ----
    process.env.SSLCOMMERZ_STORE_ID = 'store_fake';
    process.env.SSLCOMMERZ_STORE_PASSWD = 'passwd_fake';
    bbFetch = bbAnswers('SSLQUERY1', () => {});
    r = await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0099', amount_minor: 88800 } });
    ok(r.status === 200 && r.body.environment === 'live', 'a live QR');
    const asked = [];
    let sslAnswer = { element: [{ tran_id: 'SSLQUERY1', status: 'FAILED', amount: '888.00' }] };
    bbFetch = async (url) => {
      asked.push(url);
      return { ok: true, status: 200, text: async () => JSON.stringify(sslAnswer) };
    };
    const q99 = pool.qr.get('qr_live_0099');
    await call(server, 'GET', `/pay/${q99.code}`);
    ok(pool.qr.get('qr_live_0099').status === 'waiting', 'not paid at SSLCommerz: still waiting');
    ok(asked.some((u) => /merchantTransIDvalidationAPI\.php\?tran_id=SSLQUERY1&store_id=store_fake/.test(u)), 'asked SSLCommerz about its own transaction');
    sslAnswer = { element: [{ tran_id: 'SSLOTHER', status: 'VALID', amount: '888.00' }] };
    await call(server, 'GET', `/pay/${q99.code}`);
    ok(pool.qr.get('qr_live_0099').status === 'waiting', 'an answer for another transaction is ignored');
    sslAnswer = { element: [{ tran_id: 'SSLQUERY1', status: 'VALIDATED', amount: '888.00', store_amount: '870.24', card_type: 'BKASH-BKash', card_issuer: 'bKash', card_issuer_country_code: 'BD' }] };
    r = await call(server, 'GET', `/pay/${q99.code}`);
    const e99 = pool.ledger.find((l) => l.qr_id === 'qr_live_0099');
    ok(pool.qr.get('qr_live_0099').status === 'paid' && /Payment successful/.test(r.body.text), 'paid without any IPN: the page shows it');
    ok(e99 && e99.gross_minor === 88800 && e99.verification === 'verified' && e99.source === 'validator' && e99.gateway_fee_minor === 1776,
      'in the ledger, verified by SSLCommerz, BosheBoshe\'s own fee from store_amount');

    // ---- Paid by the return page, held, no IPN ever: SSLCommerz's API asked directly (owner, 2026-12-12) ----
    bbFetch = bbAnswers('SSLHELD1');
    await call(server, 'POST', '/api/tap/qr', { token: phone, body: { id: 'qr_live_0100', amount_minor: 5000 } });
    const q100 = pool.qr.get('qr_live_0100');
    sslAnswer = { element: [{ tran_id: 'SSLHELD1', status: 'PENDING', amount: '50.00' }] };
    bbFetch = async () => ({ ok: true, status: 200, text: async () => JSON.stringify(sslAnswer) });
    await call(server, 'POST', `/pay/${q100.code}/back?r=ok`, { form: bb.sign({ tran_id: 'SSLHELD1', status: 'VALID', amount: '50.00', card_type: 'PATHAOPAY-Pathao Pay' }) });
    const e100 = () => pool.ledger.find((l) => l.qr_id === 'qr_live_0100');
    ok(pool.qr.get('qr_live_0100').status === 'paid' && e100() && e100().verification === 'held', 'return page only, SSLCommerz not sure yet: paid, held');
    ok((await qrPay.recheckHeld()) === 0 && e100().verification === 'held', 'still held while SSLCommerz does not say VALID');
    sslAnswer = { element: [{ tran_id: 'SSLHELD1', value_a: 'SOMEONE-ELSE', status: 'VALID', amount: '50.00' }] };
    ok((await qrPay.recheckHeld()) === 0 && e100().verification === 'held', 'a VALID answer with another order reference is ignored');
    sslAnswer = { element: [{ tran_id: 'SSLHELD1', value_a: 'SSLHELD1', status: 'VALID', amount: '50.00' }] };
    ok((await qrPay.recheckHeld()) === 1, 'asked again: SSLCommerz says VALID');
    ok(e100().verification === 'verified' && e100().verified_by === 'SSLCommerz validator' && /SSLCommerz confirmed/.test(e100().verify_note),
      'the held payment is verified, and says SSLCommerz confirmed it');
    ok((await qrPay.recheckHeld()) === 0, 'nothing left held to ask about');
    delete process.env.SSLCOMMERZ_STORE_ID;
    delete process.env.SSLCOMMERZ_STORE_PASSWD;
  } finally {
    server.close();
  }

  console.log(`bd-merchants.test.js: ${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
