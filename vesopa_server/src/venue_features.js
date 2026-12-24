/**
 * The QR starter set for Bangladesh merchants (owner, 2026-12-10): "only
 * enable the features of the QR for Bangladeshi merchant and leave them to
 * request the rest of the features from the back office."
 *
 * A Bangladesh venue starts with everything it needs to sell and take QR
 * payments: Sell, products and menu, QR Pay, sales and receipts, reports,
 * staff and PINs, printers. Everything below is locked until the venue
 * requests it and Vesopa approves. UK venues are never affected: the gate
 * only applies when the venue's region is BD.
 *
 *   GET  /api/venue/features                 the venue's features (back office)
 *   POST /api/venue/features/:key/request    { note? }
 *   GET  /api/tap/features                   the same, for Vesopa Go (device token)
 *   POST /api/tap/features/:key/request
 *   GET  /api/admin/bd/feature-requests[?status=requested]
 *   POST /api/admin/bd/feature-requests/:id/approve|decline  { note? }
 *
 * The gate (featureGate, mounted at /api) refuses a locked feature's API
 * calls from a Bangladesh venue's back-office users. The back office hides
 * the locked menu items (public/app.js applyFeatures) and Vesopa Go hides
 * the locked pages (TapConfig.features); devices are not gated here, so a
 * till's sync is never what breaks.
 */
'use strict';

const express = require('express');
const jwt = require('jsonwebtoken');
const { requireAuth, requireTerminal } = require('./auth');

/**
 * Each feature a Bangladesh venue can ask for. `views` are the back office's
 * menu items (data-view in public/index.html), `api` the paths under /api
 * that belong to it, `go` the Vesopa Go pages, `modules` the modules.js keys
 * that approving it also allows.
 */
const FEATURES = [
  { key: 'tables', label: 'Tables and floor plan', summary: 'Table plan, open tabs per table, covers.',
    views: ['tables'], api: [/^\/floor(\/|$)/], go: ['tables', 'bills'] },
  { key: 'kitchen', label: 'Kitchen screens', summary: 'Send orders to kitchen screens and printers by course.',
    views: ['kitchen'], api: [/^\/kitchen(\/|$)/], go: ['kitchen'] },
  { key: 'displays', label: 'Customer displays', summary: 'A second screen facing the customer, with adverts.',
    views: [], api: [/^\/display-adverts(\/|$)/], go: ['display'] },
  { key: 'customers', label: 'Customers and loyalty', summary: 'Customer records, loyalty points, cards and wallet passes.',
    views: ['customers', 'loyalty_schemes', 'loyalty', 'cards', 'wallet', 'loyalty_app'],
    api: [/^\/(customers|customer-photo|loyalty|loyalty-app|loyalty-schemes|cards|wallet)(\/|$)/, /^\/import\/customers(\/|$)/], go: ['customers'] },
  { key: 'gift_cards', label: 'Gift cards, vouchers and deposits', summary: 'Sell and take gift cards, vouchers and deposits.',
    views: ['gift_cards', 'vouchers', 'deposits'], api: [/^\/(gift-cards|vouchers|deposits)(\/|$)/], go: ['gift_cards'] },
  { key: 'promotions', label: 'Promotions and deals', summary: 'Mix and match, happy hours and automatic discounts.',
    views: ['promotions', 'mix_match'], api: [/^\/(promotions|mix-match)(\/|$)/], go: [] },
  { key: 'stock', label: 'Stock', summary: 'Stock levels, orders, wastage, stock takes, recipes and suppliers.',
    views: ['stock', 'stock_orders', 'stock_wastage', 'stock_adjustments', 'stock_takes', 'stock_spot_checks', 'stock_recipes', 'stock_suppliers', 'stock_pack_sizes'],
    api: [/^\/stock(\/|$)/], go: ['stock'] },
  { key: 'online_menu', label: 'Online menu and table ordering', summary: 'Customers order from their phone at the table or online.',
    views: ['dinein', 'dinein_menu', 'dinein_qr', 'dinein_orders'], api: [/^\/dinein(\/|$)/], go: ['online_orders'] },
  { key: 'express', label: 'Express kiosks', summary: 'Self-service ordering kiosks.',
    views: ['express'], api: [/^\/express(\/|$)/], go: ['express'] },
  { key: 'memberships', label: 'Memberships and gym', summary: 'Membership plans, classes and the gym door.',
    views: ['memberships', 'gym'], api: [/^\/(memberships|classes|gym)(\/|$)/], go: ['memberships'], modules: ['memberships', 'gym_door'] },
  { key: 'events', label: 'Events and tickets', summary: 'Sell tickets and check them in at the door.',
    views: ['events'], api: [/^\/events(\/|$)/], go: ['events'], modules: ['events'] },
  { key: 'vesopa_ai', label: 'Vesopa AI', summary: 'Ask questions about your sales and get a daily briefing.',
    views: ['vesopa_ai'], api: [/^\/(ai|insights)(\/|$)/], go: ['ai'] },
  { key: 'timesheets', label: 'Timesheets', summary: 'Clock in and out, hours and labour cost.',
    views: ['timesheets'], api: [/^\/timesheets(\/|$)/], go: ['timesheets'] },
  { key: 'staff_drinks', label: 'Staff drinks', summary: 'Allowances for staff food and drink.',
    views: ['staff_drinks'], api: [/^\/staff-drinks(\/|$)/], go: [] },
  { key: 'rules', label: 'Automation rules', summary: 'Rules that act on sales and customers by themselves.',
    views: ['rules'], api: [/^\/rules(\/|$)/], go: [] },
  { key: 'report_schedules', label: 'Scheduled reports', summary: 'Reports emailed to you on a schedule.',
    views: ['report_schedules'], api: [/^\/reports\/schedules(\/|$)/, /^\/reports\/schedule-options$/], go: [] },
];
const BY_KEY = new Map(FEATURES.map((f) => [f.key, f]));

/** What a Bangladesh venue always has: the QR starter set (for the Features page to say). */
const CORE = ['Sell', 'Products and menu', 'QR Pay with BosheBoshe', 'Sales and receipts', 'Reports', 'Staff and PINs', 'Printers and receipts'];

let ready = null;
function ensure(pool) {
  ready ||= pool.query(`CREATE TABLE IF NOT EXISTS bo_venue_feature_requests (
      id INT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(190) NOT NULL,
      feature VARCHAR(40) NOT NULL,
      status VARCHAR(12) NOT NULL DEFAULT 'requested',
      note VARCHAR(500) NULL,
      requested_by VARCHAR(190) NULL,
      decided_by VARCHAR(190) NULL,
      decision_note VARCHAR(500) NULL,
      created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
      decided_at DATETIME NULL,
      UNIQUE KEY uq_feature_request (office, feature),
      KEY ix_feature_requests_status (status, created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`).catch((e) => { ready = null; throw e; });
  return ready;
}

// Approved features, cached a minute per venue: the gate reads this on every
// back-office call from a Bangladesh venue.
const cache = new Map();
async function approvedFor(pool, office) {
  const key = String(office || '').toLowerCase();
  const hit = cache.get(key);
  if (hit && Date.now() - hit.at < 60000) return hit.value;
  await ensure(pool);
  const [rows] = await pool.query('SELECT feature, status FROM bo_venue_feature_requests WHERE office = ?', [key]);
  const value = new Map(rows.map((r) => [r.feature, r.status]));
  cache.set(key, { at: Date.now(), value });
  return value;
}
const forget = (office) => cache.delete(String(office || '').toLowerCase());

/** A Bangladesh venue's features: core, plus each requestable one with its state. */
async function featureSet(pool, office) {
  const states = await approvedFor(pool, office);
  const features = FEATURES.map((f) => {
    const status = states.get(f.key) || 'locked';
    return { key: f.key, label: f.label, summary: f.summary, status: status === 'approved' ? 'on' : status, views: f.views, go: f.go };
  });
  const locked = features.filter((f) => f.status !== 'on');
  return {
    starter: 'qr',
    core: CORE,
    features,
    locked_views: locked.flatMap((f) => f.views),
    locked_go: locked.flatMap((f) => f.go),
  };
}

async function isBD(pool, office, regions) {
  return require('./bd_merchants').isBD(pool, office, regions);
}

/** The locked feature a path belongs to, if any (path under /api, any case). */
function featureForPath(rawPath) {
  const path = String(rawPath).toLowerCase();
  return FEATURES.find((f) => f.api.some((re) => re.test(path))) || null;
}

/** Mounted at /api, before the routes: a Bangladesh venue's users reach only what it has. */
function featureGate({ pool, secret, regions }) {
  regions = regions || require('./region').regionStore(pool);
  return async (req, res, next) => {
    const feature = featureForPath(req.path);
    if (!feature) return next();
    const header = req.headers.authorization || '';
    if (!header.startsWith('Bearer ')) return next();
    let claims;
    try { claims = jwt.verify(header.slice(7), secret); } catch { return next(); }
    // Devices, the platform admin and the service key: the route decides.
    if (claims.scope || claims.role === 'admin') return next();
    try {
      const office = await require('./bd_lock').officeOf(pool, secret, req);
      if (!office || !(await isBD(pool, office, regions))) return next();
      if ((await approvedFor(pool, office)).get(feature.key) === 'approved') return next();
      return res.status(403).json({
        error: `${feature.label} is not part of your plan yet. Request it from the back office, under Features.`,
        feature: feature.key,
        requestable: true,
      });
    } catch (e) {
      console.warn('[features] check failed:', e.message);
      return next();
    }
  };
}

async function mailRequest({ office, feature, note, by }) {
  const to = process.env.SUPPORT_MAIL_TO;
  if (!to) return;
  const { sendMail, mailEnabled } = require('./mailer');
  if (!mailEnabled()) return;
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const text = `${office} asked for ${feature.label}${note ? `: "${note}"` : ''} (by ${by}).\n\nApprove or decline it on admin.vesopa.com, Bangladesh merchants.`;
  await sendMail({ to, subject: `Feature request: ${feature.label} for ${office}`, text, html: `<p>${esc(text.split('\n\n')[0])}</p><p>Approve or decline it on admin.vesopa.com, Bangladesh merchants.</p>` })
    .catch((e) => console.warn('[features] request mail not sent:', e.message));
}

function venueFeatureRoutes({ pool, secret, regions }) {
  const router = express.Router();
  router.use(['/api/venue/features', '/api/tap/features', '/api/admin/bd/feature-requests'], require('./bd_merchants').callerLimit());
  regions = regions || require('./region').regionStore(pool);
  const adminOnly = (req, res, next) => (req.user && req.user.role === 'admin' ? next() : res.status(403).json({ error: 'Administrator access only' }));
  const bd = () => require('./bd_merchants');

  async function venueOf(req) {
    if (req.office) return String(req.office).toLowerCase();
    const [[o]] = req.user.officeId ? await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]) : [[null]];
    return String((o && o.contact_email) || req.user.email || '').toLowerCase();
  }

  async function list(req, res, next) {
    try {
      const office = await venueOf(req);
      if (!(await isBD(pool, office, regions))) return res.json({ starter: null, features: [], locked_views: [], locked_go: [] });
      res.json(await featureSet(pool, office));
    } catch (e) { next(e); }
  }

  async function request(req, res, next) {
    try {
      const office = await venueOf(req);
      const feature = BY_KEY.get(String(req.params.key));
      if (!feature) return res.status(404).json({ error: 'No such feature.' });
      if (!(await isBD(pool, office, regions))) return res.status(409).json({ error: 'Every feature is already open to this venue.' });
      await ensure(pool);
      const note = String((req.body || {}).note || '').trim().slice(0, 500) || null;
      const by = String((req.user && req.user.email) || (req.terminal && (req.terminal.commissionedBy || req.terminal.jti)) || 'Vesopa Go').slice(0, 190);
      const states = await approvedFor(pool, office);
      if (states.get(feature.key) === 'approved') return res.status(409).json({ error: `${feature.label} is already on.` });
      // Asking again after a decline asks again; asking twice is one request.
      await pool.execute(
        `INSERT INTO bo_venue_feature_requests (office, feature, status, note, requested_by) VALUES (?, ?, 'requested', ?, ?)
         ON DUPLICATE KEY UPDATE status = IF(status = 'approved', status, 'requested'), note = VALUES(note), requested_by = VALUES(requested_by), created_at = NOW()`,
        [office, feature.key, note, by]);
      forget(office);
      await bd().audit(pool, { office, actor: by, action: 'feature_request', note: `${feature.key}${note ? `: ${note}` : ''}` });
      await mailRequest({ office, feature, note, by });
      res.status(201).json(await featureSet(pool, office));
    } catch (e) { next(e); }
  }

  const user = requireAuth(secret);
  const device = requireTerminal(secret);
  router.get('/api/venue/features', user, list);
  router.post('/api/venue/features/:key/request', user, express.json(), request);
  router.get('/api/tap/features', device, list);
  router.post('/api/tap/features/:key/request', device, express.json(), request);

  router.get('/api/admin/bd/feature-requests', user, adminOnly, async (req, res, next) => {
    try {
      await ensure(pool);
      const args = [];
      let where = '1=1';
      if (req.query.status) { where += ' AND r.status = ?'; args.push(String(req.query.status)); }
      if (req.query.office) { where += ' AND r.office = ?'; args.push(String(req.query.office).toLowerCase()); }
      const [rows] = await pool.query(
        `SELECT r.*, o.name AS venue FROM bo_venue_feature_requests r LEFT JOIN offices o ON o.contact_email = r.office COLLATE utf8mb4_general_ci WHERE ${where} ORDER BY r.created_at DESC LIMIT 500`, args);
      res.json({ requests: rows.map((r) => ({ ...r, label: (BY_KEY.get(r.feature) || {}).label || r.feature })) });
    } catch (e) { next(e); }
  });

  for (const action of ['approve', 'decline']) {
    router.post(`/api/admin/bd/feature-requests/:id/${action}`, user, adminOnly, express.json(), async (req, res, next) => {
      try {
        await ensure(pool);
        const [[row]] = await pool.query('SELECT * FROM bo_venue_feature_requests WHERE id = ?', [Number(req.params.id)]);
        if (!row) return res.status(404).json({ error: 'No such request.' });
        const by = String(req.user.email || 'admin').slice(0, 190);
        const note = String((req.body || {}).note || '').trim().slice(0, 500) || null;
        const status = action === 'approve' ? 'approved' : 'declined';
        await pool.execute('UPDATE bo_venue_feature_requests SET status = ?, decided_by = ?, decision_note = ?, decided_at = NOW() WHERE id = ?',
          [status, by, note, row.id]);
        const feature = BY_KEY.get(row.feature);
        if (status === 'approved' && feature && feature.modules) {
          // Memberships and events also live behind modules.js: allow them too.
          try {
            const [[o]] = await pool.query('SELECT id FROM offices WHERE contact_email = ?', [row.office]);
            if (o) await require('./modules').setAllowed(pool, o.id, Object.fromEntries(feature.modules.map((k) => [k, { allowed: true }])), by);
          } catch (e) { console.warn('[features] module not allowed:', e.message); }
        }
        forget(row.office);
        await bd().audit(pool, { office: row.office, actor: by, action: `feature_${status}`, note: `${row.feature}${note ? `: ${note}` : ''}` });
        res.json({ request: { ...row, status, decided_by: by, decision_note: note } });
      } catch (e) { next(e); }
    });
  }

  return router;
}

module.exports = { FEATURES, CORE, featureSet, featureGate, featureForPath, venueFeatureRoutes, ensure };
