/**
 * The new back office's Home (/v2/, owner 2026-12-10: "user ease of use home
 * page, show few cards first time", in the style of Square's Dashboard home).
 *
 *   GET /api/home/summary         -> { setup: [{key, done}], setup_done, setup_total,
 *                                      setup_dismissed, attention: [{kind, count, view}] }
 *   PUT /api/home/setup-dismiss   <- { dismissed: true|false }
 *
 * One call for the two cards Home draws itself: "Set up your venue" (six steps,
 * each worked out from what the venue already has) and "Needs your attention".
 * Counts only: no names, PINs or sales, so it is open to anyone signed in to
 * the venue (permission_gate.js has no rule for /home). Every query is tried on
 * its own and a missing table or column counts as "not yet", so a database
 * that has not had a migration still gets a Home.
 */
const express = require('express');
const { requireAuth } = require('./auth');

const isMissing = (e) => e && (e.code === 'ER_NO_SUCH_TABLE' || e.code === 'ER_BAD_FIELD_ERROR'
  || e.errno === 1146 || e.errno === 1054);

/** The six set-up steps, in the order a new venue does them. */
const STEPS = ['products', 'screens', 'staff', 'till', 'card', 'printing'];

let ensured = false;
async function ensureTable(pool) {
  if (ensured) return;
  await pool.query(`CREATE TABLE IF NOT EXISTS bo_home_prefs (
    office          VARCHAR(190) NOT NULL,
    person          VARCHAR(120) NOT NULL,
    setup_dismissed TINYINT      NOT NULL DEFAULT 0,
    updated_at      TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (office, person)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
  ensured = true;
}

function homeSummaryRoutes({ pool, secret }) {
  const router = express.Router();
  const auth = requireAuth(secret);

  async function officeOf(req) {
    if (req.user.officeId) {
      const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]);
      if (o) return o.contact_email;
    }
    return req.user.email;
  }
  const person = (req) => String(req.user.sub ?? req.user.id ?? req.user.email ?? '').slice(0, 120);

  /** One number, or 0 when the table or column is not there yet. */
  async function count(sql, args) {
    try {
      const [[row]] = await pool.query(sql, args);
      return Number(row && row.n) || 0;
    } catch (e) {
      if (isMissing(e)) return 0;
      throw e;
    }
  }

  router.get('/home/summary', auth, async (req, res, next) => {
    try {
      const office = await officeOf(req);
      const [products, screens, staff, tills, card, printing, stock, offline, dismissed] = await Promise.all([
        count('SELECT COUNT(*) AS n FROM bo_products WHERE email = ?', [office]),
        count('SELECT COUNT(*) AS n FROM epos_screens WHERE office = ?', [office]),
        count('SELECT COUNT(*) AS n FROM bo_clarks WHERE email = ?', [office]),
        count(`SELECT COUNT(*) AS n FROM bo_terminals WHERE office = ? AND revoked_at IS NULL`, [office]),
        // Card payments are set up once a card payment has gone through.
        // (EXISTS, not COUNT: a busy venue has years of payments.)
        count(`SELECT EXISTS (SELECT 1 FROM epos_payments p JOIN epos_orders o ON o.id = p.order_id
                WHERE o.email = ? AND LOWER(p.method) LIKE '%card%') AS n`, [office]),
        count('SELECT COUNT(*) AS n FROM epos_till_settings WHERE office = ?', [office]),
        (async () => {
          try {
            const [[r]] = await pool.query(
              `SELECT SUM(CASE WHEN stock_quantity IS NOT NULL AND stock_quantity <= 0 THEN 1 ELSE 0 END) AS out_of_stock,
                      SUM(CASE WHEN stock_quantity IS NOT NULL AND low_stock_at IS NOT NULL
                               AND stock_quantity > 0 AND stock_quantity <= low_stock_at THEN 1 ELSE 0 END) AS low_stock
                 FROM bo_products WHERE email = ?`, [office]);
            return { out: Number(r && r.out_of_stock) || 0, low: Number(r && r.low_stock) || 0 };
          } catch (e) {
            if (isMissing(e)) return { out: 0, low: 0 };
            throw e;
          }
        })(),
        // A till used in the last three days that has not checked in for three
        // minutes (devices.js: "stale") is one somebody will miss.
        count(`SELECT COUNT(*) AS n FROM bo_devices
                WHERE office = ? AND kind = 'till'
                  AND last_seen_at > NOW() - INTERVAL 3 DAY
                  AND (online = 0 OR TIMESTAMPDIFF(SECOND, last_seen_at, NOW()) > 180)`, [office]),
        (async () => {
          try {
            await ensureTable(pool);
            const [[r]] = await pool.query(
              'SELECT setup_dismissed FROM bo_home_prefs WHERE office = ? AND person = ?', [office, person(req)]);
            return Boolean(r && Number(r.setup_dismissed));
          } catch (e) {
            if (isMissing(e)) return false;
            throw e;
          }
        })(),
      ]);

      const done = { products, screens, staff, till: tills, card, printing };
      const setup = STEPS.map((key) => ({ key, done: done[key] > 0 }));
      const attention = [];
      if (stock.out) attention.push({ kind: 'out_of_stock', count: stock.out, view: 'stock' });
      if (stock.low) attention.push({ kind: 'low_stock', count: stock.low, view: 'stock' });
      if (offline) attention.push({ kind: 'tills_offline', count: offline, view: 'devices' });

      res.json({
        setup,
        setup_done: setup.filter((s) => s.done).length,
        setup_total: setup.length,
        setup_dismissed: dismissed,
        attention,
      });
    } catch (e) {
      next(e);
    }
  });

  router.put('/home/setup-dismiss', auth, express.json(), async (req, res, next) => {
    try {
      const office = await officeOf(req);
      const value = req.body && req.body.dismissed === false ? 0 : 1;
      await ensureTable(pool);
      await pool.execute(
        `INSERT INTO bo_home_prefs (office, person, setup_dismissed) VALUES (?, ?, ?)
         ON DUPLICATE KEY UPDATE setup_dismissed = VALUES(setup_dismissed)`,
        [office, person(req), value]);
      res.json({ ok: true, setup_dismissed: Boolean(value) });
    } catch (e) {
      next(e);
    }
  });

  return router;
}

module.exports = { homeSummaryRoutes, STEPS };
