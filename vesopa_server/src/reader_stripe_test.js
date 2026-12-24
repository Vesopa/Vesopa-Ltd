'use strict';

/**
 * Vesopa Reader -> Stripe, in TEST MODE only (owner, 2026-12-08: "start with
 * option 1, the Stripe test mode run"). When a reader approves a test
 * payment, a matching PaymentIntent is made and confirmed in Vesopa's Stripe
 * sandbox with Stripe's test card of the same scheme, so the whole way from
 * the till to Stripe (payment, webhook, Dashboard, refund) is tried with the
 * reader in the middle.
 *
 * Never real money: only a test key (sk_test_ / rk_test_) is used, and with
 * any other key nothing is sent. The card the reader read never reaches
 * Stripe: an ESP32 + PN532 is not a certified payment terminal, so its read
 * is only noted (scheme, last four) in the payment's metadata, and the money
 * side runs on Stripe's own test card.
 */

const crypto = require('crypto');
const stripe = require('./stripe_client');

/** Stripe's test payment methods by scheme (Stripe docs, "Testing"). */
const TEST_CARD = {
  visa: 'pm_card_visa',
  mastercard: 'pm_card_mastercard',
  maestro: 'pm_card_mastercard',
  amex: 'pm_card_amex',
  discover: 'pm_card_discover',
  diners: 'pm_card_diners',
  jcb: 'pm_card_jcb',
  unionpay: 'pm_card_unionpay',
};

/**
 * The sandbox key, or '' when the server has none (a live key never counts).
 * STRIPE_READER_TEST_KEY first: the test key of Vesopa's own Stripe account,
 * kept apart from STRIPE_SECRET_KEY, which the sandbox venues' connected
 * accounts belong to (owner, 2026-12-08: "Nothing has reached to the Stripe").
 */
function testKey() {
  for (const name of ['STRIPE_READER_TEST_KEY', 'STRIPE_SECRET_KEY']) {
    const k = String(process.env[name] || '').trim();
    if (/^(sk|rk)_test_/.test(k)) return k;
  }
  return '';
}

const enabled = () => Boolean(testKey());

/**
 * Makes and confirms the sandbox payment for an approved reader test payment.
 * Same job, same payment (idempotency key from the venue and the job).
 */
async function createTestPayment({ office, readerId, jobId, amountMinor, currency = 'GBP', card = {} }, call = stripe.call) {
  const key = testKey();
  if (!key) {
    const e = new Error('Stripe test mode is not set up on this server (no test key).');
    e.code = 'NO_TEST_KEY';
    throw e;
  }
  const venue = crypto.createHash('sha256').update(String(office)).digest('hex').slice(0, 16);
  const scheme = card.scheme && TEST_CARD[card.scheme] ? card.scheme : 'visa';
  return call('POST', '/v1/payment_intents', {
    key,
    idempotencyKey: `vesopa-reader-test-${venue}-${jobId}`,
    body: {
      amount: amountMinor,
      currency: String(currency || 'GBP').toLowerCase(),
      payment_method: TEST_CARD[scheme],
      payment_method_types: ['card'],
      confirm: 'true',
      description: `Vesopa Reader ${readerId} test payment`,
      metadata: {
        source: 'vesopa_reader',
        reader_id: readerId,
        job_id: jobId,
        venue,
        read_scheme: card.scheme || '',
        read_last4: card.last4 || '',
        read_wallet: card.wallet ? 'yes' : 'no',
        note: 'Sandbox payment on a Stripe test card; the reader is not a certified terminal',
      },
    },
  });
}

/** Refunds a sandbox payment made above. */
async function refundTestPayment(paymentIntentId, call = stripe.call) {
  const key = testKey();
  if (!key) throw new Error('Stripe test mode is not set up on this server (no test key).');
  return call('POST', '/v1/refunds', { key, idempotencyKey: `vesopa-reader-refund-${paymentIntentId}`, body: { payment_intent: paymentIntentId } });
}

module.exports = { TEST_CARD, enabled, createTestPayment, refundTestPayment };
