/**
 * Connecting Vesopa Play from the Alexa app (owner, 2026-12-22: "a popup
 * appears and disconnect button from the Alexa is possible", as Spotify has).
 *
 * Amazon calls it account linking: an OAuth 2.0 authorisation code grant in
 * which this server is the provider.
 *
 *   GET  /alexa/link         the Alexa app opens this in its sign-in sheet. The
 *                            person signs in with their Vesopa account, as
 *                            Alexa's own application in Vesopa Auth, with its
 *                            logo (vesopa_auth/scripts/alexa-client.js)
 *   GET  /alexa/callback     back from Vesopa Auth: which venue?
 *   POST /alexa/link/allow   they choose the venue and press Allow; Amazon gets
 *                            a one-time code at its own return address
 *   POST /till/play/alexa/authorize
 *                            the same Allow, in Vesopa Go: the Alexa app opens
 *                            play.vesopa.com/alexa/app, which is Go on a phone
 *                            that has it and this server's /alexa/link otherwise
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
 *   - PKCE: a code is no use without the verifier only its requester has;
 *   - a cookie ties the whole trip to the browser that began it;
 *   - only somebody whose role may connect the venue's music can allow it, and
 *     only for a site they manage;
 *   - codes work once, for five minutes, and are kept hashed, like the refresh
 *     tokens.
 *
 * play.vesopa.com/alexa connects and manages the same connections from a
 * browser (alexa_site.js).
 *
 * Off until ALEXA_LINK_CLIENT_SECRET and VESOPA_AUTH_ALEXA_CLIENT_ID/_SECRET
 * are in .env (the "Go - server" workflow makes them). The first also goes in
 * the Alexa console, Account linking.
 */
'use strict';

const crypto = require('crypto');
const express = require('express');
const jwt = require('jsonwebtoken');
const { createClient } = require('./vesopa_oidc');
const { PLAY_HOST } = require('./play_site');
const { consentPage, appSorry: sorry } = require('./alexa_pages');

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
/** PKCE: what the verifier that comes with the code must hash to. */
const s256 = (v) => crypto.createHash('sha256').update(String(v)).digest('base64url');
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
  async function grant(office, by, redirect, challenge) {
    await pool.query('DELETE FROM epos_play_alexa_accounts WHERE refresh_hash IS NULL AND code_expires < ?', [now()]);
    const code = random();
    await pool.query(
      'INSERT INTO epos_play_alexa_accounts (office, linked_by, linked_at, code_hash, code_expires, redirect_uri, code_challenge) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [office, by || null, now(), hash(code), new Date(now().getTime() + CODE_MS), redirect, challenge]);
    return code;
  }

  const tokens = (id, refresh) => ({
    access_token: jwt.sign({ scope: 'alexa', link: id }, accessKey(tokenKey), { expiresIn: ACCESS_SECONDS, algorithm: 'HS256' }),
    token_type: 'bearer',
    expires_in: ACCESS_SECONDS,
    refresh_token: refresh,
  });

  /** Amazon's first call. Null when the code is wrong, old or already used. */
  async function redeem(code, redirect, verifier) {
    const [[row]] = await pool.query('SELECT * FROM epos_play_alexa_accounts WHERE code_hash = ?', [hash(code)]);
    if (!row || new Date(row.code_expires).getTime() < now().getTime() || row.redirect_uri !== redirect) return null;
    if (!row.code_challenge || !same(s256(verifier), row.code_challenge)) return null;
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

  /** Amazon's console allows linking: somebody has linked. Asked until it is so. */
  let linked = false;
  async function everLinked() {
    if (!linked) {
      const [[row]] = await pool.query('SELECT id FROM epos_play_alexa_accounts WHERE refresh_hash IS NOT NULL LIMIT 1');
      linked = Boolean(row);
    }
    return linked;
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

  // The table was live for an hour before PKCE.
  const UPGRADE = 'ALTER TABLE epos_play_alexa_accounts ADD COLUMN IF NOT EXISTS code_challenge VARCHAR(128) NULL';

  return { TABLE, UPGRADE, grant, redeem, renew, fromToken, everLinked, list, remove };
}

// ---- The routes ---------------------------------------------------------------

/** What the Alexa app asked for, checked. `error` is for Amazon, `refuse` is not. */
function asked(q) {
  if (q.client_id !== CLIENT_ID || !REDIRECTS.has(String(q.redirect_uri || ''))) return { refuse: true };
  const want = { redirect: String(q.redirect_uri), state: String(q.state || '').slice(0, 4096), challenge: String(q.code_challenge || '') };
  if (q.response_type !== 'code' || !q.state || q.code_challenge_method !== 'S256' || !/^[\w-]{43}$/.test(want.challenge)) want.error = 'invalid_request';
  return want;
}

/** Amazon's return address with the answer on it. */
function answer(want, params) {
  const u = new URL(want.redirect);
  for (const [k, v] of Object.entries({ ...params, state: want.state })) u.searchParams.set(k, v);
  return u.href;
}

/** Allow or Cancel pressed in Vesopa Go: where the phone goes next. */
async function authorizeInGo(svc, office, by, body) {
  const want = asked(body || {});
  if (want.refuse) throw Object.assign(new Error('Start again in the Alexa app.'), { status: 400 });
  if (want.error) return { url: answer(want, { error: want.error }) };
  if (body.allow !== true) return { url: answer(want, { error: 'access_denied' }) };
  await svc.ensure();
  // `source=app`: Amazon's word for an answer from the skill's own app.
  return { url: answer(want, { code: await svc.accounts.grant(office, by, want.redirect, want.challenge), source: 'app' }) };
}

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

/**
 * Finish a sign-in at Vesopa Auth: `{ user, returnTo }`, the back-office user
 * it is, or `{ status, error }`. The rules are the back office's own
 * (backoffice_auth.js): a confirmed address, and a login that may sign in.
 */
async function signedIn(pool, client, query, find = require('./backoffice_auth').linkAndFind) {
  let claims;
  let returnTo;
  try {
    ({ claims, returnTo } = await client.complete(query));
  } catch (e) {
    console.warn('[alexa] sign-in did not complete:', e.message);
    return { status: 400, error: query.error === 'access_denied' ? 'Nothing was connected.' : 'We could not finish signing you in.' };
  }
  if (!claims.email || claims.email_verified !== true) return { status: 403, error: 'Your Vesopa account has no confirmed email address, so we cannot match it to a venue.' };
  const user = await find(pool, claims);
  if (!user) return { status: 403, error: `There is no back-office login for ${claims.email}. Ask whoever manages your venue to add you.` };
  if (user.blocked) return { status: 403, error: String(user.blocked) }; // plain text; the pages escape it
  return { user, returnTo };
}

const alexaClient = (host) => createClient({
  label: 'alexa',
  clientId: process.env.VESOPA_AUTH_ALEXA_CLIENT_ID || '',
  clientSecret: process.env.VESOPA_AUTH_ALEXA_CLIENT_SECRET || '',
  redirectUri: `https://${host}/alexa/callback`,
});

function linkRoutes({
  pool, svc, secret = process.env.ALEXA_LINK_CLIENT_SECRET || '',
  client = alexaClient('backoffice.vesopaepos.com'), playClient = alexaClient(PLAY_HOST),
  find, sitesOf = sitesToConnect, now = () => Date.now(),
}) {
  const router = express.Router();
  const form = express.urlencoded({ extended: false, limit: '16kb' });
  const { readCookie } = require('./bo_cookie');
  const { limiter } = require('./public_limits');
  const trips = new Map(); // one per sign-in under way; a restart loses only those

  const finish = (p, c, q) => signedIn(p, c, q, find);
  // play.vesopa.com's own pages; on any other host they pass the request on.
  router.use(require('./alexa_site').siteRoutes({ pool, svc, client: playClient, signedIn: finish, sitesOf, now }));

  const send = (res, status, html) => res.status(status).set({
    'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', 'X-Frame-Options': 'DENY', 'X-Content-Type-Options': 'nosniff',
  }).type('html').send(html);
  const back = (res, trip, params) => {
    res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' }).redirect(303, answer(trip, params));
  };
  const tripOf = (req, id) => {
    const trip = trips.get(String(id || ''));
    const cookie = readCookie(req, COOKIE);
    if (!trip || now() - trip.at > TRIP_MS || !cookie || !same(cookie, trip.cookie)) return null;
    return trip;
  };

  router.get('/alexa/link', limiter(60, 10 * 60000), (req, res) => {
    if (!secret || !client.enabled) return send(res, 503, sorry('Connecting from the Alexa app is not switched on yet.'));
    const want = asked(req.query);
    if (want.refuse) return send(res, 400, sorry('This page only opens from the Alexa app.'));
    if (want.error) return back(res, want, { error: want.error });
    const trip = { ...want, at: now(), cookie: random() };
    for (const [k, t] of trips) if (now() - t.at > TRIP_MS || trips.size >= MAX_TRIPS) trips.delete(k); else break;
    const id = random();
    trips.set(id, trip);
    // Lax: the cookie must come back with the return from auth.vesopa.com.
    res.append('Set-Cookie', `${COOKIE}=${trip.cookie}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=${TRIP_MS / 1000}`);
    res.set('Cache-Control', 'no-store');
    res.redirect(303, client.begin({ returnTo: id }).url);
  });

  router.get('/alexa/callback', async (req, res) => {
    const r = await finish(pool, client, req.query).catch((e) => { console.error('[alexa] sign-in', e); return { status: 500, error: 'Something went wrong. Try again in a moment.' }; });
    if (r.error) return send(res, r.status, sorry(r.error));
    const { user, returnTo: id } = r;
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
      const code = await svc.accounts.grant(site.contact_email, trip.user.email, trip.redirect, trip.challenge);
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
      if (b.grant_type === 'authorization_code') t = await svc.accounts.redeem(String(b.code || ''), String(b.redirect_uri || ''), String(b.code_verifier || ''));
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

module.exports = { createAccounts, linkRoutes, alexaClient, authorizeInGo, sitesToConnect, signedIn, random, same, s256, CLIENT_ID, REDIRECTS };
