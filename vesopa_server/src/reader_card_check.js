'use strict';

/**
 * A card tapped on a Vesopa Reader, checked in Open Banking's SANDBOX (owner,
 * 2026-12-25: "test with the ESP32 that the tap just reads the card ... check
 * if the card is valid or how much balance is available or maybe a test card
 * generated from the open banking"). No payment is taken.
 *
 * The reader says the scheme, the last four digits and the expiry, never the
 * number. In date is worked out here. A card holds no balance, and only its own
 * bank knows a real one, so the card is linked once to a TEST account at Open
 * Banking's Model Bank (openbanking_demo/cards.js, openbankingdemo.vesopa.com),
 * and each tap asks that bank for the test balance and "is there enough?".
 *
 * That site gets a code for the card (HMAC, made here), not what is on it,
 * and "Visa •••• 1234" for its link page. Test venues only.
 *
 * .env: OPENBANKING_DEMO_KEY, the api_key in that site's config.json. Without
 * it nothing is offered. OPENBANKING_DEMO_URL for another address.
 */

const crypto = require('crypto');

const URL_DEFAULT = 'https://openbankingdemo.vesopa.com';
const TIMEOUT_MS = 25000;
const NAMES = { visa: 'Visa', mastercard: 'Mastercard', maestro: 'Maestro', amex: 'American Express', discover: 'Discover', jcb: 'JCB', unionpay: 'UnionPay', diners: 'Diners Club' };

const settings = (env = process.env) => ({
  key: String(env.OPENBANKING_DEMO_KEY || '').trim(),
  base: String(env.OPENBANKING_DEMO_URL || URL_DEFAULT).trim().replace(/\/+$/, ''),
});
const enabled = () => settings().key.length >= 32;

/** The card as the site knows it; null when the reader could not say enough to tell it from another. */
function codeOf(office, card) {
  if (!card || !card.last4 || !card.expiry) return null;
  return crypto.createHmac('sha256', settings().key)
    .update(JSON.stringify(['vesopa-reader-card', String(office).toLowerCase(), card.scheme || '', card.last4, card.expiry, !!card.wallet])).digest('hex');
}
const labelOf = (card) => `${NAMES[card.scheme] || 'Card'} •••• ${card.last4}${card.wallet ? ' (phone or watch)' : ''}`;

/** MM/YY: good to the end of that month. null when it is not a month. */
function inDate(expiry, at = new Date()) {
  const m = /^(0[1-9]|1[0-2])\/(\d{2})$/.exec(expiry || '');
  return m ? at.getTime() < Date.UTC(2000 + Number(m[2]), Number(m[1]), 1) : null;
}

async function call(path, form, fetchFn = fetch) {
  const { key, base } = settings();
  const r = await fetchFn(base + path, {
    method: 'POST', headers: { Authorization: `Bearer ${key}` }, body: new URLSearchParams(form), signal: AbortSignal.timeout(TIMEOUT_MS), redirect: 'error',
  });
  const b = await r.json().catch(() => ({}));
  if (!r.ok) throw Object.assign(new Error(b.error || `The test bank site answered ${r.status}`), { status: r.status });
  return b;
}

/** { linked, account, balance: { amount, currency }, enough, funds_check } or { linked: false, ended? } */
const check = (code, amountMinor, fetchFn) => call('/api/cards/check', { card: code, amount_minor: String(amountMinor) }, fetchFn);
/** The page where the card is linked, good for a quarter of an hour. */
async function link(code, label, fetchFn) {
  const r = await call('/api/cards/link', { card: code, label }, fetchFn);
  if (!String(r.link).startsWith(`${settings().base}/link/`)) throw new Error('The test bank site gave no link');
  return r.link;
}
const unlink = (code, fetchFn) => call('/api/cards/unlink', { card: code }, fetchFn);

module.exports = { enabled, codeOf, labelOf, inDate, check, link, unlink };
