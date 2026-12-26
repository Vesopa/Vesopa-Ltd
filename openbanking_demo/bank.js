// One pay by bank payment at Open Banking's Model Bank (Read/Write API v4.0).
'use strict';
const crypto = require('node:crypto');
const { createClient, BankError } = require('./client');

const AMOUNT = '1.00';
const HOUR = 3600e3;

function createBank({ config: c, signingKey, http, log = () => {} }) {
  const client = createClient({ config: c, signingKey, http, log });
  const pisp = (step, where, accessToken, data) => client.api(step, 'POST', c.pisp_url + where, accessToken, data, { signed: true });
  /** Payments waiting for the bank: cookie value -> what we asked for. */
  const waiting = new Map();
  let started = [];

  /** Asks for a consent of £1.00. Gives the bank's address and the customer's cookie. */
  async function start() {
    const t = Date.now();
    started = started.filter((x) => x > t - HOUR);
    for (const [k, v] of waiting) if (v.at < t - HOUR / 2) waiting.delete(k);
    if (started.length >= 40) throw new BankError('Too many tests in the last hour. Please try again later');
    started.push(t);

    const id = () => 'VD' + crypto.randomBytes(8).toString('hex').toUpperCase();
    const asked = {
      InstructionIdentification: id(), EndToEndIdentification: id(),
      InstructedAmount: { Amount: AMOUNT, Currency: 'GBP' },
      CreditorAccount: c.creditor,
      RemittanceInformation: { Unstructured: ['Vesopa Demo test payment'] },
    };
    const { access_token: ours } = await client.token({ grant_type: 'client_credentials', scope: 'payments' });
    const consent = await pisp('consent', '/domestic-payment-consents', ours, { Data: { Initiation: asked }, Risk: {} });
    const consentId = consent.Data?.ConsentId;
    if (!consentId) throw new BankError('No consent from the test bank');
    const { url, wait } = await client.sendToBank(consentId, 'payments');
    const sid = crypto.randomBytes(32).toString('hex');
    waiting.set(sid, { ...wait, at: t, initiation: consent.Data.Initiation || asked });
    return { sid, url };
  }

  /** The customer is back from the bank: check the answer, then make the payment. Once only. */
  async function finish(sid, answer) {
    const w = waiting.get(sid);
    waiting.delete(sid);
    if (!w || w.at < Date.now() - HOUR / 2) throw new BankError('This test has expired or was already finished');
    const code = await client.answered(answer, w);
    if (code === null) return { ok: false, title: 'The payment was not approved', text: 'No payment was made. You can try again.' };
    const { access_token: theirs } = await client.token({ grant_type: 'authorization_code', code, redirect_uri: c.redirect_uri });
    const r = await pisp('payment', '/domestic-payments', theirs, { Data: { ConsentId: w.consentId, Initiation: w.initiation }, Risk: {} });
    const { DomesticPaymentId: reference, Status: status } = r.Data || {};
    log(`payment status ${status}`);
    if (!reference || ['RJCT', 'Rejected'].includes(status)) {
      return { ok: false, title: 'The test bank rejected the payment', text: 'No payment was made. You can try again.' };
    }
    return {
      ok: true, title: `£${AMOUNT} test payment made`, reference, status,
      text: 'The test bank accepted the payment. This was test money, so no real money has moved.',
    };
  }

  return { start, finish };
}

module.exports = { createBank };
