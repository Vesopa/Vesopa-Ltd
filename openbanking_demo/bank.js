// One pay by bank payment at Open Banking's Model Bank (Read/Write API v4.0).
//
// Who we are (config.json) and the sandbox keys (keys/) are read from OB_DIR,
// outside this app and never in git.
'use strict';
const crypto = require('node:crypto');
const fs = require('node:fs');
const https = require('node:https');
const path = require('node:path');

const AMOUNT = '1.00';
const NS = 'http://openbanking.org.uk/';
const HOUR = 3600e3;
/** How long a till's payment request can be paid. */
const REQUEST_MS = 10 * 60e3;
const pounds = (minor) => (minor / 100).toFixed(2);

/** A problem whose words the customer may see. */
class BankError extends Error {}

const b64u = (v) => Buffer.from(v).toString('base64url');
const now = () => Math.floor(Date.now() / 1000);
const same = (a, b) => {
  const x = Buffer.from(String(a)), y = Buffer.from(String(b));
  return x.length === y.length && crypto.timingSafeEqual(x, y);
};
const PSS = { padding: crypto.constants.RSA_PKCS1_PSS_PADDING, saltLength: 32 };

/** Reads the config and keys, and makes the HTTP caller the bank needs. */
function load(dir) {
  const read = (f) => fs.readFileSync(path.join(dir, f));
  const config = JSON.parse(read('config.json'));
  // The bank's hosts are signed by Open Banking's own sandbox authority and
  // want our transport certificate. Its public address list is ordinary HTTPS.
  const agent = new https.Agent({
    ca: read('keys/ob-sandbox-ca.pem'), cert: read('keys/transport.pem'), key: read('keys/transport.key'), keepAlive: true,
  });
  const http = (method, url, { headers = {}, body, bank = true } = {}) => new Promise((ok, no) => {
    const r = https.request(url, { method, headers, agent: bank ? agent : undefined, timeout: 20000 }, (res) => {
      const parts = [];
      let size = 0;
      res.on('data', (d) => { size += d.length; if (size > 1e6) r.destroy(new Error('answer too long')); else parts.push(d); });
      res.on('error', no);
      res.on('end', () => {
        let json = {};
        try { json = JSON.parse(Buffer.concat(parts).toString()); } catch { /* not JSON */ }
        ok({ status: res.statusCode, json });
      });
    });
    r.on('timeout', () => r.destroy(new Error('no answer in 20 seconds')));
    r.on('error', no);
    r.end(body);
  });
  return { config, signingKey: crypto.createPrivateKey(read('keys/signing.key')), http };
}

function createBank({ config: c, signingKey, http, log = () => {} }) {
  /** Payments waiting for the bank: cookie value -> what we asked for. */
  const waiting = new Map();
  let started = [];
  /** Payments a till asks for (Vesopa Reader): code in the link -> { amount, shop, status, ... }. */
  const requests = new Map();

  /** A till asks for an amount: the customer pays it at /p/<code>. */
  function ask({ amountMinor, shop }) {
    const t = Date.now();
    for (const [k, r] of requests) if (r.until < t - HOUR) requests.delete(k);
    if (requests.size >= 500) throw new BankError('Too many payments are waiting');
    const code = crypto.randomBytes(16).toString('base64url');
    requests.set(code, { amount: pounds(amountMinor), shop, status: 'waiting', until: t + REQUEST_MS });
    return { id: code, status: 'waiting', expires_at: new Date(t + REQUEST_MS).toISOString() };
  }
  const OPEN = new Set(['waiting', 'opened', 'at_bank']);
  /** waiting, opened, at_bank, paying, paid, unsure, refused, cancelled or expired; null when not known. */
  function request(code) {
    const r = requests.get(String(code));
    if (!r) return null;
    if (OPEN.has(r.status) && Date.now() > r.until) r.status = 'expired';
    return r;
  }
  /** The customer's phone has the page open. */
  function opened(code) {
    const r = request(code);
    if (r && r.status === 'waiting') r.status = 'opened';
    return r;
  }
  /** Too late once the bank has been asked to pay: the answer says how it stands. */
  function cancel(code) {
    const r = request(code);
    if (r && OPEN.has(r.status)) r.status = 'cancelled';
    return r;
  }

  const sign = (m) => crypto.sign('sha256', Buffer.from(m), { key: signingKey, ...PSS }).toString('base64url');
  const jwt = (claims) => {
    const m = `${b64u(JSON.stringify({ alg: 'PS256', kid: c.kid, typ: 'JWT' }))}.${b64u(JSON.stringify(claims))}`;
    return `${m}.${sign(m)}`;
  };
  /** The detached signature Open Banking wants on every payment message. */
  const messageSignature = (body) => {
    const h = b64u(JSON.stringify({
      alg: 'PS256', kid: c.kid, typ: 'JOSE', cty: 'application/json', crit: [`${NS}iat`, `${NS}iss`, `${NS}tan`],
      [`${NS}iat`]: now() - 2, [`${NS}iss`]: `${c.org_id}/${c.software_id}`, [`${NS}tan`]: 'openbanking.org.uk',
    }));
    return `${h}..${sign(`${h}.${b64u(body)}`)}`;
  };

  /** Logs the step and its status only: never tokens, codes or keys. */
  async function call(step, method, url, options) {
    let r;
    try { r = await http(method, url, options); } catch (e) {
      log(`${step}: ${e.message}`);
      throw new BankError('The test bank did not answer');
    }
    log(`${step}: ${r.status}`);
    if (r.status >= 400) {
      const j = r.json || {};
      const why = (j.Errors || []).map((e) => [e.ErrorCode, e.Path, e.Message].filter(Boolean).join(' ')).join('; ')
        || [j.error, j.error_description, j.message].filter(Boolean).join(' ');
      log(`${step} refused: ${String(why).slice(0, 500)}`);
      throw Object.assign(new BankError(`The test bank refused a step (${r.status})`), { refused: r.status < 500 });
    }
    return r.json || {};
  }

  async function token(form) {
    const t = now();
    const body = new URLSearchParams({
      ...form, client_id: c.client_id,
      client_assertion_type: 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer',
      client_assertion: jwt({ iss: c.client_id, sub: c.client_id, aud: c.token_url, iat: t, exp: t + 120, jti: crypto.randomUUID() }),
    }).toString();
    const r = await call('token', 'POST', c.token_url, { headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body });
    if (!r.access_token) throw new BankError('No token from the test bank');
    return r.access_token;
  }

  function pisp(step, where, accessToken, data) {
    const body = JSON.stringify(data);
    return call(step, 'POST', c.pisp_url + where, {
      body,
      headers: {
        Authorization: `Bearer ${accessToken}`, Accept: 'application/json', 'Content-Type': 'application/json',
        'x-fapi-financial-id': c.bank_id, 'x-fapi-interaction-id': crypto.randomUUID(),
        'x-idempotency-key': crypto.randomBytes(16).toString('hex'), 'x-jws-signature': messageSignature(body),
      },
    });
  }

  /** Asks for a consent: £1.00, or what a till asked for (code). Gives the bank's address and the customer's cookie. */
  async function start(code) {
    const t = Date.now();
    const till = code ? request(code) : null;
    if (code && !(till && OPEN.has(till.status))) throw new BankError('This payment can no longer be made');
    started = started.filter((x) => x > t - HOUR);
    for (const [k, v] of waiting) if (v.at < t - HOUR / 2) waiting.delete(k);
    if (started.length >= 40) throw new BankError('Too many tests in the last hour. Please try again later');
    started.push(t);

    const id = () => 'VD' + crypto.randomBytes(8).toString('hex').toUpperCase();
    const asked = {
      InstructionIdentification: id(), EndToEndIdentification: id(),
      InstructedAmount: { Amount: till ? till.amount : AMOUNT, Currency: 'GBP' },
      CreditorAccount: c.creditor,
      RemittanceInformation: { Unstructured: ['Vesopa Demo test payment'] },
    };
    const consent = await pisp('consent', '/domestic-payment-consents',
      await token({ grant_type: 'client_credentials', scope: 'payments' }), { Data: { Initiation: asked }, Risk: {} });
    const consentId = consent.Data?.ConsentId;
    if (!consentId) throw new BankError('No consent from the test bank');

    const about = await call('addresses', 'GET', c.well_known, { bank: false });
    const auth = new URL(about.authorization_endpoint);
    if (auth.protocol !== 'https:' || !/\.ozoneapi\.(io|co\.uk)$/.test(auth.hostname)) throw new BankError('Unexpected address for the test bank');

    const state = crypto.randomBytes(24).toString('base64url');
    const nonce = crypto.randomBytes(24).toString('base64url');
    const s = Math.floor(t / 1000);
    const asking = {
      response_type: 'code id_token', client_id: c.client_id, redirect_uri: c.redirect_uri, scope: 'openid payments', state, nonce,
    };
    const signedAsk = jwt({
      ...asking, iss: c.client_id, aud: about.issuer, iat: s, nbf: s - 5, exp: s + 600, jti: crypto.randomUUID(), max_age: 86400,
      claims: {
        id_token: {
          openbanking_intent_id: { value: consentId, essential: true },
          acr: { essential: true, values: ['urn:openbanking:psd2:sca', 'urn:openbanking:psd2:ca'] },
        },
      },
    });
    for (const [k, v] of Object.entries({ ...asking, request: signedAsk })) auth.searchParams.set(k, v);
    const sid = crypto.randomBytes(32).toString('hex');
    waiting.set(sid, {
      at: t, state, nonce, consentId, issuer: about.issuer, jwks: about.jwks_uri, initiation: consent.Data.Initiation || asked, till,
    });
    if (till && OPEN.has(till.status)) till.status = 'at_bank';
    return { sid, url: auth.toString() };
  }

  /** The bank's signed word that this customer approved this consent, for us, now. */
  async function checkIdToken(idToken, code, w) {
    const p = String(idToken).split('.');
    let h, claims;
    try { [h, claims] = p.slice(0, 2).map((x) => JSON.parse(Buffer.from(x, 'base64url'))); } catch { /* below */ }
    if (p.length !== 3 || h?.alg !== 'PS256' || !claims) throw new BankError('The bank\'s answer is not complete');
    if (new URL(w.jwks).hostname !== 'keystore.openbankingtest.org.uk') throw new BankError('Unexpected address for the bank\'s keys');
    const keys = (await call('bank keys', 'GET', w.jwks)).keys || [];
    const jwk = keys.find((k) => k.kty === 'RSA' && k.kid === h.kid && (k.use || 'sig') === 'sig');
    const good = jwk && crypto.verify('sha256', Buffer.from(`${p[0]}.${p[1]}`),
      { key: crypto.createPublicKey({ key: { kty: 'RSA', n: jwk.n, e: jwk.e }, format: 'jwk' }), ...PSS }, Buffer.from(p[2], 'base64url'));
    if (!good) throw new BankError('The bank\'s signature did not match');
    const half = (v) => crypto.createHash('sha256').update(v).digest().subarray(0, 16).toString('base64url');
    const t = now();
    const checks = {
      iss: claims.iss === w.issuer, aud: [claims.aud].flat().includes(c.client_id),
      exp: claims.exp > t - 30, iat: !(claims.iat > t + 60),
      nonce: same(claims.nonce, w.nonce), c_hash: same(claims.c_hash, half(code)), s_hash: same(claims.s_hash, half(w.state)),
      intent: claims.openbanking_intent_id === w.consentId,
    };
    const bad = Object.keys(checks).filter((k) => !checks[k]);
    if (bad.length) {
      log(`id_token does not match: ${bad.join(', ')}`);
      throw new BankError('The bank\'s answer did not match this payment');
    }
  }

  /** The customer is back from the bank: check the answer, then make the payment. Once only. */
  async function finish(sid, answer) {
    const w = waiting.get(sid);
    waiting.delete(sid);
    if (!w || w.at < Date.now() - HOUR / 2) throw new BankError('This test has expired or was already finished');
    if (!same(answer.state, w.state)) throw new BankError('The bank\'s answer did not match this payment');
    if (answer.error) {
      log(`not approved: ${String(answer.error).replace(/[^a-z_]/g, '').slice(0, 60)}`);
      if (w.till && w.till.status === 'at_bank') w.till.status = 'refused';
      return { ok: false, title: 'The payment was not approved', text: 'No payment was made. You can try again.' };
    }
    const code = String(answer.code || '');
    await checkIdToken(answer.id_token, code, w);
    const accessToken = await token({ grant_type: 'authorization_code', code, redirect_uri: c.redirect_uri });
    // A till's payment is made once, however many phones opened it, and not after the till let go of it.
    const till = w.till;
    if (till) {
      if (Date.now() > till.until && OPEN.has(till.status)) till.status = 'expired';
      if (till.status !== 'at_bank') throw new BankError(till.status === 'cancelled' ? 'The shop cancelled this payment' : 'This payment can no longer be made');
      till.status = 'paying';
    }
    let r;
    try {
      r = await pisp('payment', '/domestic-payments', accessToken, { Data: { ConsentId: w.consentId, Initiation: w.initiation }, Risk: {} });
    } catch (e) {
      // Refused is refused; no answer may still have been paid, and the till must not be told otherwise.
      if (till) till.status = e.refused ? 'refused' : 'unsure';
      throw e;
    }
    const { DomesticPaymentId: reference, Status: status } = r.Data || {};
    log(`payment status ${status}`);
    const rejected = !reference || ['RJCT', 'Rejected'].includes(status);
    if (till) Object.assign(till, { status: rejected ? 'refused' : 'paid', reference, bankStatus: status });
    if (rejected) {
      return { ok: false, title: 'The test bank rejected the payment', text: 'No payment was made. You can try again.' };
    }
    return {
      ok: true, title: `£${till ? till.amount : AMOUNT} test payment made`, reference, status,
      text: 'The test bank accepted the payment. This was test money, so no real money has moved.',
    };
  }

  return { start, finish, ask, request, opened, cancel };
}

module.exports = { load, createBank, BankError };
