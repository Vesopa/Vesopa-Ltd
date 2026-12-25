/**
 * Notifications for the venue's people (src/bo_push.js), without a push service:
 *   - a device signs up, with its choice of kinds, for its own venue;
 *   - only people whose role has the kind's key get it (admins and people with
 *     no role get all); a "gone" subscription is switched off;
 *   - refunds, small voids rolled up, orders once each, a till gone quiet told
 *     once per quiet spell, the day's total once a day;
 *   - short forms: "M. Islam", "Till 1".
 */
process.env.VAPID_PUBLIC_KEY = process.env.VAPID_PUBLIC_KEY || 'BPub_test_key';
process.env.VAPID_PRIVATE_KEY = process.env.VAPID_PRIVATE_KEY || 'priv_test_key';

const assert = require('assert');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');
const bo = require('../src/bo_push');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** A pool that keeps subscriptions, roles, devices, orders and the daily marks in memory. */
function fakePool() {
  const db = { subs: [], roles: { 7: ['dashboard.view'], 8: ['reports.voids', 'programming.devices', 'dashboard.view', 'reports.sales'] }, devices: [], daily: new Set(), sales: { today: 3, gross: 128450, before: 114690 } };
  let nextId = 1;
  const pool = {
    db,
    async query(sql, args = []) {
      if (/CREATE TABLE|ALTER TABLE/.test(sql)) return [[]];
      if (/FROM offices/.test(sql)) return [[{ contact_email: 'venue@x.test' }]];
      if (/FROM bo_push_subscriptions WHERE office = \? AND disabled_at IS NULL/.test(sql)) return [db.subs.filter((s) => s.office === args[0] && !s.disabled_at)];
      if (/SELECT prefs FROM bo_push_subscriptions/.test(sql)) { const s = db.subs.find((x) => x.endpoint_hash === args[0] && !x.disabled_at); return [[s ? { prefs: s.prefs } : undefined]]; }
      if (/SELECT \* FROM bo_push_subscriptions WHERE endpoint_hash/.test(sql)) return [[db.subs.find((x) => x.endpoint_hash === args[0] && !x.disabled_at)]];
      if (/SELECT DISTINCT office FROM bo_push_subscriptions/.test(sql)) return [[...new Set(db.subs.filter((s) => !s.disabled_at).map((s) => s.office))].map((office) => ({ office }))];
      if (/SELECT DISTINCT office FROM bo_push_devices/.test(sql)) return [[]];
      if (/FROM backoffice_users u JOIN bo_user_roles/.test(sql)) { const p = db.roles[args[0]]; return [[p ? { permissions: JSON.stringify(p) } : undefined]]; }
      if (/UPDATE bo_push_subscriptions SET last_ok_at/.test(sql)) return [{}];
      if (/UPDATE bo_push_subscriptions SET disabled_at = NOW\(\) WHERE id/.test(sql)) { db.subs.find((s) => s.id === args[0]).disabled_at = 'now'; return [{}]; }
      if (/UPDATE bo_push_subscriptions SET fail_count/.test(sql)) return [{}];
      if (/FROM bo_devices/.test(sql)) return [db.devices];
      if (/INSERT IGNORE INTO bo_push_daily/.test(sql)) { const k = args.join('|'); const had = db.daily.has(k); db.daily.add(k); return [{ affectedRows: had ? 0 : 1 }]; }
      if (/closed_at >= CURDATE\(\)\`?$|closed_at >= CURDATE\(\)/.test(sql) && /COUNT/.test(sql)) return [[{ sales: db.sales.today, gross: db.sales.gross }]];
      if (/INTERVAL 7 DAY/.test(sql)) return [[{ gross: db.sales.before }]];
      throw new Error(`unexpected query: ${sql}`);
    },
    async execute(sql, args) {
      if (/INSERT INTO bo_push_subscriptions/.test(sql)) {
        const [office, user_id, role, endpoint, endpoint_hash, p256dh, auth_secret, prefs] = args;
        const had = db.subs.find((s) => s.endpoint_hash === endpoint_hash);
        if (had) Object.assign(had, { office, user_id, role, p256dh, auth_secret, prefs, disabled_at: null });
        else db.subs.push({ id: nextId++, office, user_id, role, endpoint, endpoint_hash, p256dh, auth_secret, prefs, disabled_at: null });
        return [{ affectedRows: 1 }];
      }
      if (/UPDATE bo_push_subscriptions SET prefs/.test(sql)) {
        const s = db.subs.find((x) => x.endpoint_hash === args[1] && x.office === args[2]);
        if (s) s.prefs = args[0];
        return [{ affectedRows: s ? 1 : 0 }];
      }
      if (/UPDATE bo_push_subscriptions SET disabled_at = NOW\(\) WHERE endpoint_hash/.test(sql)) {
        const s = db.subs.find((x) => x.endpoint_hash === args[0]); if (s) s.disabled_at = 'now'; return [{}];
      }
      throw new Error(`unexpected execute: ${sql}`);
    },
  };
  return pool;
}

async function main() {
  console.log('Back office notifications\n');
  const pool = fakePool();
  const sent = [];
  const send = async (sub, payload) => { sent.push({ to: sub.endpoint, ...payload }); return sub.endpoint.includes('gone') ? 'gone' : 'ok'; };

  const web = express();
  web.use(express.json());
  web.use('/api', bo.boPushRoutes({ pool, secret: 's', send }));
  const srv = await new Promise((r) => { const s = web.listen(0, '127.0.0.1', () => r(s)); });
  const call = (method, p, token, body) => new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port: srv.address().port, method, path: `/api${p}`, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) } },
      (res) => { let d = ''; res.on('data', (c) => (d += c)); res.on('end', () => resolve({ code: res.statusCode, json: d ? JSON.parse(d) : null })); });
    req.on('error', reject);
    req.end(body ? JSON.stringify(body) : undefined);
  });
  const staff = jwt.sign({ sub: 7, email: 's@x.test', role: 'office', officeId: 9 }, 's');
  const manager = jwt.sign({ sub: 8, email: 'm@x.test', role: 'office', officeId: 9 }, 's');
  const sub = (endpoint) => ({ endpoint, keys: { p256dh: 'p', auth: 'a' } });

  assert.strictEqual((await call('GET', '/push/config')).code, 200, 'public: only the public key');
  assert.deepStrictEqual((await call('GET', '/push/config', manager)).json.ready, true);
  assert.strictEqual((await call('POST', '/push/subscribe', manager, { subscription: sub('https://evil.example/push') })).code, 400);
  assert.strictEqual((await call('POST', '/push/subscribe', manager, { subscription: sub('https://fcm.googleapis.com/fcm/send/manager') })).code, 201);
  assert.strictEqual((await call('POST', '/push/subscribe', staff, { subscription: sub('https://fcm.googleapis.com/fcm/send/staff'), prefs: { daily: false } })).code, 201);
  assert.strictEqual(pool.db.subs.length, 2);
  assert.ok(pool.db.subs.every((s) => s.office === 'venue@x.test'));
  const prefs = await call('GET', `/push/prefs?endpoint=${encodeURIComponent('https://fcm.googleapis.com/fcm/send/staff')}`, staff);
  assert.deepStrictEqual(prefs.json, { subscribed: true, prefs: { sales: true, refunds: true, offline: true, orders: true, daily: false } });
  ok('a device signs up for its own venue, with its choice of kinds; other push services are refused');

  await bo.refundTaken(pool, { id: 'e1', office: 'venue@x.test', amount_minor: 450, terminal: '1', staff_name: 'Muzahid Islam', reason: 'Item returned' }, { send });
  assert.strictEqual(sent.length, 1, 'only the manager (reports.voids) hears of a refund');
  assert.deepStrictEqual([sent[0].to.endsWith('manager'), sent[0].title, sent[0].body, sent[0].url], [true, 'Refund £4.50', 'Till 1 · M. Islam · Item returned', '/v2/bill-report']);
  ok('a refund reaches only people whose role has Voids & refunds, in short form');

  sent.length = 0;
  await bo.orderPlaced(pool, 'venue@x.test', { id: 41, table: '4', total: 2380, lines: 3 }, { send });
  await bo.orderPlaced(pool, 'venue@x.test', { id: 41, table: '4', total: 2380, lines: 3 }, { send });
  assert.strictEqual(sent.length, 2, 'staff (dashboard.view) and the manager, once each');
  assert.strictEqual(sent[0].title, 'Table 4 · £23.80');
  assert.strictEqual(sent[0].body, '3 items');
  ok('a new order reaches everyone who may see the dashboard, once per order');

  sent.length = 0;
  await bo.voidTaken(pool, { id: 'v1', office: 'venue@x.test', amount_minor: 40, terminal: '2', reason: 'Wrong item' }, { send, windowMs: 60 });
  await bo.voidTaken(pool, { id: 'v2', office: 'venue@x.test', amount_minor: 60, terminal: '2', reason: 'Wrong item' }, { send, windowMs: 60 });
  await bo.voidTaken(pool, { id: 'v3', office: 'venue@x.test', amount_minor: 250, terminal: '2', reason: 'Dropped' }, { send });
  assert.deepStrictEqual(sent.map((m) => m.title), ['Void £2.50']);
  await sleep(120);
  assert.deepStrictEqual(sent.map((m) => m.title), ['Void £2.50', '2 voids £1.00']);
  ok('a void of £1 or more is told at once; small ones roll up into one message');

  sent.length = 0;
  pool.db.devices = [{ office: 'venue@x.test', device_id: 'd1', name: 'Bar till', quiet: 400 }];
  const sweep = bo.startOfflineSweep({ pool, every: 1e9, opts: { send } });
  await sweep.sweep(); await sleep(20);
  await sweep.sweep(); await sleep(20);
  assert.deepStrictEqual(sent.map((m) => m.title), ['Bar till offline · 7 min']);
  pool.db.devices = [{ office: 'venue@x.test', device_id: 'd1', name: 'Bar till', quiet: 20 }];
  await sweep.sweep();
  pool.db.devices = [{ office: 'venue@x.test', device_id: 'd1', name: 'Bar till', quiet: 300 }];
  await sweep.sweep(); await sleep(20);
  assert.strictEqual(sent.length, 2, 'told again after it came back and went quiet again');
  sweep.stop();
  ok('a till gone quiet is told once per quiet spell, to people with Devices');

  sent.length = 0;
  const late = new Date('2026-12-10T23:30:00Z');
  assert.strictEqual(await bo.dailySummary({ pool, at: new Date('2026-12-10T12:00:00Z'), opts: { send } }), 0, 'not before 23:20');
  assert.strictEqual(await bo.dailySummary({ pool, at: late, opts: { send } }), 1);
  assert.strictEqual(await bo.dailySummary({ pool, at: late, opts: { send } }), 0, 'once a day');
  assert.deepStrictEqual(sent.map((m) => [m.title, m.body]), [['Today £1,284.50', '3 sales · ▲12% vs last Thu']]);
  assert.ok(sent[0].to.endsWith('manager'), 'staff switched the daily total off, and their role has no Sales');
  ok('the day\'s takings, once, after 23:20 UK, to those who want it and may see sales');

  sent.length = 0;
  await call('POST', '/push/subscribe', manager, { subscription: sub('https://fcm.googleapis.com/fcm/send/gone-device') });
  await bo.refundTaken(pool, { id: 'e2', office: 'venue@x.test', amount_minor: 100 }, { send });
  assert.ok(pool.db.subs.find((s) => s.endpoint.includes('gone')).disabled_at, 'a gone subscription is switched off');
  await call('PUT', '/push/prefs', manager, { endpoint: 'https://fcm.googleapis.com/fcm/send/manager', prefs: { refunds: false } });
  sent.length = 0;
  await bo.refundTaken(pool, { id: 'e3', office: 'venue@x.test', amount_minor: 100 }, { send });
  assert.strictEqual(sent.length, 0, 'switched off by the person');
  assert.strictEqual((await call('POST', '/push/test', manager, { endpoint: 'https://fcm.googleapis.com/fcm/send/manager' })).json.ok, true);
  const del = await call('POST', '/push/unsubscribe', manager, { endpoint: 'https://fcm.googleapis.com/fcm/send/manager' });
  assert.strictEqual(del.code, 200, JSON.stringify(del.json));
  assert.ok(pool.db.subs.find((s) => s.endpoint.endsWith('manager')).disabled_at);
  ok('a kind switched off stays off; a test reaches the device; turning off stops it; a dead device is dropped');

  assert.strictEqual(bo.shortName('Muzahid Islam'), 'M. Islam');
  assert.strictEqual(bo.shortName('Cerys'), 'Cerys');
  ok('names in short form');

  srv.close();
  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
