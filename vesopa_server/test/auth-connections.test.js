/**
 * What the back office tells auth.vesopa.com about a venue's Xero
 * (src/auth_connections.js, called by src/xero.js). No database or network:
 * both are stood in for.
 *   - the venue, its Xero organisation, its state, and who may see it: never
 *     a token, never another venue's people;
 *   - told when it is disconnected or expires, and all of them after a start;
 *   - auth down, slow or not set up: Xero carries on and nothing is thrown.
 *
 *   node test/auth-connections.test.js
 */
'use strict';

process.env.EXPRESS_SECRET_KEY = 'test-sealing-key';
process.env.XERO_CLIENT_ID = 'TESTCLIENT';
delete process.env.BACKOFFICE_URL;
delete process.env.XERO_REDIRECT_URI;
process.env.VESOPA_AUTH_ISSUER = 'https://auth.test';
process.env.VESOPA_AUTH_BACKOFFICE_CLIENT_ID = 'bo-client';
process.env.VESOPA_AUTH_BACKOFFICE_CLIENT_SECRET = 'bo-secret';

const assert = require('assert');
const { createXero } = require('../src/xero');
const { seal } = require('../src/express_kiosk');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const later = () => new Date(Date.now() + 3600e3);

function venue(office, more = {}) {
  return { office, tenant_id: `T-${office}`, tenant_name: `${office} Ltd`, status: 'connected', access_enc: seal('ACCESS'), refresh_enc: seal('REFRESH'), access_until: later(), connected_by: null, tenants: '[]', ...more };
}

function world() {
  const conns = new Map([venue('one@x.test', { connected_by: 'helper@vesopa.test' }), venue('two@x.test', { status: 'expired' }), venue('three@x.test', { status: 'disconnected', refresh_enc: null })].map((c) => [c.office, c]));
  const offices = [{ id: 1, name: 'One Bar', contact_email: 'one@x.test' }, { id: 2, name: 'Two Cafe', contact_email: 'two@x.test' }];
  const manage = JSON.stringify(['accounting.xero', 'accounting.xero.connect']);
  const users = [
    { id: 1, email: 'owner@one.test', office_id: 1, approved: 'Y' },
    { email: 'books@one.test', office_id: 1, approved: 'Y', role_id: 5, permissions: manage },
    { email: 'waiter@one.test', office_id: 1, approved: 'Y', role_id: 6, permissions: JSON.stringify(['dashboard.view', 'accounting.xero']) },
    { email: 'left@one.test', office_id: 1, approved: 'N' },
    { email: 'owner@two.test', office_id: 2, approved: 'Y' },
    { email: 'helper@vesopa.test', office_id: 9, approved: 'Y' },
    { id: 7, email: 'both@one.test', office_id: 9, approved: 'Y', role_id: 5, permissions: manage },
    { id: 8, email: 'waiter-of-both@one.test', office_id: 9, approved: 'Y', role_id: 6, permissions: JSON.stringify(['dashboard.view']) },
  ];
  const sites = []; // bo_user_sites: another site a login may open
  const pool = { async query(sql, a = []) {
    const s = sql.replace(/\s+/g, ' ').trim();
    if (/^(CREATE|ALTER) TABLE/.test(s)) return [[]];
    if (/^SELECT office FROM epos_xero_connections$/.test(s)) return [[...conns.values()].map((c) => ({ office: c.office }))];
    if (/^SELECT \* FROM epos_xero_connections WHERE office/.test(s)) return [[conns.get(a[0])].filter(Boolean)];
    if (/^UPDATE epos_xero_connections SET status = 'disconnected'/.test(s)) { Object.assign(conns.get(a[0]), { status: 'disconnected', refresh_enc: null }); return [{}]; }
    if (/^UPDATE epos_xero_connections SET status = 'expired'/.test(s)) { Object.assign(conns.get(a[1]), { status: 'expired' }); return [{}]; }
    if (/^SELECT id, name FROM offices WHERE contact_email = \?/.test(s)) return [offices.filter((o) => o.contact_email === a[0])];
    if (/^SELECT user_id FROM bo_user_sites WHERE office_id = \?$/.test(s)) {
      if (sites.missing) throw Object.assign(new Error('no such table'), { code: 'ER_NO_SUCH_TABLE' });
      return [sites.filter((l) => l.office_id === a[0])];
    }
    if (/FROM backoffice_users u LEFT JOIN bo_user_roles r/.test(s)) return [users.filter((u) => u.approved === 'Y' && (/u\.office_id = \?/.test(s) ? u.office_id === a[0] || a[1].includes(u.id) : u.email === a[0]))];
    if (/^SELECT email FROM backoffice_users WHERE email = \? AND approved = 'Y'/.test(s)) return [users.filter((u) => u.email === a[0] && u.approved === 'Y')];
    throw new Error(`unexpected SQL: ${s}`);
  } };
  return { conns, users, sites, pool };
}

function auth() {
  const calls = [];
  const state = { answer: async () => ({ ok: true, status: 200 }) };
  return { calls, state, fetch: async (url, init) => { calls.push({ url, init, entry: JSON.parse(init.body).connections[0] }); return state.answer(init); } };
}

(async () => {
  console.log('auth connections');
  const warned = [];
  const log = { warn: (...m) => warned.push(m.join(' ')) };
  const xeroApi = { state: { revoked: false } };
  const client = { ...require('../src/xero_client'), api: async () => {
    if (xeroApi.state.revoked) throw Object.assign(new Error('AuthenticationUnsuccessful'), { status: 403 });
    return {};
  } };

  // ---- all of them, as after a start ----
  const w = world();
  const a = auth();
  let svc = createXero({ pool: w.pool, client, authFetch: a.fetch, log });
  await svc.onAuth.tellAll();
  await svc.onAuth.settled();
  assert.deepStrictEqual(a.calls.map((c) => c.url), Array(3).fill('https://auth.test/api/app/venue-connections'));
  assert.strictEqual(a.calls[0].init.headers.Authorization, `Basic ${Buffer.from('bo-client:bo-secret').toString('base64')}`);
  assert.deepStrictEqual(a.calls[0].entry, {
    service: 'xero', venue_email: 'one@x.test', venue_name: 'One Bar', account_name: 'one@x.test Ltd', state: 'connected',
    manage_url: 'https://backoffice.vesopaepos.com/accounting', people: ['owner@one.test', 'books@one.test', 'helper@vesopa.test'],
  });
  ok('a connected venue: its organisation, and only those who may manage it or connected it');
  assert.deepStrictEqual([a.calls[1].entry.state, a.calls[1].entry.people], ['reconnect', ['owner@two.test']]);
  assert.deepStrictEqual(a.calls[2].entry, { service: 'xero', venue_email: 'three@x.test', state: 'none' });
  ok('one that expired needs connecting again; one that was disconnected is taken away');
  assert.ok(!/ACCESS|REFRESH|enc|T-one/.test(a.calls.map((c) => c.init.body).join()));
  ok('no token, and no id of theirs at Xero, is ever sent');

  w.users.find((u) => u.email === 'helper@vesopa.test').approved = 'N';
  a.calls.length = 0;
  svc.onAuth.tell('one@x.test');
  await svc.onAuth.settled();
  assert.ok(!a.calls[0].entry.people.includes('helper@vesopa.test'));
  ok('whoever connected it stops seeing it when their login is closed');

  // ---- somebody with more than one site ----
  const peopleOfTwo = async () => {
    a.calls.length = 0;
    svc.onAuth.tell('two@x.test');
    await svc.onAuth.settled();
    return a.calls[0].entry.people;
  };
  w.sites.push({ user_id: 1, office_id: 2 }, { user_id: 7, office_id: 2 }, { user_id: 8, office_id: 2 });
  assert.deepStrictEqual(await peopleOfTwo(), ['owner@one.test', 'owner@two.test', 'both@one.test']);
  w.sites.length = 0;
  assert.deepStrictEqual(await peopleOfTwo(), ['owner@two.test']);
  w.sites.missing = true;
  assert.deepStrictEqual(await peopleOfTwo(), ['owner@two.test']);
  ok('a login linked to a second site sees that one too, if it may manage Xero, until the link is taken away');

  // ---- told as it happens ----
  a.calls.length = 0;
  xeroApi.state.revoked = true;
  await assert.rejects(svc.call('one@x.test', { path: '/x' }), /no longer connected/);
  await svc.onAuth.settled();
  assert.deepStrictEqual(a.calls.map((c) => c.entry.state), ['reconnect']);
  xeroApi.state.revoked = false;
  a.calls.length = 0;
  await svc.disconnect('one@x.test');
  await svc.onAuth.settled();
  assert.deepStrictEqual(a.calls.map((c) => [c.entry.venue_email, c.entry.state]), [['one@x.test', 'none']]);
  ok('told when Xero refuses us, and when the venue disconnects');

  // ---- auth is not there ----
  const w2 = world();
  const b = auth();
  svc = createXero({ pool: w2.pool, client, authFetch: b.fetch, log });
  b.state.answer = () => new Promise(() => {}); // never answers
  const t0 = Date.now();
  await svc.disconnect('one@x.test');
  assert.ok(Date.now() - t0 < 500 && w2.conns.get('one@x.test').status === 'disconnected');
  ok('auth not answering: disconnecting does not wait for it');

  const c = auth();
  warned.length = 0;
  svc = createXero({ pool: world().pool, client, authFetch: c.fetch, log });
  c.state.answer = async () => { throw new Error('connect ECONNREFUSED'); };
  await svc.onAuth.tellAll();
  await svc.onAuth.settled();
  c.state.answer = async () => ({ ok: false, status: 503, json: async () => JSON.parse('<html>') });
  await svc.onAuth.tellAll();
  await svc.onAuth.settled();
  assert.strictEqual(c.calls.length, 6);
  assert.strictEqual(warned.length, 1, 'said once, not every time');
  c.state.answer = async () => ({ ok: true, status: 200 });
  await svc.disconnect('one@x.test');
  await svc.onAuth.settled();
  assert.strictEqual(c.calls.at(-1).entry.state, 'none');
  ok('auth down: tried again next time, one line in the log, and Xero works');

  warned.length = 0;
  c.state.answer = async () => ({ ok: false, status: 400, json: async () => ({ error_description: 'connections[0]: venue_email is not an email address.' }) });
  svc.onAuth.tell('two@x.test');
  await svc.onAuth.settled();
  c.state.answer = async () => ({ ok: true, status: 200 });
  svc.onAuth.tell('two@x.test'); // works again, so the next failure is said
  await svc.onAuth.settled();
  c.state.answer = async () => ({ ok: false, status: 502, json: async () => JSON.parse('<html>') });
  svc.onAuth.tell('two@x.test');
  await svc.onAuth.settled();
  assert.deepStrictEqual(warned, [
    '[auth-connections] xero: auth.vesopa.com answered 400: connections[0]: venue_email is not an email address.',
    '[auth-connections] xero: auth.vesopa.com answered 502',
  ]);
  ok('refused: the log says why, and never whose');

  const broken = createXero({ pool: { query: async () => { throw new Error('no database'); } }, client, authFetch: c.fetch, log });
  await broken.onAuth.tellAll();
  ok('a database that is not there does not throw either');

  // ---- nowhere to send ----
  for (const [why, env] of [
    ['no client for auth', { VESOPA_AUTH_BACKOFFICE_CLIENT_SECRET: '' }],
    ['a staging server', { BACKOFFICE_URL: 'https://staging.backoffice.vesopaepos.com' }],
    ['a staging server, by its Xero address', { XERO_REDIRECT_URI: 'https://staging.backoffice.vesopaepos.com/xero/oauth/callback' }],
  ]) {
    const kept = Object.fromEntries(Object.keys(env).map((k) => [k, process.env[k]]));
    Object.assign(process.env, env);
    const d = auth();
    const quiet = createXero({ pool: world().pool, client, authFetch: d.fetch, log });
    await quiet.onAuth.tellAll();
    await quiet.disconnect('one@x.test');
    await quiet.onAuth.settled();
    for (const [k, v] of Object.entries(kept)) if (v === undefined) delete process.env[k]; else process.env[k] = v;
    assert.strictEqual(d.calls.length, 0, why);
  }
  ok('nothing is sent with no client for auth, or from staging');

  console.log(`\n${passed} checks passed`);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
