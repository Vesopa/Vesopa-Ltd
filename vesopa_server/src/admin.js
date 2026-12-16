const express = require('express');
const { setAllowed, moduleCharges } = require('./modules');
const bcrypt = require('bcryptjs');
const { requireAuth } = require('./auth');
const { grantVenueApps } = require('./venue_provision');

/** Platform admin only. An office user hitting these must be refused. */
function requireAdmin(req, res, next) {
  if (req.user?.role !== 'admin') {
    return res.status(403).json({ error: 'Administrator access only' });
  }
  next();
}

/**
 * Platform administration: the offices (tenants), their status, and their
 * recurring charges.
 */
/**
 * Raise one subscription invoice: the subscription's own amount plus what its
 * allowed modules add. The module part is also stored on its own, with a line
 * saying what it is made of, so a bill that grew can be explained. Falls back
 * to the plain insert on a database without the module columns yet.
 */
async function raiseInvoice(conn, subscriptionId, officeId, base, dueSql, dueValue, extra) {
  const total = Number(base || 0) + Number(extra.total || 0);
  const dueParams = dueSql === '?' ? [dueValue] : [];
  try {
    await conn.execute(
      `INSERT INTO subscription_invoices
         (subscription_id, office_id, amount_minor, modules_minor, modules_detail, due_on, status)
       VALUES (?, ?, ?, ?, ?, ${dueSql}, 'due')`,
      [subscriptionId, officeId, total, extra.total || 0, extra.detail, ...dueParams]
    );
  } catch (e) {
    if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
    await conn.execute(
      `INSERT INTO subscription_invoices
         (subscription_id, office_id, amount_minor, due_on, status)
       VALUES (?, ?, ?, ${dueSql}, 'due')`,
      [subscriptionId, officeId, Number(base || 0), ...dueParams]
    );
  }
}

function adminRoutes({ pool, broadcast, secret }) {
  const router = express.Router();
  const auth = requireAuth(secret);

  router.use(auth, requireAdmin);

  // ---- Offices ------------------------------------------------------------

  router.get('/offices', async (_req, res, next) => {
    // Till licences (schema_till_licences.sql): the limit, and how many tills
    // are signed in now. Collated explicitly because offices.contact_email took
    // the server's default collation and bo_till_seats.office did not -- the
    // "Illegal mix of collations" that only ever happens on live. Tried first and
    // fallen back from, so the office list never breaks over a migration.
    const LICENCES = `o.till_licences,
                (SELECT COUNT(*) FROM bo_till_seats t
                  WHERE t.office = o.contact_email COLLATE utf8mb4_general_ci
                    AND t.released_at IS NULL) AS tills_in_use,`;
    // A practice venue is an office row, so it would otherwise appear here as a
    // venue to bill, pause and count licences for. It is none of those things.
    const NOT_DEMO = 'WHERE o.demo_of IS NULL';
    const select = (licences, where) => `
        SELECT o.id, o.name, o.contact_email, o.status, o.plan, ${licences}
                o.created_at, o.paused_at, o.pause_reason,
                s.id            AS subscription_id,
                s.amount_minor,
                s.interval_unit,
                s.next_due_on,
                s.status        AS subscription_status,
                (SELECT COUNT(*) FROM backoffice_users u
                  WHERE u.office_id = o.id)             AS user_count,
                (SELECT COUNT(*) FROM subscription_invoices i
                  WHERE i.office_id = o.id AND i.status = 'overdue') AS overdue_count
         FROM offices o
         LEFT JOIN subscriptions s
           ON s.office_id = o.id AND s.status = 'active'
         ${where}
         ORDER BY o.name`;
    // Each step down drops one column this release added, rather than failing,
    // so the admin page still works against a database mid-migration. Dropping
    // the demo filter last and on its own: a server without the column has no
    // practice venues to hide.
    const attempts = [
      select(LICENCES, NOT_DEMO),
      select(LICENCES, ''),
      select('', NOT_DEMO),
      select('', ''),
    ];
    try {
      let rows;
      for (let i = 0; i < attempts.length; i += 1) {
        try {
          [rows] = await pool.query(attempts[i]);
          break;
        } catch (e) {
          const soft = e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE';
          if (!soft || i === attempts.length - 1) throw e;
        }
      }
      res.json(rows);
    } catch (e) {
      next(e);
    }
  });

  /**
   * How many tills this office may have signed in at once. Null (a blank box)
   * is no limit. Lowering it below the tills already in never signs one out:
   * the next sign-in is refused until the venue is back under.
   */
  router.put('/offices/:id/licences', async (req, res, next) => {
    try {
      const raw = (req.body || {}).till_licences;
      let value = null;
      if (raw !== null && raw !== undefined && String(raw).trim() !== '') {
        value = Number(raw);
        if (!Number.isInteger(value) || value < 0 || value > 999) {
          return res.status(400).json({ error: 'Till licences must be a whole number from 0 to 999, or blank for no limit.' });
        }
      }
      const [r] = await pool.execute(
        'UPDATE offices SET till_licences = ? WHERE id = ?',
        [value, req.params.id]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'No such office.' });
      broadcast({ type: 'offices.updated' });
      res.json({ ok: true, till_licences: value });
    } catch (e) {
      next(e);
    }
  });

  /** Create an office, its first user, and optionally its recurring charge. */
  router.post('/offices', async (req, res, next) => {
    const { name, contact_email, plan, password, amount_minor, interval_unit, modules } =
      req.body || {};

    if (!name || !contact_email || !password) {
      return res
        .status(400)
        .json({ error: 'Name, contact email and a password are required' });
    }

    const conn = await pool.getConnection();
    try {
      await conn.beginTransaction();

      const [office] = await conn.execute(
        `INSERT INTO offices (name, contact_email, plan, status)
         VALUES (?, ?, ?, 'active')`,
        [name, contact_email, plan ?? null]
      );
      const officeId = office.insertId;

      // The office's first sign-in. Hashed from the outset — no new account
      // ever gets a plaintext password.
      const hash = await bcrypt.hash(password, 12);
      await conn.execute(
        `INSERT INTO backoffice_users
           (email, password, name, company, approved, role, office_id)
         VALUES (?, ?, ?, ?, 'Y', 'office', ?)`,
        [contact_email, hash, name, name, officeId]
      );

      // Modules ticked on the New office form (src/modules.js). Allowed and
      // switched on together, so the venue starts with what it was sold.
      if (Array.isArray(modules) && modules.length) {
        try {
          await setAllowed(
            conn,
            officeId,
            Object.fromEntries(modules.map((key) => [String(key), { allowed: true }])),
            req.user.email
          );
        } catch (e) {
          // A database without schema_venue_modules.sql yet: the office is
          // still created, and the modules can be allowed once it has run.
          if (e.code !== 'ER_NO_SUCH_TABLE') throw e;
        }
      }

      if (amount_minor > 0) {
        const [sub] = await conn.execute(
          `INSERT INTO subscriptions
             (office_id, amount_minor, interval_unit, next_due_on, status)
           VALUES (?, ?, ?, CURDATE(), 'active')`,
          [officeId, amount_minor, interval_unit || 'month']
        );
        // Raise the first invoice immediately, so the charge exists rather than
        // only appearing when some future job runs. Modules ticked above are
        // on it from the start.
        const extra = await moduleCharges(conn, officeId, interval_unit || 'month');
        await raiseInvoice(conn, sub.insertId, officeId, amount_minor, 'CURDATE()', null, extra);
      }

      await conn.commit();
      broadcast({ type: 'offices.updated' });

      // Let the owner in on auth.vesopa.com straight away (owner, 2026-12-16).
      // Every venue app there lets anyone sign in except the back office, which
      // needs this grant; without it a new venue's till worked and its back
      // office said "not given access". The same grant Go registration and
      // website trials make (venue_provision.js). The office stands either
      // way: a failure is reported so the admin can press Let in on
      // admin.vesopa.com, never a reason to undo the office.
      const access = await grantVenueApps(contact_email, {
        actor: `back office New office by ${req.user?.email || 'admin'}`,
      });
      res.status(201).json({ id: officeId, access: { ok: access.ok, message: access.message } });
    } catch (e) {
      await conn.rollback();
      if (e.code === 'ER_DUP_ENTRY') {
        return res
          .status(409)
          .json({ error: 'An office already exists for that email' });
      }
      next(e);
    } finally {
      conn.release();
    }
  });

  /**
   * Pause or resume an office.
   *
   * A paused office cannot sign into the back office AND its tills are refused
   * by the API — see requireActiveOffice. Pausing that only locked the browser
   * would let a non-paying customer keep trading.
   */
  router.post('/offices/:id/status', async (req, res, next) => {
    const { status, reason } = req.body || {};
    if (!['active', 'paused', 'archived'].includes(status)) {
      return res.status(400).json({ error: 'Unknown status' });
    }

    try {
      await pool.execute(
        `UPDATE offices
         SET status = ?,
             paused_at    = IF(? = 'paused', NOW(), NULL),
             pause_reason = IF(? = 'paused', ?, NULL)
         WHERE id = ?`,
        [status, status, status, reason ?? null, req.params.id]
      );

      // Tills poll this too, so a pause takes effect without waiting for a
      // restart.
      broadcast({ type: 'office.status', officeId: Number(req.params.id), status });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ---- More than one site under one login (src/sites.js) -------------------

  /**
   * Who manages this site: its own users (home) and the logins linked to it
   * from another office. Only the links can be removed here -- a home user
   * belongs to the office and is managed under Users.
   */
  router.get('/offices/:id/managers', async (req, res, next) => {
    try {
      const officeId = Number(req.params.id);
      const [home] = await pool.query(
        `SELECT id AS user_id, email, name, 1 AS home
           FROM backoffice_users WHERE office_id = ? ORDER BY name`,
        [officeId]
      );
      let linked = [];
      try {
        [linked] = await pool.query(
          `SELECT u.id AS user_id, u.email, u.name, 0 AS home, o.name AS home_office
             FROM bo_user_sites s
             JOIN backoffice_users u ON u.id = s.user_id
             LEFT JOIN offices o ON o.id = u.office_id
            WHERE s.office_id = ? ORDER BY u.name`,
          [officeId]
        );
      } catch (e) {
        if (e.code !== 'ER_NO_SUCH_TABLE') throw e;
      }
      res.json([...home, ...linked].map((r) => ({ ...r, home: Number(r.home) === 1 })));
    } catch (e) {
      next(e);
    }
  });

  /** Let an existing back-office login manage this site too, by its email. */
  router.post('/offices/:id/managers', async (req, res, next) => {
    try {
      const officeId = Number(req.params.id);
      const email = String((req.body || {}).email || '').trim().toLowerCase();
      if (!email) return res.status(400).json({ error: 'Which login? Give its email address.' });
      const [[office]] = await pool.query('SELECT id FROM offices WHERE id = ?', [officeId]);
      if (!office) return res.status(404).json({ error: 'No such office.' });
      const [[user]] = await pool.query(
        'SELECT id, office_id, name FROM backoffice_users WHERE LOWER(email) = ?',
        [email]
      );
      if (!user) {
        return res.status(404).json({
          error: 'No back-office login has that email. Create it under its own office first.',
        });
      }
      if (Number(user.office_id) === officeId) {
        return res.status(409).json({ error: `${user.name} already belongs to this site.` });
      }
      await pool.execute(
        'INSERT IGNORE INTO bo_user_sites (user_id, office_id, added_by) VALUES (?, ?, ?)',
        [user.id, officeId, req.user.email]
      );
      res.status(201).json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /** Stop a linked login managing this site. Its home office is untouched. */
  router.delete('/offices/:id/managers/:userId', async (req, res, next) => {
    try {
      const [r] = await pool.execute(
        'DELETE FROM bo_user_sites WHERE office_id = ? AND user_id = ?',
        [Number(req.params.id), Number(req.params.userId)]
      );
      if (!r.affectedRows) return res.status(404).json({ error: 'That login is not linked here.' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ---- Billing ------------------------------------------------------------

  router.get('/offices/:id/invoices', async (req, res, next) => {
    try {
      const [rows] = await pool.query(
        `SELECT id, amount_minor, due_on, paid_at, status
         FROM subscription_invoices
         WHERE office_id = ?
         ORDER BY due_on DESC`,
        [req.params.id]
      );
      res.json(rows);
    } catch (e) {
      next(e);
    }
  });

  /** Set or change an office's recurring charge. */
  router.put('/offices/:id/subscription', async (req, res, next) => {
    const { amount_minor, interval_unit, next_due_on } = req.body || {};
    try {
      const [existing] = await pool.query(
        `SELECT id FROM subscriptions WHERE office_id = ? AND status = 'active'`,
        [req.params.id]
      );

      if (existing.length > 0) {
        await pool.execute(
          `UPDATE subscriptions
           SET amount_minor = ?, interval_unit = ?, next_due_on = ?
           WHERE id = ?`,
          [
            amount_minor,
            interval_unit || 'month',
            next_due_on,
            existing[0].id,
          ]
        );
      } else {
        await pool.execute(
          `INSERT INTO subscriptions
             (office_id, amount_minor, interval_unit, next_due_on, status)
           VALUES (?, ?, ?, ?, 'active')`,
          [req.params.id, amount_minor, interval_unit || 'month', next_due_on]
        );
      }

      broadcast({ type: 'offices.updated' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /** Mark an invoice settled and roll the subscription to the next period. */
  router.post('/invoices/:id/paid', async (req, res, next) => {
    const conn = await pool.getConnection();
    try {
      await conn.beginTransaction();

      const [[invoice]] = await conn.query(
        'SELECT * FROM subscription_invoices WHERE id = ?',
        [req.params.id]
      );
      if (!invoice) {
        await conn.rollback();
        return res.status(404).json({ error: 'No such invoice' });
      }

      await conn.execute(
        `UPDATE subscription_invoices
         SET status = 'paid', paid_at = NOW() WHERE id = ?`,
        [req.params.id]
      );

      // Advance the schedule and raise the next charge, so billing keeps
      // running without anyone having to remember to do it.
      const [[sub]] = await conn.query(
        'SELECT * FROM subscriptions WHERE id = ?',
        [invoice.subscription_id]
      );
      if (sub && sub.status === 'active') {
        const unit = sub.interval_unit === 'year' ? 'YEAR' : 'MONTH';
        await conn.execute(
          `UPDATE subscriptions
           SET next_due_on = DATE_ADD(next_due_on, INTERVAL 1 ${unit})
           WHERE id = ?`,
          [sub.id]
        );
        const [[next]] = await conn.query(
          'SELECT next_due_on FROM subscriptions WHERE id = ?',
          [sub.id]
        );
        // Every module the venue is allowed is charged on top, at today's
        // prices, so a module allowed mid-period is on the next bill.
        const extra = await moduleCharges(conn, sub.office_id, sub.interval_unit);
        await raiseInvoice(conn, sub.id, sub.office_id, sub.amount_minor, '?', next.next_due_on, extra);
      }

      await conn.commit();
      broadcast({ type: 'offices.updated' });
      res.json({ ok: true });
    } catch (e) {
      await conn.rollback();
      next(e);
    } finally {
      conn.release();
    }
  });

  /** Flag everything past its due date. */
  router.post('/invoices/sweep-overdue', async (_req, res, next) => {
    try {
      const [r] = await pool.execute(
        `UPDATE subscription_invoices
         SET status = 'overdue'
         WHERE status = 'due' AND due_on < CURDATE()`
      );
      broadcast({ type: 'offices.updated' });
      res.json({ marked_overdue: r.affectedRows });
    } catch (e) {
      next(e);
    }
  });

  // ---- Backups (src/venue_backup.js) ----------------------------------------
  //
  // Every venue's data, every night, kept venue by venue. Platform admin only
  // (router.use above), and files are only ever named from the manifests.

  const backups = require('./venue_backup');
  let backupRunning = null;

  async function officeOf(id) {
    const [[o]] = await pool.query('SELECT id, name, contact_email AS email FROM offices WHERE id = ?', [Number(id)]);
    return o || null;
  }

  router.get('/backups', async (_req, res, next) => {
    try {
      const venues = await backups.activeVenues(pool);
      res.json({
        running: !!backupRunning,
        last_run: backups.lastRun(),
        venues: venues.map((v) => {
          const list = backups.listVenue(v);
          return {
            id: v.id, name: v.name, email: v.email, count: list.length,
            latest: list[0] ? { file: list[0].file, taken_at: list[0].taken_at, rows: list[0].rows, bytes: list[0].bytes, reason: list[0].reason } : null,
          };
        }),
        full: backups.listFull().slice(0, 30),
      });
    } catch (e) { next(e); }
  });

  /** Run the nightly backup now (full database and every venue). */
  router.post('/backups/run', async (_req, res) => {
    if (!backupRunning) {
      backupRunning = backups.backupAll(pool).finally(() => { backupRunning = null; });
    }
    res.status(202).json({ ok: true, message: 'Backing up every venue now. This page updates when it is done.' });
  });

  router.get('/backups/full/:file', async (req, res, next) => {
    try {
      const file = backups.fullFile(req.params.file);
      if (!file) return res.status(404).json({ error: 'No such backup.' });
      res.download(file, req.params.file);
    } catch (e) { next(e); }
  });

  router.get('/offices/:id/backups', async (req, res, next) => {
    try {
      const o = await officeOf(req.params.id);
      if (!o) return res.status(404).json({ error: 'No such office.' });
      res.json({ venue: o, backups: backups.listVenue(o) });
    } catch (e) { next(e); }
  });

  router.post('/offices/:id/backups', async (req, res, next) => {
    try {
      const o = await officeOf(req.params.id);
      if (!o) return res.status(404).json({ error: 'No such office.' });
      const m = await backups.backupVenue(pool, o, { reason: 'manual', by: req.user.email || null });
      res.json({ ok: true, backup: m, message: `Backed up ${m.rows} rows of ${o.name}.` });
    } catch (e) {
      console.error('[backup] manual backup failed:', e.message);
      res.status(500).json({ error: 'The backup did not complete: ' + String(e.message).slice(0, 200) });
    }
  });

  router.get('/offices/:id/backups/:file', async (req, res, next) => {
    try {
      const o = await officeOf(req.params.id);
      const file = o && backups.venueFile(o, req.params.file);
      if (!file) return res.status(404).json({ error: 'No such backup.' });
      res.download(file, `${o.name.replace(/[^A-Za-z0-9]+/g, '-')}-${req.params.file}`);
    } catch (e) { next(e); }
  });

  return router;
}

module.exports = { adminRoutes, requireAdmin };
