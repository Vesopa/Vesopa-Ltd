/**
 * Which notification a Vesopa Go device gets (src/go_notices.js, src/bo_push.js):
 *   - the kinds of each mode, and whose word on the mode counts;
 *   - sales, orders and the day's takings reach the EPOS and nobody else, and a
 *     switched-off kind nobody; the delivery app's phones get new orders and no more;
 *   - POST /api/push/device: what a new Go sends and is answered, and an old one;
 *   - a device signed out in the back office is told no more;
 *   - a venue with only Vesopa Go gets the day's takings;
 *   - a customer display that stops working (src/display_link.js) is told once to
 *     the EPOS, and one put away, unpaired, or lost with its till is not;
 *   - no column, no table: as before, and never silence.
 */
'use strict';

const assert = require('assert');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');
require('../src/loyalty_push').fcmReady = () => true;
const bo = require('../src/bo_push');
const notices = require('../src/go_notices');

const OFFICE = 'venue@x.test';
const SECRET = 'S';
const TOKEN = (c) => `phone-${c}:`.padEnd(40, c);
const FIVE = ['sales', 'refunds', 'offline', 'orders', 'daily'];
const ON = Object.fromEntries([...FIVE, 'kitchen', 'tv'].map((k) => [k, true]));
let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const fail = (code, message = code) => { const e = new Error(message); e.code = code; throw e; };

/** bo_push_devices, the modes and the seats, in memory. `db.no`: what this database refuses. */
function fakePool() {
  const db = { devices: [], modes: [], seats: [], browsers: [], pairs: [], daily: new Set(), plan: 'pro', no: {} };
  const run = async (sql, args = []) => {
    if (/CREATE TABLE/.test(sql)) return [[]];
    if (/ALTER TABLE/.test(sql)) return db.no.alter ? fail('ER_TABLEACCESS_DENIED_ERROR', 'ALTER command denied') : fail('ER_DUP_FIELDNAME');
    if (/SELECT plan FROM offices/.test(sql)) return [[{ plan: db.plan }]];
    if (/FROM bo_go_device_modes/.test(sql)) return db.no.modes ? fail(db.no.modes) : [db.modes.filter((m) => m.office === args[0])];
    if (/SELECT device_id FROM bo_till_seats/.test(sql)) return db.no.seats ? fail(db.no.seats) : [db.seats.filter((s) => s.id === args[0] && s.office === args[1])];
    if (/SELECT id FROM bo_till_seats/.test(sql)) return db.no.seats ? fail(db.no.seats) : [db.seats.filter((s) => s.office === args[0] && s.released_at && args.slice(1).includes(s.id))];
    if (/SELECT DISTINCT office FROM bo_push_subscriptions/.test(sql)) return [db.browsers.map((office) => ({ office }))];
    if (/SELECT DISTINCT office FROM bo_push_devices/.test(sql)) return [[...new Set(db.devices.filter((d) => !d.disabled_at && d.app === 'go').map((d) => d.office))].map((office) => ({ office }))];
    if (/FROM bo_push_subscriptions WHERE office/.test(sql)) return [[]];
    if (/SELECT \* FROM bo_push_devices WHERE office/.test(sql)) return [db.devices.filter((d) => d.office === args[0] && !d.disabled_at).map((d) => ({ ...d }))];
    if (/SELECT \* FROM bo_push_devices WHERE token_hash/.test(sql)) return [db.devices.filter((d) => d.token_hash === args[0]).map((d) => ({ ...d }))];
    if (/SELECT id, token_hash FROM bo_push_devices/.test(sql)) return [db.devices.filter((d) => d.office === args[0] && d.device_id === args[1] && d.token_hash !== args[2] && d.app === 'go' && !d.disabled_at)];
    if (/INSERT INTO bo_push_devices/.test(sql)) {
      const [office, user_id, role, app, platform, token, token_hash, prefs] = args;
      const row = { office, user_id, role, app, platform, token, token_hash, prefs, disabled_at: null };
      const had = db.devices.find((d) => d.token_hash === token_hash);
      if (had) Object.assign(had, row); else db.devices.push({ id: db.devices.length + 1, ...row });
      return [{}];
    }
    if (/UPDATE bo_push_devices SET device_id/.test(sql)) {
      if (db.no.alter) fail('ER_BAD_FIELD_ERROR', "Unknown column 'device_id'");
      const [device_id, seat_id, mode, app_version, h] = args;
      for (const d of db.devices) if (d.token_hash === h) Object.assign(d, { device_id, seat_id, mode, app_version });
      return [{}];
    }
    if (/UPDATE bo_push_devices SET disabled_at = NOW\(\) WHERE id = \?/.test(sql)) { const d = db.devices.find((x) => x.id === args[0]); if (d && (args.length < 2 || d.seat_id === args[1])) d.disabled_at = 'now'; return [{}]; }
    if (/UPDATE bo_push_devices SET disabled_at = NOW\(\) WHERE token_hash/.test(sql)) { for (const d of db.devices) if (d.token_hash === args[0] && d.office === args[1]) d.disabled_at = 'now'; return [{}]; }
    if (/UPDATE bo_push_devices SET (last_ok_at|fail_count)/.test(sql)) return [{}];
    if (/UPDATE bo_push_subscriptions SET disabled_at = NULL/.test(sql)) return [{}];
    if (/INSERT IGNORE INTO bo_push_daily/.test(sql)) { const k = args.join('|'); const had = db.daily.has(k); db.daily.add(k); return [{ affectedRows: had ? 0 : 1 }]; }
    if (/COUNT\(\*\) AS sales/.test(sql)) return [[{ sales: 3, gross: 128450 }]];
    if (/INTERVAL 7 DAY/.test(sql)) return [[{ gross: 0 }]];
    if (/SELECT 1 FROM epos_orders WHERE email/.test(sql)) return db.no.sales ? fail(db.no.sales) : [db.sold ? [{ 1: 1 }] : []];
    if (/SELECT 1 FROM epos_open_bills/.test(sql)) return [db.bills ? [{ 1: 1 }] : []];
    if (/FROM bo_venue_language/.test(sql)) return [[{ language: db.language || 'en' }]];
    if (/DELETE FROM epos_display_pairs/.test(sql)) { db.pairs = db.pairs.filter((p) => p.display_device !== args[1]); return [{}]; }
    if (/FROM epos_display_pairs/.test(sql)) return [db.pairs.filter((p) => p.office === args[0] && (/display_device = \?/.test(sql) ? p.display_device : p.terminal_device) === args[1])];
    throw new Error(`unexpected query: ${sql}`);
  };
  return { db, query: run, execute: run };
}

/** A venue with one device of each sort, named for what it is. */
function venue() {
  const pool = fakePool();
  const { db } = pool;
  const add = (name, o = {}) => db.devices.push({ id: db.devices.length + 1, office: OFFICE, app: 'go', platform: 'android', token: name, token_hash: name, prefs: null, user_id: null, device_id: null, seat_id: null, mode: null, disabled_at: null, ...o });
  const to = [];
  const opts = { sendFcm: async (ch, payload) => { to.push([ch.endpoint, payload.kind]); return 'ok'; }, send: async () => 'ok' };
  const got = async (kind) => { to.length = 0; await bo.notifyVenue(pool, OFFICE, kind, { title: 'x' }, opts); return to.map(([name]) => name).sort(); };
  return { pool, db, add, got, to, opts };
}

function rules() {
  const modes = (rows, locked = []) => ({ of: new Map(rows.map(([id, set, running]) => [id, { set, running }])), may: (m) => (notices.MODES.includes(m) && !locked.includes(m) ? m : null) });
  const none = modes([]);
  const gets = (d, m = none) => notices.KINDS.filter((k) => notices.wants(d, k, m));
  assert.deepStrictEqual(gets({ mode: 'epos' }), [...FIVE, 'tv']);
  assert.deepStrictEqual(gets({ mode: 'kitchen' }), ['kitchen', 'tv']);
  assert.deepStrictEqual(gets({ mode: 'display' }), ['tv']);
  assert.deepStrictEqual(gets({ mode: 'terminal' }), ['tv']);
  assert.deepStrictEqual(gets({}), [...FIVE, 'tv'], 'a device nobody knows counts as EPOS');
  assert.deepStrictEqual(gets({ mode: 'kitchen', prefs: '{"kitchen":false}' }), ['tv']);
  assert.deepStrictEqual(gets({ mode: 'epos', prefs: '{"sales":false,"tv":false}' }), ['refunds', 'offline', 'orders', 'daily']);
  assert.deepStrictEqual(gets({ mode: 'epos', prefs: 'not json' }), [...FIVE, 'tv']);
  assert.deepStrictEqual(notices.switches({ sales: false, more: true }), { ...ON, sales: false }, 'one never sent is on');
  // Whose word counts: the back office's, the app's, the last report's.
  const d = { device_id: 'i', mode: 'kitchen' };
  assert.strictEqual(notices.modeOf(d, modes([['i', 'display', 'epos']])), 'display');
  assert.strictEqual(notices.modeOf(d, modes([['i', null, 'epos']])), 'kitchen');
  assert.strictEqual(notices.modeOf({ device_id: 'i' }, modes([['i', null, 'terminal']])), 'terminal');
  assert.strictEqual(notices.modeOf(d, modes([], ['kitchen', 'display'])), 'epos', 'a plan without a kitchen screen');
  // A kitchen's Go that says no mode is an older one: a new order still reaches it.
  assert.deepStrictEqual(gets({ device_id: 'i' }, modes([['i', null, 'kitchen']])), ['orders', 'kitchen', 'tv']);
  // The delivery app's: new orders to its managers, whatever the mode, and never the till's money.
  assert.deepStrictEqual(gets({ app: 'scrumvx', mode: 'kitchen', prefs: '{"orders":true}' }), ['orders']);
  assert.deepStrictEqual(gets({ app: 'scrumvx', prefs: '{"orders":false}' }), []);
  ok('each mode has its kinds, the back office\'s word stands above the app\'s, and a switch above both');
}

async function who() {
  const { db, add, got, pool, to, opts } = venue();
  for (const mode of notices.MODES) add(mode, { mode });
  add('old');
  add('old-kitchen', { device_id: 'k' });
  add('off', { mode: 'epos', prefs: '{"sales":false}' });
  add('driver', { app: 'scrumvx', prefs: '{"orders":false}' });
  add('delivery-manager', { app: 'scrumvx', prefs: '{"orders":true}' });
  db.modes.push({ office: OFFICE, device_id: 'k', mode: 'ask', running: 'kitchen' });
  assert.deepStrictEqual(await got('sales'), ['epos', 'old']);
  assert.deepStrictEqual(await got('orders'), ['delivery-manager', 'epos', 'off', 'old', 'old-kitchen']);
  for (const kind of ['daily', 'refunds', 'offline']) assert.deepStrictEqual(await got(kind), ['epos', 'off', 'old']);
  assert.strictEqual(await bo.notifyVenue(pool, OFFICE, 'kitchen', { title: 'x' }, opts), 0, 'the back office has its five kinds and no more');
  // An online order is one notice to the EPOS, and to a kitchen's older Go, which has no other. The kitchen's own comes from go_live.js.
  to.length = 0;
  await bo.orderPlaced(pool, OFFICE, { id: 1, table: '4', total: 100, lines: 1 }, opts);
  await bo.orderPlaced(pool, OFFICE, { id: 1, table: '4', total: 100, lines: 1 }, opts);
  assert.deepStrictEqual(to.map(([name]) => name).sort(), ['delivery-manager', 'epos', 'off', 'old', 'old-kitchen']);
  // Locked: it chooses again among what it may run, and until then it is a till.
  db.plan = 'tap';
  assert.ok((await got('sales')).includes('kitchen'));
  db.plan = 'pro';
  // The modes cannot be read: as it was before there were any.
  for (const code of ['ER_NO_SUCH_TABLE', 'ER_CANT_AGGREGATE_2COLLATIONS']) {
    db.no.modes = code;
    assert.deepStrictEqual(await got('sales'), ['epos', 'old', 'old-kitchen']);
  }
  ok('sales, orders and the day\'s takings go to the EPOS, not to a kitchen, a display, a card terminal or the delivery app');
}

async function signedOut() {
  const { db, add, got } = venue();
  const heard = [];
  const stop = notices.onChange((office) => { heard.push(office); });
  add('here', { seat_id: 's1' });
  add('lost', { seat_id: 's2' });
  add('never-had-one');
  db.seats.push({ id: 's1', office: OFFICE, released_at: null }, { id: 's2', office: OFFICE, released_at: 'yesterday' });
  db.no.seats = 'ER_LOCK_WAIT_TIMEOUT';
  assert.deepStrictEqual(await got('sales'), ['here', 'lost', 'never-had-one'], 'seats that cannot be read let it through');
  db.no.seats = null;
  assert.deepStrictEqual(await got('sales'), ['here', 'never-had-one']);
  assert.deepStrictEqual([db.devices[0].disabled_at, db.devices[1].disabled_at, heard], [null, 'now', [OFFICE]]);
  stop();
  ok('a phone signed out in the back office is told no more');
}

async function daily() {
  const { pool, db, add, to, opts } = venue();
  add('phone', { mode: 'epos' });
  add('board', { office: 'other@x.test', mode: 'kitchen' });
  const at = new Date('2026-12-25T23:30:00Z');
  await bo.dailySummary({ pool, at, opts });
  await bo.dailySummary({ pool, at, opts });
  assert.deepStrictEqual(to, [['phone', 'daily']]);
  assert.strictEqual(db.browsers.length, 0);
  ok('the day\'s takings reach a venue that has only Vesopa Go, once, and not its kitchen screen');
}

async function signUp() {
  const { pool, db } = venue();
  const app = express();
  app.use('/api', bo.boPushRoutes({ pool, secret: SECRET }));
  const server = http.createServer(app);
  await new Promise((go) => { server.listen(0, '127.0.0.1', go); });
  const till = (office, seat) => jwt.sign({ scope: 'terminal', office }, SECRET, seat ? { jwtid: seat } : {});
  const post = async (path, body, token = till(OFFICE, 'seat-1')) => {
    const r = await fetch(`http://127.0.0.1:${server.address().port}/api${path}`, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` }, body: JSON.stringify(body) });
    return { status: r.status, json: await r.json() };
  };
  const heard = [];
  const stop = notices.onChange((office, what) => { heard.push([office, what]); });
  db.seats.push({ id: 'seat-1', office: OFFICE, device_id: 'ipad-1', released_at: null });

  // Go 1.3.18: a token and nothing else.
  const old = await post('/push/device', { token: TOKEN('a'), platform: 'ios', app: 'go' });
  assert.deepStrictEqual(old, { status: 201, json: { ok: true, ready: true, prefs: ON, mode: 'epos', sends: [...FIVE, 'tv'] } });
  assert.deepStrictEqual([db.devices[0].device_id, db.devices[0].seat_id, db.devices[0].mode], ['ipad-1', 'seat-1', null], 'its seat says which device it is');
  db.modes.push({ office: OFFICE, device_id: 'ipad-1', mode: 'ask', running: 'kitchen' });
  assert.deepStrictEqual((await post('/push/device', { token: TOKEN('a'), platform: 'ios', app: 'go' })).json.sends, ['orders', 'kitchen', 'tv'], 'the kitchen\'s are on for a Go without the switch, and new orders stay');

  // A new one: everything it is, and its seven switches.
  const prefs = { ...ON, kitchen: false, daily: false };
  const now = await post('/push/device', { token: TOKEN('a'), platform: 'ios', app: 'go', app_version: '1.3.19', device_id: 'somebody-else', mode: 'epos', prefs });
  assert.deepStrictEqual(now.json, { ok: true, ready: true, prefs, mode: 'epos', sends: ['sales', 'refunds', 'offline', 'orders', 'tv'] });
  assert.deepStrictEqual([db.devices[0].device_id, db.devices[0].mode, db.devices[0].app_version], ['ipad-1', 'epos', '1.3.19'], 'the seat\'s word on the device stands above the app\'s');
  assert.ok(db.devices[0].prefs.length <= 255, 'it fits its column');
  // The mode not known yet, or not one of ours: as it was. So are the switches.
  for (const mode of [undefined, 'fridge']) assert.deepStrictEqual((await post('/push/device', { token: TOKEN('a'), platform: 'ios', app: 'go', mode })).json, now.json);
  assert.deepStrictEqual(heard.pop(), [OFFICE, {}], 'the boxes are looked at again');

  // Firebase gave this iPad another token.
  await post('/push/device', { token: TOKEN('b'), platform: 'ios', app: 'go', mode: 'kitchen', prefs });
  assert.deepStrictEqual(db.devices.map((d) => d.disabled_at), ['now', null]);
  assert.ok(heard.some(([, what]) => what.moved && what.moved[0] === bo.hash(TOKEN('a')) && what.moved[1] === bo.hash(TOKEN('b'))));
  // With no seat to name it, the app's own word is taken.
  await post('/push/device', { token: TOKEN('c'), platform: 'android', app: 'go', device_id: 'phone-7', mode: 'terminal' }, till(OFFICE));
  assert.deepStrictEqual([db.devices[2].device_id, db.devices[2].seat_id, db.devices[2].mode], ['phone-7', null, 'terminal']);

  // Another venue: nothing it said in this one counts there.
  heard.length = 0;
  const moved = await post('/push/device', { token: TOKEN('b'), platform: 'ios', app: 'go' }, till('other@x.test'));
  assert.deepStrictEqual([moved.json.mode, moved.json.prefs], ['epos', ON]);
  assert.deepStrictEqual([db.devices[1].office, db.devices[1].mode, db.devices[1].device_id], ['other@x.test', null, null]);
  assert.deepStrictEqual(heard[0], [OFFICE, { left: bo.hash(TOKEN('b')) }], 'and the first venue\'s box goes');
  // Signed out.
  heard.length = 0;
  assert.deepStrictEqual((await post('/push/device/remove', { token: TOKEN('b') }, till('other@x.test'))).json, { ok: true });
  assert.deepStrictEqual([db.devices[1].disabled_at, heard], ['now', [['other@x.test', { left: bo.hash(TOKEN('b')) }]]]);
  // Whoever listens and fails is nobody's problem here.
  const bad = notices.onChange(() => { throw new Error('no'); });
  const said = console.warn;
  console.warn = () => {};
  assert.strictEqual((await post('/push/device', { token: TOKEN('d'), platform: 'ios', app: 'go' })).status, 201);
  console.warn = said;
  bad();
  assert.strictEqual((await post('/push/device', { token: 'x', platform: 'ios' })).status, 400);
  ok('a new Go says what it runs as and its switches, and hears what it will get; an old one works as before');
  stop();
  server.close();
  server.closeAllConnections();
}

/** A customer display beside its till, on the server's own link and real sockets. */
async function displays() {
  const { WebSocketServer, WebSocket } = require('ws');
  const { attachDisplayRelay } = require('../src/display_link');
  const { pool, db, add, to } = venue();
  add('epos', { mode: 'epos' });
  add('epos-off', { mode: 'epos', prefs: '{"offline":false}' });
  add('kitchen', { mode: 'kitchen' });
  add('display', { mode: 'display' });
  db.sold = true;
  const said = [];
  const sendFcm = async (ch, payload) => { to.push([ch.endpoint, payload.kind]); said.push([payload.title, payload.body]); return 'ok'; };
  const server = http.createServer();
  const wss = new WebSocketServer({ server });
  let asked = 0;
  attachDisplayRelay(wss, { pool, secret: SECRET, lostMs: 60, onLost: (office, d) => { asked++; return bo.displayLost(pool, office, d, { sendFcm }); } });
  await new Promise((go) => { server.listen(0, '127.0.0.1', go); });
  const sleep = (n) => new Promise((go) => { setTimeout(go, n); });
  const join = async (role, device, more = {}) => {
    const ws = new WebSocket(`ws://127.0.0.1:${server.address().port}`);
    const here = new Promise((go) => { ws.on('message', (m) => { const { type } = JSON.parse(m); if (['display.paired', 'display.welcome'].includes(type)) go(); }); });
    await new Promise((go) => { ws.on('open', go); });
    ws.send(JSON.stringify({ type: 'display.hello', role, device, name: role === 'till' ? 'Bar till' : 'Counter iPad display', token: jwt.sign({ scope: role === 'till' ? 'terminal' : 'display', office: OFFICE }, SECRET), ...more }));
    await here;
    return ws;
  };
  const display = (more = { away: false }) => join('display', 'd1', more);
  const quiet = async (what, n = 200) => { await sleep(n); assert.deepStrictEqual(to, [], what); };
  db.pairs.push({ office: OFFICE, display_device: 'd1', display_name: 'Counter iPad display', terminal_device: 't1', terminal_name: 'Bar till' });
  let till = await join('till', 't1');
  await sleep(80);

  // Its power goes: no goodbye.
  (await display()).terminate();
  await sleep(30);
  assert.deepStrictEqual(to, [], 'not at once');
  await sleep(200);
  assert.deepStrictEqual([to, said], [[['epos', 'offline']], [['Customer display not connected', 'Counter iPad display']]], 'the EPOS that wants to know, once');
  to.length = 0;
  // Back, and lost again: that is another time. A Welsh venue is told in Welsh.
  db.language = 'cy';
  (await display()).terminate();
  await sleep(200);
  assert.deepStrictEqual(said[1], ['Dangosydd cwsmer heb ei gysylltu', 'Counter iPad display']);
  to.length = 0;
  // Only a moment.
  (await display()).terminate();
  await sleep(20);
  let screen = await display();
  await quiet('back in time');
  // Closed properly, or put away by a person just before.
  screen.close();
  await quiet('closed on purpose');
  screen = await display();
  screen.send(JSON.stringify({ type: 'display.away', away: true }));
  await sleep(20);
  screen.terminate();
  await quiet('put away');
  screen = await display();
  for (const away of [true, false]) screen.send(JSON.stringify({ type: 'display.away', away }));
  await sleep(20);
  screen.terminate();
  await sleep(200);
  assert.strictEqual(to.length, 1, 'put away and brought back, and then lost');
  to.length = 0;
  // An app from before: nobody can tell which it was.
  screen = await display({});
  screen.send(JSON.stringify({ type: 'display.away', away: false }));
  await sleep(20);
  screen.terminate();
  await quiet('an older app');
  // Not at work, or that cannot be read.
  db.sold = false;
  asked = 0;
  (await display()).terminate();
  await quiet('nothing sold for half an hour');
  db.no.sales = 'ER_LOCK_WAIT_TIMEOUT';
  const { warn } = console;
  console.warn = () => {};
  (await display()).terminate();
  await quiet('not known');
  console.warn = warn;
  assert.strictEqual(asked, 2);
  db.no.sales = null;
  db.bills = true;
  // The whole venue lost its internet: the till is back first, and then the display.
  screen = await display();
  screen.terminate();
  till.terminate();
  await quiet('the till is gone as well');
  till = await join('till', 't1');
  await sleep(20);
  screen = await display();
  await quiet('both are back');
  // The till came back and the display did not.
  screen.terminate();
  till.terminate();
  await sleep(100);
  till = await join('till', 't1');
  await sleep(250);
  assert.strictEqual(to.length, 1);
  to.length = 0;
  // Unpaired by the till while it was gone.
  (await display()).terminate();
  await sleep(10);
  till.send(JSON.stringify({ type: 'display.unpair', device: 'd1' }));
  await quiet('unpaired');
  // Waiting for a till, not beside one.
  (await display()).terminate();
  await quiet('never paired');
  for (const c of wss.clients) c.terminate();
  wss.close();
  server.close();
  ok('a customer display that stops working beside its till is told once to the EPOS, and not one put away, unpaired or older');
}

/** A database that will not have the new columns: the module as it is when the server starts. */
async function refused() {
  delete require.cache[require.resolve('../src/bo_push')];
  const fresh = require('../src/bo_push');
  const { pool, db, add, to, opts } = venue();
  db.no.alter = true;
  const said = [];
  const { warn } = console;
  console.warn = (...x) => said.push(x.join(' '));
  try {
    for (const d of ['one', 'two']) add(d);
    for (const d of db.devices) for (const k of ['device_id', 'seat_id', 'mode']) delete d[k];
    await fresh.notifyVenue(pool, OFFICE, 'sales', { title: 'x' }, opts);
    await fresh.notifyVenue(pool, OFFICE, 'sales', { title: 'x' }, opts);
    assert.deepStrictEqual(to.map(([name]) => name), ['one', 'two', 'one', 'two'], 'told as before');
    assert.deepStrictEqual(said, ['[bo_push] columns: ALTER command denied'], 'and said in the log, once');
    const app = express();
    app.use('/api', fresh.boPushRoutes({ pool, secret: SECRET }));
    const server = http.createServer(app);
    await new Promise((go) => { server.listen(0, '127.0.0.1', go); });
    const r = await fetch(`http://127.0.0.1:${server.address().port}/api/push/device`, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${jwt.sign({ scope: 'terminal', office: OFFICE }, SECRET)}` }, body: JSON.stringify({ token: TOKEN('z'), platform: 'ios', app: 'go', mode: 'kitchen', prefs: ON }) });
    assert.strictEqual(r.status, 201);
    assert.strictEqual((await r.json()).mode, 'epos', 'it could not be kept, and the answer says so');
    assert.ok(db.devices.some((d) => d.token === TOKEN('z')));
    server.close();
    server.closeAllConnections();
  } finally { console.warn = warn; }
  ok('a database that refuses the new columns stops no notification');
}

(async () => {
  console.log('Which device gets which notification\n');
  rules();
  await who();
  await signedOut();
  await daily();
  await signUp();
  await displays();
  await refused();
  console.log(`\n${passed} checks passed`);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
