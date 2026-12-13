/**
 * A venue that registers itself gets its Vesopa apps (src/venue_provision.js,
 * owner 2026-12-12). No database or network: both are stood in for.
 *
 *   node test/venue-provision.test.js
 */
'use strict';

const assert = require('assert');
const http = require('http');
const express = require('express');
const { venueProvision, grantVenueApps } = require('../src/venue_provision');

let passed = 0;
function ok(cond, name) { assert.ok(cond, name); passed += 1; console.log('  ok  ', name); }

function fakePool() {
  const offices = [];
  const users = [];
  const subs = [];
  const q = async (sql, p = []) => {
    const s = sql.replace(/\s+/g, ' ').trim();
    if (/^SELECT id, office_id FROM backoffice_users WHERE email = \?/.test(s)) return [[users.find((u) => u.email === p[0])].filter(Boolean), []];
    if (/^SELECT id FROM offices WHERE contact_email = \?/.test(s)) return [[offices.find((o) => o.contact_email === p[0])].filter(Boolean), []];
    if (/^INSERT INTO offices/.test(s)) { const o = { id: 100 + offices.filter((x) => x.id >= 100).length, name: p[0], contact_email: p[1], plan: p[2], status: 'active' }; offices.push(o); return [{ insertId: o.id }, []]; }
    if (/^INSERT INTO backoffice_users/.test(s)) { users.push({ id: users.length + 1, email: p[0], password: p[1], name: p[2], company: p[3], office_id: p[4] }); return [{ insertId: users.length }, []]; }
    if (/^UPDATE web_subscriptions SET venue_id = \? WHERE id = \? AND venue_id IS NULL/.test(s)) {
      const sub = subs.find((x) => x.id === p[1] && !x.venue_id); if (sub) sub.venue_id = p[0]; return [{ affectedRows: sub ? 1 : 0 }, []];
    }
    if (/^SELECT \* FROM web_subscriptions WHERE venue_id IS NULL AND status IN/.test(s)) return [subs.filter((x) => !x.venue_id && p.includes(x.status)), []];
    if (/^SELECT \* FROM web_subscriptions WHERE public_id = \?/.test(s)) return [[subs.find((x) => x.public_id === p[0])].filter(Boolean), []];
    throw new Error('unexpected SQL: ' + s);
  };
  const conn = { query: q, execute: q, beginTransaction: async () => {}, commit: async () => {}, rollback: async () => {}, release: () => {} };
  return { offices, users, subs, query: q, execute: q, getConnection: async () => conn };
}

(async () => {
  console.log('venue provision');
  const env = { VESOPA_AUTH_ISSUER: 'https://auth.test', VESOPA_AUTH_BACKOFFICE_CLIENT_ID: 'bo-client', VESOPA_AUTH_BACKOFFICE_CLIENT_SECRET: 'bo-secret' };
  const calls = [];
  let answer = { status: 200, body: { person: { email: 'x' } } };
  const fetchImpl = async (url, init) => { calls.push({ url, init }); return { ok: answer.status < 300, status: answer.status, text: async () => JSON.stringify(answer.body) }; };

  // ---- grantVenueApps ----
  let g = await grantVenueApps('Owner@Example.com', { fetchImpl, env });
  const c0 = calls[0];
  ok(g.ok && c0.url === 'https://auth.test/api/app/venue-access', 'grant calls auth.vesopa.com venue-access');
  ok(JSON.parse(c0.init.body).action === 'grant' && JSON.parse(c0.init.body).email === 'owner@example.com', 'action grant, address in lower case');
  ok(c0.init.headers.Authorization === `Basic ${Buffer.from('bo-client:bo-secret').toString('base64')}`, "the back office's own client credentials");
  g = await grantVenueApps('x@y.z', { fetchImpl, env: {} });
  ok(!g.ok && /no auth/.test(g.message) && calls.length === 1, 'no client credentials: nothing sent, a reason given');
  answer = { status: 403, body: { detail: 'This application may not manage venue access.' } };
  g = await grantVenueApps('x@y.z', { fetchImpl, env });
  ok(!g.ok && g.status === 403 && /may not manage/.test(g.message), "auth's refusal is reported, not thrown");
  answer = { status: 200, body: {} };

  // ---- provisionSubscription ----
  const pool = fakePool();
  pool.subs.push(
    { id: 16, public_id: '41b6f30a2d304b8d7cfbc250', venue_name: 'Comfort Lane', contact_name: null, email: 'souvik@example.com', plan_slug: 'enterprise', status: 'trial', venue_id: null },
    { id: 15, public_id: 'd87a04c681ffe8914b4c7855', venue_name: 'Comfort Lane', email: 'souvik@example.com', plan_slug: 'starter', status: 'ended', venue_id: null },
    { id: 20, public_id: 'aaaabbbbccccddddeeeeffff', venue_name: 'Has One', email: 'has@example.com', plan_slug: 'starter', status: 'active', venue_id: null },
  );
  pool.offices.push({ id: 7, name: 'Has One Ltd', contact_email: 'has@example.com' });
  pool.users.push({ id: 1, email: 'has@example.com', office_id: 7 });
  const vp = venueProvision({ pool, fetchImpl, env });

  calls.length = 0;
  let r = await vp.provisionSubscription(pool.subs[0]);
  ok(r.created && r.venueId === 100 && pool.offices.find((o) => o.id === 100).name === 'Comfort Lane', 'a new venue, named as on the website');
  ok(pool.offices.find((o) => o.id === 100).plan === 'enterprise', 'with its plan');
  const u = pool.users.find((x) => x.email === 'souvik@example.com');
  ok(u && u.office_id === 100 && /^\$2[aby]\$/.test(u.password), 'its owner, with an unusable password (they sign in with Vesopa)');
  ok(pool.subs[0].venue_id === 100, 'the subscription is linked to it');
  ok(r.grant.ok && calls.length === 1 && JSON.parse(calls[0].init.body).email === 'souvik@example.com', 'the Vesopa apps are granted');

  r = await vp.provisionSubscription(pool.subs[0]);
  ok(!r.created && r.venueId === 100 && pool.offices.length === 2 && pool.users.length === 2, 'again: nothing new made (the grant is repeated, harmlessly)');

  r = await vp.provisionSubscription(pool.subs[1]);
  ok(r.skipped === 'not live' && !pool.subs[1].venue_id, 'an ended subscription is left alone');

  r = await vp.provisionSubscription(pool.subs[2]);
  ok(!r.created && r.venueId === 7 && pool.subs[2].venue_id === 7 && pool.users.length === 2, 'an email that already has a venue: that venue is linked');

  // ---- catchUp ----
  pool.subs.push({ id: 30, public_id: '0123456789abcdef01234567', venue_name: 'Late', email: 'late@example.com', plan_slug: 'pro', status: 'past_due', venue_id: null });
  ok((await vp.catchUp()) === 1 && pool.subs[3].venue_id, 'catch-up provisions the live ones still without a venue');
  ok((await vp.catchUp()) === 0, 'and then there is nothing to do');

  // ---- the endpoint ----
  pool.subs.push({ id: 40, public_id: 'ffffeeeeddddccccbbbbaaaa', venue_name: 'Web Cafe', email: 'web@example.com', plan_slug: 'starter', status: 'trial', venue_id: null });
  const app = express();
  app.use(vp);
  const server = await new Promise((res) => { const s = http.createServer(app).listen(0, '127.0.0.1', () => res(s)); });
  const base = `http://127.0.0.1:${server.address().port}`;
  const post = (id) => fetch(`${base}/api/web-subscriptions/${id}/provision`, { method: 'POST' }).then(async (x) => ({ status: x.status, body: await x.json() }));
  try {
    let res = await post('ffffeeeeddddccccbbbbaaaa');
    ok(res.status === 200 && res.body.venue_id && res.body.apps === true, 'the website\'s call provisions its subscription');
    ok((await post('not-an-id')).status === 404 && (await post('0000000000000000ffffffff')).status === 404, 'unknown ids: 404');
    ok((await post('d87a04c681ffe8914b4c7855')).status === 409, 'a subscription that is not live: 409');
  } finally {
    server.close();
  }

  console.log(`venue-provision: ${passed} checks passed`);
})().catch((e) => { console.error(e); process.exit(1); });
