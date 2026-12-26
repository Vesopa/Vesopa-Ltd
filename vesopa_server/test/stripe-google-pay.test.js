/**
 * Google Pay on Go through Stripe: what is asked of Stripe, and the option that
 * chooses the gateway.
 */
'use strict';

const assert = require('assert');
const { cleanGoOptions } = require('../src/go_options');
const stripe = require('../src/stripe_client');

assert.strictEqual(cleanGoOptions({}).google_pay_gateway, 'off', 'off until a manager chooses');
assert.strictEqual(cleanGoOptions({ google_pay_gateway: 'stripe' }).google_pay_gateway, 'stripe');
assert.strictEqual(cleanGoOptions({ google_pay_gateway: 'dojo' }).google_pay_gateway, 'dojo');
assert.strictEqual(cleanGoOptions({ google_pay_gateway: 'nonsense' }).google_pay_gateway, 'off');

(async () => {
  process.env.STRIPE_SECRET_KEY = 'sk_test_x';
  let asked = null;
  const fetchImpl = async (url, init) => {
    asked = { url: String(url), body: String(init.body), headers: init.headers };
    const text = '{"id":"pi_1","status":"succeeded"}';
    return { ok: true, status: 200, text: async () => text, json: async () => JSON.parse(text) };
  };
  const made = await stripe.createWalletPayment('acct_1', { amountMinor: 1250, token: 'tok_abc', reference: 'r1' }, { fetchImpl });
  assert.strictEqual(made.status, 'succeeded');
  const body = new URLSearchParams(asked.body);
  assert.strictEqual(body.get('amount'), '1250');
  assert.strictEqual(body.get('payment_method_data[card][token]'), 'tok_abc');
  assert.strictEqual(body.get('confirm'), 'true');
  const headers = Object.fromEntries(Object.entries(asked.headers).map(([k, v]) => [k.toLowerCase(), v]));
  assert.strictEqual(headers['stripe-account'], 'acct_1', 'a direct charge on the venue');
  assert.ok(headers['idempotency-key'].startsWith('vesopa-gp-'), 'one token, one charge');

  // The device's own id (2026-12-25): a charge whose answer was lost is found again.
  const express = require('express');
  const jwt = require('jsonwebtoken');
  const { stripeRoutes } = require('../src/stripe');
  const asks = new Map();
  const answer = async (sql, p = []) => {
    const key = `${p[0]}|${p[1]}`;
    if (/INSERT INTO epos_card_asks/.test(sql)) { asks.set(key, { payment_id: p[2], reader: p[3], refused: 0 }); return [{}]; }
    if (/UPDATE epos_card_asks/.test(sql)) { asks.get(key).refused = 1; return [{}]; }
    if (/FROM epos_card_asks/.test(sql)) return [[asks.get(key)].filter(Boolean)];
    if (/FROM epos_stripe_settings/.test(sql)) return [[{ account_id: 'acct_1', enabled: 1 }]];
    if (/SELECT options FROM epos_go_options/.test(sql)) return [[{ options: '{"google_pay_gateway":"stripe"}' }]];
    return [[]];
  };
  let says = async () => ({ id: 'pi_g1', status: 'succeeded' });
  const app = express();
  app.use(express.json());
  app.use('/api', stripeRoutes({ pool: { query: answer, execute: answer }, secret: 's3cret', client: { createWalletPayment: () => says() } }));
  app.use((err, _req, res, _next) => res.status(500).json({ error: err.message }));
  const srv = await new Promise((r) => { const x = app.listen(0, '127.0.0.1', () => r(x)); });
  const token = jwt.sign({ scope: 'terminal', office: 'club@y', officeId: 1 }, 's3cret');
  const call = async (method, path, body) => {
    const r = await fetch(`http://127.0.0.1:${srv.address().port}/api/till/stripe${path}`, {
      method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body && JSON.stringify(body),
    });
    return { status: r.status, body: await r.json() };
  };
  const charge = (id) => call('POST', '/google-pay', { amount_minor: 500, token: 'tok_abcd', id });
  const find = async (id) => { const r = await call('GET', `/asked/${id}`); return [r.status, r.body.known ?? r.body.id]; };
  assert.strictEqual((await charge('ask-0001-a')).body.id, 'pi_g1');
  assert.deepStrictEqual(await find('ask-0001-a'), [200, 'pi_g1']);
  // Stripe never answered: nobody is told it was not taken; asked again, it is the same charge.
  says = async () => { throw new Error('socket hang up'); };
  assert.strictEqual((await charge('ask-0002-a')).status, 500);
  assert.deepStrictEqual(await find('ask-0002-a'), [200, null]);
  says = async () => ({ id: 'pi_g2', status: 'succeeded' });
  assert.strictEqual((await charge('ask-0002-a')).body.id, 'pi_g2');
  assert.deepStrictEqual(await find('ask-0002-a'), [200, 'pi_g2']);
  says = async () => { throw new stripe.StripeError(402, 'card_declined', 'Your card was declined.'); };
  assert.strictEqual((await charge('ask-0003-a')).status, 402);
  assert.deepStrictEqual(await find('ask-0003-a'), [404, false]);
  srv.close();
  console.log('stripe-google-pay: checks passed');
})().catch((e) => { console.error(e); process.exit(1); });
