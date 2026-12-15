/**
 * Xero's identity and Accounting API, for src/xero.js (2026-12-15).
 *
 * The Vesopa EPOS app at developer.xero.com is a PKCE app (no client
 * secret): XERO_CLIENT_ID and XERO_REDIRECT_URI in the server's .env. The
 * server keeps the code verifier and the tokens; no browser or till ever
 * holds a Xero token.
 *
 * Scopes are Xero's granular ones (new apps since 2026-03-02 cannot ask for
 * accounting.transactions).
 */
'use strict';

const crypto = require('crypto');

const LOGIN = () => (process.env.XERO_LOGIN_URL || 'https://login.xero.com').replace(/\/+$/, '');
const IDENTITY = () => (process.env.XERO_IDENTITY_URL || 'https://identity.xero.com').replace(/\/+$/, '');
const API = () => (process.env.XERO_API_URL || 'https://api.xero.com').replace(/\/+$/, '');

// The fewest Xero allows for what this does (certification checkpoint 4):
// offline_access (required: a refresh token), invoices (the day's invoice or
// credit note, and reading it back when Xero says it changed), payments (one
// per tender, removed on a resend), contacts (the "Vesopa EPOS Sales"
// customer), settings.read (accounts, tax rates, the organisation's currency).
const SCOPES = [
  'offline_access',
  'accounting.invoices', 'accounting.payments', 'accounting.contacts', 'accounting.settings.read',
];

const clientId = () => process.env.XERO_CLIENT_ID || '';
// A Xero "Web app" has a secret, kept on this server only; a "Mobile or
// desktop" (PKCE) app has none. Either works: with a secret the token calls
// authenticate with it, without one they prove the PKCE verifier.
const clientSecret = () => process.env.XERO_CLIENT_SECRET || '';
const redirectUri = () => process.env.XERO_REDIRECT_URI
  || `${(process.env.BACKOFFICE_URL || 'https://backoffice.vesopaepos.com').replace(/\/+$/, '')}/xero/oauth/callback`;
const configured = () => Boolean(clientId());

const b64url = (buf) => Buffer.from(buf).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

/** A fresh PKCE pair: the verifier stays on the server, the challenge goes to Xero. */
function pkce() {
  const verifier = b64url(crypto.randomBytes(48));
  const challenge = b64url(crypto.createHash('sha256').update(verifier).digest());
  return { verifier, challenge };
}

function authorizeUrl({ state, challenge }) {
  const q = new URLSearchParams({
    response_type: 'code',
    client_id: clientId(),
    redirect_uri: redirectUri(),
    scope: SCOPES.join(' '),
    state,
  });
  if (!clientSecret()) {
    q.set('code_challenge', challenge);
    q.set('code_challenge_method', 'S256');
  }
  return `${LOGIN()}/identity/connect/authorize?${q}`;
}

class XeroError extends Error {
  constructor(message, status, body) {
    super(message);
    this.status = status;
    this.body = body;
  }
}

async function tokenCall(form, fetchImpl = fetch) {
  const headers = { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' };
  const body = new URLSearchParams(form);
  if (clientSecret()) headers.Authorization = `Basic ${Buffer.from(`${clientId()}:${clientSecret()}`).toString('base64')}`;
  else body.set('client_id', clientId());
  const res = await fetchImpl(`${IDENTITY()}/connect/token`, { method: 'POST', headers, body: body.toString() });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new XeroError(data.error_description || data.error || `Xero sign-in failed (${res.status})`, res.status, data);
  return data; // access_token, refresh_token, expires_in, id_token
}

const exchangeCode = (code, verifier, f) => tokenCall({
  grant_type: 'authorization_code', code, redirect_uri: redirectUri(),
  ...(clientSecret() ? {} : { code_verifier: verifier }),
}, f);
const refresh = (refreshToken, f) => tokenCall({ grant_type: 'refresh_token', refresh_token: refreshToken }, f);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * One Accounting API call. Retries a 429 (Xero: 60 a minute per
 * organisation) after Retry-After, at most three times; a daily-limit 429
 * comes back as an error for the job to try tomorrow.
 */
async function api({ accessToken, tenantId, method = 'GET', path, body, idempotencyKey, fetchImpl = fetch, wait = sleep }) {
  for (let attempt = 0; ; attempt++) {
    const headers = { Authorization: `Bearer ${accessToken}`, Accept: 'application/json' };
    if (tenantId) headers['xero-tenant-id'] = tenantId;
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    if (idempotencyKey) headers['Idempotency-Key'] = idempotencyKey;
    const url = path.startsWith('http') ? path : `${API()}${path}`;
    const res = await fetchImpl(url, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
    if (res.status === 429 && attempt < 3) {
      const problem = res.headers && res.headers.get && res.headers.get('x-rate-limit-problem');
      if (problem === 'day') throw new XeroError('Xero daily limit reached for this organisation; tried again tomorrow.', 429, {});
      const after = Number((res.headers && res.headers.get && res.headers.get('retry-after')) || 5);
      await wait(Math.min(60, Math.max(1, after)) * 1000);
      continue;
    }
    if (res.status === 204) return {};
    const text = await res.text();
    let data = {};
    try { data = text ? JSON.parse(text) : {}; } catch { data = { raw: text }; }
    if (!res.ok) throw new XeroError(describe(data) || `Xero answered ${res.status}`, res.status, data);
    return data;
  }
}

/** The first readable message from a Xero error body. */
function describe(data) {
  if (!data) return '';
  const els = data.Elements || [];
  for (const el of els) {
    for (const v of el.ValidationErrors || []) if (v.Message) return v.Message;
  }
  return data.Detail || data.Message || data.Title || data.error || '';
}

module.exports = {
  SCOPES, configured, clientId, clientSecret, redirectUri, pkce, authorizeUrl,
  exchangeCode, refresh, api, describe, XeroError,
};
