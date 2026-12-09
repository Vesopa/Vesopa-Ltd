/**
 * Bangladesh merchants on Vesopa Go (owner, 2026-12-09): Vesopa's admin
 * approves each venue, and because customers' QR payments go into Vesopa's
 * single BosheBoshe account, this keeps the ledger of what Vesopa owes each
 * venue and the payouts that settle it.
 *
 * For admin.vesopa.com and the new back office (backoffice.vesopa.com, built
 * separately): platform admin only, by session or ADMIN_SERVICE_KEY, under
 * /api/admin like every admin route. The contract is in
 * docs/API-bd-merchants.md.
 *
 *   GET  /api/admin/bd/merchants[?status=pending]   sign-ups and their state
 *   GET  /api/admin/bd/merchants/:office            one, with payout details
 *   POST /api/admin/bd/merchants/:office/approve    { note? }
 *   POST /api/admin/bd/merchants/:office/reject     { note }
 *   GET  /api/admin/bd/ledger[?office=&unpaid=1]    settled QR payments
 *   GET  /api/admin/bd/balances                     what is owed, per venue
 *   POST /api/admin/bd/payouts                      { office } -> a batch of everything unpaid
 *   GET  /api/admin/bd/payouts[?office=]
 *   POST /api/admin/bd/payouts/:id/paid             { reference }
 *
 * Fees: BosheBoshe's own fee is what its IPN says (amount - store_amount).
 * Vesopa's fee is BD_VESOPA_FEE_BPS in basis points (0 until the owner sets
 * it). Everything is in poisha (BDT minor units).
 */
'use strict';

const express = require('express');
const { requireAuth } = require('./auth');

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
  })().catch((e) => { ready = null; throw e; });
  return ready;
}

const feeBps = () => Math.max(0, Math.min(2000, Number(process.env.BD_VESOPA_FEE_BPS) || 0));

/**
 * One settled QR payment into the ledger (qr_pay.js calls this once, after
 * its conditional update). Practice payments are recorded too, marked
 * 'sandbox', but never paid out.
 */
async function recordPayment(pool, row, { tranId, source, raw = {} } = {}) {
  await ensure(pool);
  const gross = Number(row.amount_minor);
  const store = raw.store_amount !== undefined ? Math.round(Number(raw.store_amount) * 100) : null;
  const gatewayFee = Number.isFinite(store) && store !== null && store <= gross ? gross - store : 0;
  const vesopaFee = Math.round((gross * feeBps()) / 10000);
  const net = Math.max(0, gross - gatewayFee - vesopaFee);
  await pool.execute(
    `INSERT IGNORE INTO bo_bd_ledger (office, qr_id, tran_id, environment, gross_minor, gateway_fee_minor, vesopa_fee_minor, net_minor, method, source)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    [row.office, row.id, tranId || row.intent_id || null, row.environment || 'live', gross, gatewayFee, vesopaFee, net,
      row.method || null, source || null]);
}

function requireAdmin(req, res, next) {
  if (!req.user || req.user.role !== 'admin') return res.status(403).json({ error: 'Administrator access only' });
  next();
}

/**
 * @param o.pool
 * @param o.secret
 * @param o.onboarding  go_onboarding's router (decide, listBD, rowFor, openPayout)
 */
function bdMerchantRoutes({ pool, secret, onboarding, regions }) {
  const router = express.Router();
  regions = regions || require('./region').regionStore(pool);
  const admin = [requireAuth(secret), requireAdmin];
  const by = (req) => String((req.user && req.user.email) || 'admin').slice(0, 190);
  const fail = (res, e, next) => (e && e.status ? res.status(e.status).json({ error: e.message }) : next(e));

  /**
   * The signed-in venue's country, currency and payment options, so the back
   * office shows a Bangladesh venue its own dashboard: QR Pay through
   * BosheBoshe only, no Stripe, Tap to Pay, Dojo or Teya.
   */
  router.get('/venue/region', requireAuth(secret), async (req, res, next) => {
    try {
      let office = String(req.query.office || '').toLowerCase();
      if (req.user.role !== 'admin' || !office) {
        const [[o]] = req.user.officeId
          ? await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId])
          : [[null]];
        office = String((o && o.contact_email) || req.user.email || '').toLowerCase();
      }
      const region = await regions.regionFor(office);
      const bd = region.country === 'BD';
      const row = bd ? await onboarding.rowFor(office).catch(() => null) : null;
      res.json({
        office,
        ...region,
        payments: bd
          ? { qr: 'bosheboshe', cards: false, tap_to_pay: false, card_machine: false, approval: (row && row.approval_status) || 'not_started' }
          : { qr: 'dojo', cards: true, tap_to_pay: true, card_machine: true },
      });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/merchants', admin, async (req, res, next) => {
    try { res.json({ merchants: await onboarding.listBD({ status: req.query.status || null }) }); } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/merchants/:office', admin, async (req, res, next) => {
    try {
      const office = String(req.params.office).toLowerCase();
      const row = await onboarding.rowFor(office);
      if (!row || row.country !== 'BD') return res.status(404).json({ error: 'No Bangladesh sign-up for that venue.' });
      const list = await onboarding.listBD({});
      res.json({
        merchant: list.find((m) => m.office === office) || null,
        // Shown only to Vesopa's admin, to pay the venue: never to the app.
        payout_details: onboarding.openPayout(row),
        status: await onboarding.status(office),
      });
    } catch (e) { fail(res, e, next); }
  });

  for (const action of ['approve', 'reject']) {
    router.post(`/admin/bd/merchants/:office/${action}`, admin, express.json(), async (req, res, next) => {
      try {
        const note = String((req.body || {}).note || '').trim();
        if (action === 'reject' && note.length < 3) return res.status(400).json({ error: 'Say what the venue needs to change.' });
        res.json(await onboarding.decide(String(req.params.office).toLowerCase(), { approve: action === 'approve', note, by: by(req) }));
      } catch (e) { fail(res, e, next); }
    });
  }

  router.get('/admin/bd/ledger', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const args = [];
      let where = '1=1';
      if (req.query.office) { where += ' AND office = ?'; args.push(String(req.query.office).toLowerCase()); }
      if (req.query.unpaid) where += " AND payout_id IS NULL AND environment = 'live'";
      const [rows] = await pool.query(`SELECT * FROM bo_bd_ledger WHERE ${where} ORDER BY created_at DESC LIMIT 1000`, args);
      res.json({ currency: 'BDT', entries: rows });
    } catch (e) { fail(res, e, next); }
  });

  router.get('/admin/bd/balances', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const [rows] = await pool.query(
        `SELECT l.office, o.name AS venue, COUNT(*) AS payments, SUM(l.gross_minor) AS gross_minor,
                SUM(l.gateway_fee_minor) AS gateway_fee_minor, SUM(l.vesopa_fee_minor) AS vesopa_fee_minor, SUM(l.net_minor) AS owed_minor
           FROM bo_bd_ledger l LEFT JOIN offices o ON o.contact_email = l.office
          WHERE l.payout_id IS NULL AND l.environment = 'live' GROUP BY l.office, o.name ORDER BY owed_minor DESC`);
      res.json({ currency: 'BDT', balances: rows.map((r) => ({ ...r, payments: Number(r.payments), gross_minor: Number(r.gross_minor), gateway_fee_minor: Number(r.gateway_fee_minor), vesopa_fee_minor: Number(r.vesopa_fee_minor), owed_minor: Number(r.owed_minor) })) });
    } catch (e) { fail(res, e, next); }
  });

  /** A payout batch: every unpaid live entry for the venue, claimed in one transaction. */
  router.post('/admin/bd/payouts', admin, express.json(), async (req, res, next) => {
    const office = String((req.body || {}).office || '').toLowerCase();
    if (!office) return res.status(400).json({ error: 'Say which venue to pay.' });
    let conn;
    try {
      await ensure(pool);
      const row = await onboarding.rowFor(office);
      if (!row || row.approval_status !== 'approved') return res.status(409).json({ error: 'Only an approved venue can be paid.' });
      conn = await pool.getConnection();
      await conn.beginTransaction();
      const [[sum]] = await conn.query(
        "SELECT COUNT(*) AS n, COALESCE(SUM(net_minor), 0) AS total FROM bo_bd_ledger WHERE office = ? AND payout_id IS NULL AND environment = 'live' FOR UPDATE",
        [office]);
      if (!Number(sum.n)) { await conn.rollback(); return res.status(409).json({ error: 'Nothing is owed to this venue.' }); }
      const [p] = await conn.execute(
        'INSERT INTO bo_bd_payouts (office, amount_minor, payments, method, payout_hint, created_by) VALUES (?, ?, ?, ?, ?, ?)',
        [office, Number(sum.total), Number(sum.n), row.payout_method, row.payout_hint, by(req)]);
      await conn.execute(
        "UPDATE bo_bd_ledger SET payout_id = ? WHERE office = ? AND payout_id IS NULL AND environment = 'live'", [p.insertId, office]);
      await conn.commit();
      const [[made]] = await pool.query('SELECT * FROM bo_bd_payouts WHERE id = ?', [p.insertId]);
      res.status(201).json({ payout: made, payout_details: onboarding.openPayout(row) });
    } catch (e) {
      if (conn) await conn.rollback().catch(() => {});
      fail(res, e, next);
    } finally {
      if (conn) conn.release();
    }
  });

  router.get('/admin/bd/payouts', admin, async (req, res, next) => {
    try {
      await ensure(pool);
      const args = [];
      let where = '1=1';
      if (req.query.office) { where += ' AND office = ?'; args.push(String(req.query.office).toLowerCase()); }
      const [rows] = await pool.query(`SELECT * FROM bo_bd_payouts WHERE ${where} ORDER BY created_at DESC LIMIT 500`, args);
      res.json({ currency: 'BDT', payouts: rows });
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
      res.json({ payout: p });
    } catch (e) { fail(res, e, next); }
  });

  return router;
}

module.exports = { bdMerchantRoutes, recordPayment, ensure };
