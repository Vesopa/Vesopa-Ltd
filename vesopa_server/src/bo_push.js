/**
 * Notifications for the people who run a venue (owner, 2026-12-10: "how to
 * request activate notification"; chose all four kinds):
 *
 *   sales    every sale taken on a till: money in         (key reports.sales)
 *   refunds  a refund or a void rung on a till            (key reports.voids)
 *   offline  a till or a Vesopa Reader gone quiet          (key programming.devices)
 *   orders   a new dine-in, QR, online or kiosk order      (key dashboard.view)
 *   daily    the day's takings, once, late evening (UK)    (key reports.sales)
 *
 * The back office (/v2/, public/v2.js) asks the browser for permission from a
 * tap and subscribes here; the service worker (public/sw-v2.js) shows them.
 * Vesopa Go (Android, iPhone) registers its FCM token here too (2026-12-11:
 * "get the FCM configuration running"), and gets the same messages through
 * Firebase Cloud Messaging (loyalty_push.js sendFcm).
 *
 *   POST   /api/push/device        <- { token, platform, app, app_version, device_id, mode, prefs }
 *                                  -> { ok, ready, prefs, mode, sends }   (Vesopa Go)
 *   POST   /api/push/device/remove <- { token }
 * What a Go device is told follows what it runs as and its own switches
 * (go_notices.js); an older Go sends only the first three.
 *
 * Web Push itself is loyalty_push.js's: the same VAPID keys, the same sender.
 * A person gets a kind only while their role has its key, checked when it is
 * sent, so a role changed today stops tonight's message.
 *
 *   GET    /api/push/config      -> { ready, publicKey }
 *   POST   /api/push/subscribe   <- { subscription, prefs }
 *   PUT    /api/push/prefs       <- { endpoint, prefs }
 *   POST   /api/push/unsubscribe <- { endpoint }
 *   POST   /api/push/test        <- { endpoint }   (a test message to this device)
 */
const crypto = require('crypto');
const express = require('express');
const { requireAuth, requireTerminal } = require('./auth');
const { parsePermissions } = require('./permissions');
const push = require('./loyalty_push');
const notices = require('./go_notices');

const KINDS = { sales: 'reports.sales', refunds: 'reports.voids', offline: 'programming.devices', orders: 'dashboard.view', daily: 'reports.sales' };
const ALL_ON = Object.fromEntries(Object.keys(KINDS).map((k) => [k, true]));
const isMissing = (e) => e && (e.code === 'ER_NO_SUCH_TABLE' || e.errno === 1146);

/**
 * What go_notices.js needs to know of a device, added in place (2026-12-25). A
 * database that refuses has them all as tills, as they were, and is asked again
 * in ten minutes and not at every sale.
 */
let widened = null;
const widen = (pool) => (widened ||= (async () => {
  try {
    for (const column of ['device_id VARCHAR(64)', 'seat_id CHAR(36)', 'mode VARCHAR(12)', 'app_version VARCHAR(20)']) {
      await pool.query(`ALTER TABLE bo_push_devices ADD COLUMN ${column} NULL`)
        .catch((e) => { if (e.code !== 'ER_DUP_FIELDNAME') throw e; });
    }
  } catch (e) {
    console.warn('[bo_push] columns:', e.message);
    setTimeout(() => { widened = null; }, 10 * 60 * 1000).unref?.();
  }
})());

let ensured = false;
async function ensureTables(pool) {
  if (ensured) return widen(pool);
  await pool.query(`CREATE TABLE IF NOT EXISTS bo_push_subscriptions (
    id            INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    office        VARCHAR(190) NOT NULL,
    user_id       VARCHAR(64)  NULL,
    role          VARCHAR(32)  NULL,
    endpoint      TEXT         NOT NULL,
    endpoint_hash CHAR(64)     NOT NULL,
    p256dh        VARCHAR(255) NOT NULL,
    auth_secret   VARCHAR(255) NOT NULL,
    prefs         VARCHAR(255) NULL,
    created_at    TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_ok_at    TIMESTAMP    NULL,
    fail_count    INT          NOT NULL DEFAULT 0,
    disabled_at   TIMESTAMP    NULL,
    UNIQUE KEY by_endpoint (endpoint_hash),
    KEY by_office (office)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
  await pool.query(`CREATE TABLE IF NOT EXISTS bo_push_devices (
    id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    office      VARCHAR(190) NOT NULL,
    user_id     VARCHAR(64)  NULL,
    role        VARCHAR(32)  NULL,
    app         VARCHAR(16)  NOT NULL DEFAULT 'go',
    platform    VARCHAR(16)  NOT NULL,
    token       TEXT         NOT NULL,
    token_hash  CHAR(64)     NOT NULL,
    prefs       VARCHAR(255) NULL,
    created_at  TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_ok_at  TIMESTAMP    NULL,
    fail_count  INT          NOT NULL DEFAULT 0,
    disabled_at TIMESTAMP    NULL,
    UNIQUE KEY by_token (token_hash),
    KEY by_office (office)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
  await pool.query(`CREATE TABLE IF NOT EXISTS bo_push_daily (
    office VARCHAR(190) NOT NULL,
    day    DATE         NOT NULL,
    PRIMARY KEY (office, day)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
  ensured = true;
  return widen(pool);
}

const clamp = (s, n) => String(s ?? '').trim().slice(0, n);
const hash = (s) => crypto.createHash('sha256').update(String(s)).digest('hex');
const cleanPrefs = (p) => {
  const out = {};
  for (const k of Object.keys(KINDS)) out[k] = !(p && p[k] === false);
  return out;
};
const readPrefs = (raw) => {
  try { return cleanPrefs(JSON.parse(raw || '{}')); } catch { return { ...ALL_ON }; }
};

/** £1,234.50 */
const money = (minor) => `£${((Number(minor) || 0) / 100).toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
/** "Muzahid Islam" -> "M. Islam": short, as the owner asked. */
const shortName = (name) => {
  const parts = String(name || '').trim().split(/\s+/).filter(Boolean);
  if (parts.length < 2) return parts[0] || '';
  return `${parts[0][0].toUpperCase()}. ${parts[parts.length - 1]}`;
};
const tillName = (t) => {
  const s = String(t || '').trim();
  if (!s) return '';
  return /^\d+$/.test(s) ? `Till ${s}` : s;
};
const join = (...bits) => bits.filter(Boolean).join(' · ');

/** May the person behind this subscription have this kind? Admins and people with no role: yes. */
async function allowed(pool, sub, kind, cache) {
  if (!sub.user_id || sub.role === 'admin') return true;
  const key = KINDS[kind];
  if (!cache.has(sub.user_id)) {
    let granted = null;
    try {
      const [[row]] = await pool.query(
        `SELECT r.permissions FROM backoffice_users u JOIN bo_user_roles r ON r.id = u.role_id WHERE u.id = ?`,
        [sub.user_id]
      );
      granted = row ? new Set(parsePermissions(row.permissions)) : null;
    } catch {
      granted = new Set(); // could not read the role: send nothing
    }
    cache.set(sub.user_id, granted);
  }
  const granted = cache.get(sub.user_id);
  return granted === null || granted.has(key);
}

/**
 * Tell the venue's people who asked for this kind. Never throws and never holds
 * up the request that caused it: call it without await.
 */
async function notifyVenue(pool, office, kind, msg, { send = push.sendWebPush, sendFcm = push.sendFcm } = {}) {
  if (!pool || !office || !KINDS[kind]) return 0;
  const [web, apps] = await Promise.all([
    notifyBrowsers(pool, office, kind, msg, send),
    notifyDevices(pool, office, kind, msg, sendFcm),
  ]);
  return web + apps;
}

/** Vesopa Go phones and tablets, through FCM. */
async function notifyDevices(pool, office, kind, msg, sendFcm) {
  try {
    if (!push.fcmReady('go')) return 0;
    await ensureTables(pool);
    const [found] = await pool.query(
      'SELECT * FROM bo_push_devices WHERE office = ? AND disabled_at IS NULL', [office]);
    if (!found.length) return 0;
    const devs = await notices.signedIn(pool, office, found);
    if (devs.length < found.length) notices.changed(office);
    const modes = await notices.modesOf(pool, office);
    const roles = new Map();
    let sent = 0;
    for (const d of devs) {
      if (!notices.wants(d, kind, modes)) continue;
      if (!(await allowed(pool, d, kind, roles))) continue;
      const result = await sendFcm({ endpoint: d.token }, { title: msg.title, body: msg.body || '', url: msg.url || '/v2/', id: msg.tag || kind, kind }, { which: 'go' });
      if (result === 'ok') {
        sent++;
        await pool.query('UPDATE bo_push_devices SET last_ok_at = NOW(), fail_count = 0 WHERE id = ?', [d.id]);
      } else if (result === 'gone') {
        await pool.query('UPDATE bo_push_devices SET disabled_at = NOW() WHERE id = ?', [d.id]);
      } else {
        await pool.query(
          'UPDATE bo_push_devices SET fail_count = fail_count + 1, disabled_at = IF(fail_count + 1 >= 9, NOW(), disabled_at) WHERE id = ?',
          [d.id]);
      }
    }
    return sent;
  } catch (e) {
    if (!isMissing(e)) console.warn('[bo_push devices]', e.message);
    return 0;
  }
}

/** Browsers that turned notifications on in the back office, through Web Push. */
async function notifyBrowsers(pool, office, kind, msg, send) {
  try {
    if (!push.webPushReady()) return 0;
    await ensureTables(pool);
    const [subs] = await pool.query(
      'SELECT * FROM bo_push_subscriptions WHERE office = ? AND disabled_at IS NULL', [office]);
    const roles = new Map();
    let sent = 0;
    for (const sub of subs) {
      if (!readPrefs(sub.prefs)[kind]) continue;
      if (!(await allowed(pool, sub, kind, roles))) continue;
      const payload = { title: msg.title, body: msg.body || '', url: msg.url || '/v2/', tag: msg.tag || kind, kind };
      const result = await send(sub, payload);
      if (result === 'ok') {
        sent++;
        await pool.query('UPDATE bo_push_subscriptions SET last_ok_at = NOW(), fail_count = 0 WHERE id = ?', [sub.id]);
      } else if (result === 'gone') {
        await pool.query('UPDATE bo_push_subscriptions SET disabled_at = NOW() WHERE id = ?', [sub.id]);
      } else {
        await pool.query(
          'UPDATE bo_push_subscriptions SET fail_count = fail_count + 1, disabled_at = IF(fail_count + 1 >= 9, NOW(), disabled_at) WHERE id = ?',
          [sub.id]);
      }
    }
    return sent;
  } catch (e) {
    if (!isMissing(e)) console.warn('[bo_push]', e.message);
    return 0;
  }
}

// ---- The triggers ----------------------------------------------------------------

const METHOD = { cash: 'Cash', card: 'Card', voucher: 'Voucher', gift_card: 'Gift card', account: 'Account', qr: 'QR' };
/**
 * A sale taken on a till: money in (owner, 2026-12-11: "after every
 * successful order ... money in and out show notifications"), as a bank app
 * says a payment: "£4.05 in", then how it was paid, where, and the table.
 */
function saleTaken(pool, order, opts) {
  const total = Number(order.total_minor) || 0;
  if (!order || !order.id || total <= 0) return Promise.resolve(0);
  const methods = [...new Set((order.payments || []).map((p) => METHOD[p.method] || (p.method ? String(p.method) : '')).filter(Boolean))];
  const table = order.table_number != null && String(order.table_number).trim() !== '' ? `T${order.table_number}` : '';
  return notifyVenue(pool, order.email, 'sales', {
    title: `${money(total)} in`,
    body: join(methods.join(' + '), tillName(order.terminal), table, shortName(order.clerk_name)),
    url: '/v2/bill-report',
    tag: `sale-${order.id}`,
  }, opts);
}

/** A refund newly recorded from a till. */
function refundTaken(pool, ev, opts) {
  return notifyVenue(pool, ev.office, 'refunds', {
    title: `Refund ${money(Math.abs(Number(ev.amount_minor) || 0))}`,
    body: join(tillName(ev.terminal), shortName(ev.staff_name), ev.reason),
    url: '/v2/bill-report',
    tag: `refund-${ev.id}`,
  }, opts);
}

// Small voids are a normal part of service: under £1 within ten minutes at
// one till they become one message ("3 voids £2.40"), not three buzzes.
const SMALL_VOID = 100;
const VOID_WINDOW_MS = 10 * 60 * 1000;
const voidBuckets = new Map();
function voidTaken(pool, v, opts = {}) {
  const amount = Math.abs(Number(v.amount_minor) || 0);
  const till = tillName(v.terminal);
  if (amount >= SMALL_VOID) {
    return notifyVenue(pool, v.office, 'refunds', {
      title: `Void ${money(amount)}`,
      body: join(till, v.reason),
      url: '/v2/bill-report',
      tag: `void-${v.id}`,
    }, opts);
  }
  const key = `${v.office}|${v.terminal || ''}`;
  let b = voidBuckets.get(key);
  if (!b) {
    b = { count: 0, sum: 0 };
    voidBuckets.set(key, b);
    const flush = () => {
      voidBuckets.delete(key);
      notifyVenue(pool, v.office, 'refunds', {
        title: b.count === 1 ? `Void ${money(b.sum)}` : `${b.count} voids ${money(b.sum)}`,
        body: join(till, b.count === 1 ? b.reason : 'small voids'),
        url: '/v2/bill-report',
        tag: `voids-${key}`,
      }, opts);
    };
    b.timer = setTimeout(flush, opts.windowMs ?? VOID_WINDOW_MS);
    b.timer.unref?.();
  }
  b.count++;
  b.sum += amount;
  b.reason = v.reason;
  return Promise.resolve(0);
}

// Orders: once per order, however many times the venue is told about it.
const toldOrders = new Set();
function orderPlaced(pool, office, { id, table, total, lines, kind = 'order' }, opts) {
  const key = `${office}|${kind}|${id}`;
  if (toldOrders.has(key)) return Promise.resolve(0);
  toldOrders.add(key);
  if (toldOrders.size > 5000) toldOrders.delete(toldOrders.values().next().value);
  const where = table ? (/^\d+$/.test(String(table)) ? `Table ${table}` : String(table)) : (kind === 'kiosk' ? 'Kiosk order' : 'Online order');
  return notifyVenue(pool, office, 'orders', {
    title: join(where, money(total)),
    body: lines ? `${lines} item${lines === 1 ? '' : 's'}` : '',
    url: kind === 'kiosk' ? '/v2/vesopa-express' : '/v2/dine-in/orders',
    tag: `order-${id}`,
  }, opts);
}

function readerOffline(pool, reader, minutes, opts) {
  return notifyVenue(pool, reader.office, 'offline', {
    title: `Card reader offline · ${minutes} min`,
    body: reader.name && reader.name !== 'Vesopa Reader' ? `${reader.name} (${reader.id})` : String(reader.id),
    url: '/v2/devices',
    tag: `reader-${reader.id}`,
  }, opts);
}

/**
 * Tills in use that have gone quiet: last seen 3 to 30 minutes ago, told once
 * per quiet spell, and again only after the till has been back.
 */
function startOfflineSweep({ pool, every = 60 * 1000, opts } = {}) {
  const told = new Set();
  const sweep = async () => {
    try {
      const [rows] = await pool.query(
        `SELECT office, device_id, name, TIMESTAMPDIFF(SECOND, last_seen_at, NOW()) AS quiet
           FROM bo_devices
          WHERE kind = 'till' AND last_seen_at > NOW() - INTERVAL 30 MINUTE`);
      for (const r of rows) {
        const key = `${r.office}|${r.device_id}`;
        if (Number(r.quiet) <= 180) { told.delete(key); continue; }
        if (told.has(key)) continue;
        told.add(key);
        notifyVenue(pool, r.office, 'offline', {
          title: `${r.name || 'A till'} offline · ${Math.round(Number(r.quiet) / 60)} min`,
          body: 'Not heard from since it was last in use.',
          url: '/v2/devices',
          tag: `till-${r.device_id}`,
        }, opts);
      }
    } catch (e) {
      if (!isMissing(e)) console.warn('[bo_push] offline sweep:', e.message);
    }
  };
  const t = setInterval(sweep, every);
  t.unref?.();
  return { sweep, stop: () => clearInterval(t), told };
}

/** UK date and minutes past midnight, now. */
function ukNow(at = new Date()) {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false,
  }).formatToParts(at).map((p) => [p.type, p.value]));
  return { day: `${parts.year}-${parts.month}-${parts.day}`, minutes: Number(parts.hour) * 60 + Number(parts.minute) };
}

const DAILY_AT = 23 * 60 + 20; // 23:20 UK
const DAY_NAMES = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/** The day's takings, once per venue per day, for venues that sold something. */
async function dailySummary({ pool, at = new Date(), opts } = {}) {
  const { day, minutes } = ukNow(at);
  if (minutes < DAILY_AT) return 0;
  try {
    await ensureTables(pool);
    // Two reads: a venue may have only browsers, or only Vesopa Go.
    const [browsers] = await pool.query(
      'SELECT DISTINCT office FROM bo_push_subscriptions WHERE disabled_at IS NULL');
    const [devices] = await pool.query(
      "SELECT DISTINCT office FROM bo_push_devices WHERE disabled_at IS NULL AND app = 'go'");
    let told = 0;
    for (const office of new Set([...browsers, ...devices].map((r) => r.office))) {
      const [[today]] = await pool.query(
        `SELECT COUNT(*) AS sales, COALESCE(SUM(total_minor), 0) AS gross FROM epos_orders
          WHERE email = ? AND closed_at IS NOT NULL AND closed_at >= CURDATE()`, [office]);
      if (!Number(today.sales)) continue;
      const [mark] = await pool.query('INSERT IGNORE INTO bo_push_daily (office, day) VALUES (?, ?)', [office, day]);
      if (!mark || mark.affectedRows !== 1) continue;
      const [[before]] = await pool.query(
        `SELECT COALESCE(SUM(total_minor), 0) AS gross FROM epos_orders
          WHERE email = ? AND closed_at IS NOT NULL
            AND closed_at >= CURDATE() - INTERVAL 7 DAY AND closed_at < CURDATE() - INTERVAL 6 DAY`, [office]);
      const was = Number(before.gross);
      const change = was ? ((Number(today.gross) - was) / was) * 100 : null;
      const weekday = DAY_NAMES[new Date(`${day}T12:00:00Z`).getUTCDay()];
      await notifyVenue(pool, office, 'daily', {
        title: `Today ${money(today.gross)}`,
        body: join(`${Number(today.sales)} sales`, change === null ? '' : `${change >= 0 ? '▲' : '▼'}${Math.abs(change).toFixed(0)}% vs last ${weekday}`),
        url: '/v2/',
        tag: `daily-${day}`,
      }, opts);
      told++;
    }
    return told;
  } catch (e) {
    if (!isMissing(e)) console.warn('[bo_push] daily:', e.message);
    return 0;
  }
}

function startDailySummary({ pool, every = 60 * 1000 } = {}) {
  const t = setInterval(() => { dailySummary({ pool }); }, every);
  t.unref?.();
  return () => clearInterval(t);
}

// ---- Routes -------------------------------------------------------------------------

/** Who is asking, for the routes a phone calls: here and in go_live.js. */
function deviceAuth({ pool, secret }) {
  const auth = requireAuth(secret);
  const officeOf = async (req) => {
    if (req.user.officeId) {
      const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]);
      if (o) return o.contact_email;
    }
    return req.user.email;
  };
  /*
   * Vesopa Go holds its device's till token, not a back-office session (its
   * session is thrown away once the phone is commissioned), so these two take
   * either: a session (a person, their role checked when each message is
   * sent) or a till token (the venue's own device: the venue from the token,
   * no person, so every kind its owner leaves on).
   */
  const terminal = requireTerminal(secret);
  const sessionOrTill = (req, res, next) => {
    const header = req.headers.authorization || '';
    let scoped = false;
    try { scoped = !!JSON.parse(Buffer.from(header.slice(7).split('.')[1] || '', 'base64url').toString()).scope; } catch { /* not a JWT */ }
    return (scoped ? terminal : auth)(req, res, next);
  };
  const deviceOffice = async (req) => (req.user && !req.user.scope ? officeOf(req) : (req.terminal && req.terminal.office) || (req.user && req.user.office) || null);
  return { auth, officeOf, sessionOrTill, deviceOffice };
}

/** What a phone's Firebase token looks like. */
const FCM_TOKEN = /^[A-Za-z0-9_:\-.]{20,4096}$/;

function boPushRoutes({ pool, secret, send = push.sendWebPush }) {
  const router = express.Router();
  const { auth, officeOf, sessionOrTill, deviceOffice } = deviceAuth({ pool, secret });

  // Public: the VAPID public key is meant to be public, and this says whether push is set up.
  router.get('/push/config', (_req, res) => {
    const keys = push.vapid();
    res.json({ ready: !!keys, publicKey: keys ? keys.publicKey : null, kinds: Object.keys(KINDS) });
  });

  router.post('/push/subscribe', auth, express.json(), async (req, res, next) => {
    try {
      const s = (req.body && req.body.subscription) || {};
      const endpoint = String(s.endpoint || '');
      const keys = s.keys || {};
      if (!endpoint || !keys.p256dh || !keys.auth) return res.status(400).json({ error: 'That is not a push subscription.' });
      if (!push.allowedWebPush(endpoint)) return res.status(400).json({ error: 'That push service is not one this server sends to.' });
      if (!push.webPushReady()) return res.status(503).json({ error: 'Notifications are not set up on this server yet.' });
      await ensureTables(pool);
      const office = await officeOf(req);
      const prefs = cleanPrefs(req.body.prefs);
      await pool.execute(
        `INSERT INTO bo_push_subscriptions (office, user_id, role, endpoint, endpoint_hash, p256dh, auth_secret, prefs)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE office = VALUES(office), user_id = VALUES(user_id), role = VALUES(role),
           p256dh = VALUES(p256dh), auth_secret = VALUES(auth_secret), prefs = VALUES(prefs),
           disabled_at = NULL, fail_count = 0`,
        [office, String(req.user.sub ?? '').slice(0, 64) || null, String(req.user.role || '').slice(0, 32) || null,
          endpoint, hash(endpoint), String(keys.p256dh).slice(0, 255), String(keys.auth).slice(0, 255), JSON.stringify(prefs)]);
      res.status(201).json({ ok: true, prefs });
    } catch (e) { next(e); }
  });

  router.put('/push/prefs', auth, express.json(), async (req, res, next) => {
    try {
      await ensureTables(pool);
      const prefs = cleanPrefs(req.body && req.body.prefs);
      const [r] = await pool.execute(
        'UPDATE bo_push_subscriptions SET prefs = ? WHERE endpoint_hash = ? AND office = ?',
        [JSON.stringify(prefs), hash(String((req.body && req.body.endpoint) || '')), await officeOf(req)]);
      if (!r.affectedRows) return res.status(404).json({ error: 'This device is not signed up for notifications.' });
      res.json({ ok: true, prefs });
    } catch (e) { next(e); }
  });

  router.get('/push/prefs', auth, async (req, res, next) => {
    try {
      await ensureTables(pool);
      const [[row]] = await pool.query(
        'SELECT prefs FROM bo_push_subscriptions WHERE endpoint_hash = ? AND office = ? AND disabled_at IS NULL',
        [hash(String(req.query.endpoint || '')), await officeOf(req)]);
      res.json(row ? { subscribed: true, prefs: readPrefs(row.prefs) } : { subscribed: false, prefs: { ...ALL_ON } });
    } catch (e) { next(e); }
  });

  /**
   * What this device is, on its row: never a reason to refuse its token. Any other
   * token of the same device is one Firebase has replaced. Answers what was kept.
   */
  async function remember(office, tokenHash, d) {
    try {
      await pool.query('UPDATE bo_push_devices SET device_id = ?, seat_id = ?, mode = ?, app_version = ? WHERE token_hash = ?',
        [d.device_id, d.seat_id, d.mode, d.app_version, tokenHash]);
      if (d.device_id) {
        const [others] = await pool.query(
          "SELECT id, token_hash FROM bo_push_devices WHERE office = ? AND device_id = ? AND token_hash <> ? AND app = 'go' AND disabled_at IS NULL",
          [office, d.device_id, tokenHash]);
        for (const o of others) {
          await pool.query('UPDATE bo_push_devices SET disabled_at = NOW() WHERE id = ?', [o.id]);
          await notices.changed(office, { moved: [o.token_hash, tokenHash] });
        }
      }
      return d;
    } catch (e) {
      console.warn('[bo_push] device:', e.message);
      return {};
    }
  }

  // Vesopa Go: its FCM token, under the signed-in person or the device's venue,
  // with what it runs as and its switches.
  router.post('/push/device', sessionOrTill, express.json(), async (req, res, next) => {
    try {
      const b = req.body || {};
      const token = String(b.token || '').trim();
      const platform = String(b.platform || '').toLowerCase();
      const app = String(b.app || 'go').toLowerCase().slice(0, 16);
      if (!FCM_TOKEN.test(token)) return res.status(400).json({ error: 'That is not a notification token.' });
      if (!['android', 'ios'].includes(platform)) return res.status(400).json({ error: 'Platform must be android or ios.' });
      await ensureTables(pool);
      const office = await deviceOffice(req);
      if (!office) return res.status(401).json({ error: 'Not signed in' });
      const person = req.user && !req.user.scope ? req.user : null;
      const [[was]] = await pool.query('SELECT * FROM bo_push_devices WHERE token_hash = ?', [hash(token)]);
      // What it chose in another venue is not this one's.
      const had = was && notices.sameVenue(was.office, office) ? was : null;
      const clean = app === 'go' ? notices.switches : (p) => (typeof p === 'string' ? readPrefs(p) : cleanPrefs(p));
      const prefs = clean(b.prefs || (had && had.prefs) || {});
      await pool.execute(
        `INSERT INTO bo_push_devices (office, user_id, role, app, platform, token, token_hash, prefs)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE office = VALUES(office), user_id = VALUES(user_id), role = VALUES(role),
           app = VALUES(app), platform = VALUES(platform), prefs = VALUES(prefs), disabled_at = NULL, fail_count = 0`,
        [office, person ? String(person.sub ?? '').slice(0, 64) || null : null, person ? String(person.role || '').slice(0, 32) || null : null,
          app, platform, token, hash(token), JSON.stringify(prefs)]);
      if (was && !had) await notices.changed(was.office, { left: hash(token) });
      const seat = await notices.seatOf(pool, req);
      const kept = await remember(office, hash(token), {
        device_id: seat.device || clamp(b.device_id, 64) || (had && had.device_id) || null,
        seat_id: seat.seat,
        // Not known yet, or an older Go: what it said last stands.
        mode: notices.MODES.includes(b.mode) ? b.mode : (had && had.mode) || null,
        app_version: clamp(b.app_version, 20) || (had && had.app_version) || null,
      });
      notices.changed(office);
      const device = { app, prefs, ...kept };
      const modes = await notices.modesOf(pool, office);
      res.status(201).json({
        ok: true, ready: push.fcmReady('go'), prefs,
        mode: notices.modeOf(device, modes), sends: notices.KINDS.filter((k) => notices.wants(device, k, modes)),
      });
    } catch (e) { next(e); }
  });

  router.post('/push/device/remove', sessionOrTill, express.json(), async (req, res, next) => {
    try {
      await ensureTables(pool);
      const tokenHash = hash(String((req.body && req.body.token) || ''));
      const office = await deviceOffice(req);
      await pool.execute('UPDATE bo_push_devices SET disabled_at = NOW() WHERE token_hash = ? AND office = ?', [tokenHash, office]);
      // Its boxes went with the sign-out, so what is kept of them goes too.
      await notices.changed(office, { left: tokenHash });
      res.json({ ok: true });
    } catch (e) { next(e); }
  });

  router.post('/push/unsubscribe', auth, express.json(), async (req, res, next) => {
    try {
      await ensureTables(pool);
      await pool.execute(
        'UPDATE bo_push_subscriptions SET disabled_at = NOW() WHERE endpoint_hash = ? AND office = ?',
        [hash(String((req.body && req.body.endpoint) || '')), await officeOf(req)]);
      res.json({ ok: true });
    } catch (e) { next(e); }
  });

  router.post('/push/test', auth, express.json(), async (req, res, next) => {
    try {
      await ensureTables(pool);
      const [[sub]] = await pool.query(
        'SELECT * FROM bo_push_subscriptions WHERE endpoint_hash = ? AND office = ? AND disabled_at IS NULL',
        [hash(String((req.body && req.body.endpoint) || '')), await officeOf(req)]);
      if (!sub) return res.status(404).json({ error: 'This device is not signed up for notifications.' });
      const result = await send(sub, { title: 'Vesopa notifications are on', body: 'Refunds, offline tills, orders and the daily total will arrive here.', url: '/v2/', tag: 'test' });
      res.json({ ok: result === 'ok', result });
    } catch (e) { next(e); }
  });

  return router;
}

module.exports = {
  boPushRoutes, notifyVenue, refundTaken, voidTaken, orderPlaced, readerOffline,
  saleTaken, startOfflineSweep, dailySummary, startDailySummary, shortName, KINDS, ukNow,
  // For the live boxes (go_live.js): the same phones and the same people.
  deviceAuth, ensureTables, allowed, hash, FCM_TOKEN,
};
