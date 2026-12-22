/**
 * Connecting Vesopa Play from the Alexa app (owner, 2026-12-22: "a popup
 * appears and disconnect button from the Alexa is possible", as Spotify has).
 *
 * Amazon calls it account linking: an OAuth 2.0 authorisation code grant in
 * which this server is the provider.
 *
 *   GET  /alexa/link         the Alexa app opens this in its sign-in sheet. The
 *                            person signs in with their Vesopa account (the
 *                            back office's own sign-in, backoffice_auth.js)
 *   POST /alexa/link/allow   they choose the venue and press Allow; Amazon gets
 *                            a one-time code at its own return address
 *   POST /alexa/token        Amazon swaps the code, with the client secret, for
 *                            tokens, and renews them
 *
 * Every request from an Echo on that Amazon account then carries an access
 * token (play_alexa.js reads it). It names one connection, is checked against
 * the database each time, and opens nothing else here: it is signed with a key
 * of its own, so no other route can accept it.
 *
 * What keeps a stranger out:
 *   - codes go only to Amazon's return addresses for Vesopa's own developer
 *     account (REDIRECTS); anything else is answered here, never redirected;
 *   - a cookie ties the whole trip to the browser that began it;
 *   - only somebody whose role may connect the venue's music can allow it, and
 *     only for a site they manage;
 *   - codes work once, for five minutes, and are kept hashed, like the refresh
 *     tokens.
 *
 * Off until ALEXA_LINK_CLIENT_SECRET is in .env (the "Go - server" workflow
 * makes one). The same value goes in the Alexa console, Account linking.
 */
'use strict';

const crypto = require('crypto');
const express = require('express');
const jwt = require('jsonwebtoken');

const CLIENT_ID = 'vesopa-play-alexa';
// Alexa console > Account linking > Alexa Redirect URLs.
const VENDOR = process.env.ALEXA_VENDOR_ID || 'M1TFQJ3FRWNK1F';
const REDIRECTS = new Set(['pitangui.amazon.com', 'layla.amazon.com', 'alexa.amazon.co.jp'].flatMap((h) => [
  `https://${h}/api/skill/link/${VENDOR}`,
  `https://${h}/spa/skill/account-linking-status.html?vendorId=${VENDOR}`,
]));
const COOKIE = 'vesopa_alexa';
const TRIP_MS = 15 * 60000; // from the Alexa app to Allow
const CODE_MS = 5 * 60000;
const ACCESS_SECONDS = 3600;
const MAX_TRIPS = 2000;

const hash = (s) => crypto.createHash('sha256').update(String(s)).digest('hex');
const random = () => crypto.randomBytes(32).toString('base64url');
const same = (a, b) => crypto.timingSafeEqual(Buffer.from(hash(a)), Buffer.from(hash(b)));
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const accessKey = (secret) => `alexa-link:${secret}`;

/** The connections themselves; play_alexa.js holds one of these. */
function createAccounts({ pool, tokenKey, now = () => new Date() }) {
  const TABLE = `CREATE TABLE IF NOT EXISTS epos_play_alexa_accounts (
      id INT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      linked_by VARCHAR(255) NULL,
      linked_at DATETIME NOT NULL,
      code_hash CHAR(64) NULL,
      code_expires DATETIME NULL,
      redirect_uri VARCHAR(255) NULL,
      refresh_hash CHAR(64) NULL,
      UNIQUE KEY uq_code (code_hash),
      UNIQUE KEY uq_refresh (refresh_hash),
      KEY k_office (office)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`;

  /** Allow was pressed: a code for Amazon, good once. */
  async function grant(office, by, redirect) {
    await pool.query('DELETE FROM epos_play_alexa_accounts WHERE refresh_hash IS NULL AND code_expires < ?', [now()]);
    const code = random();
    await pool.query(
      'INSERT INTO epos_play_alexa_accounts (office, linked_by, linked_at, code_hash, code_expires, redirect_uri) VALUES (?, ?, ?, ?, ?, ?)',
      [office, by || null, now(), hash(code), new Date(now().getTime() + CODE_MS), redirect]);
    return code;
  }

  const tokens = (id, refresh) => ({
    access_token: jwt.sign({ scope: 'alexa', link: id }, accessKey(tokenKey), { expiresIn: ACCESS_SECONDS, algorithm: 'HS256' }),
    token_type: 'bearer',
    expires_in: ACCESS_SECONDS,
    refresh_token: refresh,
  });

  /** Amazon's first call. Null when the code is wrong, old or already used. */
  async function redeem(code, redirect) {
    const [[row]] = await pool.query('SELECT * FROM epos_play_alexa_accounts WHERE code_hash = ?', [hash(code)]);
    if (!row || new Date(row.code_expires).getTime() < now().getTime() || row.redirect_uri !== redirect) return null;
    const refresh = random();
    // Conditional, so two calls with one code cannot both succeed.
    const [r] = await pool.query(
      'UPDATE epos_play_alexa_accounts SET code_hash = NULL, code_expires = NULL, refresh_hash = ? WHERE id = ? AND code_hash = ?',
      [hash(refresh), row.id, hash(code)]);
    return r.affectedRows === 1 ? tokens(row.id, refresh) : null;
  }

  /**
   * Later calls. The refresh token stays the same: changing it each time would
   * disconnect the venue whenever one of our answers was lost on the way.
   */
  async function renew(refresh) {
    const [[row]] = await pool.query('SELECT * FROM epos_play_alexa_accounts WHERE refresh_hash = ?', [hash(refresh)]);
    return row ? tokens(row.id, refresh) : null;
  }

  /** The connection a request's access token names, while it still exists. */
  async function fromToken(token) {
    if (!token || !tokenKey) return null;
    let c;
    try { c = jwt.verify(String(token), accessKey(tokenKey), { algorithms: ['HS256'] }); } catch { return null; }
    if (c.scope !== 'alexa' || !c.link) return null;
    const [[row]] = await pool.query('SELECT * FROM epos_play_alexa_accounts WHERE id = ?', [c.link]);
    return row && row.refresh_hash ? row : null;
  }

  async function list(office) {
    const [rows] = await pool.query('SELECT id, linked_by, linked_at FROM epos_play_alexa_accounts WHERE office = ? AND refresh_hash IS NOT NULL ORDER BY linked_at', [office]);
    return rows.map((r) => ({ id: r.id, linked_by: r.linked_by, linked_at: r.linked_at }));
  }

  /** Disconnect: its Echos forget the venue at their next request. */
  async function remove(office, id) {
    const [r] = await pool.query('DELETE FROM epos_play_alexa_accounts WHERE office = ? AND id = ?', [office, Number(id)]);
    if (r.affectedRows) await pool.query('DELETE FROM epos_play_alexa_devices WHERE office = ? AND link_id = ?', [office, Number(id)]);
  }

  return { TABLE, grant, redeem, renew, fromToken, list, remove };
}

// ---- The pages ----------------------------------------------------------------

function page(title, body) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><meta name="theme-color" content="#0B0E0A"><title>${esc(title)}</title><style>
*{box-sizing:border-box}body{margin:0;background:#0B0E0A;color:#F2EFE6;font:17px/1.5 Archivo,system-ui,-apple-system,'Segoe UI',Roboto,sans-serif}
main{max-width:460px;margin:0 auto;padding:36px 22px}svg{width:58px;height:auto;margin-bottom:22px}
h1{font-size:26px;line-height:1.15;margin:0 0 12px}p,li{color:#d9d6cc}ul{padding-left:20px}
label{display:block;font-weight:600;margin:20px 0 6px}select{width:100%;font:inherit;padding:13px;border-radius:12px;border:1px solid #3a4532;background:#151a13;color:#F2EFE6}
button{width:100%;font:inherit;font-weight:600;line-height:1;padding:16px;border-radius:999px;border:0;margin-top:14px;cursor:pointer}
.yes{background:#A5C715;color:#0B0E0A;margin-top:24px}.no{background:transparent;color:#F2EFE6;border:1px solid #3a4532}.small{font-size:14px;color:#9c9a92}
:focus-visible{outline:3px solid #F2EFE6;outline-offset:2px}</style></head><body><main>
<svg aria-label="Vesopa" role="img" fill="#A5C715" viewBox="0 0 46.35 33.09"><polygon points="9.95 0 0 0 18.01 33.09 27.96 33.09 9.95 0"/><polygon points="27.4 16.54 37.35 16.54 46.35 0 36.4 0 27.4 16.54"/><polygon fill="#fff" points="27.4 16.54 18.39 33.09 28.34 33.09 37.35 16.54 27.4 16.54"/></svg>
${body}</main></body></html>`;
}
const sorry = (text) => page('Vesopa Play', `<h1>That did not work</h1><p>${esc(text)}</p><p class="small">Close this page, then start again in the Alexa app.</p>`);

function consentPage(trip, id) {
  const { user, sites } = trip;
  const venue = sites.length === 1
    ? `<input type="hidden" name="office" value="${esc(sites[0].id)}"><p><strong>${esc(sites[0].name)}</strong></p>`
    : `<label for="office">Which venue?</label><select id="office" name="office">${sites.map((s) => `<option value="${esc(s.id)}"${s.home ? ' selected' : ''}>${esc(s.name)}</option>`).join('')}</select>`;
  return page('Connect Alexa to Vesopa', `<h1>Connect Alexa to Vesopa?</h1>
<form method="post" action="/alexa/link/allow"><input type="hidden" name="trip" value="${esc(id)}">${venue}
<p>Every Echo on your Amazon account will be able to:</p>
<ul><li>show the venue's kitchen orders and mark them ready</li><li>show customers which orders are ready</li><li>play the venue's Spotify</li></ul>
<button class="yes" name="answer" value="allow">Allow</button><button class="no" name="answer" value="cancel">Cancel</button></form>
<p class="small">Signed in as ${esc(user.email)}. To disconnect, disable Vesopa Play in the Alexa app, or use Vesopa Play in Vesopa Go.</p>`);
}

// ---- The routes ---------------------------------------------------------------

/** The venues this person may connect: active ones, if their role allows it. */
async function sitesToConnect(pool, user) {
  const { sitesFor, isSupport, everyOffice } = require('./sites');
  const { attachAccess } = require('./permissions');
  const req = { user: { sub: user.id, role: user.role } };
  await new Promise((resolve, reject) => { attachAccess({ pool })(req, null, (e) => (e ? reject(e) : resolve())); });
  if (!req.access.unrestricted && !req.access.granted.has('play.music.connect')) return { refused: true, sites: [] };
  let sites = await sitesFor(pool, user.id);
  if (await isSupport(pool, user.id)) {
    const own = new Map(sites.map((s) => [Number(s.id), s]));
    sites = (await everyOffice(pool)).map((o) => own.get(Number(o.id)) || o);
  }
  return { sites: sites.filter((s) => s.status === 'active' && s.contact_email) };
}

function linkRoutes({
  pool, svc, secret = process.env.ALEXA_LINK_CLIENT_SECRET || '',
  auth = require('./backoffice_auth'), sitesOf = sitesToConnect, now = () => Date.now(),
}) {
  const router = express.Router();
  const form = express.urlencoded({ extended: false, limit: '16kb' });
  const { readCookie } = require('./bo_cookie');
  const { limiter } = require('./public_limits');
  const trips = new Map(); // one per sign-in under way; a restart loses only those

  const send = (res, status, html) => res.status(status).set({
    'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', 'X-Frame-Options': 'DENY', 'X-Content-Type-Options': 'nosniff',
  }).type('html').send(html);
  const back = (res, trip, params) => {
    const u = new URL(trip.redirect);
    for (const [k, v] of Object.entries({ ...params, state: trip.state })) u.searchParams.set(k, v);
    res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' }).redirect(303, u.href);
  };
  const tripOf = (req, id) => {
    const trip = trips.get(String(id || ''));
    const cookie = readCookie(req, COOKIE);
    if (!trip || now() - trip.at > TRIP_MS || !cookie || !same(cookie, trip.cookie)) return null;
    return trip;
  };

  router.get('/alexa/link', limiter(60, 10 * 60000), (req, res) => {
    const q = req.query;
    if (!secret || !auth.LIVE) return send(res, 503, sorry('Connecting from the Alexa app is not switched on yet.'));
    if (q.client_id !== CLIENT_ID || !REDIRECTS.has(String(q.redirect_uri || ''))) return send(res, 400, sorry('This page only opens from the Alexa app.'));
    const trip = { at: now(), redirect: String(q.redirect_uri), state: String(q.state || '').slice(0, 4096), cookie: random() };
    if (q.response_type !== 'code' || !q.state) return back(res, trip, { error: 'invalid_request' });
    for (const [k, t] of trips) if (now() - t.at > TRIP_MS || trips.size >= MAX_TRIPS) trips.delete(k); else break;
    const id = random();
    trips.set(id, trip);
    // Lax: the cookie must come back with the return from auth.vesopa.com.
    res.append('Set-Cookie', `${COOKIE}=${trip.cookie}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=${TRIP_MS / 1000}`);
    res.set('Cache-Control', 'no-store');
    res.redirect(303, auth.client.begin({ returnTo: `alexa:${id}` }).url);
  });

  // Back from the Vesopa sign-in, with a back-office user who may sign in.
  auth.afterSignIn.set('alexa', async (req, res, id, user) => {
    const trip = tripOf(req, id);
    if (!trip) return send(res, 400, sorry('That took too long, or it was opened in another browser.'));
    const { sites, refused } = await sitesOf(pool, user);
    if (refused) return send(res, 403, sorry('Your role does not include connecting the venue\'s music. Ask a manager to do this.'));
    if (!sites.length) return send(res, 403, sorry('This login has no active venue to connect.'));
    trip.user = user;
    trip.sites = sites;
    return send(res, 200, consentPage(trip, id));
  });

  router.post('/alexa/link/allow', form, async (req, res) => {
    const b = req.body || {};
    const trip = tripOf(req, b.trip);
    if (!trip || !trip.user) return send(res, 400, sorry('That took too long, or it was opened in another browser.'));
    const site = trip.sites.find((s) => String(s.id) === String(b.office));
    if (b.answer === 'allow' && !site) return send(res, 400, consentPage(trip, String(b.trip)));
    trips.delete(String(b.trip)); // one answer
    if (b.answer !== 'allow') return back(res, trip, { error: 'access_denied' });
    try {
      await svc.ensure();
      const code = await svc.accounts.grant(site.contact_email, trip.user.email, trip.redirect);
      console.log(`[alexa] ${trip.user.email} connected ${site.name} (${site.id}) from the Alexa app`);
      return back(res, trip, { code });
    } catch (e) {
      console.error('[alexa] connect', e);
      return back(res, trip, { error: 'server_error' });
    }
  });

  router.post('/alexa/token', form, async (req, res) => {
    res.set({ 'Cache-Control': 'no-store', Pragma: 'no-cache' });
    const b = req.body || {};
    let id = String(b.client_id || '');
    let given = String(b.client_secret || '');
    const basic = /^Basic (.+)$/i.exec(req.headers.authorization || '');
    if (basic) {
      const s = Buffer.from(basic[1], 'base64').toString('utf8');
      const i = s.indexOf(':');
      id = s.slice(0, i);
      given = s.slice(i + 1);
    }
    if (!secret || id !== CLIENT_ID || !same(given, secret)) {
      console.warn('[alexa] token: wrong client id or secret (Alexa console, Account linking)');
      return res.status(401).json({ error: 'invalid_client' });
    }
    try {
      await svc.ensure();
      let t = null;
      if (b.grant_type === 'authorization_code') t = await svc.accounts.redeem(String(b.code || ''), String(b.redirect_uri || ''));
      else if (b.grant_type === 'refresh_token') t = await svc.accounts.renew(String(b.refresh_token || ''));
      else return res.status(400).json({ error: 'unsupported_grant_type' });
      if (!t) return res.status(400).json({ error: 'invalid_grant' });
      return res.json(t);
    } catch (e) {
      console.error('[alexa] token', e);
      return res.status(500).json({ error: 'server_error' });
    }
  });

  return router;
}

module.exports = { createAccounts, linkRoutes, sitesToConnect, CLIENT_ID, REDIRECTS };
