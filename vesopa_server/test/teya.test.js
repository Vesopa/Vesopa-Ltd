/**
 * Teya client: signatures, the registration address, reading the live
 * payment stream, and what the till is told. No network: fetch is stubbed.
 */
'use strict';

const assert = require('assert');
const crypto = require('crypto');

process.env.TEYA_DEVICE_CLIENT_ID = 'dev-id';
process.env.TEYA_DEVICE_CLIENT_SECRET = 'dev-secret';
delete process.env.TEYA_LIVE_DEVICE_CLIENT_ID;

const teya = require('../src/teya_client');
const { paymentView, messageFor, teyaAuthRoutes } = require('../src/teya');

let passed = 0;
async function check(name, fn) {
  try {
    await fn();
    passed += 1;
    console.log('  ok  ', name);
  } catch (e) {
    console.error('  FAIL', name, '\n', e);
    process.exitCode = 1;
  }
}

(async () => {
  console.log('Teya');

  await check('sandbox available, live not until Teya issues live credentials', () => {
    assert.strictEqual(teya.available('sandbox'), true);
    assert.strictEqual(teya.available('live'), false);
    assert.strictEqual(teya.cleanEnv('nonsense'), 'sandbox');
  });

  await check("a venue's own live credentials make live available for that venue only", () => {
    const own = { deviceId: 'venue-live-id', deviceSecret: 'venue-live-secret' };
    assert.strictEqual(teya.available('live', own), true);
    assert.strictEqual(teya.available('live'), false);
    assert.strictEqual(teya.partner('live', own).source, 'venue');
    assert.strictEqual(teya.partner('sandbox').source, 'vesopa');
  });

  await check('a webhook signature is checked over the raw body', () => {
    const { publicKey, privateKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
    const pem = publicKey.export({ type: 'spki', format: 'pem' });
    const body = Buffer.from('{"event":"payment.succeeded.v1","data":{"session_id":"s1"}}');
    const sig = crypto.sign('sha256', body, privateKey).toString('base64');
    assert.strictEqual(teya.verifySignature(body, sig, pem), true);
    assert.strictEqual(teya.verifySignature(Buffer.from(body.toString().replace('s1', 's2')), sig, pem), false);
    assert.strictEqual(teya.verifySignature(body, '', pem), false);
    assert.strictEqual(teya.verifySignature(body, 'not base64 at all!', pem), false);
  });

  await check('registration address on the sandbox uses TESTING', () => {
    const url = new URL(teya.registrationUrl('sandbox', {
      registrationWebhook: 'https://bo.example/api/teya/online/registration?env=sandbox',
      paymentsWebhook: 'https://bo.example/api/teya/online/payments?env=sandbox',
      state: 'abc',
    }));
    assert.strictEqual(url.origin, 'https://business.teya.xyz');
    assert.strictEqual(url.searchParams.get('pluginType'), 'TESTING');
    assert.strictEqual(url.searchParams.get('state'), 'abc');
  });

  await check('live start refuses with a sentence when live is not set up', async () => {
    await assert.rejects(teya.startDevice('live'), (e) => e.code === 'NOT_CONFIGURED' && /live app credentials/.test(e.message));
  });

  await check('the live stream is read until Teya gives its outcome', async () => {
    const events = [
      { status: 'NEW' },
      { status: 'IN_PROGRESS', progress_status: 'WAITING_FOR_CARD_ENTRY' },
      { status: 'SUCCESSFUL', gateway_payment_id: 'gw1', metadata: { payment_method_details: { card: { last4: '4673', brand: 'MASTERCARD' }, authorisation_code: '537001' } } },
    ];
    const text = events.map((e) => `data: ${JSON.stringify(e)}\n\n`).join('');
    const realFetch = global.fetch;
    global.fetch = async () => new Response(text, { status: 200, headers: { 'content-type': 'text/event-stream' } });
    try {
      const p = await teya.followPayment('sandbox', 'tok', 'pr1', 2000);
      assert.strictEqual(p.final, true);
      const v = paymentView(p);
      assert.strictEqual(v.outcome, 'approved');
      assert.strictEqual(v.gateway_payment_id, 'gw1');
      assert.strictEqual(v.card_last4, '4673');
      assert.strictEqual(v.auth_code, '537001');
    } finally {
      global.fetch = realFetch;
    }
  });

  await check('a declined or cancelled payment says so, and says no money moved', () => {
    assert.strictEqual(paymentView({ status: 'FAILED', status_reason: 'DECLINED_ONLINE' }).outcome, 'declined');
    assert.strictEqual(paymentView({ status: 'CANCELLED', status_reason: 'CANCELLED_BY_USER' }).outcome, 'cancelled');
    assert.match(messageFor('FAILED', null, 'TIMEOUT'), /No money was taken/);
    assert.strictEqual(paymentView({ status: 'IN_PROGRESS', progress_status: 'PIN_ENTRY' }).message, 'Enter PIN');
    assert.strictEqual(paymentView({ status: 'IN_PROGRESS' }).final, false);
  });

  await check('a Teya error reads as a sentence, never a stack', async () => {
    const realFetch = global.fetch;
    global.fetch = async () => new Response(JSON.stringify({ code: 'TERMINAL_UNREACHABLE', description: 'x' }), { status: 400 });
    try {
      await assert.rejects(teya.createPayment('sandbox', 't', { storeId: 's', terminalId: 'd', amountMinor: 100, reference: 'r' }, 'k'),
        (e) => e instanceof teya.TeyaError && /could not reach the card machine/.test(e.message));
    } finally {
      global.fetch = realFetch;
    }
  });

  await check('pairing credentials come from TEYA_PAIRING_*, live from TEYA_LIVE_PAIRING_*, for every venue', () => {
    process.env.TEYA_PAIRING_CLIENT_ID = 'pair-id';
    process.env.TEYA_PAIRING_CLIENT_SECRET = 'pair-secret';
    delete process.env.TEYA_LIVE_PAIRING_CLIENT_ID;
    const p = teya.partner('sandbox');
    assert.strictEqual(p.pairingId, 'pair-id');
    assert.strictEqual(p.pairingSecret, 'pair-secret');
    // A venue's own Device Code app does not replace Vesopa's pairing app.
    const own = teya.partner('sandbox', { deviceId: 'venue-id', deviceSecret: 'venue-secret' });
    assert.strictEqual(own.pairingId, 'pair-id');
    assert.strictEqual(teya.partner('live').pairingId, '');
  });

  // ---- Sign in with Teya (web app, code flow with PKCE), 2026-12-17 ----
  process.env.TEYA_LIVE_WEB_CLIENT_ID = 'web-live-id';
  process.env.TEYA_LIVE_WEB_CLIENT_SECRET = 'web-live-secret';
  process.env.TEYA_LIVE_DEVICE_CLIENT_ID = 'dev-live-id';
  process.env.TEYA_LIVE_DEVICE_CLIENT_SECRET = 'dev-live-secret';

  await check("Sign in with Teya: Teya's live login, Vesopa's web app, PKCE S256, the registered return address", () => {
    assert.strictEqual(teya.webAvailable('live'), true);
    const url = new URL(teya.webAuthorizeUrl('live', { redirectUri: 'https://backoffice.vesopaepos.com/auth/teya', state: 'st8', challenge: 'chal' }));
    assert.strictEqual(url.origin + url.pathname, 'https://id.teya.com/oauth/v2/oauth-authorize');
    const q = url.searchParams;
    assert.strictEqual(q.get('response_type'), 'code');
    assert.strictEqual(q.get('client_id'), 'web-live-id');
    assert.strictEqual(q.get('redirect_uri'), 'https://backoffice.vesopaepos.com/auth/teya');
    assert.strictEqual(q.get('code_challenge_method'), 'S256');
    assert.strictEqual(q.get('state'), 'st8');
    assert.ok(!q.has('client_secret'), 'the secret is never in the address');
  });

  await check("the code is swapped with the web app's credentials and the verifier; its refresh uses the web app too", async () => {
    const realFetch = global.fetch;
    const seen = [];
    global.fetch = async (url, init) => { seen.push({ url, auth: init.headers.Authorization, body: new URLSearchParams(init.body) }); return new Response(JSON.stringify({ access_token: 'a', refresh_token: 'r', expires_in: 900 }), { status: 200 }); };
    try {
      await teya.exchangeWebCode('live', { code: 'c0de', verifier: 'v3r', redirectUri: 'https://backoffice.vesopaepos.com/auth/teya' });
      await teya.refreshUser('live', 'r', null, { web: true });
      await teya.refreshUser('live', 'r2', null);
    } finally { global.fetch = realFetch; }
    const basic = (id, secret) => 'Basic ' + Buffer.from(`${id}:${secret}`).toString('base64');
    assert.strictEqual(seen[0].url, 'https://id.teya.com/oauth/v2/oauth-token');
    assert.strictEqual(seen[0].auth, basic('web-live-id', 'web-live-secret'));
    assert.strictEqual(seen[0].body.get('grant_type'), 'authorization_code');
    assert.strictEqual(seen[0].body.get('code_verifier'), 'v3r');
    assert.strictEqual(seen[0].body.get('redirect_uri'), 'https://backoffice.vesopaepos.com/auth/teya');
    assert.strictEqual(seen[1].auth, basic('web-live-id', 'web-live-secret'), 'a web sign-in is refreshed by the web app');
    assert.strictEqual(seen[2].auth, basic('dev-live-id', 'dev-live-secret'), 'a QR sign-in is still refreshed by the device app');
  });

  await check('live online registration never sends the sandbox plugin type', () => {
    delete process.env.TEYA_LIVE_PLUGIN_TYPE;
    const url = new URL(teya.registrationUrl('live', { registrationWebhook: 'https://x/r', paymentsWebhook: 'https://x/p', state: 's' }));
    assert.notStrictEqual(url.searchParams.get('pluginType'), 'TESTING');
  });

  await check("Teya's return with an unknown sign-in goes back to Card Payments with a sentence; back-channel logout is answered and changes nothing", async () => {
    const express = require('express');
    const http = require('http');
    const app = express();
    const touched = [];
    const pool = { query: async () => { touched.push('query'); return [[]]; }, execute: async () => { touched.push('execute'); return [{}]; } };
    app.use(teyaAuthRoutes({ pool }));
    app.use((_req, res) => res.status(404).end());
    const srv = await new Promise((r) => { const x = app.listen(0, '127.0.0.1', () => r(x)); });
    const call = (method, path, body) => new Promise((resolve, reject) => {
      const req = http.request({ host: '127.0.0.1', port: srv.address().port, method, path, headers: body ? { 'Content-Type': 'application/x-www-form-urlencoded' } : {} },
        (res) => { res.resume(); res.on('end', () => resolve({ code: res.statusCode, where: res.headers.location })); });
      req.on('error', reject);
      req.end(body);
    });
    try {
      const back = await call('GET', '/auth/teya?code=abc&state=nobody-started-this');
      assert.strictEqual(back.code, 303);
      assert.ok(/^\/v2\/card-payments\?teya_error=/.test(back.where), back.where);
      const bc = await call('POST', '/v2/card-payments?teya_backchannel', 'logout_token=x.y.z');
      assert.strictEqual(bc.code, 200);
      const other = await call('POST', '/v2/card-payments', 'a=1');
      assert.strictEqual(other.code, 404, 'only the back-channel address is answered');
      assert.deepStrictEqual(touched, [], 'nothing was read or written');
    } finally { srv.close(); }
  });

  await check('Teya mobile SDK on Go: sandbox anywhere, live only where allowed (2026-12-17)', () => {
    const { mobileSdkAllowed } = require('../src/teya');
    assert.strictEqual(mobileSdkAllowed('sandbox', 'club@y', ''), true);
    assert.strictEqual(mobileSdkAllowed('live', 'club@y', undefined), false);
    assert.strictEqual(mobileSdkAllowed('live', 'Manager@Vesopa.co.uk', undefined), true);
    assert.strictEqual(mobileSdkAllowed('live', 'club@y', 'a@b, club@y'), true);
    assert.strictEqual(mobileSdkAllowed('live', 'manager@vesopa.co.uk', ''), false);
  });

  // 2026-12-23: the Teya tab on an iPhone or iPad stayed grey, "Teya is not
  // set up for this venue", wherever no store was connected.
  await check('a phone can choose Teya by pairing code, with no store connected', async () => {
    const { teyaOnPhones } = require('../src/teya');
    const db = (settings, conn) => ({
      query: async (sql) => [/epos_teya_settings/.test(sql) ? (settings ? [settings] : []) : (conn ? [conn] : [])],
    });
    const on = { enabled: 1, environment: 'sandbox' };
    const live = { enabled: 1, environment: 'live' };
    const names = ['TEYA_PAIRING_CLIENT_ID', 'TEYA_PAIRING_CLIENT_SECRET', 'TEYA_LIVE_PAIRING_CLIENT_ID', 'TEYA_LIVE_PAIRING_CLIENT_SECRET', 'TEYA_MOBILE_LIVE_OFFICES'];
    const was = names.map((n) => process.env[n]);
    try {
      names.forEach((n) => delete process.env[n]);
      assert.strictEqual(await teyaOnPhones(db(on), 'club@y'), false, 'no store and no pairing app');
      assert.strictEqual(await teyaOnPhones(db(on, { m2m_client_id: 'm' }), 'club@y'), true, 'a connected store, as before');
      names.slice(0, 4).forEach((n) => { process.env[n] = 'x'; });
      assert.strictEqual(await teyaOnPhones(db(on), 'club@y'), true, 'pairs by code');
      assert.strictEqual(await teyaOnPhones(db({ ...on, enabled: 0 }), 'club@y'), false, 'Teya switched off');
      assert.strictEqual(await teyaOnPhones(db(null), 'club@y'), false, 'never set up');
      assert.strictEqual(await teyaOnPhones(db(live), 'club@y'), false, 'live waits for Teya to certify phones');
      assert.strictEqual(await teyaOnPhones(db(live), 'manager@vesopa.co.uk'), true, 'live where it is allowed');
    } finally {
      names.forEach((n, i) => { if (was[i] == null) delete process.env[n]; else process.env[n] = was[i]; });
    }
  });

  // 2026-12-25: Go lost the answer to "take this on the card machine" and said it had failed.
  await check('a payment asked for by the device\'s own key is made once and can always be looked up', async () => {
    const express = require('express');
    const jwt = require('jsonwebtoken');
    const { teyaRoutes } = require('../src/teya');
    const { seal } = require('../src/express_kiosk');
    process.env.EXPRESS_SECRET_KEY ||= 'test-only';
    const asks = new Map();
    const answer = async (sql, p = []) => {
      const key = `${p[0]}|${p[1]}`;
      if (/INSERT INTO epos_card_asks/.test(sql)) { asks.set(key, { payment_id: p[2], refused: 0 }); return [{}]; }
      if (/UPDATE epos_card_asks/.test(sql)) { asks.get(key).refused = 1; return [{}]; }
      if (/FROM epos_card_asks/.test(sql)) return [[asks.get(key)].filter(Boolean)];
      if (/FROM epos_teya_settings/.test(sql)) return [[{ enabled: 1, environment: 'sandbox', card_provider: 'teya' }]];
      if (/FROM epos_teya_connections/.test(sql)) return [[{ store_id: 's', default_terminal_id: 'd', m2m_client_id: 'm', m2m_secret_enc: seal('x') }]];
      return [[]];
    };
    const app = express();
    app.use(express.json());
    app.use('/api', teyaRoutes({ pool: { query: answer, execute: answer }, broadcast: () => {}, secret: 's3cret' }));
    const srv = await new Promise((r) => { const x = app.listen(0, '127.0.0.1', () => r(x)); });
    const realFetch = global.fetch;
    const keys = [];
    let teyaSays = () => new Response(JSON.stringify({ payment_request_id: `req-${new Set(keys).size}`, status: 'NEW' }), { status: 201 });
    global.fetch = async (url, init) => {
      if (String(url).startsWith('http://127.0.0.1')) return realFetch(url, init);
      const key = (init.headers || {})['Idempotency-Key'];
      if (!key) return new Response(JSON.stringify({ access_token: 'a', expires_in: 900 }), { status: 200 });
      keys.push(key);
      return teyaSays();
    };
    const token = jwt.sign({ scope: 'terminal', office: 'club@y', officeId: 1 }, 's3cret');
    const call = async (method, path, body) => {
      const r = await fetch(`http://127.0.0.1:${srv.address().port}/api${path}`, {
        method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: body && JSON.stringify(body),
      });
      return { status: r.status, body: await r.json() };
    };
    const pay = (ref) => call('POST', '/till/teya/payments', { amount_minor: 500, reference: ref, idempotency_key: ref });
    const find = async (ref) => { const r = await call('GET', `/till/teya/asked/${ref}`); return [r.status, r.body.known ?? r.body.id]; };
    try {
      const both = await Promise.all([pay('vesopa-0001'), pay('vesopa-0001')]);
      assert.deepStrictEqual(both.map((r) => r.body.id), ['req-1', 'req-1'], JSON.stringify(both));
      assert.deepStrictEqual(keys, ['vesopa-0001'], 'Teya was asked once');
      assert.deepStrictEqual(await find('vesopa-0001'), [200, 'req-1']);
      // No answer from Teya: it may be on the machine, so nobody is told it is not.
      const good = teyaSays;
      teyaSays = () => { throw new Error('socket hang up'); };
      assert.strictEqual((await pay('vesopa-0002')).status, 502);
      assert.deepStrictEqual(await find('vesopa-0002'), [200, null]);
      // Asked again with the same key, Teya answers with the same payment.
      teyaSays = good;
      assert.strictEqual((await pay('vesopa-0002')).body.id, 'req-2');
      assert.deepStrictEqual(await find('vesopa-0002'), [200, 'req-2']);
      // Teya said no.
      teyaSays = () => new Response(JSON.stringify({ code: 'TERMINAL_UNREACHABLE', description: 'x' }), { status: 400 });
      assert.strictEqual((await pay('vesopa-0003')).status, 400);
      assert.deepStrictEqual(await find('vesopa-0003'), [404, false]);
      // Never came, then turns up late.
      teyaSays = good;
      assert.deepStrictEqual(await find('vesopa-0004'), [404, false]);
      const n = keys.length;
      assert.strictEqual((await pay('vesopa-0004')).body.started, false);
      assert.strictEqual(keys.length, n);
    } finally {
      global.fetch = realFetch;
      srv.close();
    }
  });

  console.log(`\nteya: ${passed} checks passed`);
})();

