/**
 * Bangladesh merchants on Vesopa Go (owner, 2026-12-09 and 2026-12-10).
 *
 * Customers' QR payments go into Vesopa's single BosheBoshe account, so this
 * keeps the ledger of what Vesopa owes each venue, the daily payouts that
 * settle it, and Vesopa's own control of every account:
 *
 *   - Fees are all-in (owner, 2026-12-10): 2% of each payment, 3% on a card
 *     issued outside Bangladesh. The merchant receives the rest; BosheBoshe's
 *     own charge comes out of Vesopa's share (kept as gateway_fee_minor).
 *   - Vesopa's server creates every payment and checks every one: only a
 *     signed IPN, status VALID, the right amount, on our own tran_id, counts
 *     as verified. Anything else is held out of the payout until Vesopa's
 *     admin verifies or corrects it.
 *   - Vesopa makes a test payment on each merchant before approving it.
 *   - A paid entry is never deleted: corrections are adjustment rows, and the
 *     database refuses a DELETE (trigger, where the server allows triggers).
 *   - Payouts are batched every day at 23:00 UK time (BD_PAYOUT_AT,
 *     BD_PAYOUT_TZ), and a summary goes to SUPPORT_MAIL_TO.
 *
 * Admin routes (platform admin by session, or ADMIN_SERVICE_KEY from
 * admin.vesopa.com), contract in docs/API-bd-merchants.md:
 *
 *   GET  /api/admin/bd/merchants[?status=pending]
 *   GET  /api/admin/bd/merchants/:office            with payout details, test payment, audit
 *   POST /api/admin/bd/merchants/:office/test-payment { amount_minor } -> a live QR to pay
 *   POST /api/admin/bd/merchants/:office/approve    { note? }  (needs a verified test payment)
 *   POST /api/admin/bd/merchants/:office/reject     { note }
 *   GET  /api/admin/bd/ledger[?office=&unpaid=1&held=1]
 *   POST /api/admin/bd/ledger/:id/verify            { note }
 *   POST /api/admin/bd/ledger/:id/adjust            { amount_minor, reason, reference? }
 *   POST /api/admin/bd/ledger/:id/refund            { amount_minor, reason, reference }
 *   GET  /api/admin/bd/balances
 *   GET  /api/admin/bd/alerts[?open=1]               POST /api/admin/bd/alerts/:id/resolve
 *   GET  /api/admin/bd/audit[?office=]
 *   POST /api/admin/bd/payouts                      { office } -> a batch now
 *   GET  /api/admin/bd/payouts[?office=]            GET /api/admin/bd/payout-runs
 *   POST /api/admin/bd/payouts/:id/paid             { reference }
 *
 * Venue routes (back office session): GET /api/venue/region, GET /api/venue/payouts.
 *
 * Everything is in poisha (BDT minor units).
 */
'use strict';

const crypto = require('crypto');
const express = require('express');
const { requireAuth } = require('./auth');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');

/**
 * At most `max` requests a minute from one caller (its token, else its
 * address). Real use is a few a minute, so this only stops a runaway or
 * hostile client. Shared with src/venue_features.js.
 */
function callerLimit({ max = 300, windowMs = 60 * 1000, skip } = {}) {
  return rateLimit({
    windowMs,
    limit: max,
    ...(skip ? { skip } : {}),
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    keyGenerator: (req) => {
      const auth = String(req.headers.authorization || '');
      return auth ? `t:${auth.slice(-48)}` : `ip:${ipKeyGenerator(req.ip || '')}`;
    },
    message: { error: 'Too many requests. Wait a moment and try again.' },
  });
}

const LEDGER_COLUMNS = [
  ['fee_bps', 'INT NOT NULL DEFAULT 0'],
  ['international', 'TINYINT(1) NOT NULL DEFAULT 0'],
  ['issuer_country', 'VARCHAR(8) NULL'],
  ['kind', "VARCHAR(12) NOT NULL DEFAULT 'sale'"],
  ['verification', "VARCHAR(12) NOT NULL DEFAULT 'verified'"],
  ['verify_note', 'VARCHAR(255) NULL'],
  ['verified_by', 'VARCHAR(190) NULL'],
  ['verified_at', 'DATETIME NULL'],
  ['ref_entry_id', 'INT NULL'],
  ['reason', 'VARCHAR(255) NULL'],
  ['reference', 'VARCHAR(120) NULL'],
  ['created_by', 'VARCHAR(190) NULL'],
];

let ready = null;
function ensure(pool) {
  ready ||= (async () => {
    await pool.query(`CREATE TABLE IF NOT EXISTS bo_bd_ledger (
      id INT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(190) NOT NULL,
      qr_id VARCHAR(64) NOT NULL,
      tran_id VARCHAR(80) NULL,
      environment VARCHAR(10) NOT NULL DEFAULT 'live',
      gross_minor BIGINT NOT NULL,
      gateway_fee_minor BIGINT NOT NULL DEFAULT 0,
      vesopa_fee_minor BIGINT NOT NULL DEFAULT 0,
      net_minor BIGINT NOT NULL,
      method VARCHAR(120) NULL,
      source VARCHAR(12) NULL,
      payout_id INT NULL,
      created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
      UNIQUE KEY uq_bd_ledger_qr (qr_id),
      KEY ix_bd_ledger_office (office, created_at),
      KEY ix_bd_ledger_payout (payout_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
    for (const [col, type] of LEDGER_COLUMNS) {
      await pool.query(`ALTER TABLE bo_bd_ledger ADD COLUMN ${col} ${type}`).catch(() => {});
    }
    await pool.query(`CREATE TABLE IF NOT EXISTS bo_bd_payouts (
      id INT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(190) NOT NULL,
      amount_minor BIGINT NOT NULL,
      payments INT NOT NULL DEFAULT 0,
      method VARCHAR(12) NULL,
      payout_hint VARCHAR(40) NULL,
      status VARCHAR(12) NOT NULL DEFAULT 'pending',
      reference VARCHAR(120) NULL,
      created_by VARCHAR(190) NULL,
      paid_by VARCHAR(190) NULL,
      created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
      paid_at DATETIME NULL,
      KEY ix_bd_payouts_office (office, created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
    await pool.query('ALTER TABLE bo_bd_payouts ADD COLUMN run_date DATE NULL').catch(() => {});
    await pool.query(`CREATE TABLE IF NOT EXISTS bo_bd_payout_runs (
      run_date DATE PRIMARY KEY,
      started_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
      finished_at DATETIME NULL,
      batches INT NOT NULL DEFAULT 0,
      total_minor BIGINT NOT NULL DEFAULT 0,
      note VARCHAR(255) NULL
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
    await pool.query(`CREATE TABLE IF NOT EXISTS bo_bd_audit (
      id INT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(190) NULL,
      actor VARCHAR(190) NULL,
      action VARCHAR(40) NOT NULL,
      entry_id INT NULL,
      note VARCHAR(500) NULL,
      created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
      KEY ix_bd_audit_office (office, created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
    await pool.query(`CREATE TABLE IF NOT EXISTS bo_bd_alerts (
      id INT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(190) NULL,
      qr_id VARCHAR(64) NULL,
      kind VARCHAR(40) NOT NULL,
      detail VARCHAR(500) NULL,
      resolved_by VARCHAR(190) NULL,
      resolved_at DATETIME NULL,
      created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
      KEY ix_bd_alerts_open (resolved_at, created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
    // A paid entry is permanent: the database itself refuses to delete one,
    // or to change its money once written. Where the server's MySQL user may
    // not create triggers, the code still never deletes (best effort).
    await pool.query(`CREATE TRIGGER IF NOT EXISTS bo_bd_ledger_no_delete BEFORE DELETE ON bo_bd_ledger
      FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Bangladesh ledger entries are never deleted'`).catch(() => {});
    await pool.query(`CREATE TRIGGER IF NOT EXISTS bo_bd_ledger_no_rewrite BEFORE UPDATE ON bo_bd_ledger
      FOR EACH ROW BEGIN
        IF NEW.gross_minor <> OLD.gross_minor OR NEW.net_minor <> OLD.net_minor OR NEW.qr_id <> OLD.qr_id OR NEW.office <> OLD.office THEN
          SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Bangladesh ledger money is never rewritten: add an adjustment';
        END IF;
      END`).catch(() => {});
  })().catch((e) => { ready = null; throw e; });
  return ready;
}

// ---- Fees (all-in) ------------------------------------------------------------

const bps = (v, dflt) => {
  const n = Number(v);
  return Number.isFinite(n) && v !== undefined && v !== '' ? Math.max(0, Math.min(2000, Math.round(n))) : dflt;
};
const feeBps = () => bps(process.env.BD_FEE_BPS, 200);
const intlFeeBps = () => bps(process.env.BD_FEE_INTL_BPS, 300);

const WALLET = /bkash|nagad|rocket|upay|tap|mcash|mobile/i;

/** International: a card issued outside Bangladesh, or paid in another currency. */
function classify(raw = {}) {
  const issuer = String(raw.card_issuer_country_code || '').trim().toUpperCase().slice(0, 8) || null;
  const currency = String(raw.currency_type || '').trim().toUpperCase();
  const international = Boolean((issuer && issuer !== 'BD') || (currency && currency !== 'BDT'));
  const methodText = [raw.card_type, raw.card_brand, raw.card_issuer].filter(Boolean).join(' ');
  const wallet = WALLET.test(methodText);
  return { issuer, international, wallet, cardUnknownIssuer: !issuer && !wallet && Boolean(methodText) };
}

function feeFor(gross, international) {
  const rate = international ? intlFeeBps() : feeBps();
  const fee = Math.round((gross * rate) / 10000);
  return { rate, fee, net: gross - fee };
}

/** What Vesopa's checks say about a settled payment. */
function verdict({ source, environment, raw = {}, kind }) {
  if (environment !== 'live') return { verification: 'verified', note: 'practice' };
  if (source !== 'ipn' && source !== 'validator') return { verification: 'held', note: 'Settled by the signed return page only: waiting for BosheBoshe\'s IPN or SSLCommerz\'s answer' };
  const c = classify(raw);
  if (c.cardUnknownIssuer && kind !== 'test') return { verification: 'held', note: 'Card issuer country not given: check the fee in BosheBoshe' };
  return { verification: 'verified', note: null };
}

// ---- Audit and alerts -----------------------------------------------------------

async function audit(pool, { office, actor, action, entryId, note }) {
  try {
    await ensure(pool);
    await pool.execute('INSERT INTO bo_bd_audit (office, actor, action, entry_id, note) VALUES (?, ?, ?, ?, ?)',
      [office || null, String(actor || 'system').slice(0, 190), String(action).slice(0, 40), entryId || null, note ? String(note).slice(0, 500) : null]);
  } catch (e) {
    console.warn('[bd] audit not written:', e.message);
  }
}

async function alert(pool, { office, qrId, kind, detail }) {
  try {
    await ensure(pool);
    await pool.execute('INSERT INTO bo_bd_alerts (office, qr_id, kind, detail) VALUES (?, ?, ?, ?)',
      [office || null, qrId || null, String(kind).slice(0, 40), detail ? String(detail).slice(0, 500) : null]);
  } catch (e) {
    console.warn('[bd] alert not written:', e.message);
  }
}

// ---- The ledger -----------------------------------------------------------------

/** The terminal name qr_pay.js gives Vesopa's own test payments. */
const TEST_TERMINAL = 'vesopa-admin-test';
const isTestRow = (row) => row.terminal === TEST_TERMINAL && String(row.id || '').startsWith('vt-');

const INSERT_ENTRY = `INSERT IGNORE INTO bo_bd_ledger
  (office, qr_id, tran_id, environment, gross_minor, gateway_fee_minor, vesopa_fee_minor, net_minor, method, source,
   fee_bps, international, issuer_country, kind, verification, verify_note, ref_entry_id, reason, reference, created_by)
  VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`;

/**
 * One settled QR payment into the ledger (qr_pay.js calls this once, after
 * its conditional update). Practice payments are recorded too, marked
 * 'sandbox', and never paid out; Vesopa's own test payments are kind 'test'
 * and never paid out either.
 */
async function recordPayment(pool, row, { tranId, source, raw = {}, gateway = 'BosheBoshe' } = {}) {
  await ensure(pool);
  const gross = Number(row.amount_minor);
  const store = raw.store_amount !== undefined ? Math.round(Number(raw.store_amount) * 100) : null;
  const gatewayFee = Number.isFinite(store) && store !== null && store <= gross ? gross - store : 0;
  const c = classify(raw);
  const { rate, fee, net } = feeFor(gross, c.international);
  const kind = isTestRow(row) ? 'test' : 'sale';
  const environment = row.environment || 'live';
  const v = verdict({ source, environment, raw, kind });
  const [r] = await pool.execute(INSERT_ENTRY, [
    row.office, row.id, tranId || row.intent_id || null, environment, gross, gatewayFee, fee, net,
    row.method || null, source || null, rate, c.international ? 1 : 0, c.issuer, kind, v.verification, v.note,
    null, null, null, gateway]);
  if (r && r.affectedRows && v.verification === 'held') {
    await alert(pool, { office: row.office, qrId: row.id, kind: 'held', detail: v.note });
  }
  return { kind, verification: v.verification, fee, net, international: c.international };
}

/**
 * BosheBoshe's signed IPN arrived after the signed return page had settled
 * the payment: the entry the return page left held is now verified.
 */
async function confirmByIpn(pool, row, raw = {}, by = 'ipn') {
  await ensure(pool);
  const v = verdict({ source: 'ipn', environment: row.environment || 'live', raw, kind: isTestRow(row) ? 'test' : 'sale' });
  if (v.verification !== 'verified') return false;
  // The IPN, or SSLCommerz's validation API asked by the server (2026-12-12).
  const viaValidator = by === 'validator';
  const [r] = await pool.execute(
    "UPDATE bo_bd_ledger SET verification = 'verified', verified_by = ?, verify_note = ?, verified_at = NOW() WHERE qr_id = ? AND verification = 'held' AND source = 'return'",
    [viaValidator ? 'SSLCommerz validator' : 'BosheBoshe IPN',
      viaValidator ? 'SSLCommerz confirmed it after the return page' : 'IPN arrived after the return page', row.id]);
  if (!(r && r.affectedRows)) return false;
  // The return page cannot say where the card was issued; the IPN can. A
  // card that turns out to be international pays 3%, not 2%: the difference
  // is its own line, since a ledger line's money is never rewritten.
  const [[e]] = await pool.query('SELECT * FROM bo_bd_ledger WHERE qr_id = ?', [row.id]);
  if (e && e.kind === 'sale') {
    const c = classify(raw);
    const { rate, fee, net } = feeFor(Number(e.gross_minor), c.international);
    const diff = net - Number(e.net_minor);
    if (diff !== 0) {
      await pool.execute(INSERT_ENTRY, [
        e.office, `fee-${e.id}`, e.tran_id, e.environment, 0, 0, -diff, diff, e.method, 'ipn', rate, c.international ? 1 : 0, c.issuer,
        'adjustment', 'verified', `fee ${Number(e.fee_bps) / 100}% to ${rate / 100}% from the IPN`, e.id, 'Fee set by the IPN', null, 'BosheBoshe IPN']);
    }
  }
  return true;
}

/** A Bangladesh venue? (region.js; no row = UK.) */
async function isBD(pool, office, regions) {
  if (!office) return false;
  try {
    const store = regions || require('./region').regionStore(pool);
    return (await store.regionFor(String(office).toLowerCase())).country === 'BD';
  } catch (_) {
    return false;
  }
}

/**
 * Whether a sale (or open bill: Go uses one id for both) was paid, in any
 * part, by QR Pay: a paid BosheBoshe payment on it, or an online payment on
 * the sale the till uploaded.
 */
async function orderPaidOnline(pool, orderId, office) {
  if (!orderId) return false;
  const id = String(orderId).slice(0, 64);
  try {
    const [rows] = await pool.query(
      "SELECT 1 AS hit FROM epos_qr_payments WHERE office = ? AND bill_ref = ? AND status = 'paid' LIMIT 1", [office, id]);
    if (rows.length) return true;
  } catch (_) { /* no QR payments table yet */ }
  try {
    const [rows] = await pool.query(
      "SELECT 1 AS hit FROM epos_payments WHERE order_id = ? AND entry_mode = 'online' LIMIT 1", [id]);
    return rows.length > 0;
  } catch (_) {
    return false;
  }
}

const PAID_ONLINE = 'Paid online: only Vesopa can change this. Ask from the back office.';

// ---- Payouts --------------------------------------------------------------------

/** What a payout takes: verified, unpaid, live sales and adjustments, up to the cut-off. */
const OWED = "office = ? AND payout_id IS NULL AND environment = 'live' AND kind IN ('sale', 'adjustment') AND verification = 'verified' AND created_at <= ?";

/**
 * One payout batch for a venue: every verified unpaid entry up to `cutoff`,
 * claimed in one transaction. Returns null when nothing is owed (a refund
 * larger than the day's takings carries over to the next day).
 */
async function createPayout(pool, office, { by, cutoff = new Date(), runDate = null } = {}) {
  await ensure(pool);
  const [[row]] = await pool.query('SELECT * FROM go_onboarding WHERE office = ?', [office]);
  if (!row || row.approval_status !== 'approved') {
    const e = new Error('Only an approved venue can be paid.'); e.status = 409; throw e;
  }
  const conn = await pool.getConnection();
  try {
    await conn.beginTransaction();
    const [[sum]] = await conn.query(
      `SELECT COUNT(*) AS n, COALESCE(SUM(net_minor), 0) AS total FROM bo_bd_ledger WHERE ${OWED} FOR UPDATE`, [office, cutoff]);
    if (!Number(sum.n) || Number(sum.total) <= 0) { await conn.rollback(); return null; }
    const [p] = await conn.execute(
      'INSERT INTO bo_bd_payouts (office, amount_minor, payments, method, payout_hint, created_by, run_date) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [office, Number(sum.total), Number(sum.n), row.payout_method, row.payout_hint, String(by || 'admin').slice(0, 190), runDate]);
    await conn.execute(`UPDATE bo_bd_ledger SET payout_id = ? WHERE ${OWED}`, [p.insertId, office, cutoff]);
    await conn.commit();
    const [[made]] = await pool.query('SELECT * FROM bo_bd_payouts WHERE id = ?', [p.insertId]);
    return made;
  } catch (e) {
    await conn.rollback().catch(() => {});
    throw e;
  } finally {
    conn.release();
  }
}

/** The wall clock in a time zone: { date: 'YYYY-MM-DD', minutes: since midnight }. */
function clockIn(timeZone, now = new Date()) {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-GB', {
    timeZone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  }).formatToParts(now).map((p) => [p.type, p.value]));
  return { date: `${parts.year}-${parts.month}-${parts.day}`, minutes: Number(parts.hour) * 60 + Number(parts.minute) };
}

function payoutAt() {
  const m = /^(\d{1,2}):(\d{2})$/.exec(String(process.env.BD_PAYOUT_AT || '23:00').trim());
  const at = m ? Number(m[1]) * 60 + Number(m[2]) : 23 * 60;
  return Math.min(Math.max(at, 0), 23 * 60 + 59);
}
const payoutZone = () => process.env.BD_PAYOUT_TZ || 'Europe/London';

/**
 * The daily payout run: once the UK clock passes 23:00 (BD_PAYOUT_AT), the
 * day is claimed with INSERT IGNORE so only one process, once, makes the
 * day's batches. Exported so a test can drive it with any `now`.
 */
/** 'YYYY-MM-DD' for the day before a 'YYYY-MM-DD' (calendar, not 24 hours). */
function dayBefore(date) {
  const [y, m, d] = date.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d - 1)).toISOString().slice(0, 10);
}

/**
 * The day's run, for one process only. A run that started more than half an
 * hour ago and never finished (the process stopped mid-run) is taken over:
 * createPayout only pays what no payout has, so running it again is safe.
 */
async function claimRun(pool, date, now) {
  const [claim] = await pool.execute('INSERT IGNORE INTO bo_bd_payout_runs (run_date, started_at) VALUES (?, ?)', [date, now]);
  if (claim && claim.affectedRows) return true;
  const [stale] = await pool.execute(
    'UPDATE bo_bd_payout_runs SET started_at = ? WHERE run_date = ? AND finished_at IS NULL AND started_at < ?',
    [now, date, new Date(now.getTime() - 30 * 60 * 1000)]);
  return Boolean(stale && stale.affectedRows);
}

async function tickPayouts({ pool, now = new Date(), send, canSend } = {}) {
  await ensure(pool);
  const today = clockIn(payoutZone(), now);
  let date = today.date;
  if (today.minutes < payoutAt()) {
    // Before today's run: if the server was down through yesterday's (and
    // the clock has run before, so this is not a first start), run it now.
    const yesterday = dayBefore(today.date);
    const [[seen]] = await pool.query('SELECT MAX(run_date) AS last FROM bo_bd_payout_runs');
    const last = seen && seen.last ? String(seen.last instanceof Date ? seen.last.toISOString() : seen.last).slice(0, 10) : null;
    if (!last || last >= yesterday) return { ran: false, date };
    date = yesterday;
  }
  if (!(await claimRun(pool, date, now))) return { ran: false, date };
  const [venues] = await pool.query(
    "SELECT g.office, o.name AS venue FROM go_onboarding g LEFT JOIN offices o ON o.contact_email = g.office COLLATE utf8mb4_general_ci WHERE g.country = 'BD' AND g.approval_status = 'approved'");
  const made = [];
  for (const v of venues) {
    try {
      const p = await createPayout(pool, v.office, { by: `daily ${String(process.env.BD_PAYOUT_AT || '23:00')} UK`, cutoff: now, runDate: date });
      if (p) made.push({ ...p, venue: v.venue || v.office });
    } catch (e) {
      console.error('[bd] payout failed for', v.office, e.message);
      await alert(pool, { office: v.office, kind: 'payout_failed', detail: e.message });
    }
  }
  const total = made.reduce((t, p) => t + Number(p.amount_minor), 0);
  await pool.execute('UPDATE bo_bd_payout_runs SET finished_at = ?, batches = ?, total_minor = ? WHERE run_date = ?', [new Date(), made.length, total, date]);
  await audit(pool, { actor: 'payout clock', action: 'payout_run', note: `${date}: ${made.length} payouts, ${total} poisha` });
  await mailSummary({ date, made, total, send, canSend });
  return { ran: true, date, payouts: made, total };
}

async function mailSummary({ date, made, total, send, canSend }) {
  const to = process.env.SUPPORT_MAIL_TO;
  if (!to) return;
  const mailer = require('./mailer');
  send = send || mailer.sendMail;
  canSend = canSend || mailer.mailEnabled;
  if (!canSend()) return;
  const { formatMoney } = require('./region');
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const lines = made.map((p) => `${p.venue}: ${formatMoney(p.amount_minor, 'BDT')} (${p.payments} payments) to ${p.payout_hint || p.method || 'their account'}`);
  const text = made.length
    ? `Bangladesh payouts for ${date} (23:00 UK): ${made.length} to send, ${formatMoney(total, 'BDT')} in all.\n\n${lines.join('\n')}\n\nSend each one, then mark it paid with the bKash or bank reference on admin.vesopa.com, Bangladesh merchants, Payouts.`
    : `Bangladesh payouts for ${date} (23:00 UK): nothing to pay today.`;
  try {
    await send({
      to,
      subject: `Bangladesh payouts ${date}: ${made.length ? formatMoney(total, 'BDT') : 'nothing to pay'}`,
      text,
      html: `<p>${esc(text.split('\n\n')[0])}</p>${made.length ? `<ul>${lines.map((l) => `<li>${esc(l)}</li>`).join('')}</ul><p>Send each one, then mark it paid with the bKash or bank reference on admin.vesopa.com, Bangladesh merchants, Payouts.</p>` : ''}`,
    });
  } catch (e) {
    console.warn('[bd] payout summary not sent:', e.message);
  }
}

/** Every minute; unref so it never keeps a deploy's old process alive. */
function startPayoutClock({ pool, intervalMs = 60_000 }) {
  const timer = setInterval(() => {
    tickPayouts({ pool }).catch((e) => console.error('[bd] payout run failed:', e.message));
  }, intervalMs);
  if (typeof timer.unref === 'function') timer.unref();
  return timer;
}

// ---- Routes ---------------------------------------------------------------------

function requireAdmin(req, res, next) {
  if (!req.user || req.user.role !== 'admin') return res.status(403).json({ error: 'Administrator access only' });
  next();
}

const numbers = (r) => ({ ...r, gross_minor: Number(r.gross_minor), gateway_fee_minor: Number(r.gateway_fee_minor), vesopa_fee_minor: Number(r.vesopa_fee_minor), net_minor: Number(r.net_minor) });

/**
 * @param o.pool
 * @param o.secret
 * @param o.onboarding  go_onboarding's router (decide, listBD, rowFor, openPayout, status)
 * @param o.regions     region.js store
 * @param o.qrPay       qr_pay.js router (createTestPayment), for Vesopa's test payments
 */
function bdMerchantRoutes({ pool, secret, onboarding, regions, qrPay }) {
  const router = express.Router();
  // Mounted under /api (server.js), so these paths are relative to it.
  router.use(['/admin/bd', '/venue/region', '/venue/payouts'], callerLimit());
  regions = regions || require('./region').regionStore(pool);
  const admin = [requireAuth(secret), requireAdmin];
  const by = (req) => String((req.user && req.user.email) || 'admin').slice(0, 190);
  const fail = (res, e, next) => (e && e.status ? res.status(e.status).json({ error: e.message }) : next(e));
  const officeParam = (req) => String(req.params.office).toLowerCase();

  async function venueOf(req) {
    let office = String(req.query.office || '').toLowerCase();
    if (req.user.role !== 'admin' || !office) {
      const [[o]] = req.user.officeId
        ? await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId])
        : [[null]];
      office = String((o && o.contact_email) || req.user.email || '').toLowerCase();
    }
    return office;
  }

  async function entry(id) {
    const [[e]] = await pool.query('SELECT * FROM bo_bd_ledger WHERE id = ?', [Number(id)]);
    if (!e) { const err = new Error('No such ledger entry.'); err.status = 404; throw err; }
    return e;
  }

  async function testPassed(office) {
    const [rows] = await pool.query(
      "SELECT id FROM bo_bd_ledger WHERE office = ? AND kind = 'test' AND environment = 'live' AND verification = 'verified' LIMIT 1", [office]);
    return rows.length > 0;
  }

  /**
   * The signed-in venue's country, currency and payment options, so the back
   * office shows a Bangladesh venue its own dashboard: QR Pay through
   * BosheBoshe only, no Stripe, Tap to Pay, Dojo or Teya.
   */
  router.get('/venue/region', requireAuth(secret), async (req, res, next) => {
    try {
      const office = await venueOf(req);
      const region = await regions.regionFor(office);
      const bd = region.country === 'BD';
      const row = bd ? await onboarding.rowFor(office).catch(() => null) : null;
      let features = null;
      if (bd) {
        try { features = await require('./venue_features').featureSet(pool, office); } catch (_) { features = null; }
      }
      // Tap to Pay where the venue's Stripe setting has it on (owner, 2026-12-13:
      // "make Jony Rony shop as well"), charged in GBP on Vesopa's account.
      let tap = false;
      if (bd) {
        try {
          const [[s]] = await pool.query('SELECT enabled, use_tap FROM epos_stripe_settings WHERE office = ?', [office]);
          tap = Boolean(s && Number(s.enabled) && Number(s.use_tap));
        } catch (_) { tap = false; }
      }
      res.json({
        office,
        ...region,
        payments: bd
          ? { qr: 'bosheboshe', cards: false, tap_to_pay: tap, card_machine: false, approval: (row && row.approval_status) || 'not_started',
            fees: { domestic_bps: feeBps(), international_bps: intlFeeBps() }, payout_at: `${String(process.env.BD_PAYOUT_AT || '23:00')} UK time, every day` }
          : { qr: 'dojo', cards: true, tap_to_pay: true, card_machine: true },
        features,
      });
    } catch (e) { fail(res, e, next); }
  });

  /** The venue's own Bangladesh money: every QR payment with its fee, and its payouts. Read only. */
  router.get('/venue/payouts', requireAuth(secret), async (req, res, next) => {
    try {
      await ensure(pool);
      const office = await venueOf(req);
      if (!(await isBD(pool, office, regions))) return res.status(404).json({ error: 'Payouts here are for Bangladesh venues.' });
      const [entries] = await pool.query(
        `SELECT id, qr_id, environment, kind, gross_minor, vesopa_fee_minor, net_minor, fee_bps, international, method, verification, payout_id, created_at
           FROM bo_bd_ledger WHERE office = ? AND kind <> 'test' ORDER BY created_at DESC LIMIT 500`, [office]);
      const [payouts] = await pool.query(
        'SELECT id, amount_minor, payments, payout_hint, status, reference, created_at, paid_at FROM bo_bd_payouts WHERE office = ? ORDER BY created_at DESC LIMIT 200', [office]);
      res.json({
        currency: 'BDT',
        fees: { domestic_bps: feeBps(), international_bps: intlFeeBps() },
        payout_at: `${String(process.env.BD_PAYOUT_AT || '23:00')} UK time, every day`,
        entries: entries.map(numbers),
        payouts,
      });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/merchants', admin, async (req, res, next) => {
    try { res.json({ merchants: await onboarding.listBD({ status: req.query.status || null }) }); } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/merchants/:office', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const office = officeParam(req);
      const row = await onboarding.rowFor(office);
      if (!row || row.country !== 'BD') return res.status(404).json({ error: 'No Bangladesh sign-up for that venue.' });
      const list = await onboarding.listBD({});
      const [tests] = await pool.query(
        "SELECT * FROM bo_bd_ledger WHERE office = ? AND kind = 'test' ORDER BY created_at DESC LIMIT 20", [office]);
      const [trail] = await pool.query('SELECT * FROM bo_bd_audit WHERE office = ? ORDER BY created_at DESC LIMIT 200', [office]);
      res.json({
        merchant: list.find((m) => m.office === office) || null,
        // Shown only to Vesopa's admin, to pay the venue: never to the app.
        payout_details: onboarding.openPayout(row),
        status: await onboarding.status(office),
        test_passed: tests.some((t) => t.environment === 'live' && t.verification === 'verified'),
        test_payments: tests.map(numbers),
        audit: trail,
      });
    } catch (e) { fail(res, e, next); }
  });

  /**
   * Vesopa's own test payment on a merchant, before approval (owner,
   * 2026-12-10): a real QR on the venue's account, paid by Vesopa, checked
   * end to end. It is never paid out.
   */
  router.post('/admin/bd/merchants/:office/test-payment', admin, express.json(), async (req, res, next) => {
    try {
      const office = officeParam(req);
      const row = await onboarding.rowFor(office);
      if (!row || row.country !== 'BD') return res.status(404).json({ error: 'No Bangladesh sign-up for that venue.' });
      if (!qrPay || typeof qrPay.createTestPayment !== 'function') return res.status(503).json({ error: 'QR Pay is not available.' });
      const amount = Number((req.body || {}).amount_minor || 1000);
      if (!Number.isInteger(amount) || amount < 1000 || amount > 500000) return res.status(400).json({ error: 'A test payment is from ৳10 to ৳5,000.' });
      const made = await qrPay.createTestPayment(office, amount, by(req));
      await audit(pool, { office, actor: by(req), action: 'test_payment', note: `${made.id} ${amount} poisha (${made.environment})` });
      res.status(201).json(made);
    } catch (e) { fail(res, e, next); }
  });

  /**
   * The venue's pay sticker (owner, 2026-12-11, design A1): its permanent
   * pay link as a QR, for Vesopa to download and print. `format` svg (with
   * the link), png (300 dpi) or pdf (A5, vector); png and pdf come back as
   * base64, for admin.vesopa.com to hand over as a file.
   */
  router.get('/admin/bd/merchants/:office/sticker', admin, async (req, res, next) => {
    try {
      const office = officeParam(req);
      const row = await onboarding.rowFor(office);
      if (!row || row.country !== 'BD') return res.status(404).json({ error: 'No Bangladesh sign-up for that venue.' });
      if (!qrPay || typeof qrPay.payLinkFor !== 'function') return res.status(503).json({ error: 'QR Pay is not available.' });
      const [[had]] = await pool.query('SELECT code FROM bo_bd_pay_links WHERE office = ?', [office]).catch(() => [[null]]);
      const code = await qrPay.payLinkFor(office, by(req));
      if (!had) await audit(pool, { office, actor: by(req), action: 'pay_link', note: code });
      const url = qrPay.payLinkUrl(code);
      const [[venueRow]] = await pool.query('SELECT name FROM offices WHERE contact_email = ?', [office]);
      const venue = (venueRow && venueRow.name) || row.legal_name || office;
      const sticker = require('./bd_sticker');
      const drawing = sticker.scene({ venue, url });
      const format = String(req.query.format || 'svg');
      const base = { code, url, venue, approved: row.approval_status === 'approved' };
      if (format === 'png') return res.json({ ...base, png: (await sticker.toPng(drawing)).toString('base64') });
      if (format === 'pdf') return res.json({ ...base, pdf: (await sticker.toPdf(drawing, { title: `${venue} pay sticker` })).toString('base64') });
      res.json({ ...base, svg: sticker.toSvg(drawing, { title: `${venue} pay sticker` }) });
    } catch (e) { fail(res, e, next); }
  });

  for (const action of ['approve', 'reject']) {
    router.post(`/admin/bd/merchants/:office/${action}`, admin, express.json(), async (req, res, next) => {
      try {
        await ensure(pool);
        const office = officeParam(req);
        const note = String((req.body || {}).note || '').trim();
        if (action === 'reject' && note.length < 3) return res.status(400).json({ error: 'Say what the venue needs to change.' });
        if (action === 'approve' && !(await testPassed(office))) {
          return res.status(409).json({ error: 'Make a test payment on this venue and see it verified before approving it.' });
        }
        const out = await onboarding.decide(office, { approve: action === 'approve', note, by: by(req) });
        await audit(pool, { office, actor: by(req), action, note });
        res.json(out);
      } catch (e) { fail(res, e, next); }
    });
  }

  router.get('/admin/bd/ledger', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const args = [];
      let where = '1=1';
      if (req.query.office) { where += ' AND office = ?'; args.push(String(req.query.office).toLowerCase()); }
      if (req.query.unpaid) where += " AND payout_id IS NULL AND environment = 'live' AND kind IN ('sale', 'adjustment')";
      if (req.query.held) where += " AND verification = 'held'";
      const [rows] = await pool.query(`SELECT * FROM bo_bd_ledger WHERE ${where} ORDER BY created_at DESC LIMIT 1000`, args);
      res.json({ currency: 'BDT', entries: rows.map(numbers) });
    } catch (e) { fail(res, e, next); }
  });

  /** Vesopa checked a held payment (in BosheBoshe's panel) and releases it to the payout. */
  router.post('/admin/bd/ledger/:id/verify', admin, express.json(), async (req, res, next) => {
    try {
      await ensure(pool);
      const note = String((req.body || {}).note || '').trim().slice(0, 255);
      if (note.length < 3) return res.status(400).json({ error: 'Say how it was checked.' });
      const e = await entry(req.params.id);
      if (e.verification !== 'held') return res.status(409).json({ error: 'That entry is not held.' });
      await pool.execute(
        "UPDATE bo_bd_ledger SET verification = 'verified', verify_note = ?, verified_by = ?, verified_at = NOW() WHERE id = ? AND verification = 'held'",
        [note, by(req), e.id]);
      await audit(pool, { office: e.office, actor: by(req), action: 'verify', entryId: e.id, note });
      res.json({ entry: numbers(await entry(e.id)) });
    } catch (err) { fail(res, err, next); }
  });

  /**
   * A correction, never an edit: a new row for the difference (+ or -). A
   * refund is an adjustment too, and the receipt is marked refunded so the
   * venue's own refund screen shows it.
   */
  async function adjust(req, res, next, { refund }) {
    try {
      await ensure(pool);
      const b = req.body || {};
      const reason = String(b.reason || '').trim().slice(0, 255);
      const reference = String(b.reference || '').trim().slice(0, 120) || null;
      let amount = Number(b.amount_minor);
      if (!Number.isInteger(amount) || amount === 0) return res.status(400).json({ error: 'Give the amount in poisha.' });
      if (reason.length < 3) return res.status(400).json({ error: 'Give the reason.' });
      const e = await entry(req.params.id);
      if (e.environment !== 'live') return res.status(409).json({ error: 'Practice payments are not corrected.' });
      // Neither was ever counted towards a payout, so neither can take money off one.
      if (e.kind === 'test') return res.status(409).json({ error: 'Vesopa\'s test payments are never paid out, so they are not corrected.' });
      if (e.verification === 'held') return res.status(409).json({ error: 'This payment is held. Verify it first; until then it is not counted.' });
      if (refund) {
        if (!reference) return res.status(400).json({ error: 'Give BosheBoshe\'s refund reference.' });
        amount = -Math.abs(amount);
        const [[done]] = await pool.query(
          "SELECT COALESCE(SUM(gross_minor), 0) AS refunded FROM bo_bd_ledger WHERE ref_entry_id = ? AND kind = 'adjustment' AND gross_minor < 0", [e.id]);
        if (Math.abs(amount) + Math.abs(Number(done.refunded)) > Number(e.gross_minor)) {
          return res.status(400).json({ error: 'That is more than was paid.' });
        }
      }
      // A refund gives back the gross; the merchant's share goes back with it
      // in proportion (Vesopa's fee on the refunded part is returned too).
      const net = refund ? Math.round((amount * Number(e.net_minor)) / Number(e.gross_minor || 1)) : amount;
      const [r] = await pool.execute(INSERT_ENTRY, [
        e.office, `adj-${crypto.randomUUID()}`.slice(0, 64), e.tran_id, 'live', refund ? amount : 0, 0, refund ? amount - net : 0, net,
        e.method, 'admin', 0, Number(e.international) ? 1 : 0, e.issuer_country, 'adjustment', 'verified', refund ? 'refund' : 'adjustment',
        e.id, reason, reference, by(req)]);
      if (refund) {
        await markReceiptRefunded(pool, e, Math.abs(amount), reason).catch((err) => console.warn('[bd] receipt not marked refunded:', err.message));
      }
      await audit(pool, { office: e.office, actor: by(req), action: refund ? 'refund' : 'adjust', entryId: e.id, note: `${amount} poisha: ${reason}${reference ? ` (${reference})` : ''}` });
      res.status(201).json({ entry: numbers(await entry(r.insertId)) });
    } catch (err) { fail(res, err, next); }
  }
  router.post('/admin/bd/ledger/:id/adjust', admin, express.json(), (req, res, next) => adjust(req, res, next, { refund: false }));
  router.post('/admin/bd/ledger/:id/refund', admin, express.json(), (req, res, next) => adjust(req, res, next, { refund: true }));

  router.get('/admin/bd/balances', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const [rows] = await pool.query(
        `SELECT l.office, o.name AS venue, COUNT(*) AS payments, SUM(l.gross_minor) AS gross_minor,
                SUM(l.gateway_fee_minor) AS gateway_fee_minor, SUM(l.vesopa_fee_minor) AS vesopa_fee_minor, SUM(l.net_minor) AS owed_minor,
                SUM(CASE WHEN l.verification = 'held' THEN 1 ELSE 0 END) AS held
           FROM bo_bd_ledger l LEFT JOIN offices o ON o.contact_email = l.office COLLATE utf8mb4_general_ci
          WHERE l.payout_id IS NULL AND l.environment = 'live' AND l.kind IN ('sale', 'adjustment') GROUP BY l.office, o.name ORDER BY owed_minor DESC`);
      res.json({
        currency: 'BDT',
        balances: rows.map((r) => ({
          ...r,
          payments: Number(r.payments),
          gross_minor: Number(r.gross_minor),
          gateway_fee_minor: Number(r.gateway_fee_minor),
          vesopa_fee_minor: Number(r.vesopa_fee_minor),
          vesopa_margin_minor: Number(r.vesopa_fee_minor) - Number(r.gateway_fee_minor),
          owed_minor: Number(r.owed_minor),
          held: Number(r.held),
        })),
      });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/alerts', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const where = req.query.open ? 'WHERE resolved_at IS NULL' : '';
      const [rows] = await pool.query(`SELECT * FROM bo_bd_alerts ${where} ORDER BY created_at DESC LIMIT 500`);
      res.json({ alerts: rows });
    } catch (e) { fail(res, e, next); }
  });

  router.post('/admin/bd/alerts/:id/resolve', admin, express.json(), async (req, res, next) => {
    try {
      await ensure(pool);
      const [r] = await pool.execute('UPDATE bo_bd_alerts SET resolved_by = ?, resolved_at = NOW() WHERE id = ? AND resolved_at IS NULL', [by(req), Number(req.params.id)]);
      if (!r.affectedRows) return res.status(409).json({ error: 'That alert is already resolved.' });
      await audit(pool, { actor: by(req), action: 'alert_resolved', note: `alert ${Number(req.params.id)}: ${String((req.body || {}).note || '').slice(0, 200)}` });
      res.json({ ok: true });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/audit', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const args = [];
      let where = '';
      if (req.query.office) { where = 'WHERE office = ?'; args.push(String(req.query.office).toLowerCase()); }
      const [rows] = await pool.query(`SELECT * FROM bo_bd_audit ${where} ORDER BY created_at DESC LIMIT 1000`, args);
      res.json({ audit: rows });
    } catch (e) { fail(res, e, next); }
  });

  /** A payout batch now (the daily run makes them at 23:00 UK on its own). */
  router.post('/admin/bd/payouts', admin, express.json(), async (req, res, next) => {
    const office = String((req.body || {}).office || '').toLowerCase();
    if (!office) return res.status(400).json({ error: 'Say which venue to pay.' });
    try {
      const made = await createPayout(pool, office, { by: by(req) });
      if (!made) return res.status(409).json({ error: 'Nothing verified is owed to this venue.' });
      const row = await onboarding.rowFor(office);
      await audit(pool, { office, actor: by(req), action: 'payout', note: `payout ${made.id}: ${made.amount_minor} poisha` });
      res.status(201).json({ payout: made, payout_details: onboarding.openPayout(row) });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/payouts', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const args = [];
      let where = '1=1';
      if (req.query.office) { where += ' AND p.office = ?'; args.push(String(req.query.office).toLowerCase()); }
      if (req.query.status) { where += ' AND p.status = ?'; args.push(String(req.query.status)); }
      const [rows] = await pool.query(
        `SELECT p.*, o.name AS venue FROM bo_bd_payouts p LEFT JOIN offices o ON o.contact_email = p.office COLLATE utf8mb4_general_ci WHERE ${where} ORDER BY p.created_at DESC LIMIT 500`, args);
      res.json({ currency: 'BDT', payouts: rows });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/payout-runs', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const [rows] = await pool.query('SELECT * FROM bo_bd_payout_runs ORDER BY run_date DESC LIMIT 90');
      res.json({ runs: rows, payout_at: String(process.env.BD_PAYOUT_AT || '23:00'), time_zone: payoutZone() });
    } catch (e) { fail(res, e, next); }
  });

  /** One payout's account details, to send it (admin only). */
  router.get('/admin/bd/payouts/:id', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const [[p]] = await pool.query('SELECT * FROM bo_bd_payouts WHERE id = ?', [Number(req.params.id)]);
      if (!p) return res.status(404).json({ error: 'No such payout.' });
      const row = await onboarding.rowFor(p.office);
      res.json({ payout: p, payout_details: row ? onboarding.openPayout(row) : null });
    } catch (e) { fail(res, e, next); }
  });

  router.post('/admin/bd/payouts/:id/paid', admin, express.json(), async (req, res, next) => {
    try {
      await ensure(pool);
      const reference = String((req.body || {}).reference || '').trim().slice(0, 120);
      if (reference.length < 3) return res.status(400).json({ error: 'Give the bKash / bank transfer reference.' });
      const [r] = await pool.execute(
        "UPDATE bo_bd_payouts SET status = 'paid', reference = ?, paid_by = ?, paid_at = NOW() WHERE id = ? AND status = 'pending'",
        [reference, by(req), Number(req.params.id)]);
      if (!r.affectedRows) return res.status(409).json({ error: 'That payout is not waiting to be paid.' });
      const [[p]] = await pool.query('SELECT * FROM bo_bd_payouts WHERE id = ?', [Number(req.params.id)]);
      await audit(pool, { office: p && p.office, actor: by(req), action: 'payout_paid', note: `payout ${Number(req.params.id)}: ${reference}` });
      res.json({ payout: p });
    } catch (e) { fail(res, e, next); }
  });

  return router;
}

/**
 * The receipt Vesopa refunded shows as refunded on the venue's devices: a
 * till refund event, as the till itself would write (server.js /till/events).
 */
async function markReceiptRefunded(pool, e, amount, reason) {
  const [[qr]] = await pool.query('SELECT bill_ref FROM epos_qr_payments WHERE id = ?', [e.qr_id]);
  await pool.execute(
    `INSERT IGNORE INTO epos_till_events (id, office, kind, amount_minor, note, reason, staff_name, terminal, session_id, order_id, at)
     VALUES (?, ?, 'refund', ?, ?, ?, 'Vesopa', 'Vesopa', NULL, ?, NOW())`,
    [crypto.randomUUID(), e.office, amount, 'Refunded by Vesopa (QR Pay)', reason.slice(0, 120), (qr && qr.bill_ref) || null]);
}

module.exports = { callerLimit, dayBefore,
  bdMerchantRoutes,
  recordPayment,
  confirmByIpn,
  createPayout,
  tickPayouts,
  startPayoutClock,
  ensure,
  audit,
  alert,
  isBD,
  orderPaidOnline,
  classify,
  feeFor,
  clockIn,
  TEST_TERMINAL,
  PAID_ONLINE,
};
