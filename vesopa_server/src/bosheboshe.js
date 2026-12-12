/**
 * BosheBoshe (SSLCommerz underneath): how a Bangladesh venue's customers pay
 * their bill by QR (owner, 2026-12-09). Customers pay with bKash, Nagad,
 * Rocket or any card on BosheBoshe's page. The money goes to Vesopa's single
 * BosheBoshe account, and Vesopa pays the venues (bd_merchants.js ledger).
 *
 * Ported from cloud.vesopa.com's adapter (vesopa_hosting/src/integrations/
 * sslcommerz.js), which is left untouched: the owner's standing rule is that
 * cloud.vesopa.com's code does not change. Same request, same signature.
 *
 * Env (written to the back office's .env by Back office - patch,
 * settings "bosheboshe"; never printed):
 *   BOSHEBOSHE_BASE_URL    default https://bosheboshe.com
 *   BOSHEBOSHE_API_KEY     sent in the initiate form
 *   BOSHEBOSHE_API_SECRET  checks callbacks; server only
 *   BOSHEBOSHE_MODE        live | mock (mock unless key and secret are set)
 *
 * Mock: the whole journey runs and no money moves. The customer lands on a
 * practice page that settles the payment. Every venue Vesopa has not yet
 * approved is paid in mock mode whatever the server's mode.
 */
'use strict';

const crypto = require('crypto');

const env = () => ({
  base: String(process.env.BOSHEBOSHE_BASE_URL || 'https://bosheboshe.com').replace(/\/+$/, ''),
  key: process.env.BOSHEBOSHE_API_KEY || '',
  secret: process.env.BOSHEBOSHE_API_SECRET || '',
  timeout: Number(process.env.BOSHEBOSHE_TIMEOUT_MS) || 15000,
});

function mode() {
  const e = env();
  const set = String(process.env.BOSHEBOSHE_MODE || '').toLowerCase();
  if (set === 'mock') return 'mock';
  return e.key && e.secret ? 'live' : 'mock';
}

const isConfigured = () => { const e = env(); return Boolean(e.key && e.secret); };

/** PHP's urlencode(): a space is +, ~ is escaped. The gateway signs with PHP. */
function phpUrlencode(str) {
  return encodeURIComponent(str)
    .replace(/%20/g, '+')
    .replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`)
    .replace(/~/g, '%7E');
}

/** PHP http_build_query() over ksort()ed keys: what the gateway signs. */
function phpHttpBuildQuery(params) {
  return Object.keys(params).sort().map((k) => `${phpUrlencode(k)}=${phpUrlencode(params[k])}`).join('&');
}

/** HMAC-SHA256 of every field but `signature`. False on anything wrong, never a throw. */
function verifySignature(query, secret = env().secret) {
  if (!secret) return false;
  const data = {};
  let signature = '';
  for (const [k, v] of Object.entries(query || {})) {
    const val = Array.isArray(v) ? v[0] : v;
    if (val === undefined || val === null) continue;
    if (k === 'signature') { signature = String(val); continue; }
    data[k] = String(val);
  }
  if (!signature) return false;
  const expected = crypto.createHmac('sha256', secret).update(phpHttpBuildQuery(data)).digest('hex');
  try {
    return crypto.timingSafeEqual(Buffer.from(expected), Buffer.from(signature));
  } catch {
    return false;
  }
}

/** For tests and the practice page: a payload the check above accepts. */
function sign(data, secret = env().secret) {
  return { ...data, signature: crypto.createHmac('sha256', secret).update(phpHttpBuildQuery(data)).digest('hex') };
}

/** Only VALID is paid. */
const isPaidStatus = (v) => String(v || '').toUpperCase() === 'VALID';

/**
 * A payment session and the address to send the customer to. `amountMinor`
 * is in poisha; the gateway takes taka with two decimals.
 * @returns {Promise<{ok:true, tranId, redirectUrl, mock?} | {ok:false, error}>}
 */
async function initiate({
  amountMinor, orderRef, cusName, cusEmail, cusPhone, cusCity,
  successUrl, failUrl, cancelUrl, ipnUrl, practiceUrl, forceMock = false, emi = false,
}, { fetchImpl = fetch } = {}) {
  if (forceMock || mode() === 'mock') {
    const tranId = `MOCK-${Date.now().toString(36).toUpperCase()}-${crypto.randomInt(1000, 9999)}`;
    return { ok: true, tranId, mock: true, redirectUrl: practiceUrl };
  }
  const e = env();
  const form = new URLSearchParams({
    api_key: e.key,
    amount: (Number(amountMinor) / 100).toFixed(2),
    currency: 'BDT',
    order_ref: orderRef,
    cus_name: cusName || 'Customer',
    cus_email: cusEmail || 'customer@vesopa.com',
    cus_phone: cusPhone || '01700000000',
    cus_add1: 'N/A',
    cus_city: cusCity || 'Dhaka',
    success_url: successUrl,
    fail_url: failUrl,
    cancel_url: cancelUrl,
    response_type: 'json',
  });
  if (ipnUrl) form.set('ipn_url', ipnUrl);
  // SSLCommerz's card EMI (instalments on a Bangladeshi bank card); BosheBoshe passes it on.
  if (emi) form.set('emi_option', '1');
  try {
    const res = await fetchImpl(`${e.base}/payment_proceed`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
      body: form.toString(),
      signal: AbortSignal.timeout(e.timeout),
    });
    const text = await res.text();
    let json;
    try { json = JSON.parse(text); } catch { return { ok: false, error: `BosheBoshe sent an unreadable answer (${res.status}).` }; }
    if (!res.ok || json.status === 'error') return { ok: false, error: (json && json.message) || `BosheBoshe refused the payment (${res.status}).` };
    if (!json.redirect_url || !json.tran_id) return { ok: false, error: 'BosheBoshe did not send a payment link.' };
    return { ok: true, tranId: String(json.tran_id), redirectUrl: String(json.redirect_url) };
  } catch (err) {
    const timedOut = err.name === 'TimeoutError' || err.name === 'AbortError';
    return { ok: false, error: timedOut ? 'BosheBoshe did not answer. Try again.' : 'Could not reach BosheBoshe. Try again.' };
  }
}

/** What the customer paid with, for the ledger: "bKash", "VISA · Credit" and so on. */
function describeMethod(q) {
  const bits = [q && q.card_issuer, q && q.card_brand, q && q.card_type].map((v) => String(v || '').trim()).filter(Boolean);
  return [...new Set(bits)].join(' · ').slice(0, 120) || null;
}

/**
 * SSLCommerz's own answer for a transaction, without waiting for an IPN
 * (owner, 2026-12-12: "Last time without IPN didn't work"). BosheBoshe's
 * store checks its payments the same way (its successpayment.php asks the
 * validation API). Needs the store's login, server side only:
 *   SSLCOMMERZ_STORE_ID, SSLCOMMERZ_STORE_PASSWD
 *   SSLCOMMERZ_VALIDATOR   default https://securepay.sslcommerz.com
 * @returns {Promise<null | {paid:boolean, fields:object}>} null when it cannot ask.
 */
const store = () => ({
  id: String(process.env.SSLCOMMERZ_STORE_ID || '').trim(),
  passwd: String(process.env.SSLCOMMERZ_STORE_PASSWD || '').trim(),
  base: String(process.env.SSLCOMMERZ_VALIDATOR || 'https://securepay.sslcommerz.com').replace(/\/+$/, ''),
});
const canQuery = () => { const s = store(); return Boolean(s.id && s.passwd); };

async function queryTransaction(tranId, { fetchImpl = fetch } = {}) {
  const s = store();
  if (!s.id || !s.passwd || !tranId) return null;
  const qs = new URLSearchParams({ tran_id: String(tranId), store_id: s.id, store_passwd: s.passwd, format: 'json' });
  try {
    const res = await fetchImpl(`${s.base}/validator/api/merchantTransIDvalidationAPI.php?${qs}`, { signal: AbortSignal.timeout(env().timeout) });
    if (!res.ok) return null;
    const json = JSON.parse(await res.text());
    const list = Array.isArray(json && json.element) ? json.element : [];
    // One transaction can have several attempts: the paid one counts.
    // Ours only: the same transaction id, and BosheBoshe's order reference
    // (value_a, which BosheBoshe sets to that id) when SSLCommerz sends it
    // (owner, 2026-12-12: "also check with order id").
    const ours = (e) => String(e && e.tran_id) === String(tranId) && (!e.value_a || String(e.value_a) === String(tranId));
    const hit = list.find((e) => ours(e) && ['VALID', 'VALIDATED'].includes(String(e && e.status).toUpperCase()));
    if (!hit) return { paid: false, fields: list[0] || {} };
    return { paid: true, fields: { ...hit, tran_id: String(tranId), status: 'VALID' } };
  } catch {
    return null;
  }
}

module.exports = { mode, isConfigured, verifySignature, sign, isPaidStatus, initiate, describeMethod, phpHttpBuildQuery, canQuery, queryTransaction };
