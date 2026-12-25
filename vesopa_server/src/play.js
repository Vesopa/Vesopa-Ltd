/**
 * Vesopa Play (owner, 2026-12-19): the venue's music from the tills, Vesopa
 * Go and play.vesopa.com, with Spotify and Apple Music side by side.
 *
 *   * Off until someone connects an account: no row, no music key anywhere.
 *   * Spotify: the venue's manager signs in with Spotify (PKCE + secret,
 *     src/play_spotify.js). Tokens are sealed at rest like Xero's; tills and
 *     phones never hold one. Every till and Go device of the venue then
 *     steers the same account: choose the speaker (any Spotify Connect device,
 *     a till running Spotify Soloist, a phone), play, pause, skip, volume.
 *   * Apple Music: the server signs the MusicKit developer token
 *     (src/play_apple.js); the manager signs in with Apple on the device that
 *     plays (play.vesopa.com/player, or the apps), and that Music User Token is
 *     kept sealed for the venue. Apple Music plays where it was signed in.
 *   * A till or Go device starts a sign-in with a short link code: the
 *     manager opens play.vesopa.com/connect?code=… on any phone, so nobody
 *     types a Spotify or Apple password into a shared till.
 *   * An account Spotify does not let use Vesopa Play yet (play_spotify.js
 *     REFUSED) is kept as 'refused', not 'connected', and tried again now and
 *     then; it never takes the place of one that works.
 *   * One switch per venue (enabled) turns Vesopa Play off everywhere.
 *
 * Routes, under /api (back office) unless marked:
 *   GET  /play/status                         both providers, settings
 *   PUT  /play/settings                       { enabled, favourites, default_provider, soloist_key }
 *   POST /play/spotify/connect                -> { url, app? }: app (asked with app: true) is what the
 *                                             Spotify app on a phone needs to be asked instead
 *   POST /play/link                           -> { code, url, expires_at } for play.vesopa.com
 *   POST /play/apple/token                    { music_user_token }
 *   GET  /play/apple/developer-token
 *   POST /play/:provider/disconnect
 *   GET  /play/spotify/{player,devices,playlists,search,queue,recent}
 *   GET  /play/spotify/home                   { recent, playlists, liked }: one call for a home screen
 *   PUT  /play/spotify/{play,pause,next,previous,volume,shuffle,repeat,seek,transfer}
 *   POST /play/spotify/queue                  { uri }
 *   GET  /play/apple/{search,playlists}
 *   An error is { error, code? }: code is spotify_refused, spotify_premium,
 *   spotify_no_speaker or spotify_not_connected, for an app to act on.
 *   The same set at /till/play/... (root, terminal token) for tills and Go.
 *   GET  /spotify/oauth/callback, /spotify/callback   (root) Spotify returns here
 *   play.vesopa.com (host PLAY_HOST): /, /connect, /player and their JSON;
 *   /connect/vesopa and /connect/venue (play_connect.js); /cy/... (play_welsh.js).
 */
'use strict';

const crypto = require('crypto');
const express = require('express');

const spotifyClient = require('./play_spotify');
const appleClient = require('./play_apple');
const { seal, unseal } = require('./express_kiosk');
const { requireAuth, requireTerminal } = require('./auth');
const { attachAccess, requirePermission } = require('./permissions');

const PROVIDERS = ['spotify', 'apple'];
const LINK_MINUTES = 15;
const RECONNECT_WARN_DAYS = 14;
const REFRESH_DAYS = 180; // the Spotify app's refresh-token lifetime

const err = (message, status, code) => Object.assign(new Error(message), { status, ...(code ? { code } : {}) });
const hash = (s) => crypto.createHash('sha256').update(String(s || '')).digest('hex');
// Codes a person reads off a till: no 0/O or 1/I/L.
const CODE_CHARS = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const newCode = () => Array.from(crypto.randomBytes(8), (b) => CODE_CHARS[b % CODE_CHARS.length]).join('');
const normCode = (c) => String(c || '').toUpperCase().replace(/[^A-Z0-9]/g, '');

/** A path on this site to go back to, or null: never another site. */
const safeReturn = (r) => (typeof r === 'string' && /^\/[A-Za-z0-9/_\-?=&.]*$/.test(r) && !r.startsWith('//') ? r : null);

function createPlay({ pool, spotify = spotifyClient, apple = appleClient, fetchImpl = fetch, now = () => new Date(), broadcast = null, log = console }) {
  let ready = null;
  function ensure() {
    const t = (sql) => pool.query(sql);
    ready ||= Promise.all([
      t(`CREATE TABLE IF NOT EXISTS epos_play_connections (
          office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
          provider VARCHAR(16) NOT NULL,
          account_id VARCHAR(190) NULL,
          account_name VARCHAR(255) NULL,
          product VARCHAR(32) NULL,
          country VARCHAR(8) NULL,
          access_enc TEXT NULL,
          refresh_enc TEXT NULL,
          access_until DATETIME NULL,
          connected_by VARCHAR(255) NULL,
          connected_at DATETIME NULL,
          status VARCHAR(16) NOT NULL DEFAULT 'connected',
          last_error VARCHAR(500) NULL,
          updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
          PRIMARY KEY (office, provider)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`),
      t(`CREATE TABLE IF NOT EXISTS epos_play_pending (
          state_hash CHAR(64) NOT NULL PRIMARY KEY,
          office VARCHAR(190) NOT NULL,
          user_email VARCHAR(255) NULL,
          verifier_enc TEXT NOT NULL,
          redirect_uri VARCHAR(255) NOT NULL,
          return_to VARCHAR(255) NULL,
          created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`),
      t(`CREATE TABLE IF NOT EXISTS epos_play_links (
          code_hash CHAR(64) NOT NULL PRIMARY KEY,
          office VARCHAR(190) NOT NULL,
          created_by VARCHAR(255) NULL,
          expires_at DATETIME NOT NULL,
          created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`),
      t(`CREATE TABLE IF NOT EXISTS epos_play_settings (
          office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL PRIMARY KEY,
          enabled TINYINT(1) NOT NULL DEFAULT 1,
          default_provider VARCHAR(16) NOT NULL DEFAULT 'spotify',
          favourites TEXT NULL,
          soloist_key_enc TEXT NULL,
          updated_by VARCHAR(255) NULL,
          updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`),
    ]).then(() => pool.query('ALTER TABLE epos_play_settings ADD COLUMN known_devices TEXT NULL').catch(() => {}))
      // Accounts disconnected before 2026-12-25 kept their details: they go too.
      .then(() => forget().catch((e) => console.error('[play] disconnected accounts:', e.message)))
      .catch((e) => { ready = null; throw e; });
    return ready;
  }

  /**
   * All we hold of a disconnected Spotify account (owner, 2026-12-25; Spotify's
   * terms give five days): who it is, its keys, its speakers and the venue's
   * own Soloist key. For one venue, or for every disconnected one.
   */
  async function forget(office = null) {
    const only = office ? ' AND c.office = ?' : '';
    const args = office ? [office] : [];
    await pool.query(`UPDATE epos_play_settings s JOIN epos_play_connections c ON c.office = s.office
         SET s.favourites = NULL, s.known_devices = NULL, s.soloist_key_enc = NULL
       WHERE c.provider = 'spotify' AND c.status = 'disconnected'${only}`, args);
    await pool.query(`UPDATE epos_play_connections c
         SET c.account_id = NULL, c.account_name = NULL, c.product = NULL, c.country = NULL, c.connected_by = NULL, c.connected_at = NULL
       WHERE c.status = 'disconnected' AND (c.account_id IS NOT NULL OR c.account_name IS NOT NULL OR c.connected_by IS NOT NULL)${only}`, args);
  }

  async function connection(office, provider) {
    await ensure();
    const [[row]] = await pool.query('SELECT * FROM epos_play_connections WHERE office = ? AND provider = ?', [office, provider]);
    return row || null;
  }

  async function settings(office) {
    await ensure();
    const [[row]] = await pool.query('SELECT * FROM epos_play_settings WHERE office = ?', [office]);
    let favourites = [];
    try { favourites = row && row.favourites ? JSON.parse(row.favourites) : []; } catch { favourites = []; }
    return {
      enabled: row ? Boolean(row.enabled) : true,
      default_provider: row && PROVIDERS.includes(row.default_provider) ? row.default_provider : 'spotify',
      favourites: Array.isArray(favourites) ? favourites : [],
      soloist_key: row && row.soloist_key_enc ? unseal(row.soloist_key_enc) : null,
    };
  }

  function providerView(c) {
    if (!c || c.status === 'disconnected') return { connected: false, refused: false, status: c ? c.status : 'none', last_error: null };
    const since = c.connected_at ? new Date(c.connected_at).getTime() : null;
    const days = since ? Math.floor((now().getTime() - since) / 86400000) : null;
    return {
      connected: c.status === 'connected',
      refused: c.status === 'refused',
      status: c.status,
      account: c.account_name || c.account_id || null,
      product: c.product || null,
      premium: c.product ? c.product === 'premium' : null,
      connected_by: c.connected_by || null,
      connected_at: c.connected_at || null,
      last_error: c.last_error || null,
      // 'vesopa': Spotify stopped the whole app, not this account.
      refused_why: c.status === 'refused' && c.last_error === spotify.OWNER ? 'vesopa' : null,
      // Spotify's refresh token ends 180 days after sign-in: ask in time.
      reconnect_soon: c.provider === 'spotify' && days != null && days >= REFRESH_DAYS - RECONNECT_WARN_DAYS,
    };
  }

  async function status(office) {
    const s = await settings(office);
    const [sp, am] = await Promise.all([connection(office, 'spotify'), connection(office, 'apple')]);
    lookAgain(office, sp);
    return {
      configured: { spotify: spotify.configured(), apple: apple.configured() },
      enabled: s.enabled,
      default_provider: s.default_provider,
      favourites: s.favourites,
      soloist_key_set: Boolean(s.soloist_key || process.env.SPOTIFY_SOLOIST_KEY),
      soloist_key_shared: !s.soloist_key && Boolean(process.env.SPOTIFY_SOLOIST_KEY),
      spotify: providerView(sp),
      apple: providerView(am),
    };
  }

  async function saveSettings(office, body, by) {
    const cur = await settings(office);
    const b = body || {};
    const enabled = b.enabled === undefined ? cur.enabled : Boolean(b.enabled);
    const provider = PROVIDERS.includes(b.default_provider) ? b.default_provider : cur.default_provider;
    let favourites = cur.favourites;
    if (Array.isArray(b.favourites)) {
      favourites = b.favourites.slice(0, 30).map((f) => ({
        id: String((f && f.id) || '').slice(0, 120),
        name: String((f && f.name) || '').slice(0, 120),
        type: String((f && f.type) || '').slice(0, 40),
      })).filter((f) => f.id);
    }
    let keyEnc;
    if (b.soloist_key !== undefined) keyEnc = b.soloist_key ? seal(String(b.soloist_key).trim()) : null;
    await pool.query(
      `INSERT INTO epos_play_settings (office, enabled, default_provider, favourites, soloist_key_enc, updated_by)
       VALUES (?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE enabled = VALUES(enabled), default_provider = VALUES(default_provider),
         favourites = VALUES(favourites), updated_by = VALUES(updated_by)${keyEnc !== undefined ? ', soloist_key_enc = VALUES(soloist_key_enc)' : ''}`,
      [office, enabled ? 1 : 0, provider, JSON.stringify(favourites), keyEnc === undefined ? null : keyEnc, by || null]);
    notify(office, 'settings');
    return status(office);
  }

  function notify(office, what) {
    try { if (broadcast) broadcast({ type: 'play:changed', what }, { office }); } catch { /* live update only */ }
  }

  async function assertEnabled(office) {
    const s = await settings(office);
    if (!s.enabled) throw err('Vesopa Play is switched off for this venue in the back office.', 403);
  }

  // ---- links from a till / Go to play.vesopa.com ---------------------------
  async function createLink(office, by) {
    await ensure();
    const code = newCode();
    const expires = new Date(now().getTime() + LINK_MINUTES * 60000);
    await pool.query('DELETE FROM epos_play_links WHERE expires_at < ?', [now()]);
    await pool.query('INSERT INTO epos_play_links (code_hash, office, created_by, expires_at) VALUES (?, ?, ?, ?)',
      [hash(code), office, by || null, expires]);
    const host = process.env.PLAY_URL || 'https://play.vesopa.com';
    return { code, url: `${host.replace(/\/+$/, '')}/connect?code=${code}`, expires_at: expires.toISOString() };
  }

  async function officeForLink(code) {
    await ensure();
    const c = normCode(code);
    if (c.length < 6) throw err('That code is not right. Make a new one on the till or Vesopa Go.', 400);
    const [[row]] = await pool.query('SELECT office, created_by FROM epos_play_links WHERE code_hash = ? AND expires_at > ?', [hash(c), now()]);
    if (!row) throw err('That code has expired. Make a new one on the till or Vesopa Go.', 400);
    return row.office;
  }

  async function venueName(office) {
    const [[o]] = await pool.query('SELECT name FROM offices WHERE contact_email = ? LIMIT 1', [office]).catch(() => [[null]]);
    return (o && o.name) || null;
  }

  // ---- Spotify sign-in ------------------------------------------------------
  async function beginSpotify(office, userEmail, { via = 'play', returnTo = null } = {}) {
    if (!spotify.configured()) throw err('Spotify is not set up on this server (SPOTIFY_CLIENT_ID).', 503);
    await ensure();
    const state = crypto.randomBytes(24).toString('hex');
    const { verifier, challenge } = spotify.pkce();
    const redirect = spotify.redirectUri(via);
    await pool.query('DELETE FROM epos_play_pending WHERE created_at < NOW() - INTERVAL 1 HOUR');
    await pool.query('INSERT INTO epos_play_pending (state_hash, office, user_email, verifier_enc, redirect_uri, return_to) VALUES (?, ?, ?, ?, ?, ?)',
      [hash(state), office, userEmail || null, seal(verifier) || verifier, redirect, safeReturn(returnTo)]);
    return spotify.authorizeUrl({ state, challenge, redirect });
  }

  /**
   * The same sign-in asked of the Spotify app on the phone or iPad (owner,
   * 2026-12-23: "Spotify should be connected using the app"). Spotify's own SDK
   * opens it and hands Go a code; the exchange stays here, with the secret.
   */
  async function beginSpotifyApp(office, userEmail) {
    await ensure();
    const state = crypto.randomBytes(24).toString('hex');
    const redirect = spotify.redirectUri('app');
    await pool.query('INSERT INTO epos_play_pending (state_hash, office, user_email, verifier_enc, redirect_uri, return_to) VALUES (?, ?, ?, ?, ?, ?)',
      [hash(state), office, userEmail || null, '', redirect, null]);
    return { client_id: process.env.SPOTIFY_CLIENT_ID, redirect_uri: redirect, scopes: spotify.SCOPES, state };
  }

  // A browser may open the return page twice: Chrome on an iPad loaded it, put
  // its own warning over it, and loaded it again (2026-12-23). The code is only
  // good once, so the second was told "expired" though Spotify was connected.
  // The same state and code within ten minutes get the first one's answer.
  const finishing = new Map(); // hash(state + code) -> { at, answer }
  function finishSpotify(state, code) {
    for (const [k, f] of finishing) if (Date.now() - f.at > 10 * 60000) finishing.delete(k); else break;
    const key = hash(JSON.stringify([String(state), String(code)]));
    const before = finishing.get(key);
    if (before) return before.answer;
    const answer = exchangeSpotify(state, code);
    finishing.set(key, { at: Date.now(), answer });
    answer.catch(() => finishing.delete(key));
    return answer;
  }

  const DEVICES = { path: '/me/player/devices' };
  async function exchangeSpotify(state, code) {
    await ensure();
    const h = hash(state);
    const [[p]] = await pool.query('SELECT * FROM epos_play_pending WHERE state_hash = ? AND created_at > NOW() - INTERVAL 30 MINUTE', [h]);
    if (!p) throw err('This Spotify sign-in has expired. Start again from the till, Vesopa Go or the back office.', 400);
    await pool.query('DELETE FROM epos_play_pending WHERE state_hash = ?', [h]);
    const t = await spotify.exchangeCode(code, p.verifier_enc ? unseal(p.verifier_enc) || p.verifier_enc : '', p.redirect_uri, fetchImpl);
    // Signing in works for any account; using it does not (REFUSED). Asked now,
    // so nobody is told "connected" and then finds that nothing plays.
    let no = null;
    const ask = (o) => spotify.api({ accessToken: t.access_token, fetchImpl, ...o }).catch((e) => { if (e.code === 'spotify_refused') no = e; return {}; });
    const [me] = await Promise.all([ask({ path: '/me' }), ask(DEVICES)]);
    const said = { office: p.office, returnTo: p.return_to, account: me.display_name || me.id || (no ? null : 'Spotify'), premium: me.product ? me.product === 'premium' : null };
    if (no) {
      const had = await connection(p.office, 'spotify');
      // Another account that works stays as it is.
      if (had && had.status === 'connected' && had.refresh_enc && !(me.id && me.id === had.account_id)) return { ...said, refused: no.message, why: no.why || null, kept: had.account_name || had.account_id || 'Spotify' };
    }
    await pool.query(
      `INSERT INTO epos_play_connections (office, provider, account_id, account_name, product, country, access_enc, refresh_enc, access_until, connected_by, connected_at, status, last_error)
       VALUES (?, 'spotify', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE account_id = VALUES(account_id), account_name = VALUES(account_name), product = VALUES(product),
         country = VALUES(country), access_enc = VALUES(access_enc), refresh_enc = VALUES(refresh_enc), access_until = VALUES(access_until),
         connected_by = VALUES(connected_by), connected_at = VALUES(connected_at), status = VALUES(status), last_error = VALUES(last_error)`,
      [p.office, me.id || null, me.display_name || me.id || null, me.product || null, me.country || null,
        seal(t.access_token), seal(t.refresh_token), new Date(now().getTime() + (Number(t.expires_in) || 3600) * 1000),
        p.user_email, now(), no ? 'refused' : 'connected', no ? no.message : null]);
    notify(p.office, 'spotify');
    return { ...said, ...(no ? { refused: no.message, why: no.why || null, kept: null } : {}) };
  }

  /**
   * In the background, once a minute at most while somebody is looking: a
   * refused account, which works as soon as Vesopa has added it, and the name
   * of one that did not give it when it was connected.
   */
  const looked = new Map(); // office -> { at, done }
  function lookAgain(office, c) {
    const nameless = c && c.status === 'connected' && !c.account_name;
    if (!c || !(c.status === 'refused' || nameless)) return null;
    const last = looked.get(office);
    if (last && now().getTime() - last.at < 60000) return last.done;
    const done = (async () => {
      await spotifyCall(office, DEVICES);
      if (c.account_name) return;
      const me = await spotifyCall(office, { path: '/me' });
      await pool.query("UPDATE epos_play_connections SET account_id = ?, account_name = ?, product = ?, country = ? WHERE office = ? AND provider = 'spotify' AND status <> 'disconnected'",
        [me.id || null, me.display_name || me.id || null, me.product || null, me.country || null, office]);
      notify(office, 'spotify');
    })().catch(() => {});
    looked.set(office, { at: now().getTime(), done });
    return done;
  }

  const locks = new Map();
  const wasStatus = new Map(); // office -> the status its last call began with
  async function spotifyAccess(office) {
    const prior = locks.get(office) || Promise.resolve();
    let release;
    const mine = new Promise((r) => { release = r; });
    const chain = prior.then(() => mine);
    locks.set(office, chain);
    await prior;
    try {
      const c = await connection(office, 'spotify');
      if (!c || c.status === 'disconnected' || !c.refresh_enc) throw err('Spotify is not connected for this venue.', 409, 'spotify_not_connected');
      wasStatus.set(office, c.status);
      const until = c.access_until ? new Date(c.access_until).getTime() : 0;
      const access = unseal(c.access_enc);
      if (access && until - now().getTime() > 120000) return access;
      const rt = unseal(c.refresh_enc);
      if (!rt) throw err('The Spotify connection cannot be read: connect Spotify again.', 409, 'spotify_not_connected');
      let t;
      try {
        t = await spotify.refresh(rt, fetchImpl);
      } catch (e) {
        if (e.status === 400 || e.status === 401) {
          await pool.query("UPDATE epos_play_connections SET status = 'expired', last_error = ? WHERE office = ? AND provider = 'spotify' AND status <> 'disconnected'",
            ['Spotify asked for the venue to sign in again.', office]);
          throw err('Spotify asked for the venue to sign in again. Connect Spotify again.', 409, 'spotify_not_connected');
        }
        throw e;
      }
      // Not after a Disconnect that came while Spotify was answering: that
      // would connect the account again.
      await pool.query(
        "UPDATE epos_play_connections SET access_enc = ?, refresh_enc = ?, access_until = ? WHERE office = ? AND provider = 'spotify' AND status <> 'disconnected'",
        [seal(t.access_token), seal(t.refresh_token || rt), new Date(now().getTime() + (Number(t.expires_in) || 3600) * 1000), office]);
      return t.access_token;
    } finally {
      release();
      if (locks.get(office) === chain) locks.delete(office);
    }
  }

  async function spotifyCall(office, opts) {
    await assertEnabled(office);
    const token = await spotifyAccess(office);
    const call = async (accessToken) => {
      const r = await spotify.api({ accessToken, fetchImpl, ...opts });
      await works(office);
      return r;
    };
    try {
      return await call(token);
    } catch (e) {
      if (e.status === 401) {
        await pool.query("UPDATE epos_play_connections SET access_until = NULL WHERE office = ? AND provider = 'spotify'", [office]);
        return call(await spotifyAccess(office));
      }
      if (e.code === 'spotify_refused') await refusedNow(office, e.message);
      throw e;
    }
  }
  /** What Spotify last said about the venue's account, kept in its status. Written only when it changes. */
  async function works(office) {
    if (wasStatus.get(office) === 'connected') return;
    await pool.query("UPDATE epos_play_connections SET status = 'connected', last_error = NULL WHERE office = ? AND provider = 'spotify' AND status <> 'disconnected'", [office]);
    wasStatus.set(office, 'connected');
    notify(office, 'spotify');
  }
  async function refusedNow(office, message) {
    const c = await connection(office, 'spotify');
    // Refused already, but for another reason now: the venue is told the new one.
    if (!c || !(c.status === 'connected' || (c.status === 'refused' && c.last_error !== message))) return;
    await pool.query("UPDATE epos_play_connections SET status = 'refused', last_error = ? WHERE office = ? AND provider = 'spotify' AND status IN ('connected', 'refused')", [message, office]);
    notify(office, 'spotify');
  }

  // The player, trimmed to what the screens show (and the attribution needs:
  // every item keeps its Spotify link).
  const image = (imgs) => (Array.isArray(imgs) && imgs.length ? imgs[0].url : null);
  const trackView = (t) => (t ? {
    uri: t.uri, id: t.id, name: t.name, duration_ms: t.duration_ms,
    artists: (t.artists || t.show ? (t.artists || []).map((a) => a.name) : []).concat(t.show ? [t.show.name] : []),
    album: t.album ? t.album.name : null,
    image: image(t.album ? t.album.images : t.images),
    link: t.external_urls ? t.external_urls.spotify : null,
  } : null);
  const deviceView = (d) => ({ id: d.id, name: d.name, type: d.type, active: Boolean(d.is_active), volume: d.volume_percent, restricted: Boolean(d.is_restricted), supports_volume: d.supports_volume !== false });

  const spotifyGet = {
    async player(office) {
      const p = await spotifyCall(office, { path: '/me/player', query: { additional_types: 'episode' } });
      if (!p || !p.device) return { playing: false, device: null, item: null };
      return {
        playing: Boolean(p.is_playing), progress_ms: p.progress_ms, shuffle: Boolean(p.shuffle_state), repeat: p.repeat_state,
        device: deviceView(p.device), item: trackView(p.item),
        context: p.context ? { uri: p.context.uri, type: p.context.type, link: p.context.external_urls ? p.context.external_urls.spotify : null } : null,
      };
    },
    // Every speaker the venue has used stays in the list (owner, 2026-12-20:
    // "any device to play music if that's connected"): Spotify lists a speaker
    // only while it is awake, so the ones seen before come back as asleep.
    async devices(office) {
      const [d, s] = await Promise.all([spotifyCall(office, { path: '/me/player/devices' }), settings(office)]);
      const fav = new Set(s.favourites.map((f) => f.id));
      const live = (d.devices || []).map((x) => ({ ...deviceView(x), favourite: fav.has(x.id), asleep: false }));
      let known = [];
      try {
        const [[row]] = await pool.query('SELECT known_devices FROM epos_play_settings WHERE office = ?', [office]);
        known = row && row.known_devices ? JSON.parse(row.known_devices) : [];
      } catch { known = []; }
      if (!Array.isArray(known)) known = [];
      const liveIds = new Set(live.map((x) => x.id));
      const liveNames = new Set(live.map((x) => `${x.name}|${x.type}`));
      const nowIso = now().toISOString();
      const merged = [
        ...live.filter((x) => x.id).map((x) => ({ id: x.id, name: x.name, type: x.type, seen: nowIso })),
        ...known.filter((k) => k && k.id && !liveIds.has(k.id) && !liveNames.has(`${k.name}|${k.type}`)),
      ].slice(0, 30);
      // Not for a venue that disconnected while Spotify was answering.
      const c = live.length ? await connection(office, 'spotify') : null;
      if (c && c.status !== 'disconnected') {
        pool.query(
          `INSERT INTO epos_play_settings (office, known_devices) VALUES (?, ?)
           ON DUPLICATE KEY UPDATE known_devices = VALUES(known_devices)`, [office, JSON.stringify(merged)]).catch(() => {});
      }
      const asleep = merged.filter((k) => !liveIds.has(k.id) && !liveNames.has(`${k.name}|${k.type}`))
        .map((k) => ({ id: k.id, name: k.name, type: k.type, active: false, volume: null, restricted: false, supports_volume: true, favourite: fav.has(k.id), asleep: true }));
      const list = [...live, ...asleep];
      list.sort((a, b) => Number(a.asleep) - Number(b.asleep) || Number(b.favourite) - Number(a.favourite) || Number(b.active) - Number(a.active) || a.name.localeCompare(b.name));
      return { devices: list };
    },
    async playlists(office, q) {
      const j = await spotifyCall(office, { path: '/me/playlists', query: { limit: Math.min(Number(q.limit) || 30, 50), offset: Number(q.offset) || 0 } });
      return { items: (j.items || []).filter(Boolean).map((p) => ({ uri: p.uri, id: p.id, name: p.name, owner: p.owner && p.owner.display_name, image: image(p.images), tracks: p.tracks && p.tracks.total, link: p.external_urls && p.external_urls.spotify })), total: j.total };
    },
    async search(office, q) {
      const text = String(q.q || '').trim().slice(0, 120);
      if (!text) return { tracks: [], playlists: [], albums: [], artists: [] };
      const j = await spotifyCall(office, { path: '/search', query: { q: text, type: 'track,playlist,album,artist', limit: 10 } });
      const list = (x) => ((x && x.items) || []).filter(Boolean);
      return {
        tracks: list(j.tracks).map(trackView),
        playlists: list(j.playlists).map((p) => ({ uri: p.uri, name: p.name, owner: p.owner && p.owner.display_name, image: image(p.images), link: p.external_urls && p.external_urls.spotify })),
        albums: list(j.albums).map((a) => ({ uri: a.uri, name: a.name, artists: (a.artists || []).map((x) => x.name), image: image(a.images), link: a.external_urls && a.external_urls.spotify })),
        artists: list(j.artists).map((a) => ({ uri: a.uri, name: a.name, image: image(a.images), link: a.external_urls && a.external_urls.spotify })),
      };
    },
    async queue(office) {
      const j = await spotifyCall(office, { path: '/me/player/queue' });
      return { current: trackView(j.currently_playing), queue: (j.queue || []).slice(0, 20).map(trackView) };
    },
    /** Each song once, at the last time it was played. */
    async recent(office, q = {}) {
      const j = await spotifyCall(office, { path: '/me/player/recently-played', query: { limit: 50 } });
      const had = new Set();
      const items = [];
      for (const i of j.items || []) {
        const t = trackView(i.track);
        if (!t || had.has(t.uri)) continue;
        had.add(t.uri);
        items.push({ ...t, played_at: i.played_at || null });
      }
      return { items: items.slice(0, Math.max(1, Math.min(Number(q.limit) || 20, 50))) };
    },
    /** For a home screen, in one call. Read from Spotify each time; nothing of it is kept here. */
    async home(office) {
      const parts = { recent: spotifyGet.recent, playlists: spotifyGet.playlists, liked: spotifyGet.liked };
      const names = Object.keys(parts);
      const got = await Promise.allSettled(names.map((k) => parts[k](office, { limit: 12 })));
      if (got.every((r) => r.status === 'rejected')) throw got[0].reason;
      const of = (k) => { const r = got[names.indexOf(k)]; return r.status === 'fulfilled' ? r.value : { items: [] }; };
      return { recent: of('recent').items, playlists: of('playlists').items, liked: of('liked').items, liked_total: of('liked').total ?? null, failed: names.filter((k, i) => got[i].status === 'rejected') };
    },
    // The account's library (owner, 2026-12-20): liked songs, saved albums,
    // and whether given songs are liked (the heart on now playing).
    async liked(office, q) {
      const j = await spotifyCall(office, { path: '/me/tracks', query: { limit: Math.min(Number(q.limit) || 30, 50), offset: Number(q.offset) || 0 } });
      return { items: (j.items || []).map((i) => trackView(i.track)).filter(Boolean), total: j.total };
    },
    async albums(office, q) {
      const j = await spotifyCall(office, { path: '/me/albums', query: { limit: Math.min(Number(q.limit) || 30, 50), offset: Number(q.offset) || 0 } });
      return { items: (j.items || []).map((i) => i.album).filter(Boolean).map((a) => ({ uri: a.uri, id: a.id, name: a.name, artists: (a.artists || []).map((x) => x.name), image: image(a.images), link: a.external_urls && a.external_urls.spotify })), total: j.total };
    },
    async saved(office, q) {
      const ids = String(q.ids || '').split(',').map((s) => s.trim()).filter((s) => /^[A-Za-z0-9]{10,40}$/.test(s)).slice(0, 50);
      if (!ids.length) return { saved: {} };
      const j = await spotifyCall(office, { path: '/me/tracks/contains', query: { ids: ids.join(',') } });
      return { saved: Object.fromEntries(ids.map((id, i) => [id, Boolean(Array.isArray(j) ? j[i] : j.items && j.items[i])])) };
    },
  };

  const devQuery = (b) => (b && b.device_id ? { device_id: String(b.device_id) } : undefined);
  async function spotifyAction(office, action, b = {}) {
    const q = devQuery(b);
    switch (action) {
      case 'play': {
        const body = {};
        const uri = String(b.uri || '');
        if (/^spotify:track:/.test(uri)) body.uris = [uri];
        else if (Array.isArray(b.uris)) body.uris = b.uris.filter((u) => /^spotify:(track|episode):/.test(u)).slice(0, 50);
        else if (/^spotify:(playlist|album|artist|show):/.test(uri)) body.context_uri = uri;
        if (b.offset != null) body.offset = { position: Number(b.offset) };
        const send = (query) => spotifyCall(office, { method: 'PUT', path: '/me/player/play', query, body: Object.keys(body).length ? body : undefined });
        try {
          await send(q);
        } catch (e) {
          // Nothing playing and no speaker named (Play pressed on "Nothing
          // playing", owner 2026-12-20): play on a speaker that is awake.
          if (q || !(e.status === 404 || e.status >= 500)) throw e;
          const d = await spotifyCall(office, { path: '/me/player/devices' }).catch(() => ({}));
          const awake = (d.devices || []).filter((x) => x && x.id && !x.is_restricted);
          const pick = awake.find((x) => x.is_active) || awake[0];
          if (!pick) throw err('No speaker is awake. Choose a speaker: on an Echo say "Alexa, Spotify Connect"; on a phone, tablet or computer open Spotify.', 409);
          await send({ device_id: pick.id });
        }
        break;
      }
      case 'pause': await spotifyCall(office, { method: 'PUT', path: '/me/player/pause', query: q }); break;
      case 'next': await spotifyCall(office, { method: 'POST', path: '/me/player/next', query: q }); break;
      case 'previous': await spotifyCall(office, { method: 'POST', path: '/me/player/previous', query: q }); break;
      case 'volume': {
        const v = Math.max(0, Math.min(100, Math.round(Number(b.volume))));
        if (!Number.isFinite(v)) throw err('Volume is 0 to 100.', 400);
        await spotifyCall(office, { method: 'PUT', path: '/me/player/volume', query: { volume_percent: v, ...(q || {}) } });
        break;
      }
      case 'shuffle': await spotifyCall(office, { method: 'PUT', path: '/me/player/shuffle', query: { state: Boolean(b.state), ...(q || {}) } }); break;
      case 'repeat': {
        const s = ['off', 'context', 'track'].includes(b.state) ? b.state : 'off';
        await spotifyCall(office, { method: 'PUT', path: '/me/player/repeat', query: { state: s, ...(q || {}) } });
        break;
      }
      case 'seek': await spotifyCall(office, { method: 'PUT', path: '/me/player/seek', query: { position_ms: Math.max(0, Math.round(Number(b.position_ms) || 0)), ...(q || {}) } }); break;
      case 'transfer': {
        if (!b.device_id) throw err('Choose a speaker.', 400);
        try {
          await spotifyCall(office, { method: 'PUT', path: '/me/player', body: { device_ids: [String(b.device_id)], play: b.play !== false } });
        } catch (e) {
          if (e.status === 404) throw err('That speaker is asleep. Wake it first: on an Echo say "Alexa, Spotify Connect"; on a phone, tablet or computer open Spotify.', 404);
          throw e;
        }
        break;
      }
      case 'save':
      case 'unsave': {
        const ids = (Array.isArray(b.ids) ? b.ids : [b.id]).map(String).filter((s) => /^[A-Za-z0-9]{10,40}$/.test(s)).slice(0, 50);
        if (!ids.length) throw err('Choose a song.', 400);
        await spotifyCall(office, { method: action === 'save' ? 'PUT' : 'DELETE', path: '/me/tracks', query: { ids: ids.join(',') } });
        return { ok: true, saved: action === 'save' };
      }
      case 'queue': {
        if (!/^spotify:(track|episode):/.test(String(b.uri || ''))) throw err('Only songs can be added to the queue.', 400);
        await spotifyCall(office, { method: 'POST', path: '/me/player/queue', query: { uri: b.uri, ...(q || {}) } });
        break;
      }
      default: throw err('Unknown player action.', 404);
    }
    notify(office, 'player');
    return { ok: true };
  }

  // ---- Apple Music ----------------------------------------------------------
  function appleDeveloperToken() {
    if (!apple.configured()) throw err('Apple Music is not set up on this server (APPLE_MUSIC_* in .env).', 503);
    return { token: apple.developerToken(), app_name: 'Vesopa Play', build: '1.0' };
  }

  async function saveApple(office, userToken, by) {
    const tok = String(userToken || '').trim();
    if (tok.length < 20 || tok.length > 4096) throw err('That Apple Music sign-in did not come through. Try again.', 400);
    if (!apple.configured()) throw err('Apple Music is not set up on this server (APPLE_MUSIC_* in .env).', 503);
    const sf = await apple.api({ userToken: tok, path: '/v1/me/storefront', fetchImpl });
    const storefront = sf && Array.isArray(sf.data) && sf.data[0] ? sf.data[0].id : null;
    await ensure();
    await pool.query(
      `INSERT INTO epos_play_connections (office, provider, account_name, country, access_enc, connected_by, connected_at, status, last_error)
       VALUES (?, 'apple', ?, ?, ?, ?, ?, 'connected', NULL)
       ON DUPLICATE KEY UPDATE account_name = VALUES(account_name), country = VALUES(country), access_enc = VALUES(access_enc),
         connected_by = VALUES(connected_by), connected_at = VALUES(connected_at), status = 'connected', last_error = NULL`,
      [office, by ? `Apple Music (${by})` : 'Apple Music', storefront, seal(tok), by || null, now()]);
    notify(office, 'apple');
    return status(office);
  }

  async function appleCall(office, opts) {
    await assertEnabled(office);
    const c = await connection(office, 'apple');
    const tok = c && c.status === 'connected' ? unseal(c.access_enc) : null;
    if (!tok) throw err('Apple Music is not connected for this venue.', 409);
    try {
      return await apple.api({ userToken: tok, fetchImpl, ...opts });
    } catch (e) {
      if (e.status === 401 || e.status === 403) {
        await pool.query("UPDATE epos_play_connections SET status = 'expired', last_error = ? WHERE office = ? AND provider = 'apple'", [e.message, office]);
      }
      throw e;
    }
  }

  // Apple's artwork addresses are templates: {w}x{h}, and on newer ones {c}
  // (crop) and {f} (format) too. Left unfilled, the poster never loaded in Go
  // (owner, 2026-12-20: "why the poster in apple not showing").
  const art = (a) => (a && a.url ? a.url.replace('{w}', '600').replace('{h}', '600').replace('{c}', 'bb').replace('{f}', 'jpg') : null);
  // Library items carry their catalog id in playParams: that is what plays.
  const LIB_TYPE = { 'library-songs': 'songs', 'library-albums': 'albums', 'library-playlists': 'playlists' };
  const appleItem = (x) => ({
    id: (x.attributes && x.attributes.playParams && (x.attributes.playParams.catalogId || x.attributes.playParams.globalId)) || x.id,
    library_id: LIB_TYPE[x.type] ? x.id : undefined,
    type: LIB_TYPE[x.type] || x.type, name: x.attributes && x.attributes.name,
    artists: x.attributes && x.attributes.artistName ? [x.attributes.artistName] : [],
    album: x.attributes && x.attributes.albumName, image: art(x.attributes && x.attributes.artwork),
    link: x.attributes && x.attributes.url, duration_ms: x.attributes && x.attributes.durationInMillis,
  });
  const appleGet = {
    async search(office, q) {
      const text = String(q.q || '').trim().slice(0, 120);
      if (!text) return { songs: [], playlists: [], albums: [] };
      const c = await connection(office, 'apple');
      const sf = (c && c.country) || 'gb';
      const j = await appleCall(office, { path: `/v1/catalog/${encodeURIComponent(sf)}/search`, query: { term: text, types: 'songs,playlists,albums', limit: 10 } });
      const r = j.results || {};
      const list = (k) => ((r[k] && r[k].data) || []).map(appleItem);
      return { songs: list('songs'), playlists: list('playlists'), albums: list('albums') };
    },
    async playlists(office) {
      const j = await appleCall(office, { path: '/v1/me/library/playlists', query: { limit: 50 } });
      return { items: (j.data || []).map(appleItem) };
    },
    async library(office) {
      const [songs, albums, playlists] = await Promise.all(['songs', 'albums', 'playlists'].map((k) =>
        appleCall(office, { path: `/v1/me/library/${k}`, query: { limit: 25 } }).then((j) => (j.data || []).map(appleItem)).catch(() => [])));
      return { songs, albums, playlists };
    },
  };

  /** Add to the venue's Apple Music library, or love a song (the heart). */
  async function appleAction(office, action, b = {}) {
    const type = ['songs', 'albums', 'playlists'].includes(b.type) ? b.type : 'songs';
    const id = String(b.id || '');
    if (!/^[A-Za-z0-9.]{1,40}$/.test(id)) throw err('Choose a song, album or playlist.', 400);
    if (action === 'add') {
      await appleCall(office, { method: 'POST', path: '/v1/me/library', query: { [`ids[${type}]`]: id } });
      return { ok: true };
    }
    if (action === 'love' || action === 'unlove') {
      await appleCall(office, action === 'love'
        ? { method: 'PUT', path: `/v1/me/ratings/${type}/${encodeURIComponent(id)}`, body: { type: 'rating', attributes: { value: 1 } } }
        : { method: 'DELETE', path: `/v1/me/ratings/${type}/${encodeURIComponent(id)}` });
      return { ok: true, loved: action === 'love' };
    }
    throw err('Unknown Apple Music action.', 404);
  }

  async function disconnect(office, provider) {
    if (!PROVIDERS.includes(provider)) throw err('Unknown music service.', 404);
    await ensure();
    await pool.query("UPDATE epos_play_connections SET status = 'disconnected', last_error = NULL, access_enc = NULL, refresh_enc = NULL, access_until = NULL WHERE office = ? AND provider = ?", [office, provider]);
    await forget(office);
    notify(office, provider);
    return status(office);
  }

  /** What a till needs to run Spotify Soloist (its key stays sealed until then). */
  async function soloist(office) {
    await assertEnabled(office);
    const s = await settings(office);
    return {
      // The venue's own key wins; otherwise Vesopa's one key for every till
      // (owner, 2026-12-20): SPOTIFY_SOLOIST_KEY in the server .env.
      key: s.soloist_key || process.env.SPOTIFY_SOLOIST_KEY || null,
      download: 'https://soloist-builds.spotifycdn.com/soloist_release_windows_x86_64.zip',
    };
  }

  return {
    ensure, status, settings, saveSettings, createLink, officeForLink, venueName,
    beginSpotify, beginSpotifyApp, finishSpotify, spotifyGet, spotifyAction, appleDeveloperToken, saveApple, appleGet, appleAction, disconnect, soloist,
  };
}

/** The player + connect routes, shared by the back office and the tills. */
function playerRouter(svc, officeOf, byOf, { admin = (req, res, next) => next(), view = (req, res, next) => next() } = {}) {
  const router = express.Router();
  const wrap = (fn) => async (req, res) => {
    try {
      res.json(await fn(req, await officeOf(req)));
    } catch (e) {
      const status = e && e.status && e.status < 600 ? e.status : 500;
      if (status >= 500 && !(e && /^(Spotify|AppleMusic)Error$/.test(e.name))) console.error('[play]', e);
      res.status(status === 500 && e && /^(Spotify|AppleMusic)Error$/.test(e.name) ? 502 : status).json({ error: (e && e.message) || 'Vesopa Play failed.', ...(e && /^spotify_[a-z_]+$/.test(e.code || '') ? { code: e.code } : {}), ...((e && e.more) || {}) });
    }
  };
  router.get('/play/status', view, wrap((req, o) => svc.status(o)));
  router.put('/play/settings', admin, wrap((req, o) => svc.saveSettings(o, req.body, byOf(req))));
  router.post('/play/link', admin, wrap((req, o) => svc.createLink(o, byOf(req))));
  // Vesopa Go's in-app sign-in: Spotify returns to vesopago://spotify-auth,
  // the app hands the code and state back here.
  router.post('/play/spotify/finish', admin, wrap(async (req) => {
    const r = await svc.finishSpotify(req.body && req.body.state, String((req.body && req.body.code) || ''));
    if (r.refused) throw Object.assign(err(r.refused, 403, 'spotify_refused'), { more: { account: r.account, kept: r.kept, why: r.why } });
    return { ok: true, account: r.account, premium: r.premium };
  }));
  router.post('/play/spotify/connect', admin, wrap(async (req, o) => {
    const b = req.body || {};
    const url = await svc.beginSpotify(o, byOf(req), { via: b.via || 'play', returnTo: b.return_to });
    return { url, ...(b.app === true ? { app: await svc.beginSpotifyApp(o, byOf(req)) } : {}) };
  }));
  router.get('/play/apple/developer-token', view, wrap(() => svc.appleDeveloperToken()));
  router.post('/play/apple/token', admin, wrap((req, o) => svc.saveApple(o, req.body && req.body.music_user_token, byOf(req))));
  router.post('/play/:provider/disconnect', admin, wrap((req, o) => svc.disconnect(o, req.params.provider)));
  for (const name of ['player', 'devices', 'playlists', 'search', 'queue', 'recent', 'home', 'liked', 'albums', 'saved']) {
    router.get(`/play/spotify/${name}`, view, wrap((req, o) => svc.spotifyGet[name](o, req.query || {})));
  }
  router.put('/play/spotify/:action', view, wrap((req, o) => svc.spotifyAction(o, req.params.action, req.body || {})));
  router.post('/play/spotify/queue', view, wrap((req, o) => svc.spotifyAction(o, 'queue', req.body || {})));
  for (const name of ['search', 'playlists', 'library']) {
    router.get(`/play/apple/${name}`, view, wrap((req, o) => svc.appleGet[name](o, req.query || {})));
  }
  router.post('/play/apple/:action', view, wrap((req, o) => svc.appleAction(o, req.params.action, req.body || {})));
  return router;
}

/** Back office: /api/play/... with the venue's permissions. */
function playRoutes({ pool, secret, broadcast = null, service = null }) {
  const svc = service || createPlay({ pool, broadcast });
  const auth = requireAuth(secret);
  const attach = attachAccess({ pool });
  async function office(req) {
    if (req.user.officeId) {
      const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]);
      if (o) return o.contact_email;
    }
    return req.user.email;
  }
  const router = express.Router();
  router.use('/play', auth, attach);
  router.use(playerRouter(svc, office, (req) => req.user.email, {
    view: requirePermission('play.music'),
    admin: requirePermission('play.music.connect'),
  }));
  return { router, service: svc };
}

/** Tills and Go (terminal token), the Spotify callback, and play.vesopa.com. */
function playPublicRoutes({ svc, secret, pool, signIn = {} }) {
  const router = express.Router();
  const terminal = requireTerminal(secret);
  const tillBy = (req) => `till ${(req.terminal && (req.terminal.name || req.terminal.terminal)) || ''}`.trim();
  const tills = express.Router();
  tills.use('/play', terminal);
  tills.use(playerRouter(svc, async (req) => req.office, tillBy));
  tills.get('/play/soloist', terminal, async (req, res) => {
    try { res.json(await svc.soloist(req.office)); } catch (e) { res.status(e.status || 500).json({ error: e.message }); }
  });
  router.use('/till', tills);

  const site = require('./play_site');
  const connect = require('./play_connect').connectRoutes({ pool, svc, ...signIn });
  // First: everything after it on play.vesopa.com can be read in Welsh.
  router.use(require('./play_welsh').welshOnPlay);
  router.use((req, res, next) => {
    if (site.hostOf(req) === site.PLAY_HOST) res.set({ 'X-Frame-Options': 'SAMEORIGIN', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'strict-origin-when-cross-origin' });
    next();
  });
  // Where Spotify sends people back to. They are moved on at once to a short
  // address, so its code is not left in the address bar and a reload is safe.
  const done = async (req, res) => {
    res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
    if (req.query.error) {
      // Never the words in the link: anyone could write those.
      return res.status(400).type('html').send(site.resultPage({ ok: false, title: 'Spotify was not connected', text: req.query.error === 'access_denied' ? 'The sign-in was cancelled.' : 'Spotify could not finish the sign-in. Try again.' }));
    }
    try {
      const r = await svc.finishSpotify(req.query.state, String(req.query.code || ''));
      const q = new URLSearchParams({ ...(r.refused ? { refused: r.why === 'vesopa' ? 'vesopa' : r.kept ? 'kept' : '1' } : r.premium === false ? { free: '1' } : {}), ...(r.returnTo ? { back: r.returnTo } : {}) }).toString();
      res.redirect(303, `/spotify/done${q ? `?${q}` : ''}`);
    } catch (e) {
      res.status(400).type('html').send(site.resultPage({ ok: false, title: 'Spotify was not connected', text: e.message }));
    }
  };
  router.get('/spotify/oauth/callback', done);
  router.get('/spotify/callback', done);
  router.get('/spotify/done', (req, res) => res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' }).type('html').send(site.resultPage(req.query.refused ? {
    ok: false, title: req.query.refused === 'vesopa' ? 'Spotify is paused for Vesopa Play' : "That Spotify account can't be used yet",
    text: req.query.refused === 'vesopa' ? spotifyClient.OWNER : req.query.refused === 'kept' ? "This Spotify account can't be used with Vesopa Play yet. The account that was connected before still plays. Use another account, or ask Vesopa to add this one." : spotifyClient.REFUSED,
    back: safeReturn(req.query.back),
  } : {
    ok: true, title: 'Spotify connected',
    text: req.query.free === '1' ? 'This account is not Premium: Spotify only lets Premium accounts be controlled.' : 'Go back to the till or Vesopa Go and choose a speaker.',
    back: safeReturn(req.query.back),
  })));
  router.use(connect.router);
  router.use(site.siteRoutes({ svc, canSignIn: connect.enabled }));
  return router;
}

module.exports = { createPlay, playRoutes, playPublicRoutes, normCode };
