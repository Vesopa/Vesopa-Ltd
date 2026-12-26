// The way to Open Banking's Model Bank, for every kind of permission: who we are,
// tokens, sending somebody to the bank, and checking what the bank says after.
//
// Who we are (config.json) and the sandbox keys (keys/) are read from OB_DIR,
// outside this app and never in git.
'use strict';
const crypto = require('node:crypto');
const fs = require('node:fs');
const https = require('node:https');
const path = require('node:path');

const NS = 'http://openbanking.org.uk/';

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

function createClient({ config: c, signingKey, http, log = () => {} }) {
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
      throw Object.assign(new BankError(`The test bank refused a step (${r.status})`), { status: r.status });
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
    return r;
  }

  /** One call to the bank's API. A payment message (signed) carries our signature and a key of its own. */
  function api(step, method, url, accessToken, data, { signed = false } = {}) {
    const body = data === undefined ? undefined : JSON.stringify(data);
    return call(step, method, url, {
      body,
      headers: {
        Authorization: `Bearer ${accessToken}`, Accept: 'application/json', 'x-fapi-financial-id': c.bank_id, 'x-fapi-interaction-id': crypto.randomUUID(),
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
        ...(signed ? { 'x-idempotency-key': crypto.randomBytes(16).toString('hex'), 'x-jws-signature': messageSignature(body) } : {}),
      },
    });
  }

  /** Where to send the customer to approve a consent, and what their answer must match. */
  async function sendToBank(consentId, scope) {
    const about = await call('addresses', 'GET', c.well_known, { bank: false });
    const auth = new URL(about.authorization_endpoint);
    if (auth.protocol !== 'https:' || !/\.ozoneapi\.(io|co\.uk)$/.test(auth.hostname)) throw new BankError('Unexpected address for the test bank');

    const state = crypto.randomBytes(24).toString('base64url');
    const nonce = crypto.randomBytes(24).toString('base64url');
    const s = now();
    const ask = {
      response_type: 'code id_token', client_id: c.client_id, redirect_uri: c.redirect_uri, scope: `openid ${scope}`, state, nonce,
    };
    const request = jwt({
      ...ask, iss: c.client_id, aud: about.issuer, iat: s, nbf: s - 5, exp: s + 600, jti: crypto.randomUUID(), max_age: 86400,
      claims: {
        id_token: {
          openbanking_intent_id: { value: consentId, essential: true },
          acr: { essential: true, values: ['urn:openbanking:psd2:sca', 'urn:openbanking:psd2:ca'] },
        },
      },
    });
    for (const [k, v] of Object.entries({ ...ask, request })) auth.searchParams.set(k, v);
    return { url: auth.toString(), wait: { state, nonce, consentId, issuer: about.issuer, jwks: about.jwks_uri } };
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

  /** The customer's answer: the code to go on with, or null when they (or the bank) said no. */
  async function answered(answer, w) {
    if (!same(answer.state, w.state)) throw new BankError('The bank\'s answer did not match this payment');
    if (answer.error) {
      log(`not approved: ${String(answer.error).replace(/[^a-z_]/g, '').slice(0, 60)}`);
      return null;
    }
    const code = String(answer.code || '');
    await checkIdToken(answer.id_token, code, w);
    return code;
  }

  return { token, api, sendToBank, answered };
}

module.exports = { load, createClient, BankError };
