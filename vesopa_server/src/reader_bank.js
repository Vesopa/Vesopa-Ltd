'use strict';

/**
 * Pay by bank on a Vesopa Reader, in Open Banking's SANDBOX only (owner,
 * 2026-12-25: "it worked now add to the vesopa reader").
 *
 * The payment itself is made by openbankingdemo.vesopa.com (openbanking_demo/
 * in this repository), which holds the sandbox keys. This server asks it for a
 * payment link, the reader hands that link to a phone that taps it (firmware
 * 0.13.0) and the back office shows it as a QR code, and this server asks how
 * it stands until it is paid. The customer approves at a test bank: test money
 * only, and only at a test venue (reader_test_cards.js).
 *
 * .env: OPENBANKING_DEMO_KEY, the api_key in that site's config.json. Without
 * it nothing is offered. OPENBANKING_DEMO_URL for another address.
 */

const URL_DEFAULT = 'https://openbankingdemo.vesopa.com';
const TIMEOUT_MS = 8000;

const settings = (env = process.env) => ({
  key: String(env.OPENBANKING_DEMO_KEY || '').trim(),
  base: String(env.OPENBANKING_DEMO_URL || URL_DEFAULT).trim().replace(/\/+$/, ''),
});
const enabled = () => settings().key.length >= 32;

async function call(path, form, fetchFn = fetch) {
  const { key, base } = settings();
  const r = await fetchFn(base + path, {
    method: form ? 'POST' : 'GET',
    headers: { Authorization: `Bearer ${key}` },
    body: form ? new URLSearchParams(form) : undefined,
    signal: AbortSignal.timeout(TIMEOUT_MS),
    redirect: 'error',
  });
  const b = await r.json().catch(() => ({}));
  if (!r.ok) throw Object.assign(new Error(b.error || `The pay by bank site answered ${r.status}`), { status: r.status });
  return b;
}

/** { id, link }: the link the customer pays at, for ten minutes. */
async function create({ amountMinor, shop }, fetchFn) {
  const r = await call('/api/requests', { amount_minor: String(amountMinor), shop }, fetchFn);
  // It goes to a customer's phone: only ever our own site.
  if (!r.id || !String(r.link).startsWith(`${settings().base}/p/`)) throw new Error('The pay by bank site gave no link');
  return { id: r.id, link: r.link };
}
/** { status, reference, bank_status }: waiting, opened, at_bank, paying, paid, unsure, refused, cancelled or expired. */
const status = (id, fetchFn) => call(`/api/requests/${encodeURIComponent(id)}`, null, fetchFn);
/** The same, after asking for it to be cancelled: "paid" when the customer was first. */
const cancel = (id, fetchFn) => call(`/api/requests/${encodeURIComponent(id)}/cancel`, {}, fetchFn);

module.exports = { enabled, create, status, cancel };
