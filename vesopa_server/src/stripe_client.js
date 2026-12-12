/**
 * Stripe's API, for the venues that choose Stripe beside Dojo and Teya
 * (2026-11-04). See connect-recommend-plan.md at the repo root.
 *
 * Plain fetch rather than the SDK, as dojo_client.js and teya_client.js do:
 * the back office is hot-deployed file by file, and a new npm dependency is
 * one more thing a deploy can miss.
 *
 *   v2 (Accounts): JSON bodies, the Connect preview version (STRIPE_PREVIEW_VERSION)
 *   v1 (everything else): form-encoded, Stripe-Account for the venue's account
 *
 * Keys: STRIPE_SECRET_KEY (sk_test_ in the sandbox, sk_live_ once live) and
 * STRIPE_PUBLISHABLE_KEY, in the server's .env. Never in the database, never
 * sent to a till.
 */
'use strict';

const crypto = require('crypto');

const API = (process.env.STRIPE_API_BASE || 'https://api.stripe.com').replace(/\/+$/, '');
/** The Connect preview the plan's account configuration needs. */
const PREVIEW = process.env.STRIPE_PREVIEW_VERSION || '2026-10-28.preview';
/**
 * Every v1 call is pinned. The newest versions refuse payment_method_types,
 * which a card-present (Tap to Pay) PaymentIntent made on the server needs;
 * checked against the sandbox 2026-11-04.
 */
const V1 = process.env.STRIPE_API_VERSION || '2025-09-30.clover';

class StripeError extends Error {
  constructor(status, code, message, raw) {
    super(message);
    this.status = status;
    this.code = code;
    this.raw = raw;
  }
}

const secretKey = () => String(process.env.STRIPE_SECRET_KEY || '').trim();
const configured = () => /^(sk|rk)_(test|live)_/.test(secretKey());
const environment = () => (/^(sk|rk)_live_/.test(secretKey()) ? 'live' : 'sandbox');

/**
 * A venue can run in live mode while the rest stay in the sandbox (owner,
 * 2026-11-08: The Vesopa Kitchen goes live first). Its settings row says
 * environment 'live'; the live keys are STRIPE_LIVE_SECRET_KEY and
 * STRIPE_LIVE_PUBLISHABLE_KEY in the server's .env.
 *
 * PLATFORM as a venue's account means Vesopa Software Ltd's own Stripe
 * account takes the payments (no Stripe-Account header): the Kitchen is
 * Vesopa's own venue.
 */
const PLATFORM = 'platform';
const liveKey = () => String(process.env.STRIPE_LIVE_SECRET_KEY || '').trim();
const keyFor = (env) => (env === 'live' ? liveKey() : secretKey());
const publishableFor = (env) => (env === 'live'
  ? process.env.STRIPE_LIVE_PUBLISHABLE_KEY || null
  : process.env.STRIPE_PUBLISHABLE_KEY || null);
const configuredFor = (env) => /^(sk|rk)_(test|live)_/.test(keyFor(env));
const environmentOf = (env) => (/^(sk|rk)_live_/.test(keyFor(env)) ? 'live' : 'sandbox');
/** The options every call for this venue carries: its key. */
const optsFor = (row) => ({ key: keyFor(row && row.environment) });

/** Stripe's form encoding: a[b][0]=c. */
function form(obj, prefix = '', out = new URLSearchParams()) {
  for (const [k, v] of Object.entries(obj || {})) {
    if (v === undefined || v === null) continue;
    const key = prefix ? `${prefix}[${k}]` : k;
    if (Array.isArray(v)) v.forEach((x, i) => (typeof x === 'object' ? form(x, `${key}[${i}]`, out) : out.append(`${key}[${i}]`, String(x))));
    else if (typeof v === 'object') form(v, key, out);
    else out.append(key, String(v));
  }
  return out;
}

async function call(method, path, { body, account, v2 = false, idempotencyKey, key, fetchImpl = fetch } = {}) {
  const sk = key || secretKey();
  if (!/^(sk|rk)_(test|live)_/.test(sk)) throw new StripeError(503, 'NOT_CONFIGURED', 'Stripe is not set up on this server yet.');
  const headers = { Authorization: `Bearer ${sk}` };
  if (v2) {
    headers['Stripe-Version'] = PREVIEW;
    headers['Content-Type'] = 'application/json';
  } else {
    headers['Stripe-Version'] = V1;
    if (body) headers['Content-Type'] = 'application/x-www-form-urlencoded';
  }
  if (account && account !== PLATFORM) headers['Stripe-Account'] = account;
  if (idempotencyKey) headers['Idempotency-Key'] = idempotencyKey;
  const res = await fetchImpl(API + path, {
    method,
    headers,
    body: body ? (v2 ? JSON.stringify(body) : form(body).toString()) : undefined,
  });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : {}; } catch { json = { raw: text.slice(0, 300) }; }
  if (!res.ok) {
    const e = json && json.error ? json.error : {};
    throw new StripeError(res.status, e.code || e.type || 'STRIPE_ERROR', e.message || `Stripe answered ${res.status}`, json);
  }
  return json;
}

// ---- Connected accounts (v2) ------------------------------------------------

/**
 * A venue's connected account: Express dashboard, Vesopa sets pricing,
 * Stripe holds losses; merchant configuration for direct charges and
 * customer configuration for Vesopa's licence billing.
 */
function createAccount({ email, name, country = 'gb', currency = 'gbp', identity, dashboard = 'express' }, opts = {}) {
  return call('POST', '/v2/core/accounts', {
    ...opts,
    v2: true,
    body: {
      contact_email: email || undefined,
      display_name: name || undefined,
      dashboard,
      // What a Vesopa Go sign-up already knows (go_onboarding.js): the kind
      // of business and its name, so Stripe's onboarding asks for less.
      identity: { country, ...(identity || {}) },
      configuration: {
        merchant: { capabilities: { card_payments: { requested: true } } },
        customer: { capabilities: { automatic_indirect_tax: { requested: true } } },
      },
      defaults: {
        currency,
        locales: ['en-GB'],
        responsibilities: { fees_collector: 'application', losses_collector: 'stripe' },
      },
      include: ['configuration.merchant', 'configuration.customer', 'requirements'],
    },
  });
}

/** Vesopa's own account (v1): ready when it may charge and pay out. */
async function platformReadiness(opts = {}) {
  const a = await call('GET', '/v1/account', opts);
  const due = (a.requirements && a.requirements.currently_due) || [];
  return {
    card_payments: a.charges_enabled ? 'active' : 'inactive',
    payouts: a.payouts_enabled ? 'active' : 'inactive',
    ready: Boolean(a.charges_enabled && a.payouts_enabled),
    requirements_due: due.length,
  };
}

function retrieveAccount(id, opts = {}) {
  const q = ['configuration.merchant', 'defaults', 'requirements'].map((x) => `include=${encodeURIComponent(x)}`).join('&');
  return call('GET', `/v2/core/accounts/${encodeURIComponent(id)}?${q}`, { ...opts, v2: true });
}

/** What the plan gates on: card payments and payouts both active. */
function readiness(account) {
  const caps = (account && account.configuration && account.configuration.merchant && account.configuration.merchant.capabilities) || {};
  const card = (caps.card_payments && caps.card_payments.status) || 'inactive';
  const payouts = (caps.stripe_balance && caps.stripe_balance.payouts && caps.stripe_balance.payouts.status) || 'inactive';
  const due = (account && account.requirements && account.requirements.entries) || [];
  return { card_payments: card, payouts, ready: card === 'active' && payouts === 'active', requirements_due: due.length };
}

/** Embedded components for the venue's Payments page. */
function accountSession(account, opts = {}) {
  const on = { enabled: true };
  return call('POST', '/v1/account_sessions', {
    ...opts,
    body: {
      account,
      components: {
        account_onboarding: on,
        notification_banner: on,
        account_management: on,
        payments: { enabled: true, features: { refund_management: true, dispute_management: true, capture_payments: true } },
        payouts: on,
        balance_report: on,
        payout_reconciliation_report: on,
      },
    },
  });
}

/**
 * Only the onboarding a new Vesopa Go venue needs (go_onboarding.js): Stripe
 * checks the business, its directors and owners, and the bank account it is
 * paid into, collected inside the component.
 */
function onboardingSession(account, opts = {}) {
  return call('POST', '/v1/account_sessions', {
    ...opts,
    body: {
      account,
      components: {
        account_onboarding: { enabled: true, features: { external_account_collection: true } },
        notification_banner: { enabled: true, features: { external_account_collection: true } },
        // Venues signed up in Go have no Stripe dashboard: this is where they
        // keep their business and bank details up to date.
        account_management: { enabled: true, features: { external_account_collection: true } },
      },
    },
  });
}

/** An Express dashboard login for the venue. */
function loginLink(account, opts = {}) {
  return call('POST', `/v1/accounts/${encodeURIComponent(account)}/login_links`, opts);
}

// ---- Terminal: Tap to Pay on the venue's account -----------------------------

function createLocation(account, { name, line1, city, postcode, country = 'GB' }, opts = {}) {
  return call('POST', '/v1/terminal/locations', {
    ...opts,
    account,
    body: { display_name: name, address: { line1, city, postal_code: postcode, country } },
  });
}

function connectionToken(account, location, opts = {}) {
  return call('POST', '/v1/terminal/connection_tokens', { ...opts, account, body: location ? { location } : {} });
}

/**
 * A card-present payment on the venue's account (a direct charge). No
 * application_fee_amount: the Platform Pricing Tool sets Vesopa's margin.
 */
function createTerminalPayment(account, { amountMinor, currency = 'gbp', reference, description, attempt, metadata }, opts = {}) {
  return call('POST', '/v1/payment_intents', {
    ...opts,
    account,
    // Keyed by the try, never the bill alone: a second try on the same bill
    // got the first payment back and Go waited on it for ever (2026-11-08).
    idempotencyKey: reference && attempt ? `vesopa-tp-${reference}-${amountMinor}-${attempt}` : undefined,
    body: {
      amount: amountMinor,
      currency,
      payment_method_types: ['card_present'],
      capture_method: 'automatic',
      description: description || undefined,
      metadata: reference || metadata ? { ...(metadata || {}), ...(reference ? { vesopa_ref: reference } : {}) } : undefined,
    },
  });
}

/**
 * A Google Pay payment on the venue's account: the token Google Pay made for
 * this venue (tokenized through gateway "stripe") is confirmed at once. Asked
 * twice with one token, Stripe answers once.
 */
function createWalletPayment(account, { amountMinor, currency = 'gbp', token, reference, description }, opts = {}) {
  return call('POST', '/v1/payment_intents', {
    ...opts,
    account,
    idempotencyKey: `vesopa-gp-${crypto.createHash('sha256').update(String(token)).digest('hex').slice(0, 32)}`,
    body: {
      amount: amountMinor,
      currency,
      payment_method_types: ['card'],
      payment_method_data: { type: 'card', card: { token } },
      confirm: true,
      use_stripe_sdk: true,
      description: description || undefined,
      metadata: reference ? { vesopa_ref: reference } : undefined,
    },
  });
}

// ---- Terminal: the venue's card readers (internet readers: S700, WisePOS E) ----
//
// An iPad has no Tap to Pay (Apple offers it on iPhone only), so it takes cards
// on one of these, driven from the server the way Dojo's machines are
// (owner, 2026-11-07). In a sandbox, Stripe's simulated reader stands in.

function listReaders(account, location, opts = {}) {
  const q = new URLSearchParams({ limit: '50' });
  if (location) q.set('location', location);
  return call('GET', `/v1/terminal/readers?${q}`, { ...opts, account });
}

function registerReader(account, { code, label, location }, opts = {}) {
  return call('POST', '/v1/terminal/readers', {
    ...opts,
    account,
    body: { registration_code: code, label: label || undefined, location },
  });
}

/** A reader's name, as the venue wants to read it: "Bar", "Front door". */
function renameReader(account, id, label, opts = {}) {
  return call('POST', `/v1/terminal/readers/${encodeURIComponent(id)}`, { ...opts, account, body: { label } });
}

function retrieveReader(account, id, opts = {}) {
  return call('GET', `/v1/terminal/readers/${encodeURIComponent(id)}`, { ...opts, account });
}

function processOnReader(account, reader, paymentIntent, opts = {}) {
  return call('POST', `/v1/terminal/readers/${encodeURIComponent(reader)}/process_payment_intent`, {
    ...opts,
    account,
    body: { payment_intent: paymentIntent },
  });
}

function cancelReaderAction(account, reader, opts = {}) {
  return call('POST', `/v1/terminal/readers/${encodeURIComponent(reader)}/cancel_action`, { ...opts, account, body: {} });
}

/**
 * Stripe's card-present test numbers, by what they make happen: the cases the
 * Stripe checklist in Go runs, as the Dojo checklist runs Dojo's. Only these
 * reach Stripe, so the route cannot be used to try other numbers.
 */
const TEST_CARDS = {
  approved: '4242424242424242',
  declined: '4000000000000002',
  insufficient_funds: '4000000000009995',
  expired: '4000000000000069',
  pin_retry: '4000000000000101',
};

/** Sandbox only: the simulated reader is handed one of Stripe's test cards. */
function presentTestCard(account, reader, opts = {}) {
  const number = TEST_CARDS[opts.card] || null;
  const { card, ...rest } = opts;
  return call('POST', `/v1/test_helpers/terminal/readers/${encodeURIComponent(reader)}/present_payment_method`, {
    ...rest,
    account,
    body: number ? { type: 'card_present', card_present: { number } } : {},
  });
}

/**
 * A reader payment in the words Go's card-machine screen follows
 * (lib/payments/payment_service.dart followMachine): paid, failed, cancelled,
 * or still going with a prompt. The payment's own status decides a sale; the
 * reader's action only says what the customer is being asked.
 */
function readerState(pi, reader) {
  const action = (reader && reader.action) || null;
  const mine = action && action.process_payment_intent && action.process_payment_intent.payment_intent === pi.id;
  if (pi.status === 'succeeded') return { state: 'paid' };
  if (pi.status === 'canceled') return { state: 'cancelled' };
  if (mine && action.status === 'failed') {
    return { state: 'failed', message: action.failure_message || 'Declined' };
  }
  if (pi.status === 'processing' || pi.status === 'requires_capture') return { state: 'pending', prompt: 'processing' };
  return { state: 'pending', prompt: 'present card' };
}

/** opts.expandCharge: the latest charge comes whole (its outcome says why it failed). */
function retrievePayment(account, id, opts = {}) {
  const { expandCharge, ...rest } = opts;
  const q = expandCharge ? '?expand[]=latest_charge' : '';
  return call('GET', `/v1/payment_intents/${encodeURIComponent(id)}${q}`, { ...rest, account });
}

function cancelPayment(account, id, opts = {}) {
  return call('POST', `/v1/payment_intents/${encodeURIComponent(id)}/cancel`, { ...opts, account, body: {} });
}

function refund(account, { paymentIntent, amountMinor, reference }, opts = {}) {
  return call('POST', '/v1/refunds', {
    ...opts,
    account,
    idempotencyKey: reference ? `vesopa-rf-${reference}` : undefined,
    body: { payment_intent: paymentIntent, amount: amountMinor || undefined },
  });
}

// ---- Webhooks -----------------------------------------------------------------

/**
 * Check a webhook's Stripe-Signature against its raw body and secret: t= the
 * timestamp, v1= HMAC-SHA256 of "t.body". Refused when older than [tolerance]
 * seconds, so a captured request cannot be replayed later.
 */
function verifyWebhook(rawBody, header, secret, tolerance = 300, now = Date.now()) {
  if (!secret || !header || !rawBody) return false;
  const parts = Object.fromEntries(String(header).split(',').map((p) => p.split('=')).filter((p) => p.length === 2).map(([k, v]) => [k.trim(), v.trim()]));
  const t = Number(parts.t);
  if (!t || Math.abs(now / 1000 - t) > tolerance) return false;
  const sigs = String(header).split(',').filter((p) => p.trim().startsWith('v1=')).map((p) => p.trim().slice(3));
  const expected = crypto.createHmac('sha256', secret).update(`${t}.${Buffer.isBuffer(rawBody) ? rawBody.toString('utf8') : rawBody}`).digest('hex');
  return sigs.some((s) => s.length === expected.length && crypto.timingSafeEqual(Buffer.from(s), Buffer.from(expected)));
}

module.exports = {
  PLATFORM,
  keyFor,
  publishableFor,
  configuredFor,
  environmentOf,
  optsFor,
  platformReadiness,
  call,
  listReaders,
  registerReader,
  retrieveReader,
  renameReader,
  processOnReader,
  cancelReaderAction,
  presentTestCard,
  TEST_CARDS,
  readerState,
  StripeError,
  PREVIEW,
  V1,
  configured,
  environment,
  form,
  createAccount,
  retrieveAccount,
  readiness,
  accountSession,
  onboardingSession,
  loginLink,
  createLocation,
  connectionToken,
  createTerminalPayment,
  createWalletPayment, retrievePayment,
  cancelPayment,
  refund,
  verifyWebhook,
};
