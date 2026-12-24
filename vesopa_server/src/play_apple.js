/**
 * Apple Music (MusicKit) for src/play.js (Vesopa Play, 2026-12-19).
 *
 * Apple's model differs from Spotify's:
 *   * The server signs a *developer token*, an ES256 JWT, with the MusicKit
 *     private key (Media ID media.com.vesopa.play). It is safe to hand to a
 *     browser or an app: it only says "this is Vesopa Play".
 *   * The listener signs in on the device that plays, with MusicKit JS on
 *     play.vesopa.com (or MusicKit in an app), which gives a *Music User
 *     Token*. The venue's token is kept sealed here so the back office can
 *     show the account and search the venue's library.
 *   * Apple Music has no Spotify Connect: nothing can tell another device
 *     to play. It plays where the listener signed in.
 *
 * .env: APPLE_MUSIC_TEAM_ID, APPLE_MUSIC_KEY_ID, APPLE_MUSIC_MEDIA_ID, and
 * APPLE_MUSIC_PRIVATE_KEY_PATH (the .p8 file, kept outside git) or
 * APPLE_MUSIC_PRIVATE_KEY (the PEM, newlines as \n).
 */
'use strict';

const crypto = require('crypto');
const fs = require('fs');

const API = () => (process.env.APPLE_MUSIC_API_URL || 'https://api.music.apple.com').replace(/\/+$/, '');
const LIFETIME = 30 * 24 * 3600; // Apple allows up to six months

function privateKey() {
  const inline = process.env.APPLE_MUSIC_PRIVATE_KEY;
  if (inline) return inline.replace(/\\n/g, '\n');
  const p = process.env.APPLE_MUSIC_PRIVATE_KEY_PATH;
  if (!p) return '';
  try { return fs.readFileSync(p, 'utf8'); } catch { return ''; }
}

const configured = () => Boolean(process.env.APPLE_MUSIC_TEAM_ID && process.env.APPLE_MUSIC_KEY_ID && privateKey());

const b64url = (buf) => Buffer.from(buf).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

let cached = null;
/** The developer token, cached until a day before it ends. */
function developerToken(now = Date.now()) {
  if (cached && cached.until - now > 24 * 3600 * 1000) return cached.token;
  const key = privateKey();
  if (!key || !process.env.APPLE_MUSIC_TEAM_ID || !process.env.APPLE_MUSIC_KEY_ID) {
    throw Object.assign(new Error('Apple Music is not set up on this server (APPLE_MUSIC_* in .env).'), { status: 503 });
  }
  const iat = Math.floor(now / 1000);
  const header = b64url(JSON.stringify({ alg: 'ES256', kid: process.env.APPLE_MUSIC_KEY_ID }));
  const payload = b64url(JSON.stringify({ iss: process.env.APPLE_MUSIC_TEAM_ID, iat, exp: iat + LIFETIME }));
  const sig = crypto.sign('sha256', Buffer.from(`${header}.${payload}`), { key, dsaEncoding: 'ieee-p1363' });
  const token = `${header}.${payload}.${b64url(sig)}`;
  cached = { token, until: (iat + LIFETIME) * 1000 };
  return token;
}

class AppleMusicError extends Error {
  constructor(message, status) { super(message); this.name = 'AppleMusicError'; this.status = status; }
}

async function api({ userToken, path, query, method = 'GET', body, fetchImpl = fetch }) {
  const q = query ? `?${new URLSearchParams(Object.entries(query).filter(([, v]) => v != null && v !== ''))}` : '';
  const res = await fetchImpl(`${API()}${path}${q}`, {
    method,
    headers: { Authorization: `Bearer ${developerToken()}`, ...(userToken ? { 'Music-User-Token': userToken } : {}), ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) },
    body: body !== undefined ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(15000),
  });
  if (res.status === 202 || res.status === 204) return {};
  let j = {};
  try { j = await res.json(); } catch { j = {}; }
  if (!res.ok) {
    const first = Array.isArray(j.errors) && j.errors[0];
    let message = (first && (first.detail || first.title)) || `Apple Music answered ${res.status}`;
    if (res.status === 401 || res.status === 403) message = 'Apple Music asks for the account to sign in again.';
    throw new AppleMusicError(message, res.status);
  }
  return j;
}

module.exports = { configured, developerToken, api, AppleMusicError, _reset: () => { cached = null; } };
