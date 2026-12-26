/**
 * Notifications for the venue's people (src/bo_push.js), without a push service:
 *   - a device signs up, with its choice of kinds, for its own venue;
 *   - only people whose role has the kind's key get it (admins and people with
 *     no role get all); a "gone" subscription is switched off;
 *   - refunds, small voids rolled up, orders once each, a till gone quiet told
 *     once per quiet spell and not at closing time, the day's total once a day;
 *   - sales and refunds that waited on a till with no internet: one message;
 *   - an outage of ours or of the push service's switches nobody off, and those it
 *     switched off before are put back once;
 *   - in the venue's language; short forms: "M. Islam", "Till 1".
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
  const db = { subs: [], roles: { 7: ['dashboard.view'], 8: ['reports.voids', 'programming.devices', 'dashboard.view', 'reports.sales'] }, seats: [], closed: new Set(), goesOn: true, weekAgo: false, language: 'en', go: [], failing: [], daily: new Set(), sales: { today: 3, gross: 128450, before: 114690 } };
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
      if (/UPDATE bo_push_subscriptions SET fail_count/.test(sql)) { db.failing.push(sql.replace(/\s+/g, ' ')); return [{}]; }
      if (/FROM bo_till_seats/.test(sql)) return [db.seats.filter((s) => s.quiet < args[0] * 60)];
      if (/FROM bo_devices/.test(sql)) return [db.closed.has(args[1]) ? [{ 1: 1 }] : []];
      if (/FROM epos_go_devices/.test(sql)) return [db.go];
      if (/FROM bo_venue_language/.test(sql)) return [[{ language: db.language }]];
      if (/UPDATE bo_push_subscriptions SET disabled_at = NULL/.test(sql)) { for (const x of db.subs) if (x.disabled_at && x.fail_count >= 9) Object.assign(x, { disabled_at: null, fail_count: 0 }); return [{}]; }
      if (/INSERT IGNORE INTO bo_push_daily/.test(sql)) { const k = args.join('|'); const had = db.daily.has(k); db.daily.add(k); return [{ affectedRows: had ? 0 : 1 }]; }
      if (/SELECT 1 FROM epos_orders/.test(sql)) return [(/INTERVAL 7 DAY/.test(sql) ? db.weekAgo : db.goesOn) ? [{ 1: 1 }] : []];
      if (/SELECT 1 FROM epos_open_bills/.test(sql)) return [[]];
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
  await bo.voidTaken(pool, { id: 'v4', office: 'venue@x.test', amount_minor: 0, given_back_minor: 2000, terminal: '2', reason: 'Payment given back: Wrong amount' }, { send });
  assert.deepStrictEqual(sent.map((m) => m.title), ['Refund £20.00']);
  assert.match(sent[0].body, /Payment given back: Wrong amount/);
  ok('a payment given back on an open bill is told as a refund, not a void of nothing');

  sent.length = 0;
  // Started hours ago and at work: its licence check was a minute ago, or is just late.
  const seat = (quiet, id = 's1') => ({ id, office: 'venue@x.test', device_id: `d-${id}`, device_name: 'Bar till', quiet });
  const sweep = bo.startOfflineSweep({ pool, every: 1e9, settleMs: 0, opts: { send } });
  for (const quiet of [60, 130, 290]) { pool.db.seats = [seat(quiet)]; await sweep.sweep(); }
  await sleep(20);
  assert.strictEqual(sent.length, 0, 'a till that is on is not offline three minutes after it started');
  pool.db.seats = [seat(400)];
  await sweep.sweep(); await sleep(20);
  await sweep.sweep(); await sleep(20);
  assert.deepStrictEqual(sent.map((m) => m.title), ['Bar till offline · 7 min']);
  pool.db.seats = [seat(20)];
  await sweep.sweep();
  pool.db.seats = [seat(360)];
  await sweep.sweep(); await sleep(20);
  assert.strictEqual(sent.length, 2, 'told again after it came back and went quiet again');
  // One that said it was closing, and one switched off long ago.
  pool.db.closed.add('d-s2');
  pool.db.seats = [seat(400, 's2'), seat(3600, 's3')];
  await sweep.sweep(); await sleep(20);
  assert.strictEqual(sent.length, 2);
  // Closing time: the tills go off one after the other, and nothing is sold after them.
  pool.db.goesOn = false;
  pool.db.seats = [seat(320, 's5')];
  await sweep.sweep(); await sleep(20);
  await bo.readerOffline(pool, { office: 'venue@x.test', id: 'VR-1', name: 'Vesopa Reader' }, 5, { send });
  assert.strictEqual(sent.length, 2, 'switched off for the night');
  // The only till stops at seven, and a week ago the venue was selling at half past.
  pool.db.weekAgo = true;
  pool.db.seats = [seat(320, 's6')];
  await sweep.sweep(); await sleep(20);
  assert.strictEqual(sent.length, 3);
  pool.db.goesOn = true;
  sweep.stop();
  // This server has only just started: the tills have not all called yet.
  sent.length = 0;
  const fresh = bo.startOfflineSweep({ pool, every: 1e9, settleMs: 60, opts: { send } });
  pool.db.seats = [seat(400)];
  await fresh.sweep();
  await sleep(80);
  await fresh.sweep(); await sleep(20);
  assert.strictEqual(sent.length, 0, 'nor is one told of twice because this server started again');
  pool.db.seats = [seat(400), seat(301, 's4')];
  await fresh.sweep(); await sleep(20);
  assert.strictEqual(sent.length, 1);
  fresh.stop();
  ok('a till gone quiet is told once per quiet spell, to people with Devices; one at work, closed for the night or not heard yet is not');

  // The internet was down from twelve to three, and sixty sales arrive in a moment.
  sent.length = 0;
  const sale = (id, o = {}) => ({ id, email: 'venue@x.test', total_minor: 854, terminal: '1', payments: [{ method: 'card' }], ...o });
  const ago = (minutes) => new Date(Date.now() - minutes * 60000);
  const gather = { send, earlierMs: 60 };
  await bo.saleTaken(pool, sale('now', { closed_at: ago(1).toISOString(), table_number: 7, clerk_name: 'Muzahid Islam' }), gather);
  await bo.saleTaken(pool, sale('unsaid'), gather);
  assert.deepStrictEqual(sent.map((m) => [m.title, m.body]), [['£8.54 in', 'Card · Till 1 · T7 · M. Islam'], ['£8.54 in', 'Card · Till 1']], 'one just taken is told at once');
  sent.length = 0;
  for (let i = 0; i < 60; i++) await bo.saleTaken(pool, sale(`old-${i}`, { closed_at: ago(180 - i).toISOString(), terminal: i % 2 ? '1' : 'Bar' }), gather);
  for (let i = 0; i < 2; i++) await bo.refundTaken(pool, { id: `r-${i}`, office: 'venue@x.test', amount_minor: -450, at: ago(90).toISOString() }, gather);
  assert.strictEqual(sent.length, 0);
  await sleep(120);
  assert.deepStrictEqual(sent.map((m) => [m.title, m.body]).sort(), [['2 earlier refunds · £9.00', ''], ['60 earlier sales · £512.40', 'Bar · Till 1']]);
  // One alone is told as itself. A Windows till writes its own time and no zone.
  sent.length = 0;
  const uk = (d) => d.toLocaleString('sv-SE', { timeZone: 'Europe/London' }).replace(' ', 'T');
  await bo.saleTaken(pool, sale('one', { closed_at: `${uk(ago(30))}.000` }), gather);
  await bo.saleTaken(pool, sale('two', { closed_at: `${uk(ago(2))}.000` }), gather);
  assert.strictEqual(sent.length, 1);
  await sleep(120);
  assert.deepStrictEqual(sent.map((m) => m.tag), ['sale-two', 'sale-one']);
  ok('sales and refunds that waited for the internet are one message, a minute later; one just taken is told at once');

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

  // Firebase, or the push service, or our internet is down: nobody is counted out for it.
  pool.db.subs.length = 0;
  await call('POST', '/push/subscribe', manager, { subscription: sub('https://fcm.googleapis.com/fcm/send/manager') });
  for (const result of ['later', 'unsure']) for (let i = 0; i < 20; i++) await bo.refundTaken(pool, { id: `d-${result}-${i}`, office: 'venue@x.test', amount_minor: 100 }, { send: async () => result });
  assert.strictEqual(pool.db.failing.length, 0, 'twenty faults that are not the device\'s');
  await bo.refundTaken(pool, { id: 'd', office: 'venue@x.test', amount_minor: 100 }, { send: async () => 'failed' });
  assert.match(pool.db.failing[0], /disabled_at = IF\(fail_count >= 9 AND COALESCE\(last_ok_at, created_at\) < NOW\(\) - INTERVAL 7 DAY, NOW\(\), disabled_at\)/, 'a refusal is counted, and counts after a week');
  // Those the old rule switched off: back once, and not one that was turned off by its person.
  const [one] = pool.db.subs;
  const back = async () => {
    delete require.cache[require.resolve('../src/bo_push')];
    await require('../src/bo_push').notifyVenue(pool, 'venue@x.test', 'refunds', { title: 'x' }, { send: async () => 'ok' });
    return one.disabled_at;
  };
  pool.db.daily.clear();
  Object.assign(one, { disabled_at: 'then', fail_count: 2 });
  assert.strictEqual(await back(), 'then');
  pool.db.daily.clear();
  one.fail_count = 9;
  assert.strictEqual(await back(), null);
  Object.assign(one, { disabled_at: 'again', fail_count: 9 });
  assert.strictEqual(await back(), 'again', 'once, however often this server starts');
  ok('an outage switches nobody off, and those one switched off before are put back, once');

  // An iPad that was set up as an "iPhone": its sales keep that name, people read iPad.
  one.disabled_at = null;
  pool.db.go = [{ device_id: 'go-a', name: 'iPhone (Vesopa Go) 0B63', platform: 'ios', form: 'tablet' }];
  sent.length = 0;
  await bo.saleTaken(pool, sale('pad', { terminal: 'iPhone (Vesopa Go) 0B63' }), { send });
  await bo.saleTaken(pool, sale('phone', { terminal: 'iPhone (Vesopa Go) 51B0' }), { send });
  assert.deepStrictEqual(sent.map((m) => /iP\w+ \(Vesopa Go\) \w+/.exec(m.body)[0]), ['iPad (Vesopa Go) 0B63', 'iPhone (Vesopa Go) 51B0']);
  ok('an iPad is called an iPad');

  // A Welsh venue.
  one.disabled_at = null;
  pool.db.language = 'cy';
  sent.length = 0;
  await bo.saleTaken(pool, sale('cy', { table_number: 7, payments: [{ method: 'cash' }, { method: 'gift_card' }] }), { send });
  await bo.refundTaken(pool, { id: 'cy', office: 'venue@x.test', amount_minor: 450, terminal: '1' }, { send });
  await bo.voidTaken(pool, { id: 'cy', office: 'venue@x.test', amount_minor: 250, terminal: '2', reason: 'Dropped' }, { send });
  await bo.orderPlaced(pool, 'venue@x.test', { id: 'cy1', table: '4', total: 1250, lines: 3 }, { send });
  await bo.orderPlaced(pool, 'venue@x.test', { id: 'cy2', total: 1250, lines: 1 }, { send });
  await bo.readerOffline(pool, { office: 'venue@x.test', id: 'VR-1', name: 'Vesopa Reader' }, 6, { send });
  pool.db.daily.clear();
  await bo.dailySummary({ pool, at: late, opts: { send } });
  assert.deepStrictEqual(sent.map((m) => [m.title, m.body]), [
    ['£8.54 i mewn', 'Arian parod + Cerdyn rhodd · Til 1 · B7'],
    ['Ad-daliad £4.50', 'Til 1'],
    ['Dilead £2.50', 'Til 2 · Dropped'],
    ['Bwrdd 4 · £12.50', '3 eitem'],
    ['Archeb ar-lein · £12.50', '1 eitem'],
    ['Vesopa Reader all-lein · 6 mun', 'VR-1'],
    ['Heddiw £1,284.50', '3 gwerthiant · ▲12% o gymharu â dydd Iau diwethaf'],
  ]);
  ok('a Welsh venue is told in Welsh');

  srv.close();
  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
