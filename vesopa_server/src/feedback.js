/**
 * Feedback on the new back office (/v2/, 2026-12-09).
 *
 * The owner: "feedback after using the services in the new back office".
 * The /v2/ shell (public/v2.js) asks once, after someone has used a page
 * (saved something there, or spent two minutes on it), and always offers a
 * Feedback button. Read by Vesopa in the back office (Administration >
 * Feedback) and on admin.vesopa.com, through the service key.
 *
 *   POST /api/feedback          <- { view, rating (1-5, optional), comment, shell, trigger }
 *   GET  /api/admin/feedback    -> { rows, pages } (platform admin, newest first)
 *   GET  /api/admin/feedback.csv
 *
 * A rating or a comment is required; both are kept short. Nothing here is
 * shown to other venues.
 */
const express = require('express');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');
const { requireAuth } = require('./auth');

const clamp = (v, n) => {
  const s = String(v ?? '').trim();
  return s ? s.slice(0, n) : null;
};

let ensured = false;
async function ensureTable(pool) {
  if (ensured) return;
  await pool.query(`CREATE TABLE IF NOT EXISTS bo_feedback (
    id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    office      VARCHAR(190) NULL,
    office_name VARCHAR(190) NULL,
    person      VARCHAR(190) NULL,
    shell       VARCHAR(16)  NOT NULL DEFAULT 'v2',
    view        VARCHAR(64)  NULL,
    trigger_by  VARCHAR(16)  NULL,
    rating      TINYINT      NULL,
    comment     TEXT         NULL,
    user_agent  VARCHAR(255) NULL,
    created_at  TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY by_time (created_at),
    KEY by_view (view)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
  ensured = true;
}

function csvCell(v) {
  const s = v == null ? '' : String(v);
  // A leading = + - @ (or a tab or return before one) would run as a formula in a spreadsheet.
  const safe = /^[=+\-@\t\r]/.test(s) ? `'${s}` : s;
  return /[",\n\r]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe;
}

function feedbackRoutes({ pool, secret }) {
  const router = express.Router();
  const auth = requireAuth(secret);
  const admin = (req, res, next) => (req.user?.role === 'admin'
    ? next()
    : res.status(403).json({ error: 'Administrator access only' }));
  const limit = rateLimit({
    windowMs: 60 * 60 * 1000,
    limit: 30,
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    keyGenerator: (req) => {
      const a = String(req.headers.authorization || '');
      return a ? `t:${a.slice(-48)}` : `ip:${ipKeyGenerator(req.ip || '')}`;
    },
  });

  router.post('/feedback', limit, auth, express.json({ limit: '16kb' }), async (req, res, next) => {
    try {
      const b = req.body || {};
      const rating = Number.isInteger(b.rating) && b.rating >= 1 && b.rating <= 5 ? b.rating : null;
      const comment = clamp(b.comment, 2000);
      if (!rating && !comment) return res.status(400).json({ error: 'Give a rating or a comment.' });
      const view = clamp(b.view, 64);
      if (view && !/^[a-z0-9_-]+$/i.test(view)) return res.status(400).json({ error: 'Unknown page' });
      await ensureTable(pool);
      let office = null;
      let officeName = null;
      if (req.user.officeId) {
        const [[o]] = await pool.query('SELECT contact_email, name FROM offices WHERE id = ?', [req.user.officeId]);
        if (o) { office = o.contact_email; officeName = o.name; }
      }
      await pool.query(
        `INSERT INTO bo_feedback (office, office_name, person, shell, view, trigger_by, rating, comment, user_agent)
         VALUES (?,?,?,?,?,?,?,?,?)`,
        [office, officeName, clamp(req.user.email, 190), b.shell === 'classic' ? 'classic' : 'v2', view,
          ['button', 'saved', 'time'].includes(b.trigger) ? b.trigger : null, rating, comment,
          clamp(req.headers['user-agent'], 255)]
      );
      res.status(201).json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  async function list(req) {
    await ensureTable(pool);
    const where = [];
    const args = [];
    if (req.query.office) { where.push('office = ?'); args.push(String(req.query.office)); }
    if (req.query.view) { where.push('view = ?'); args.push(String(req.query.view)); }
    const w = where.length ? `WHERE ${where.join(' AND ')}` : '';
    const [rows] = await pool.query(
      `SELECT id, office, office_name, person, shell, view, trigger_by, rating, comment, created_at
         FROM bo_feedback ${w} ORDER BY id DESC LIMIT 1000`, args);
    const [pages] = await pool.query(
      `SELECT view, COUNT(*) AS answers, ROUND(AVG(rating), 2) AS average, SUM(comment IS NOT NULL) AS comments
         FROM bo_feedback ${w} GROUP BY view ORDER BY answers DESC`, args);
    return { rows, pages };
  }

  router.get('/admin/feedback', auth, admin, async (req, res, next) => {
    try { res.json(await list(req)); } catch (e) { next(e); }
  });

  router.get('/admin/feedback.csv', auth, admin, async (req, res, next) => {
    try {
      const { rows } = await list(req);
      const head = ['id', 'when', 'venue', 'person', 'shell', 'page', 'asked', 'rating', 'comment'];
      const lines = [head.join(',')].concat(rows.map((r) => [r.id, new Date(r.created_at).toISOString(),
        r.office_name || r.office, r.person, r.shell, r.view, r.trigger_by, r.rating, r.comment].map(csvCell).join(',')));
      res.setHeader('Content-Disposition', 'attachment; filename="vesopa-feedback.csv"');
      res.type('text/csv').send(lines.join('\n'));
    } catch (e) { next(e); }
  });

  return router;
}

module.exports = { feedbackRoutes, ensureTable, csvCell };
