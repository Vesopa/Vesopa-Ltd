/**
 * Spotify's accounts service and Web API, for src/play.js (Vesopa Play,
 * 2026-12-19).
 *
 * The "Vesopa Play" app at developer.spotify.com has a client secret, kept in
 * the server's .env only (SPOTIFY_CLIENT_ID, SPOTIFY_CLIENT_SECRET). The
 * server also sends a PKCE challenge, so a stolen code is no use on its own.
 * Three redirect URIs are registered with Spotify and must match exactly:
 *   SPOTIFY_REDIRECT_URI             https://play.vesopa.com/spotify/oauth/callback (main)
 *   SPOTIFY_REDIRECT_URI_BACKOFFICE  https://backoffice.vesopaepos.com/spotify/oauth/callback
 *   SPOTIFY_REDIRECT_URI_LOCAL       http://127.0.0.1:8888/spotify/callback (a developer's PC)
 *   SPOTIFY_REDIRECT_URI_APP         vesopago://spotify-auth (Vesopa Go's in-app sign-in sheet)
 * Refresh tokens last 180 days (the app's setting), and Spotify may rotate one
 * on any refresh: the new one is always stored.
 */
'use strict';

const crypto = require('crypto');

const ACCOUNTS = () => (process.env.SPOTIFY_ACCOUNTS_URL || 'https://accounts.spotify.com').replace(/\/+$/, '');
const API = () => (process.env.SPOTIFY_API_URL || 'https://api.spotify.com').replace(/\/+$/, '');

// What Vesopa Play does and nothing more: see and steer playback on the
// account's devices, read its playlists and saved music to choose from, and
// the account's name and plan (Premium is needed to control playback).
const SCOPES = [
  'user-read-playback-state', 'user-modify-playback-state', 'user-read-currently-playing',
  'playlist-read-private', 'playlist-read-collaborative', 'user-library-read',
  'user-read-recently-played', 'user-read-private',
  // Add to library / heart (owner, 2026-12-20).
  'user-library-modify',
];

const clientId = () => process.env.SPOTIFY_CLIENT_ID || '';
const clientSecret = () => process.env.SPOTIFY_CLIENT_SECRET || '';
const configured = () => Boolean(clientId() && clientSecret());

/** The redirect URI for where the sign-in started. */
function redirectUri(via) {
  const bo = (process.env.BACKOFFICE_URL || 'https://backoffice.vesopaepos.com').replace(/\/+$/, '');
  if (via === 'backoffice') return process.env.SPOTIFY_REDIRECT_URI_BACKOFFICE || `${bo}/spotify/oauth/callback`;
  if (via === 'app') return process.env.SPOTIFY_REDIRECT_URI_APP || 'vesopago://spotify-auth';
  if (via === 'local') return process.env.SPOTIFY_REDIRECT_URI_LOCAL || 'http://127.0.0.1:8888/spotify/callback';
  return process.env.SPOTIFY_REDIRECT_URI || 'https://play.vesopa.com/spotify/oauth/callback';
}

const b64url = (buf) => Buffer.from(buf).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

function pkce() {
  const verifier = b64url(crypto.randomBytes(48));
  const challenge = b64url(crypto.createHash('sha256').update(verifier).digest());
  return { verifier, challenge };
}

function authorizeUrl({ state, challenge, redirect }) {
  const q = new URLSearchParams({
    response_type: 'code',
    client_id: clientId(),
    redirect_uri: redirect,
    scope: SCOPES.join(' '),
    state,
    code_challenge: challenge,
    code_challenge_method: 'S256',
    show_dialog: 'true', // a shared till: always show whose account is being connected
  });
  return `${ACCOUNTS()}/authorize?${q}`;
}

class SpotifyError extends Error {
  constructor(message, status, body, code) { super(message); this.name = 'SpotifyError'; this.status = status; this.body = body; if (code) this.code = code; }
}

/**
 * While Spotify's app "Vesopa Play" is in Development Mode, an account not
 * listed under User Management at developer.spotify.com gets a 403 with no
 * reason to every call (owner's screenshot, 2026-12-21). Vesopa adds it there;
 * the venue can only use another account or ask.
 */
const REFUSED = "This Spotify account can't be used with Vesopa Play yet. Use another account, or ask Vesopa to add it.";

/**
 * Spotify also stops the whole app, for every account, while the Spotify
 * account that owns "Vesopa Play" on developer.spotify.com is not Premium:
 * "Active premium subscription required for the owner of the app." (found
 * 2026-12-23). Nothing a venue does helps, so it is said differently.
 */
const OWNER = "Spotify has paused Vesopa Play: the Spotify account Vesopa owns it with needs Premium. Vesopa has to put this right; another account will not help.";

async function tokenCall(params, fetchImpl) {
  const res = await fetchImpl(`${ACCOUNTS()}/api/token`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/x-www-form-urlencoded',
      Authorization: `Basic ${Buffer.from(`${clientId()}:${clientSecret()}`).toString('base64')}`,
    },
    body: new URLSearchParams(params).toString(),
    signal: AbortSignal.timeout(15000),
  });
  let j = {};
  try { j = await res.json(); } catch { j = {}; }
  if (!res.ok) throw new SpotifyError(j.error_description || j.error || `Spotify answered ${res.status}`, res.status, j);
  return j;
}

const exchangeCode = (code, verifier, redirect, fetchImpl = fetch) => tokenCall({
  grant_type: 'authorization_code', code, redirect_uri: redirect,
  // None when the Spotify app itself asked (its SDK sends no challenge for a code a server swaps).
  ...(verifier ? { code_verifier: verifier } : {}),
}, fetchImpl);

const refresh = (refreshToken, fetchImpl = fetch) => tokenCall({ grant_type: 'refresh_token', refresh_token: refreshToken }, fetchImpl);

/** One Web API call. 204 (most player commands) is returned as {}. */
async function api({ accessToken, method = 'GET', path, query, body, fetchImpl = fetch }) {
  const q = query ? `?${new URLSearchParams(Object.entries(query).filter(([, v]) => v != null && v !== ''))}` : '';
  const res = await fetchImpl(`${API()}/v1${path}${q}`, {
    method,
    headers: { Authorization: `Bearer ${accessToken}`, ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) },
    body: body !== undefined ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(15000),
  });
  if (res.status === 204 || res.status === 202) return {};
  const text = await res.text();
  let j = {};
  try { j = text ? JSON.parse(text) : {}; } catch { j = {}; }
  if (!res.ok) {
    const e = j.error || {};
    // Its refusals of an account or of the app are plain text, not JSON.
    const plain = j.error ? '' : text.trim().slice(0, 300);
    if (res.status === 403) console.warn(`[play] Spotify refused ${method} ${path}: ${plain || (typeof e === 'string' ? e : e.message) || 'no reason given'}`);
    let message = (typeof e === 'string' ? e : e.message) || `Spotify answered ${res.status}`;
    let code;
    let why;
    if (res.status === 403 && /premium/i.test(`${plain} ${message}`) && /owner of the app/i.test(`${plain} ${message}`)) { message = OWNER; code = 'spotify_refused'; why = 'vesopa'; }
    else if (e.reason === 'PREMIUM_REQUIRED' || /premium/i.test(message)) { message = 'Spotify Premium is needed to control playback.'; code = 'spotify_premium'; }
    else if (e.reason === 'NO_ACTIVE_DEVICE' || res.status === 404) { message = 'No Spotify device is playing. Choose a speaker first.'; code = 'spotify_no_speaker'; }
    // The account is fine: this command is not possible now, or was not allowed at sign-in.
    else if (res.status === 403 && /scope/i.test(message)) message = 'Spotify was not given permission for this. Connect Spotify again.';
    else if (res.status === 403 && (e.reason || /restriction|command failed/i.test(message))) message = 'Spotify does not allow that right now.';
    else if (res.status === 403) { message = REFUSED; code = 'spotify_refused'; }
    // Spotify's own words for its 5xx are "Server error." (owner's screenshot,
    // 2026-12-20): say what it means instead.
    else if (res.status >= 500) message = 'Spotify did not answer properly just now. Choose a speaker, or try again in a moment.';
    throw Object.assign(new SpotifyError(message, res.status, j, code), why ? { why } : {});
  }
  return j;
}

module.exports = { SCOPES, configured, redirectUri, pkce, authorizeUrl, exchangeCode, refresh, api, SpotifyError, REFUSED, OWNER };
