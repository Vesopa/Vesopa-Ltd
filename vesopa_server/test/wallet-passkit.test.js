/**
 * The Hold Near Reader card made by PassKit: who is sent to it, what PassKit
 * is told, and that our own card is given whenever anything is not right.
 * A pretend PassKit on this machine; nothing leaves it.
 */
const assert = require('assert');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');

const SAFARI = 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_5_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5 Mobile/15E148 Safari/604.1';
const APP = 'VesopaLoyalty (iPhone)';
const OFFICE = 'club@example.com';

let checks = 0;
const check = (name, fn) => Promise.resolve(fn()).then(() => { checks++; }, (e) => { e.message = `${name}: ${e.message}`; throw e; });
const listen = (app) => new Promise((resolve) => { const s = http.createServer(app).listen(0, '127.0.0.1', () => resolve(s)); });
const at = (s) => `http://127.0.0.1:${s.address().port}`;

(async () => {
  // ---- The pretend PassKit ---------------------------------------------------
  const known = new Map();
  let calls = [];
  let mode = 'ok';
  const fake = express();
  fake.use(express.json());
  fake.all('/members/member', (req, res) => {
    calls.push({ method: req.method, body: req.body, auth: req.headers.authorization });
    if (mode === 'down') return res.status(503).json({ error: `no room for ${req.body.person.displayName}` });
    if (mode === 'slow') return; // never answers
    if (mode === 'odd') return res.json({ id: '../../elsewhere' });
    const id = known.get(req.body.externalId);
    if (req.method === 'PUT') return id ? res.json({ id }) : res.status(404).json({ error: 'cannot find member' });
    if (id) return res.status(409).json({ error: 'already enrolled' });
    known.set(req.body.externalId, `PASSKITid${known.size + 1}00`);
    return res.json({ id: known.get(req.body.externalId) });
  });
  const passkitServer = await listen(fake);

  Object.assign(process.env, {
    PASSKIT_API_TOKEN: 'Bearer pretend-token', PASSKIT_PROGRAM_ID: 'PROG', PASSKIT_TIER_ID: 'tier',
    PASSKIT_OFFICE: 'Club@Example.com', PASSKIT_TEST_MEMBERS: '7, 9', PASSKIT_API_URL: at(passkitServer),
    PASSKIT_PAGE_URL: 'https://pages.example/',
  });
  const K = require('../src/wallet_passkit');
  const { appleWalletRoutes } = require('../src/wallet_apple_service');
  const push = require('../src/wallet_apple_push');

  const subjects = {
    7: { id: 7, name: 'Test Card', phone: '07700900123', card_number: '999800007', member_no: '00007', scheme: 'Social Member', tier: 'Gold', points: '105.50000', membership_until: '2027-08-31', history: [{ at: 1 }] },
    8: { id: 8, name: 'Not Listed', card_number: '999800008', points: 1 },
    9: { id: 9, name: 'No Card Number', card_number: '', points: 1 },
  };
  const core = {
    readBrand: async () => ({}), shortLink: () => '',
    readProgramBrand: async () => ({ issuer_name: 'Pontardawe RFC', apple_enabled: 1 }),
    loadSubject: async (office, kind, id) => subjects[id] || null,
  };
  const pool = { query: async () => [[]], execute: async () => [[]] };
  const app = express();
  app.use(appleWalletRoutes({ pool, secret: 's', core }));
  const server = await listen(app);
  const open = async (sub, { ua = SAFARI, more = '', kind = 'loyalty', office = OFFICE } = {}) => {
    calls = [];
    const token = jwt.sign({ scope: 'wallet', office, kind, sub: String(sub) }, 's');
    const res = await fetch(`${at(server)}/wallet/c/${token}?apple=1${more}`, { redirect: 'manual', headers: { 'User-Agent': ua } });
    return { status: res.status, to: res.headers.get('location') };
  };
  // No signing certificates here, so our own card ends in the page that says
  // it could not be issued (502): what matters is that it was tried.
  const ownCard = (r) => { assert.strictEqual(r.status, 502); assert.strictEqual(r.to, null); };

  // ---- The button ------------------------------------------------------------
  await check('a listed member goes to the PassKit page', async () => {
    const r = await open(7);
    assert.strictEqual(r.status, 302);
    assert.strictEqual(r.to, 'https://pages.example/PASSKITid100');
    assert.deepStrictEqual(calls.map((c) => c.method), ['PUT', 'POST'], 'looked for, then made');
    assert.strictEqual(calls[1].auth, 'Bearer pretend-token');
  });
  await check('PassKit is told only what the card shows', () => {
    assert.deepStrictEqual(calls[1].body, {
      programId: 'PROG', tierId: 'tier', externalId: '999800007', person: { displayName: 'Test Card' }, points: 105,
      metaData: { cardTitle: 'SOCIAL MEMBER · GOLD', until: '31 Aug 2027', memberNo: 'PR · 00007' },
    });
  });
  await check('the second time the same card is brought up to date', async () => {
    assert.strictEqual((await open(7)).to, 'https://pages.example/PASSKITid100');
    assert.deepStrictEqual(calls.map((c) => c.method), ['PUT']);
    assert.strictEqual(calls[0].body.operation, 'OPERATION_PUT');
  });
  for (const [name, sub, how] of [
    ['a member who is not listed', 8, {}],
    ['the standard card asked for', 7, { more: '&card=standard' }],
    ["the club's app, which cannot use a page", 7, { ua: APP }],
    ['an iPhone before iOS 17', 7, { ua: SAFARI.replace('26_5_2', '16_7') }],
    ['an iPad', 7, { ua: 'Mozilla/5.0 (iPad; CPU OS 18_5 like Mac OS X)' }],
    ['another venue with the same member number', 7, { office: 'other@example.com' }],
    ['another kind of card', 7, { kind: 'customer' }],
    ['a member without a card number', 9, {}],
  ]) {
    await check(`our own card for ${name}`, async () => { ownCard(await open(sub, how)); assert.strictEqual(calls.length, 0, 'PassKit was told'); });
  }

  // ---- When PassKit is not well ----------------------------------------------
  const said = [];
  const warn = console.warn;
  console.warn = (...a) => said.push(a.join(' '));
  mode = 'down';
  await check('our own card when PassKit is down', async () => ownCard(await open(7)));
  mode = 'odd';
  await check('our own card for an id that is no id', async () => ownCard(await open(7)));
  mode = 'slow';
  await check('our own card when PassKit does not answer', async () => {
    const started = Date.now();
    ownCard(await open(7));
    assert.ok(Date.now() - started < 9000, 'waited too long');
  });
  console.warn = warn;
  mode = 'ok';
  await check('nothing private in the log', () => {
    assert.strictEqual(said.filter((s) => s.includes('PassKit')).length, 3);
    assert.ok(!/Test Card|9998|pretend-token|07700/.test(said.join('\n')), said.join('\n'));
  });

  // ---- Points change at the till -----------------------------------------------
  const until = async (fn) => { for (let i = 0; i < 100 && !fn(); i++) await new Promise((r) => setTimeout(r, 10)); };
  await check('a sale moves the points on the PassKit card, down to 0 too', async () => {
    calls = [];
    subjects[7].points = '0.00000';
    for (const kind of ['loyalty', 'customer']) {
      await push.notifyPassChanged({ pool, office: OFFICE, kind, subjectId: 7, config: { pushEnabled: false } });
    }
    await until(() => calls.length);
    await new Promise((r) => setTimeout(r, 50));
    assert.strictEqual(calls.length, 1);
    assert.strictEqual(calls[0].method, 'PUT');
    assert.strictEqual(calls[0].body.points, 0);
    assert.strictEqual(calls[0].body.operation, 'OPERATION_PUT');
  });
  await check('nothing is made for a member who never added one, or is not listed', async () => {
    calls = [];
    known.clear();
    assert.deepStrictEqual(await K.memberChanged({ office: OFFICE, kind: 'loyalty', subjectId: 7 }), { skipped: true });
    assert.deepStrictEqual(calls.map((c) => c.method), ['PUT']);
    assert.deepStrictEqual(await K.memberChanged({ office: OFFICE, kind: 'loyalty', subjectId: 8 }), { skipped: true });
    assert.strictEqual(calls.length, 1);
  });
  await check('a frozen or open-ended membership', () => {
    const c = K.readConfig();
    assert.strictEqual(K.memberFor(c, {}, { membership_until: '2027-08-31', membership_frozen: true }).metaData.until, 'Frozen, to 31 Aug 2027');
    assert.deepStrictEqual(K.memberFor(c, {}, {}).metaData, { cardTitle: 'MEMBER', until: '–', memberNo: '–' });
  });
  await check('off unless every setting is there', () => {
    const env = { PASSKIT_API_TOKEN: 't', PASSKIT_PROGRAM_ID: 'p', PASSKIT_TIER_ID: 't', PASSKIT_OFFICE: 'o', PASSKIT_TEST_MEMBERS: '1' };
    assert.strictEqual(K.readConfig(env).on, true);
    for (const k of Object.keys(env)) assert.strictEqual(K.readConfig({ ...env, [k]: ' ' }).on, false, k);
    assert.strictEqual(K.readConfig({}).on, false);
  });

  server.close(); passkitServer.close(); passkitServer.closeAllConnections();
  console.log(`wallet-passkit: ${checks} checks passed`);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
