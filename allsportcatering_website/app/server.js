'use strict';
/**
 * Scrum V Café & Bistro (scrumvcafe.site): the website and its small
 * admin, run with pm2 as "scrumvcafe.site" behind the Hestia NodeJS
 * proxy on the Vesopa Cloud box. Node's own modules only (no npm install).
 *
 *   PORT=5097 DATA_DIR=/path/to/data node server.js            serve
 *   DATA_DIR=... node server.js --test-mail                    test email to the admin address
 *
 * Public:  /                   the site (public/index.html)
 *          GET  /api/site      menu, opening hours, notice (what the admin set)
 *          POST /api/orders    order request (prices worked out here, not trusted from the page)
 *          POST /api/bookings  table booking request
 *          POST /api/messages  contact form
 * Admin:   /admin              sign in with the admin password (owner, 2026-12-12: "I want set a
 *                               password", no emailed codes). Set from the GitHub secret
 *                               SCRUMV_ADMIN_PASSWORD by deploy.py, or changed in Settings.
 *          /api/admin/*        orders, bookings, messages, menu, hours, settings
 *
 * Data lives in DATA_DIR (outside the app folder, so a redeploy keeps it):
 * site.json, orders.json, bookings.json, messages.json. Every write is
 * atomic (temp file + rename).
 *
 * New orders, bookings and messages are emailed (best effort, local sendmail)
 * to the notify address set in the admin (hello@scrumvcafe.site).
 *
 * The old address, allsportcatering.co.uk (and www.), points at this same app
 * and gets a 301 to SITE_URL (REDIRECT_HOSTS). Its hello@ mailbox is untouched.
 */
const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { spawn } = require('child_process');
const https = require('https');

const PORT = Number(process.env.PORT || 5097);
const DATA = process.env.DATA_DIR || path.join(__dirname, 'data');
const PUBLIC = path.join(__dirname, 'public');
// Who may sign in (owner, 2026-12-08: "remove password, sign in with mail", hello@ only).
// Mail to hello@scrumvcafe.site is delivered on the box itself.
const ADMIN_EMAILS = (process.env.ADMIN_EMAILS || 'hello@scrumvcafe.site').split(',').map((e) => e.trim().toLowerCase()).filter(Boolean);
const ADMIN_EMAIL = ADMIN_EMAILS[0];
const SITE_URL = process.env.SITE_URL || 'https://scrumvcafe.site';
// The box's outgoing relay (SMTP2GO) refuses mail from the café's own domains
// (bounced 2026-12-08), so the site sends as the Vesopa address it accepts.
const FROM = process.env.MAIL_FROM || 'Scrum V website <info@vesopasoftware.com>';
const FROM_ADDR = (FROM.match(/<([^>]+)>/) || [null, FROM])[1].trim();
const NOTIFY = (process.env.NOTIFY_EMAIL || 'hello@scrumvcafe.site').toLowerCase();
const OLD_NOTIFY = 'hello@allsportcatering.co.uk';
const REDIRECT_HOSTS = (process.env.REDIRECT_HOSTS || 'allsportcatering.co.uk,www.allsportcatering.co.uk')
  .split(',').map((h) => h.trim().toLowerCase()).filter(Boolean);
const SENDMAIL = process.env.SENDMAIL || '/usr/sbin/sendmail';

const ALLERGENS = ['celery', 'gluten', 'crustaceans', 'eggs', 'fish', 'lupin', 'milk', 'molluscs',
  'mustard', 'peanuts', 'sesame', 'soya', 'sulphites', 'treenuts'];
const DAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

// ---------------------------------------------------------------- storage
fs.mkdirSync(DATA, { recursive: true, mode: 0o700 });
const file = (n) => path.join(DATA, n + '.json');
function load(n, fallback) {
  try { return JSON.parse(fs.readFileSync(file(n), 'utf8')); } catch (e) { return fallback; }
}
function save(n, value) {
  const tmp = file(n) + '.' + process.pid + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(value, null, 1), { mode: 0o600 });
  fs.renameSync(tmp, file(n));
}

// The café's real menu (owner, 2026-12-09), shared with the website build.
const MENU_VERSION = 2;
const REAL_MENU = JSON.parse(fs.readFileSync(path.join(__dirname, 'menu.json'), 'utf8'))
  .map((s) => ({ ...s, items: s.items.map((i) => ({ available: true, allergens: null, ...i })) }));
const DEFAULT_SITE = {
  notice: '',
  notifyEmail: NOTIFY,
  menuConfirmed: true,
  menuVersion: MENU_VERSION,
  hours: DAYS.map((d, i) => ({ day: d, closed: i > 4, open: '09:00', close: '18:00' })),
  menu: REAL_MENU,
};
function site() { return load('site', DEFAULT_SITE); }

// ---------------------------------------------------------------- helpers
const str = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, '').trim().slice(0, max) : '');
const id = () => Date.now().toString(36) + crypto.randomBytes(3).toString('hex');
const nowIso = () => new Date().toISOString();

function send(res, code, body, headers = {}) {
  const json = typeof body !== 'string';
  res.writeHead(code, {
    'Content-Type': json ? 'application/json; charset=utf-8' : 'text/plain; charset=utf-8',
    'Cache-Control': 'no-store',
    ...SECURITY, ...headers,
  });
  res.end(json ? JSON.stringify(body) : body);
}
const SECURITY = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'strict-origin-when-cross-origin',
  'X-Frame-Options': 'DENY',
  'Strict-Transport-Security': 'max-age=31536000',
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
};

function readBody(req, limit = 32 * 1024) {
  return new Promise((resolve, reject) => {
    let size = 0; const chunks = [];
    req.on('data', (c) => { size += c.length; if (size > limit) { reject(new Error('too large')); req.destroy(); } else chunks.push(c); });
    req.on('end', () => { try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}')); } catch (e) { reject(new Error('bad json')); } });
    req.on('error', reject);
  });
}

function ip(req) { return String(req.headers['x-real-ip'] || req.headers['x-forwarded-for'] || req.socket.remoteAddress || '').split(',')[0].trim(); }
const buckets = new Map();
function limited(key, max, windowMs) {
  const now = Date.now();
  const b = (buckets.get(key) || []).filter((t) => now - t < windowMs);
  b.push(now); buckets.set(key, b);
  return b.length > max;
}
setInterval(() => { const now = Date.now(); for (const [k, v] of buckets) if (!v.some((t) => now - t < 3600e3)) buckets.delete(k); }, 600e3).unref();

function mail(to, subject, text) {
  if (!to || !fs.existsSync(SENDMAIL)) return false;
  try {
    const p = spawn(SENDMAIL, ['-f', FROM_ADDR, '-t', '-i'], { stdio: ['pipe', 'ignore', 'ignore'] });
    p.on('error', () => {});
    const clean = (s) => String(s).replace(/[\r\n]+/g, ' ');
    p.stdin.end(`From: ${FROM}\nTo: ${clean(to)}\nSubject: ${clean(subject)}\nContent-Type: text/plain; charset=utf-8\n\n${text}\n`);
    return true;
  } catch (e) { return false; }
}

// ---------------------------------------------------------------- online payment
// Stripe Checkout (owner, 2026-12-10: "Pay online too", customer chooses).
// Off until the café's own Stripe secret key is on the server: deploy.py writes
// it from the GitHub secret SCRUMV_STRIPE_SECRET_KEY into DATA_DIR/stripe.json
// (mode 600). It is never in this repository, a command line or a log.
const STRIPE_KEY = /^[sr]k_(test|live)_[A-Za-z0-9]{10,}$/;
function stripeKey() {
  let k = process.env.STRIPE_SECRET_KEY || '';
  try { k = JSON.parse(fs.readFileSync(path.join(DATA, 'stripe.json'), 'utf8')).secretKey || k; } catch (e) { /* not set up */ }
  return STRIPE_KEY.test(k) ? k : '';
}
const payOnline = () => !!stripeKey();
function form(obj, pre = '', out = []) {
  for (const [k, v] of Object.entries(obj)) {
    const key = pre ? `${pre}[${k}]` : k;
    if (v && typeof v === 'object') form(v, key, out); else if (v !== undefined && v !== null) out.push(encodeURIComponent(key) + '=' + encodeURIComponent(v));
  }
  return out;
}
function stripe(method, pth, body) {
  return new Promise((resolve, reject) => {
    const data = body ? form(body).join('&') : '';
    const r = https.request({ host: 'api.stripe.com', path: '/v1/' + pth, method, timeout: 20000,
      headers: { Authorization: 'Bearer ' + stripeKey(), 'Content-Type': 'application/x-www-form-urlencoded', 'Content-Length': Buffer.byteLength(data), 'Stripe-Version': '2024-06-20' } }, (res) => {
      const chunks = []; res.on('data', (c) => chunks.push(c));
      res.on('end', () => { let j = {}; try { j = JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch (e) { /* bad reply */ }
        if (res.statusCode >= 300) reject(new Error('stripe ' + res.statusCode + ' ' + ((j.error && j.error.code) || ''))); else resolve(j); });
    });
    r.on('timeout', () => r.destroy(new Error('stripe timeout'))); r.on('error', reject); r.end(data);
  });
}
function orderMail(o) {
  const paid = o.payment === 'paid' ? 'PAID ONLINE' : 'Pay on collection';
  mail(site().notifyEmail, `New order: ${o.name}, £${o.total.toFixed(2)} (${o.time})${o.payment === 'paid' ? ', paid online' : ''}`,
    `${o.lines.map((l) => `${l.qty} x ${l.name}  £${(l.qty * l.price).toFixed(2)}`).join('\n')}\nTotal £${o.total.toFixed(2)} (${paid})\n\nName: ${o.name}\nPhone: ${o.phone}\nCollection: ${o.time}\nNotes: ${o.notes || '-'}\n\nOpen the admin: ${SITE_URL}/admin`);
}
// Asks Stripe whether an order waiting for payment has been paid. A paid
// order goes to the kitchen (and its email); one left unpaid for 2 hours lapses.
const checking = new Set();
async function settle(orderId) {
  if (checking.has(orderId)) return; checking.add(orderId);
  try {
    let o = load('orders', []).find((r) => r.id === orderId);
    if (!o || o.payment !== 'pending' || !o.checkout || !payOnline()) return;
    const cs = await stripe('GET', 'checkout/sessions/' + encodeURIComponent(o.checkout));
    const all = load('orders', []); o = all.find((r) => r.id === orderId);
    if (!o || o.payment !== 'pending') return;
    if (cs.payment_status === 'paid' && cs.amount_total === Math.round(o.total * 100)) {
      Object.assign(o, { payment: 'paid', paidAt: nowIso(), paymentRef: String(cs.payment_intent || '').slice(0, 64) });
      save('orders', all); orderMail(o);
    } else if (cs.status === 'expired' || Date.now() - Date.parse(o.at) > 2 * 3600e3) {
      Object.assign(o, { payment: 'lapsed', status: 'cancelled', updatedAt: nowIso() }); save('orders', all);
    }
  } catch (e) { /* try again on the next check */ } finally { checking.delete(orderId); }
}
setInterval(() => {
  for (const o of load('orders', []).slice(0, 200)) if (o.payment === 'pending') settle(o.id);
}, 60e3).unref();

// ---------------------------------------------------------------- visit counter
// Owner, 2026-12-12: "show me website clicks and views". Counts page views and a fixed
// list of taps per day (Europe/London). No cookies, nothing stored on the visitor's
// device, no IP address or user agent kept: visitors are counted per day by a hash
// with a random daily salt that only lives in memory. Bots are left out.
const PAGES = ['home', 'menu', 'order', 'book', 'about', 'contact'];
const TAPS = ['call', 'email', 'directions', 'reorder', 'game', 'a11y', 'cup', 'basket', 'pay-online', 'pay-collect', 'track'];
const BOTS = /bot|crawl|spider|slurp|preview|headless|lighthouse|facebookexternalhit|whatsapp|curl|wget|python|monitor|go-site/i;
const londonDay = (d = new Date()) => d.toLocaleDateString('en-CA', { timeZone: 'Europe/London' });
let stats = null, statsDirty = false, salt = { day: '', key: null, seen: new Set() };
function statsDay(k) {
  if (!stats) stats = load('stats', { days: {} });
  return (stats.days[k] = stats.days[k] || { v: {}, c: {}, u: 0 });
}
async function postHit(req, res) {
  res.writeHead(204, { 'Cache-Control': 'no-store', ...SECURITY }); res.end();
  const ua = String(req.headers['user-agent'] || '');
  if (!ua || BOTS.test(ua) || limited('hit:' + ip(req), 300, 10 * 60e3)) return;
  let b; try { b = await readBody(req, 1024); } catch (e) { return; }
  const k = str(b.k, 60), today = londonDay(), d = statsDay(today);
  let ok = false;
  if (b.t === 'v' && PAGES.includes(k)) {
    d.v[k] = (d.v[k] || 0) + 1; ok = true;
    if (salt.day !== today) salt = { day: today, key: crypto.randomBytes(16), seen: new Set() };
    const h = crypto.createHmac('sha256', salt.key).update(ip(req) + '|' + ua).digest('base64').slice(0, 16);
    if (!salt.seen.has(h)) { salt.seen.add(h); d.u += 1; }
  } else if (b.t === 'c') {
    const add = /^add:([a-z0-9-]{1,40})$/.exec(k);
    if (TAPS.includes(k) || (add && site().menu.some((c) => c.items.some((i) => i.id === add[1])))) { d.c[k] = (d.c[k] || 0) + 1; ok = true; }
  }
  if (ok) statsDirty = true;
}
function recentStats() {
  statsDay(londonDay()); const k = Object.keys(stats.days).sort().slice(-90);
  return Object.fromEntries(k.map((d) => [d, stats.days[d]]));
}
function saveStats() {
  if (!statsDirty || !stats) return;
  const keep = Object.keys(stats.days).sort().slice(-400);
  stats.days = Object.fromEntries(keep.map((k) => [k, stats.days[k]]));
  save('stats', stats); statsDirty = false;
}
setInterval(saveStats, 30e3).unref();
for (const sig of ['SIGINT', 'SIGTERM']) process.on(sig, () => { try { saveStats(); } finally { process.exit(0); } });

// ---------------------------------------------------------------- admin auth
// Admin password (owner, 2026-12-12). Kept only as a scrypt hash in DATA_DIR/admin-password.json
// (mode 600). `secret` is the hash of the last GitHub-secret password applied, so a deploy
// only resets the password when that secret has been changed, never an admin's own change.
const PWFILE = () => path.join(DATA, 'admin-password.json');
const scrypt = (pw, salt) => crypto.scryptSync(String(pw), salt, 64, { N: 16384, r: 8, p: 1 });
const mkHash = (pw) => { const salt = crypto.randomBytes(16); return { salt: salt.toString('base64'), hash: scrypt(pw, salt).toString('base64') }; };
const checkHash = (h, pw) => !!h && crypto.timingSafeEqual(scrypt(pw, Buffer.from(h.salt, 'base64')), Buffer.from(h.hash, 'base64'));
function readPw() { try { return JSON.parse(fs.readFileSync(PWFILE(), 'utf8')); } catch (e) { return null; } }
function writePw(rec) {
  const tmp = PWFILE() + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(rec), { mode: 0o600 }); fs.renameSync(tmp, PWFILE());
}
const PW_MIN = 10;
const sessions = new Map(); // token -> expiry
const SESSION_MS = 12 * 3600e3;
function cookies(req) {
  const out = {};
  for (const part of String(req.headers.cookie || '').split(';')) { const i = part.indexOf('='); if (i > 0) out[part.slice(0, i).trim()] = part.slice(i + 1).trim(); }
  return out;
}
function authed(req) {
  const t = cookies(req).scrumv_admin;
  const exp = t && sessions.get(t);
  if (!exp || exp < Date.now()) { if (t) sessions.delete(t); return false; }
  return true;
}
const COOKIE = (v, age) => `scrumv_admin=${v}; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=${age}`;

// ---------------------------------------------------------------- validation
function cleanMenu(menu) {
  if (!Array.isArray(menu)) throw new Error('menu must be a list');
  const seen = new Set();
  return menu.slice(0, 30).map((s) => ({
    cat: str(s.cat, 60) || 'Menu',
    note: str(s.note, 240),
    items: (Array.isArray(s.items) ? s.items : []).slice(0, 80).map((i) => {
      let iid = str(i.id, 40).toLowerCase().replace(/[^a-z0-9-]/g, '') || id();
      while (seen.has(iid)) iid += '-2';
      seen.add(iid);
      const price = Math.round(Number(i.price) * 100) / 100;
      return {
        id: iid,
        name: str(i.name, 80) || 'Item',
        desc: str(i.desc, 200),
        ...(/^img\/[a-z0-9-]+\.webp$/.test(str(i.img, 60)) ? { img: str(i.img, 60) } : {}),
        ...(str(i.credit, 200) ? { credit: str(i.credit, 200) } : {}),
        ...(/^https:\/\/[^\s"<>]+$/.test(str(i.creditUrl, 300)) ? { creditUrl: str(i.creditUrl, 300) } : {}),
        price: Number.isFinite(price) && price >= 0 && price < 1000 ? price : 0,
        available: i.available !== false,
        // null = not confirmed yet; a list = confirmed (may be empty: none of the 14)
        allergens: Array.isArray(i.allergens) ? ALLERGENS.filter((a) => i.allergens.includes(a)) : null,
      };
    }),
  }));
}
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;
function cleanHours(hours) {
  if (!Array.isArray(hours) || hours.length !== 7) throw new Error('hours must have 7 days');
  return hours.map((h, i) => ({
    day: DAYS[i], closed: !!h.closed,
    open: TIME.test(h.open) ? h.open : '09:00', close: TIME.test(h.close) ? h.close : '18:00',
  }));
}

// A dish shows its photo when public/img/<id>.webp exists (make_photos.py).
const PHOTOS = new Set();
try { for (const f of fs.readdirSync(path.join(PUBLIC, 'img'))) if (/^[a-z0-9-]+\.webp$/.test(f)) PHOTOS.add(f.slice(0, -5)); } catch (e) { /* no photos yet */ }
// Photos and their credits always follow the repo's menu.json (owner's own
// photos, 2026-12-10), even when the saved menu is an older copy.
const REAL_PHOTO = new Map(REAL_MENU.flatMap((c) => c.items).filter((i) => i.img).map((i) => [i.id, { img: i.img, credit: i.credit, creditUrl: i.creditUrl }]));
const withPhoto = (i) => {
  const p = REAL_PHOTO.get(i.id);
  if (p) { const { img, credit, creditUrl, ...rest } = i; return { ...rest, ...Object.fromEntries(Object.entries(p).filter(([, v]) => v)) }; }
  return i.img || !PHOTOS.has(i.id) ? i : { ...i, img: `img/${i.id}.webp` };
};
function publicSite() {
  const s = site();
  return {
    notice: s.notice || '', menuConfirmed: !!s.menuConfirmed, hours: s.hours, live: true, payOnline: payOnline(),
      stats: (() => { if (!stats) stats = load('stats', { days: {} }); const k = Object.keys(stats.days).sort().slice(-90); return Object.fromEntries(k.map((d) => [d, stats.days[d]])); })(), today: londonDay(),
    menu: s.menu.map((c) => ({ cat: c.cat, note: c.note || '', items: c.items.filter((i) => i.available).map(withPhoto) })).filter((c) => c.items.length),
  };
}

// ---------------------------------------------------------------- public posts
function honeypot(b) { return str(b.website, 100) !== ''; }
const PHONE = /^[+0-9 ()-]{6,20}$/;
const EMAIL = /^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,}$/;

// Days the café is closed (owner's Christmas opening hours, 2026-12-23), UK dates.
// No online orders on these days and no table requests for them. The site shows the
// same dates (index.src.html CLOSED).
const CLOSED = [{ from: '2026-12-23', to: '2027-01-03', back: 'Monday 4 January at 9am' }];
const closedOn = (day) => CLOSED.find((c) => day >= c.from && day <= c.to);

async function postOrder(req, res) {
  const b = await readBody(req);
  if (honeypot(b)) return send(res, 200, { ok: true, ref: id() });
  const shut = closedOn(londonDay());
  if (shut) return send(res, 400, { error: `We're closed for Christmas, so online orders are paused until ${shut.back}.` });
  const name = str(b.name, 80), phone = str(b.phone, 20), time = str(b.time, 40), notes = str(b.notes, 500);
  if (!name || !PHONE.test(phone) || !time) return send(res, 400, { error: 'Please give your name, a phone number and a collection time.' });
  const items = {}; for (const c of site().menu) for (const i of c.items) if (i.available) items[i.id] = { ...i, cat: c.cat };
  const lines = [];
  for (const l of Array.isArray(b.items) ? b.items.slice(0, 40) : []) {
    const it = items[str(l.id, 40)]; const qty = Math.min(20, Math.max(0, parseInt(l.qty, 10) || 0));
    if (it && qty) lines.push({ id: it.id, name: `${it.name} (${it.cat})`, qty, price: it.price });
  }
  if (!lines.length) return send(res, 400, { error: 'Your basket is empty, or its items are no longer on the menu.' });
  const total = Math.round(lines.reduce((t, l) => t + l.qty * l.price, 0) * 100) / 100;
  const online = b.pay === 'online';
  if (online && !payOnline()) return send(res, 400, { error: 'Paying online isn\'t available right now. Please choose to pay when you collect.' });
  if (online && total < 0.3) return send(res, 400, { error: 'Orders under 30p can\'t be paid online. Please pay when you collect.' });
  // track: a secret link for the customer's order tracker (no name or phone is ever shown with it).
  const order = { id: id(), track: crypto.randomBytes(12).toString('base64url'), at: nowIso(), status: 'new', name, phone, time, notes, lines, total,
    payment: online ? 'pending' : 'on-collection' };
  if (online) {
    // The price of each line comes from the server's menu, never from the browser.
    let cs;
    try {
      cs = await stripe('POST', 'checkout/sessions', {
        mode: 'payment', client_reference_id: order.id, metadata: { order: order.id },
        success_url: `${SITE_URL}/?paid=${order.track}#order`, cancel_url: `${SITE_URL}/?unpaid=${order.track}#order`,
        expires_at: Math.floor(Date.now() / 1000) + 31 * 60,
        payment_intent_data: { description: `Scrum V order ${order.id.slice(-6).toUpperCase()}` },
        line_items: Object.fromEntries(lines.map((l, n) => [n, { quantity: l.qty, price_data: { currency: 'gbp', unit_amount: Math.round(l.price * 100), product_data: { name: l.name.slice(0, 120) } } }])),
      });
    } catch (e) { return send(res, 502, { error: 'We couldn\'t open the payment page. Please try again, or pay when you collect.' }); }
    order.checkout = cs.id;
    const all = load('orders', []); all.unshift(order); save('orders', all.slice(0, 5000));
    return send(res, 200, { ok: true, ref: order.id.slice(-6).toUpperCase(), total, track: order.track, pay: cs.url });
  }
  const all = load('orders', []); all.unshift(order); save('orders', all.slice(0, 5000));
  orderMail(order);
  send(res, 200, { ok: true, ref: order.id.slice(-6).toUpperCase(), total, track: order.track });
}

async function postBooking(req, res) {
  const b = await readBody(req);
  if (honeypot(b)) return send(res, 200, { ok: true });
  const name = str(b.name, 80), phone = str(b.phone, 20), date = str(b.date, 10), time = str(b.time, 5);
  const guests = str(b.guests, 10), occasion = str(b.occasion, 80), notes = str(b.notes, 500);
  if (!name || !PHONE.test(phone) || !/^\d{4}-\d{2}-\d{2}$/.test(date) || !TIME.test(time) || !guests) {
    return send(res, 400, { error: 'Please fill in your name, phone, date, time and number of guests.' });
  }
  const shutB = closedOn(date);
  if (shutB) return send(res, 400, { error: `We're closed on that day. Please choose a date from ${shutB.back.replace(/ at .*/, '')}.` });
  const booking = { id: id(), at: nowIso(), status: 'new', name, phone, date, time, guests, occasion, notes };
  const all = load('bookings', []); all.unshift(booking); save('bookings', all.slice(0, 5000));
  mail(site().notifyEmail, `New table request: ${name}, ${guests} on ${date} at ${time}`,
    `Name: ${name}\nPhone: ${phone}\nDate: ${date} ${time}\nGuests: ${guests}\nOccasion: ${occasion || '-'}\nNotes: ${notes || '-'}\n\nOpen the admin: ${SITE_URL}/admin`);
  send(res, 200, { ok: true });
}

async function postMessage(req, res) {
  const b = await readBody(req);
  if (honeypot(b)) return send(res, 200, { ok: true });
  const name = str(b.name, 80), email = str(b.email, 200), message = str(b.message, 2000);
  if (!name || !EMAIL.test(email) || !message) return send(res, 400, { error: 'Please give your name, email and a message.' });
  const m = { id: id(), at: nowIso(), status: 'new', name, email, message };
  const all = load('messages', []); all.unshift(m); save('messages', all.slice(0, 5000));
  mail(site().notifyEmail, `Website message from ${name}`, `From: ${name} <${email}>\n\n${message}\n\nOpen the admin: ${SITE_URL}/admin`);
  send(res, 200, { ok: true });
}

// ---------------------------------------------------------------- admin api
const STATUSES = { orders: ['new', 'accepted', 'ready', 'collected', 'cancelled'], bookings: ['new', 'confirmed', 'declined', 'cancelled'], messages: ['new', 'read', 'replied'] };

async function admin(req, res, sub) {
  if (sub === 'login' && req.method === 'POST') {
    if (limited('login:' + ip(req), 8, 15 * 60e3) || limited('login:all', 40, 15 * 60e3)) return send(res, 429, { error: 'Too many tries. Wait 15 minutes.' });
    const b = await readBody(req); const rec = readPw();
    if (!rec) return send(res, 503, { error: 'No admin password has been set yet. Ask Vesopa to set one.' });
    if (!checkHash(rec, str(b.password, 200))) return send(res, 401, { error: 'That password is wrong.' });
    const t = crypto.randomBytes(32).toString('hex'); sessions.set(t, Date.now() + SESSION_MS);
    return send(res, 200, { ok: true }, { 'Set-Cookie': COOKIE(t, SESSION_MS / 1000) });
  }

  if (!authed(req)) return send(res, 401, { error: 'Please sign in.' });
  if (req.method !== 'GET' && req.headers['x-scrumv'] !== '1') return send(res, 403, { error: 'Bad request.' });

  if (sub === 'password' && req.method === 'POST') {
    if (limited('pwchange:' + ip(req), 8, 15 * 60e3)) return send(res, 429, { error: 'Too many tries. Wait 15 minutes.' });
    const b = await readBody(req); const rec = readPw(); const next = str(b.next, 200);
    if (!rec || !checkHash(rec, str(b.current, 200))) return send(res, 400, { error: 'Your current password is wrong.' });
    if (next.length < PW_MIN) return send(res, 400, { error: `The new password needs at least ${PW_MIN} characters.` });
    writePw({ ...rec, ...mkHash(next), setAt: nowIso(), from: 'admin' });
    // Signed out everywhere else; this browser stays signed in.
    const mine = cookies(req).scrumv_admin; for (const k of [...sessions.keys()]) if (k !== mine) sessions.delete(k);
    return send(res, 200, { ok: true });
  }
  if (sub === 'logout') { sessions.delete(cookies(req).scrumv_admin); return send(res, 200, { ok: true }, { 'Set-Cookie': COOKIE('', 0) }); }
  if (sub === 'state' && req.method === 'GET') {
    return send(res, 200, { email: 'Admin', pwSetAt: (readPw() || {}).setAt || '', site: site(), allergens: ALLERGENS,
      orders: load('orders', []).filter((r) => r.payment !== 'pending' && r.payment !== 'lapsed').slice(0, 300), payOnline: payOnline(), stats: recentStats(), today: londonDay(), bookings: load('bookings', []).slice(0, 300), messages: load('messages', []).slice(0, 300) });
  }
  const m = /^(orders|bookings|messages)\/([a-z0-9]+)$/.exec(sub);
  if (m && req.method === 'POST') {
    const b = await readBody(req);
    if (!STATUSES[m[1]].includes(b.status)) return send(res, 400, { error: 'Unknown status.' });
    const all = load(m[1], []); const row = all.find((r) => r.id === m[2]);
    if (!row) return send(res, 404, { error: 'Not found.' });
    row.status = b.status; row.updatedAt = nowIso(); save(m[1], all);
    return send(res, 200, { ok: true });
  }
  if (sub === 'site' && req.method === 'POST') {
    const b = await readBody(req, 256 * 1024); const s = site();
    try {
      if ('menu' in b) s.menu = cleanMenu(b.menu);
      if ('hours' in b) s.hours = cleanHours(b.hours);
      if ('notice' in b) s.notice = str(b.notice, 300);
      if ('menuConfirmed' in b) s.menuConfirmed = !!b.menuConfirmed;
      if ('notifyEmail' in b) { const e = str(b.notifyEmail, 200); if (e && !EMAIL.test(e)) throw new Error('That email address does not look right.'); s.notifyEmail = e; }
    } catch (e) { return send(res, 400, { error: e.message }); }
    save('site', s); return send(res, 200, { ok: true, site: s });
  }
  send(res, 404, { error: 'Not found.' });
}

// ---------------------------------------------------------------- static
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.txt': 'text/plain; charset=utf-8', '.xml': 'application/xml', '.webp': 'image/webp', '.png': 'image/png', '.ico': 'image/x-icon', '.svg': 'image/svg+xml', '.webmanifest': 'application/manifest+json' };
function serveFile(res, p, cache) {
  fs.readFile(p, (err, buf) => {
    if (err) return send(res, 404, 'Not found');
    res.writeHead(200, { 'Content-Type': TYPES[path.extname(p)] || 'application/octet-stream', 'Cache-Control': cache, ...SECURITY });
    res.end(buf);
  });
}

const server = http.createServer(async (req, res) => {
  const host = String(req.headers.host || '').toLowerCase().replace(/:\d+$/, '');
  if (REDIRECT_HOSTS.includes(host)) {
    // The old address: everything moves to the café's own domain.
    res.writeHead(301, { Location: SITE_URL + (req.url.startsWith('/') ? req.url : '/'), 'Cache-Control': 'max-age=3600' });
    return res.end();
  }
  const url = new URL(req.url, 'http://x');
  const p = decodeURIComponent(url.pathname);
  try {
    if (p === '/health') return send(res, 200, 'ok');
    if (p === '/api/site' && req.method === 'GET') return send(res, 200, publicSite());
    if (p === '/api/hit' && req.method === 'POST') return await postHit(req, res);
    if (req.method === 'POST' && ['/api/orders', '/api/bookings', '/api/messages'].includes(p)) {
      if (limited('post:' + ip(req), 12, 10 * 60e3)) return send(res, 429, { error: 'Too many requests. Please call us instead.' });
      if (p === '/api/orders') return await postOrder(req, res);
      if (p === '/api/bookings') return await postBooking(req, res);
      return await postMessage(req, res);
    }
    // Order tracker (owner, 2026-12-10: online ordering): status only, found by the order's secret link.
    const tm = /^\/api\/orders\/track\/([A-Za-z0-9_-]{16})$/.exec(p);
    if (tm && req.method === 'GET') {
      if (limited('track:' + ip(req), 120, 10 * 60e3)) return send(res, 429, { error: 'Too many requests.' });
      const o = load('orders', []).find((r) => r.track === tm[1]);
      if (!o) return send(res, 404, { error: 'Order not found.' });
      if (o.payment === 'pending') { await settle(o.id); Object.assign(o, load('orders', []).find((r) => r.id === o.id)); }
      return send(res, 200, { ref: o.id.slice(-6).toUpperCase(), status: o.status, payment: o.payment || 'on-collection', at: o.at, updatedAt: o.updatedAt || o.at, time: o.time,
        lines: o.lines.map((l) => ({ id: l.id, name: l.name, qty: l.qty })), total: o.total });
    }
    if (p.startsWith('/api/admin/')) return await admin(req, res, p.slice('/api/admin/'.length));
    if (p === '/admin' || p === '/admin/') return serveFile(res, path.join(__dirname, 'admin', 'index.html'), 'no-store');
    if (req.method !== 'GET' && req.method !== 'HEAD') return send(res, 405, 'Method not allowed');
    const rel = p === '/' ? 'index.html' : p === '/privacy' ? 'privacy.html' : p.slice(1);
    const full = path.normalize(path.join(PUBLIC, rel));
    if (!full.startsWith(PUBLIC + path.sep)) return send(res, 404, 'Not found');
    return serveFile(res, full, rel === 'index.html' ? 'no-cache' : 'public, max-age=86400');
  } catch (e) {
    return send(res, /too large|bad json/.test(e.message) ? 400 : 500, { error: 'Something went wrong. Please call us.' });
  }
});

if (process.argv.includes('--set-password')) {
  // deploy.py: the GitHub secret's password arrives on stdin (never on a command line).
  const pw = fs.readFileSync(0, 'utf8').replace(/\r?\n$/, '');
  if (pw.length < PW_MIN) { console.log(`admin password: NOT set (the secret needs at least ${PW_MIN} characters)`); process.exit(1); }
  fs.mkdirSync(DATA, { recursive: true });
  const rec = readPw();
  if (rec && rec.secret && checkHash(rec.secret, pw)) console.log('admin password: unchanged (the secret is the one already applied)');
  else { const h = mkHash(pw); writePw({ ...h, secret: h, setAt: nowIso(), from: 'github' }); console.log('admin password: set from the GitHub secret'); }
  process.exit(0);
} else if (process.argv.includes('--test-mail')) {
  // A harmless test to the admin address (no code, no secret).
  const sent = mail(ADMIN_EMAIL, 'Scrum V: test email from the website',
    `This is a test from ${SITE_URL}. If it reached you, order, booking and message notices will too.`);
  console.log('test email: ' + (sent ? 'handed to the mail server for ' + ADMIN_EMAIL : 'NOT sent (no sendmail here)'));
  setTimeout(() => process.exit(0), 1500);
} else {
  // Passwords are gone (sign-in is by emailed code): drop the old ones.
  for (const f of ['first-admin-password.txt', 'admin.json']) { try { fs.unlinkSync(path.join(DATA, f)); } catch (e) { /* none */ } }
  const s0 = load('site', null);
  if (!s0) save('site', DEFAULT_SITE);
  // Moved to scrumvcafe.site (owner, 2026-12-08): notices that still go to the
  // old default address follow the move; an address the admin chose is kept.
  else {
    const s1 = { ...s0 };
    if (String(s1.notifyEmail || '').toLowerCase() === OLD_NOTIFY && NOTIFY !== OLD_NOTIFY) s1.notifyEmail = NOTIFY;
    // The café's real menu replaces the sample one once (owner, 2026-12-09);
    // the old menu is kept beside it. Later admin edits are never replaced.
    if ((s1.menuVersion || 1) < MENU_VERSION) {
      save('site-menu-v' + (s1.menuVersion || 1), s1.menu);
      Object.assign(s1, { menu: REAL_MENU, menuConfirmed: true, menuVersion: MENU_VERSION });
    }
    if (JSON.stringify(s1) !== JSON.stringify(s0)) save('site', s1);
  }
  server.listen(PORT, '127.0.0.1', () => console.log(`scrumv site on 127.0.0.1:${PORT}`));
}
