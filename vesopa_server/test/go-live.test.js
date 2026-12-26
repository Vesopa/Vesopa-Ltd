/**
 * Live notifications (src/go_live.js), with a pretend Firebase, a pretend
 * kitchen and real sockets:
 *   - a button's signature: made here, for one venue and one action, not
 *     changed, not old, not a TV's own token;
 *   - an old Vesopa Go casts exactly as before; a new one gets the cast's id and
 *     its four buttons, and the phone the exact data message Go draws;
 *   - at most one message in each window, however much happens; the TV gone, or
 *     stopped, is over;
 *   - the iPhone's boxes: Firebase's exact shape, started, updated and ended,
 *     through Taken, Being made, Ready, Served and Paid; not put back when it
 *     was swiped away;
 *   - who gets what: the kitchen's orders only on a device that runs as a kitchen
 *     screen, with its switch on; a box that should not be there goes at once;
 *   - one box for each phone, however long its token does not come, and an ordinary
 *     notification for a new order meanwhile, and on Android;
 *   - signed out, another venue, another token of Firebase's: the box follows, and
 *     so does what is said of a TV;
 *   - ordinary notifications carry their channel and colour for Go, and nothing
 *     new for a club's app;
 *   - no table, no Firebase: no box, and no error.
 */
'use strict';

const assert = require('assert');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');
const { WebSocketServer, WebSocket } = require('ws');
const { createAlexa, alexaRoutes } = require('../src/play_alexa');
const { createGoLive, signAct, readAct, placeOf } = require('../src/go_live');
const bo = require('../src/bo_push');
const notices = require('../src/go_notices');

const OFFICE = 'venue@x.test';
const OTHER = 'other@x.test';
const PHONE = 'android-phone:'.padEnd(60, 'a');
const IPHONE = 'an-iphone:'.padEnd(60, 'b');
const HEX = (c) => c.repeat(64);
const SECRET = 'S';
let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const sleep = (n) => new Promise((go) => { setTimeout(go, n); });
const until = async (what, fn) => { for (let i = 0; i < 1200; i++) { const v = await fn(); if (v) return v; await sleep(10); } throw new Error(`never: ${what}`); };

/** The tables this uses, in memory: enough SQL for exactly these statements. */
function fakePool(kept) {
  const db = kept || { bo_push_live: [], bo_push_live_boxes: [], bo_live_casts: [], bo_live_orders: [], bo_push_devices: [], bo_go_device_modes: [], bo_till_seats: [], tickets: [], reads: 0 };
  const KEYS = { bo_push_live: ['token_hash'], bo_push_live_boxes: ['token_hash', 'kind'], bo_live_casts: ['id'], bo_live_orders: ['ticket_id'], bo_push_devices: ['token_hash'] };
  const run = async (sql, args = []) => {
    if (db.broken) { const e = new Error('no such table'); e.code = 'ER_NO_SUCH_TABLE'; throw e; }
    if (/CREATE TABLE|ALTER TABLE/.test(sql)) return [[]];
    if (/SELECT plan FROM offices/.test(sql)) return [[{ plan: db.plan || 'pro' }]];
    if (/venue_name/.test(sql)) return [[{ venue_name: 'The Vesopa Kitchen' }]];
    if (/FROM epos_kitchen_tickets/.test(sql)) {
      const [id, office] = args;
      return [db.tickets.filter((t) => t.office === office && (/order_id = \?/.test(sql) ? t.orderId === id : t.id === id)).map((t) => ({ id: t.id }))];
    }
    let m = /INSERT INTO (bo_\w+) \(([^)]+)\) VALUES/.exec(sql.replace(/\s+/g, ' '));
    if (m && db[m[1]]) {
      const cols = m[2].split(',').map((c) => c.trim());
      const row = Object.fromEntries(cols.map((c, i) => [c, args[i]]));
      const had = db[m[1]].find((r) => KEYS[m[1]].every((k) => r[k] === row[k]));
      if (!had) db[m[1]].push(m[1] === 'bo_push_devices' ? { id: db[m[1]].length + 1, ...row } : row);
      else for (const c of cols) if (new RegExp(`\\b${c} = (VALUES|COALESCE)`).test(sql) && !(row[c] == null && /COALESCE/.test(sql) && /^start_/.test(c))) had[c] = row[c];
      if (had && /disabled_at = NULL/.test(sql)) had.disabled_at = null;
      return [{ affectedRows: 1 }];
    }
    m = /(SELECT|DELETE|UPDATE).*?\b(bo_\w+)/s.exec(sql);
    const list = m && db[m[2]];
    if (!list) return [[]];
    if (/FROM bo_push_devices WHERE office = \?$/.test(sql)) db.reads++; // go_live.js looks at the venue's phones
    const where = (/WHERE ([\s\S]*)$/.exec(sql) || [, ''])[1];
    let i = 0;
    const set = m[1] === 'UPDATE' ? /SET ([\s\S]*?) WHERE/.exec(sql)[1].split(/,(?![^(]*\))/).map((w) => {
      const [, c, v] = /^\s*(\w+) = ([\s\S]*?)\s*$/.exec(w);
      const arg = /\?/.test(v) ? args[i++] : null;
      return (r) => { if (/^COALESCE/.test(v)) r[c] = r[c] ?? arg; else r[c] = /\?/.test(v) ? arg : /NOW\(\)/.test(v) ? new Date() : null; };
    }) : [];
    const tests = where.split(/ AND | OR /).filter(Boolean).map((w) => {
      const c = /^\W*(\w+)/.exec(w)[1];
      if (/ IN \(/.test(w)) { const n = (w.match(/\?/g) || []).length; const all = args.slice(i, i + n); i += n; return (r) => all.includes(r[c]); }
      if (/IS NOT NULL/.test(w)) return (r) => r[c] != null;
      if (/IS NULL/.test(w)) return (r) => r[c] == null;
      if (/<> '/.test(w)) return (r) => r[c] !== /'(\w+)'/.exec(w)[1];
      if (/= '/.test(w)) return (r) => r[c] === /'(\w+)'/.exec(w)[1];
      const v = args[i++];
      return / <> /.test(w) ? (r) => r[c] !== v : / > /.test(w) ? (r) => r[c] > v : / < /.test(w) ? (r) => r[c] < v : (r) => r[c] === v;
    });
    const hit = (r) => (/ OR /.test(where) ? tests.some((t) => t(r)) : tests.every((t) => t(r)));
    if (m[1] === 'UPDATE') { for (const r of list.filter(hit)) for (const change of set) change(r); return [{}]; }
    if (m[1] === 'DELETE') { db[m[2]] = list.filter((r) => !hit(r)); return [{}]; }
    return [list.filter(hit).map((r) => ({ ...r }))];
  };
  return { db, query: run, execute: run };
}

/** A kitchen with the tickets of `db.tickets`, ticked as kitchen.js ticks them. */
function fakeKitchen(db, modes = {}) {
  return {
    async loadBoard(_p, office) { return db.tickets.filter((t) => t.office === office); },
    async loadTickets(_p, ids) { return db.tickets.filter((t) => ids.includes(t.id)); },
    async readModes() { return { kp1: 'screen', kp2: 'printer', ...modes }; },
    async bumpTicket(_p, office, id, _s, by) {
      const t = db.tickets.find((x) => x.id === id && x.office === office);
      if (!t) return false;
      for (const s of t.stations) if (s.status !== 'done') Object.assign(s, { status: 'done', doneAt: new Date(), doneBy: by });
      return true;
    },
  };
}
const ticket = (id, o = {}) => ({ id, office: OFFICE, orderId: `bill-${id}`, ticketNo: null, tableNumber: null, kind: 'table', placedAt: new Date(), lines: [{ quantity: 2, name: 'Flat white' }, { quantity: 2, name: 'Oat milk', isModifier: true }, { quantity: 1, name: 'Toastie' }], stations: [{ station: 'kp1', status: 'open' }], ...o });

async function world({ everyMs = 60, goneMs = 90000, firebase = true, modes, language = 'en', db: kept } = {}) {
  const pool = fakePool(kept);
  const { db } = pool;
  const sent = [];
  const answers = { next: null };
  const pushes = [];
  const clock = { skew: 0 };
  const now = () => Date.now() + clock.skew;
  const kitchen = fakeKitchen(db, modes);
  let live = null;
  const broadcast = (m, o) => { pushes.push([m.type, m.id, o.office]); if (m.type === 'kitchen.ticket') { svc.touched(o.office); live.touched(o.office); } };
  const svc = createAlexa({ pool, play: { spotifyGet: { async player() { return null; } } }, kitchen, skillId: 'x', verify: false, adverts: async () => [], log: { warn() {} }, tokenKey: SECRET, broadcast, moneyOf: async () => (n) => `£${(n / 100).toFixed(2)}` });
  live = createGoLive({
    pool, secret: SECRET, tv: svc, kitchen, broadcast, now, everyMs, settleMs: 2, goneMs, paidMs: 800, log: { warn(...x) { if (process.env.LOUD) console.log(...x); } },
    firebase: () => firebase, languageOf: async () => language,
    send: async (message, { which }) => { assert.strictEqual(which, 'go'); const r = answers.next ? await answers.next(message) : 'ok'; sent.push({ at: Date.now(), minute: Math.round(clock.skew / 60000), message, r }); return r; },
  });
  svc.useLive(live);
  const app = express();
  app.set('trust proxy', 1);
  app.use(express.json());
  const logged = [];
  app.use((req, res, next) => { res.on('finish', () => logged.push([req.path, JSON.stringify(req.body)])); next(); });
  app.use(live.router);
  app.use('/api', bo.boPushRoutes({ pool, secret: SECRET }));
  app.use(alexaRoutes({ svc, secret: SECRET, pool }));
  const server = http.createServer(app);
  const wss = new WebSocketServer({ server });
  svc.attachCast(wss, SECRET);
  await new Promise((go) => { server.listen(0, '127.0.0.1', go); });
  const { port } = server.address();
  const till = jwt.sign({ scope: 'terminal', office: OFFICE }, SECRET);
  const post = async (path, body, { token = till, ip = '10.0.0.1' } = {}) => {
    const r = await fetch(`http://127.0.0.1:${port}${path}`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Forwarded-For': ip, ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify(body) });
    return { status: r.status, json: await r.json() };
  };
  const socket = async (token) => {
    const ws = new WebSocket(`ws://127.0.0.1:${port}`);
    ws.got = [];
    ws.on('message', (m) => ws.got.push(JSON.parse(m)));
    await new Promise((go) => { ws.on('open', go); });
    ws.hello = (t) => ws.send(JSON.stringify({ type: 'cast.hello', token: t }));
    if (token) { ws.hello(token); await until('cast.ready', () => ws.got.some((m) => m.type === 'cast.ready')); }
    return ws;
  };
  const claims = (t) => JSON.parse(Buffer.from(t.split('.')[0], 'base64url').toString());
  // A device that signed up, and runs as a kitchen screen unless said otherwise.
  const phone = (token, platform, prefs = {}, more = {}) => { const d = { id: db.bo_push_devices.length + 1, token_hash: bo.hash(token), office: OFFICE, platform, token, app: 'go', mode: 'kitchen', prefs: JSON.stringify(prefs), user_id: null, disabled_at: null, ...more }; db.bo_push_devices.push(d); return d; };
  // What has not been looked at yet: a message may be here before anybody waits for it.
  let seen = 0;
  const aps = (i = sent.length - 1) => sent[i].message.apns.payload.aps;
  const next = async (what) => { await until(what, () => sent.length > seen); seen = sent.length; return sent[seen - 1].message; };
  const quietFor = async (what, t = 180) => { await sleep(t); assert.strictEqual(sent.length, seen, what); };
  const caughtUp = () => { seen = sent.length; };
  /** `n` minutes go by, with the server's own look at each venue in every one. */
  const minutes = async (n, office = OFFICE) => {
    for (let i = 0; i < n; i++) {
      clock.skew += 60000;
      const { reads } = db;
      await live.sweep();
      if (db.bo_push_live_boxes.some((r) => r.office === office)) await until('a look', () => db.reads > reads);
      await sleep(4);
    }
  };
  /** What was sent, said short: start, update, end, asked (for the tokens) or told (an ordinary notification). */
  const events = () => sent.map(({ message: { data, apns } }) => (data ? { 'live.tokens': 'asked', kitchen: 'told' }[data.kind] || data.kind : apns.payload.aps.event));
  const close = () => { for (const c of wss.clients) c.terminate(); wss.close(); server.close(); server.closeAllConnections(); };
  return { pool, db, sent, answers, pushes, clock, now, svc, live, post, socket, claims, phone, logged, close, port, aps, next, quietFor, caughtUp, minutes, events, kitchen };
}

async function signatures() {
  const at = Date.now();
  const t = signAct(SECRET, { office: OFFICE, kind: 'tv', id: 'c1', act: 'stop' }, at);
  assert.deepStrictEqual(readAct(SECRET, t, at), { o: OFFICE, k: 'tv', i: 'c1', a: 'stop', e: Math.floor(at / 1000) + 12 * 3600 });
  assert.strictEqual(readAct('another', t, at), null, 'another server');
  assert.ok(readAct(SECRET, t, at + 11.9 * 3600000));
  assert.strictEqual(readAct(SECRET, t, at + 12.1 * 3600000), null, 'twelve hours for a TV');
  const o = signAct(SECRET, { office: OFFICE, kind: 'order', id: 't', act: 'ready' }, at);
  assert.ok(readAct(SECRET, o, at + 1.9 * 3600000));
  assert.strictEqual(readAct(SECRET, o, at + 2.1 * 3600000), null, 'two for an order');
  const [body, sig] = t.split('.');
  const theirs = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(body, 'base64url')), o: OTHER })).toString('base64url');
  assert.strictEqual(readAct(SECRET, `${theirs}.${sig}`, at), null, 'another venue written in');
  for (const bad of [null, undefined, 5, {}, '', '.', 'a.b', body, `${body}.`, `${t}.x`, `${body}.${sig}x`, t.slice(0, -1), 'x'.repeat(5000)]) assert.strictEqual(readAct(SECRET, bad, at), null);
  assert.strictEqual(readAct(SECRET, signAct(SECRET, { office: OFFICE, kind: 'order', id: 't', act: 'stop' }, at), at), null, 'an action that is not an order\'s');
  // A TV's own token opens its screen, never a button.
  const svc = createAlexa({ pool: fakePool(), play: {}, skillId: 'x', verify: false, tokenKey: SECRET });
  assert.strictEqual(readAct(SECRET, svc.castToken(SECRET, OFFICE, 'kitchen').token, at), null);
  await assert.rejects(svc.castScreen(SECRET, t), (e) => e.status === 401, 'nor a button a screen');
  ok('a button is signed for one venue and one action: changed, old, another server\'s or a TV\'s own is refused');
}

async function android() {
  const w = await world({ everyMs: 250, goneMs: 400 });
  const { db, sent, live, post, socket, claims } = w;
  const data = () => sent.map((s) => s.message.data);
  // An old app: today's answer, and nothing begun.
  const old = await post('/till/play/cast/token', { role: 'kitchen', till: 't9' });
  assert.deepStrictEqual(Object.keys(old.json), ['token', 'role', 'expires_in']);
  assert.deepStrictEqual(Object.keys(claims(old.json.token)), ['o', 'r', 't', 'e']);
  assert.strictEqual(live.casts.size, 0);
  assert.strictEqual((await post('/till/play/cast/token', { role: 'office', tv: 'TV', fcm: PHONE })).status, 400);
  assert.strictEqual(live.casts.size, 0);
  ok('an old Vesopa Go gets the answer it always got');

  db.tickets.push(ticket('a', { tableNumber: 7 }), ticket('b', { tableNumber: 8, stations: [{ station: 'kp1', status: 'done', doneAt: new Date() }] }), ticket('x', { office: OTHER }));
  const { json } = await post('/till/play/cast/token', { role: 'kitchen', tv: 'Counter TV', fcm: PHONE, platform: 'android' });
  assert.deepStrictEqual(Object.keys(json), ['token', 'role', 'expires_in', 'id', 'act']);
  assert.deepStrictEqual(Object.keys(json.act), ['kitchen', 'customer', 'nowplaying', 'stop']);
  assert.strictEqual(claims(json.token).c, json.id);
  assert.ok(!w.logged.some(([, b]) => b && b.includes(PHONE)), 'the phone\'s token is not left for the activity log');
  assert.strictEqual(sent.length, 0, 'nothing before the TV is on');
  const tv = await socket(json.token);
  await until('the first message', () => sent.length);
  const [first] = sent;
  const { act, ...rest } = first.message.data;
  assert.deepStrictEqual(rest, { kind: 'live.cast', id: json.id, on: '1', tv: 'Counter TV', role: 'kitchen', since: String(live.casts.get(json.id).since), ready: '1', making: '1' });
  assert.ok(Object.values(first.message.data).every((v) => typeof v === 'string'), 'strings only');
  assert.strictEqual(readAct(SECRET, JSON.parse(act).stop).i, json.id);
  assert.deepStrictEqual({ ...first.message, data: 0 }, { token: PHONE, data: 0, android: { priority: 'HIGH', ttl: '43200s', collapse_key: `live.cast.${json.id}` } });
  assert.ok(!('notification' in first.message), 'Go draws it, not Android');
  ok('the phone that cast gets the exact message, once the TV says it is on');

  // Ten orders in a moment are one message, a window later.
  for (let i = 0; i < 10; i++) { db.tickets.push(ticket(`n${i}`)); live.touched(OFFICE); }
  await until('the busy moment', () => sent.length === 2);
  // The window is from look to look: the first one may have been slow to send.
  assert.ok(sent[1].at - sent[0].at >= 100, `${sent[1].at - sent[0].at} ms apart`);
  assert.deepStrictEqual([sent[1].message.data.ready, sent[1].message.data.making, sent[1].message.android.priority], ['1', '11', 'NORMAL']);
  live.touched(OFFICE);
  await sleep(320);
  assert.strictEqual(sent.length, 2, 'nothing shown changed: nothing sent');
  ok('a busy minute is one message for each window, and nothing new is no message');

  // The buttons. No sign-in but the signature, and nothing in the answer.
  tv.got.length = 0;
  assert.deepStrictEqual(await post('/live/act', { t: json.act.customer }, { token: null }), { status: 200, json: { ok: true } });
  const told = await until('cast.role', () => tv.got.find((m) => m.type === 'cast.role'));
  assert.deepStrictEqual([claims(told.token).r, claims(told.token).c, claims(told.token).o], ['customer', json.id, OFFICE]);
  tv.hello(told.token);
  await until('the phone hears', () => data().some((d) => d.role === 'customer'));
  assert.strictEqual(sent[sent.length - 1].message.android.priority, 'HIGH');
  await post('/live/act', { t: json.act.customer }, { token: null });
  assert.strictEqual(tv.got.filter((m) => m.type === 'cast.role').length, 1, 'twice is once');
  assert.strictEqual((await post('/live/act', { t: `${json.act.stop}x` }, { token: null })).status, 401);
  assert.strictEqual((await post('/live/act', {}, { token: null })).status, 401);
  assert.ok(!w.logged.some(([p, b]) => p === '/live/act' && b && b.includes('.')), 'no signature in the activity log');
  // The page read its screen with the old token, its socket down: it is given the new one.
  const seen = await w.svc.castScreen(SECRET, json.token);
  assert.deepStrictEqual([seen.role, claims(seen.token).r, claims(seen.token).c], ['customer', 'customer', json.id]);
  // The same phone gives the same TV another screen: one notification, not two.
  const again = await post('/till/play/cast/token', { role: 'nowplaying', tv: 'Counter TV', fcm: PHONE, platform: 'android' });
  assert.strictEqual(again.json.id, json.id);
  tv.hello(again.json.token);
  await until('music', () => data().some((d) => d.role === 'nowplaying'));
  // Stop.
  const n = sent.length;
  assert.deepStrictEqual((await post('/live/act', { t: again.json.act.stop }, { token: null })).json, { ok: true });
  await until('cast.stop', () => tv.got.some((m) => m.type === 'cast.stop'));
  await until('over', () => sent.length > n);
  assert.deepStrictEqual([sent[n].message.data.on, sent[n].message.data.act], ['0', '{}']);
  assert.strictEqual(live.casts.size, 0);
  assert.deepStrictEqual((await post('/live/act', { t: again.json.act.stop }, { token: null })).json, { ok: true }, 'already stopped');
  tv.hello(again.json.token); // a page that did not close: it is not this cast again
  await sleep(300);
  assert.strictEqual(live.casts.size, 0);
  ok('buttons change the screen and stop the TV, once however often pressed; the phone hears each');

  // Gone without a word.
  const second = await post('/till/play/cast/token', { role: 'kitchen', tv: 'Bar TV', fcm: PHONE, platform: 'android' });
  const bar = await socket(second.json.token);
  await until('on', () => data().some((d) => d.id === second.json.id && d.on === '1'));
  await sleep(450);
  await live.sweep();
  assert.ok(live.casts.has(second.json.id), 'connected is on, however long nothing is said');
  bar.terminate();
  await sleep(50);
  await live.sweep();
  assert.ok(live.casts.has(second.json.id), 'a blip on the Wi-Fi is not over');
  assert.deepStrictEqual((await post('/live/act', { t: second.json.act.stop }, { token: null })).status, 503, 'a TV that cannot hear it is not said to have stopped');
  await sleep(420);
  await live.sweep();
  await until('over', () => data().some((d) => d.id === second.json.id && d.on === '0'));
  // It was only the internet: the TV comes back, and so does the notification.
  const back = await socket(second.json.token);
  await until('back', () => data().filter((d) => d.id === second.json.id && d.on === '1').length === 2);
  // Another phone puts its own screen there: this one's is over at once.
  const third = await post('/till/play/cast/token', { role: 'customer', tv: 'Bar TV', fcm: `${PHONE}2`, platform: 'android' });
  back.hello(third.json.token);
  await until('handed over', () => data()[data().length - 1].on === '0' || data().filter((d) => d.id === second.json.id && d.on === '0').length === 2);
  ok('a TV gone for the time allowed is over, comes back by itself, and is over when another phone takes it');
  w.close();
}

async function iphone() {
  const w = await world({ everyMs: 60 });
  const { db, sent, live, post, clock, phone, aps, next, quietFor, caughtUp } = w;
  const venue = [];
  phone(IPHONE, 'ios');
  assert.strictEqual((await post('/api/push/live', { token: IPHONE, platform: 'ios' }, { token: null })).status, 401);
  assert.strictEqual((await post('/api/push/live', { token: IPHONE, platform: 'ios', start: { orders: 'zz' } })).status, 400);
  assert.deepStrictEqual(await post('/api/push/live', { token: IPHONE, platform: 'ios', start: { orders: HEX('a'), cast: HEX('c') }, office: OTHER }), { status: 201, json: { ok: true } });
  assert.strictEqual(db.bo_push_live[0].office, OFFICE, 'the venue is the sign-in\'s');
  assert.ok(!w.logged.some(([, b]) => b && (b.includes(HEX('a')) || b.includes(IPHONE))));
  await quietFor('no order, no box');

  // Taken: the box starts, exactly as Firebase and Apple ask.
  const a = ticket('a', { ticketNo: '14', tableNumber: 7 });
  db.tickets.push(a);
  live.touched(OFFICE);
  const start = await next('a start');
  const { act, ...state } = aps()['content-state'];
  const { timestamp } = aps();
  assert.deepStrictEqual(state, { stage: 0, number: '14', place: 'Table 7', items: 3, since: Math.floor(a.placedAt.getTime() / 1000), live: 1, amount: '' });
  assert.deepStrictEqual(start, {
    token: IPHONE,
    apns: {
      live_activity_token: HEX('a'), headers: { 'apns-priority': '10' },
      payload: { aps: { timestamp, event: 'start', 'content-state': { ...state, act }, 'input-push-token': 1, 'attributes-type': 'OrdersAttributes', attributes: { venue: 'The Vesopa Kitchen' }, 'stale-date': timestamp + 1800, alert: { title: 'New order', body: 'Order 14 · Table 7', sound: 'default' } } },
    },
  });
  assert.ok(Buffer.byteLength(JSON.stringify(start.apns.payload)) < 4096);
  const pressed = readAct(SECRET, act);
  assert.deepStrictEqual([pressed.o, pressed.k, pressed.i, pressed.a], [OFFICE, 'order', 'a', 'start']);
  // Its own token has not come yet: nothing is sent to a box that cannot hear, nor a second one started.
  db.tickets.push(ticket('b', { ticketNo: '15', kind: 'sale', roomName: 'Take away', note: 'For Rhys' }));
  db.tickets.push(ticket('gone', { kind: 'void' })); // a void slip is no order
  live.touched(OFFICE);
  await quietFor('waiting for the token');
  assert.strictEqual((await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('b') })).status, 200);
  const up = await next('the news it missed');
  assert.deepStrictEqual([up.apns.live_activity_token, aps().event, up.apns.headers['apns-priority'], aps().alert], [HEX('b'), 'update', '5', undefined]);
  assert.deepStrictEqual([aps()['content-state'].number, aps()['content-state'].place, aps()['content-state'].live], ['15', 'Takeaway · Rhys', 2]);
  assert.ok(!('attributes' in aps()) && !('dismissal-date' in aps()));
  ok('iPhone: the first order starts the box in Firebase\'s exact shape; its own token then takes the updates');

  // Start, Ready, Served, from the box.
  venue.push(await post('/live/act', { t: aps()['content-state'].act }, { token: null }));
  await next('being made');
  assert.deepStrictEqual([aps()['content-state'].stage, aps()['content-state'].number, aps().alert], [1, '15', undefined], 'silent');
  assert.strictEqual(readAct(SECRET, aps()['content-state'].act).a, 'ready');
  await post('/live/act', { t: aps()['content-state'].act }, { token: null });
  await next('ready');
  assert.deepStrictEqual(db.tickets[1].stations[0].doneBy, 'Vesopa Go', 'the kitchen\'s own tick');
  assert.ok(w.pushes.some(([type, id, o]) => type === 'kitchen.ticket' && id === 'b' && o === OFFICE), 'and its screens are told');
  assert.deepStrictEqual([aps()['content-state'].stage, aps().alert], [2, undefined], 'not rung for its own press');
  // Ready from the kitchen's screen rings.
  a.stations[0] = { station: 'kp1', status: 'done', doneAt: new Date() };
  live.touched(OFFICE);
  const rung = await next('ready from the kitchen');
  assert.deepStrictEqual([rung.apns.headers['apns-priority'], aps().alert], ['10', { title: 'Ready to go out', body: 'Order 14 · Table 7', sound: 'default' }]);
  const served = aps()['content-state'].act;
  assert.strictEqual(readAct(SECRET, served).a, 'served');
  await post('/live/act', { t: served }, { token: null });
  await next('served');
  assert.deepStrictEqual([aps().event, aps()['content-state'].number, aps()['content-state'].live], ['update', '15', 1], 'the one still live');
  // Paid, a moment, then nothing is left and the box goes.
  await live.paid({ id: 'bill-b', email: OFFICE, total_minor: 2460 });
  await next('the end');
  const last = aps();
  assert.deepStrictEqual([last.event, last['dismissal-date'] - last.timestamp, sent[sent.length - 1].message.apns.headers['apns-priority']], ['end', 240, '5']);
  assert.deepStrictEqual({ ...last['content-state'], since: 0 }, { stage: 3, number: '15', place: 'Takeaway · Rhys', items: 3, since: 0, live: 0, amount: '£24.60', act: '' });
  assert.strictEqual(db.bo_push_live_boxes.length, 0);
  // iOS takes the ended box off the screen, and Go says so: nobody swiped it away.
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: null });
  ok('Taken, Being made, Ready, Served and Paid; only a new order and Ready ring, and not the phone that pressed it');

  // Paid while others are live: said for a moment, then the live one again.
  const c = ticket('c', { tableNumber: 3 });
  const d = ticket('d', { tableNumber: 4, stations: [{ station: 'kp1', status: 'done', doneAt: new Date() }] });
  db.tickets.push(c);
  live.touched(OFFICE);
  await next('a new box');
  assert.deepStrictEqual([aps().event, aps()['content-state'].number, aps()['content-state'].place, aps().alert.body], ['start', '', 'Table 3', 'Table 3']);
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('d') });
  await next('told once more, with its own token');
  db.tickets.push(d);
  await live.paid({ id: 'bill-d', email: OFFICE, total_minor: 1000 });
  await until('paid', () => aps()['content-state'].stage === 3);
  assert.deepStrictEqual([aps().event, aps()['content-state'].amount, aps()['content-state'].live, aps()['content-state'].act], ['update', '£10.00', 1, '']);
  await until('back to the live one', () => aps()['content-state'].stage === 0 && aps()['content-state'].place === 'Table 3');
  caughtUp();
  assert.strictEqual(aps().alert, undefined);
  // Paid for before it was made: the food is still to come.
  await live.paid({ id: 'bill-c', email: OFFICE, total_minor: 500 });
  await quietFor('a bill paid first changes nothing');
  ok('Paid is said for a moment; a bill paid before the food is made goes on');

  // Swiped away: not put back, until there have been no orders for a while.
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: null });
  clock.skew += 6 * 60000; // long after the last one was ended here
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: null });
  db.tickets.push(ticket('e', { tableNumber: 5 }));
  live.touched(OFFICE);
  await quietFor('swiped away');
  for (const t of db.tickets) for (const s of t.stations) Object.assign(s, { status: 'done', doneAt: new Date(Date.now() - 1000) });
  db.tickets.length = 0;
  live.touched(OFFICE);
  await sleep(150);
  db.tickets.push(ticket('f', { tableNumber: 6, placedAt: new Date(w.now()) }));
  live.touched(OFFICE);
  await quietFor('no orders for only a moment');
  db.tickets.length = 0;
  live.touched(OFFICE);
  await sleep(150);
  clock.skew += 11 * 60000;
  db.tickets.push(ticket('g', { tableNumber: 6, placedAt: new Date(w.now()) }));
  live.touched(OFFICE);
  await next('the next busy spell');
  assert.strictEqual(aps().event, 'start');
  ok('a box swiped away stays away until there have been no orders for a while');

  // Nothing new for 25 minutes: said again before it goes out of date.
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('e') });
  await next('its token came');
  live.touched(OFFICE);
  await quietFor('nothing new');
  clock.skew += 26 * 60000;
  live.touched(OFFICE);
  await next('kept fresh');
  assert.deepStrictEqual([aps().event, aps().alert], ['update', undefined]);
  // Firebase says the box is not there any more.
  w.answers.next = () => 'gone';
  db.tickets.push(ticket('h', { placedAt: new Date(w.now()) }));
  live.touched(OFFICE);
  await next('refused');
  w.answers.next = null;
  assert.strictEqual(db.bo_push_live_boxes[0].state, 'gone');
  // An order nobody ever ticks is let go after four hours.
  clock.skew += 4.1 * 3600000;
  live.touched(OFFICE);
  await sleep(150);
  assert.ok(db.bo_push_live_boxes[0].until_ms, 'no order is live');
  // Orders switched off for this phone: no box, from the next minute.
  db.bo_push_devices[0].prefs = JSON.stringify({ kitchen: false });
  clock.skew += 11 * 60000;
  db.tickets.push(ticket('i', { placedAt: new Date(w.now()) }));
  live.touched(OFFICE);
  await quietFor('orders are off');
  ok('it is kept fresh, let go when iOS took it, and only for a phone that wants orders');
  w.close();
}

async function iphoneTv() {
  const w = await world({ everyMs: 60, language: 'cy' });
  const { sent, live, post, socket, phone, db } = w;
  phone(IPHONE, 'ios', { kitchen: false });
  await post('/api/push/live', { token: IPHONE, platform: 'ios', start: { cast: HEX('c') } });
  const { json } = await post('/till/play/cast/token', { role: 'kitchen', tv: 'Counter TV', fcm: IPHONE, platform: 'ios' });
  const tv = await socket(json.token);
  await until('the start', () => sent.length);
  const [{ message }] = sent;
  const { aps } = message.apns.payload;
  const { act, ...state } = aps['content-state'];
  assert.deepStrictEqual(state, { role: 'kitchen', tv: 'Counter TV', since: live.casts.get(json.id).since, ready: 0, making: 0 });
  assert.deepStrictEqual(Object.keys(act), ['kitchen', 'customer', 'nowplaying', 'stop']);
  assert.deepStrictEqual([message.apns.live_activity_token, aps.event, aps['attributes-type'], aps.attributes, aps.alert], [HEX('c'), 'start', 'CastAttributes', {}, { title: 'Sgrin y Gegin', body: 'Ar Counter TV' }], 'Apple starts none without an alert; no sound');
  await post('/api/push/live/activity', { token: IPHONE, kind: 'cast', update: HEX('d') });
  await post('/live/act', { t: act.customer }, { token: null });
  await until('customer', () => sent.some((s) => s.message.apns.payload.aps.event === 'update' && s.message.apns.payload.aps['content-state'].role === 'customer'));
  assert.ok(sent.every((s) => !s.message.data), 'no Android message to an iPhone');
  // Stopped before the box's own token came would wait for it; here it goes at once.
  await post('/live/act', { t: act.stop }, { token: null });
  await until('the end', () => sent[sent.length - 1].message.apns.payload.aps.event === 'end');
  const end = sent[sent.length - 1].message.apns.payload.aps;
  assert.ok(end['dismissal-date'] <= end.timestamp, 'the TV is off: the box goes now');
  assert.deepStrictEqual(end['content-state'].act, { kitchen: '', customer: '', nowplaying: '', stop: '' });
  assert.strictEqual(db.bo_push_live_boxes.length, 0);
  assert.strictEqual(live.casts.size, 0);
  // Over before the box could be spoken to: it is ended when it can be.
  const two = await post('/till/play/cast/token', { role: 'kitchen', tv: 'Bar TV', fcm: IPHONE, platform: 'ios' });
  tv.hello(two.json.token);
  await until('another start', () => sent[sent.length - 1].message.apns.payload.aps.event === 'start');
  await post('/live/act', { t: two.json.act.stop }, { token: null });
  await sleep(200);
  assert.strictEqual(sent[sent.length - 1].message.apns.payload.aps.event, 'start');
  await post('/api/push/live/activity', { token: IPHONE, kind: 'cast', update: HEX('e') });
  await until('ended late', () => sent[sent.length - 1].message.apns.payload.aps.event === 'end');
  assert.strictEqual(sent[sent.length - 1].message.apns.live_activity_token, HEX('e'));
  ok('iPhone: the TV\'s box, in the venue\'s language, from cast to stop');
  w.close();
}

/** A till token that names its licence seat, as a real one does. */
const seatToken = (seat, office = OFFICE) => jwt.sign({ scope: 'terminal', office }, SECRET, { jwtid: seat });
const START = { orders: HEX('a'), cast: HEX('c') };
const box = (db, hash = bo.hash(IPHONE), kind = 'orders') => db.bo_push_live_boxes.find((r) => r.token_hash === hash && r.kind === kind);
const pretendFirebase = async (fn) => {
  const push = require('../src/loyalty_push');
  const real = push.fcmReady;
  push.fcmReady = () => true;
  try { await fn(); } finally { push.fcmReady = real; }
};

async function modes() {
  const w = await world();
  const { db, sent, live, post, aps, next, quietFor, events } = w;
  const till = { token: seatToken('seat-1') };
  db.bo_till_seats.push({ id: 'seat-1', office: OFFICE, device_id: 'ipad-1', released_at: null });
  // The owner's iPad as it stands: signed up by an older Go, its mode reported long
  // ago, and a box on its Lock Screen from the server before this one.
  w.phone(IPHONE, 'ios', {}, { mode: null });
  db.bo_push_live.push({ token_hash: bo.hash(IPHONE), office: OFFICE, platform: 'ios', token: IPHONE, start_orders: START.orders, start_cast: START.cast });
  db.bo_push_live_boxes.push({ token_hash: bo.hash(IPHONE), kind: 'orders', office: OFFICE, ref: '', state: 'on', update_token: HEX('b'), started_ms: Date.now() - 60000, until_ms: null });
  db.bo_go_device_modes.push({ office: OFFICE, device_id: 'ipad-1', mode: 'ask', running: 'epos' });
  const before = { placedAt: new Date(Date.now() - 5 * 60000) };
  db.tickets.push(ticket('a', { ticketNo: '14', tableNumber: 7, ...before }));
  await live.sweep();
  const { apns } = await next('it is taken away');
  assert.deepStrictEqual([apns.live_activity_token, aps().event, aps()['content-state'].live, aps()['content-state'].act], [HEX('b'), 'end', 0, '']);
  assert.ok(aps()['dismissal-date'] <= aps().timestamp, 'now, and not in four minutes');
  assert.strictEqual(db.bo_push_live_boxes.length, 0);
  db.tickets.push(ticket('b', before));
  live.touched(OFFICE);
  await quietFor('an EPOS iPad has no kitchen box');
  // It opens again: its seat says which device it is.
  assert.strictEqual((await post('/api/push/live', { token: IPHONE, platform: 'ios', start: START }, till)).status, 201);
  assert.deepStrictEqual([db.bo_push_devices[0].device_id, db.bo_push_devices[0].seat_id], ['ipad-1', 'seat-1']);
  await quietFor('still an EPOS');
  ok('an iPad used as the EPOS gets no kitchen box, and one that stands there is taken away at once');

  // The same older Go is made a kitchen screen: a box, without opening anything.
  db.bo_go_device_modes[0].running = 'kitchen';
  notices.changed(OFFICE);
  await next('a kitchen screen');
  assert.strictEqual(aps().event, 'start');
  assert.strictEqual(aps().alert.sound, undefined, 'nobody is rung for orders that were there');
  // Set to EPOS in the back office before the box's token came: it goes when it can be spoken to.
  db.bo_go_device_modes[0].mode = 'epos';
  notices.changed(OFFICE);
  await quietFor('its token has not come');
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('d') }, till);
  await next('taken away');
  assert.deepStrictEqual([sent[sent.length - 1].message.apns.live_activity_token, aps().event], [HEX('d'), 'end']);
  // The back office's word stands above the app's own, and the app's above the last report.
  const hello = (body) => post('/api/push/device', { token: IPHONE, platform: 'ios', app: 'go', app_version: '1.3.19', device_id: 'not-this-one', ...body }, till);
  assert.strictEqual((await hello({ mode: 'kitchen', prefs: { kitchen: true } })).json.mode, 'epos');
  await quietFor('fixed as an EPOS');
  db.bo_go_device_modes[0].mode = 'ask';
  db.bo_go_device_modes[0].running = 'epos';
  const said = await hello({ mode: 'kitchen', prefs: { kitchen: true } });
  assert.deepStrictEqual([said.status, said.json.mode, said.json.sends], [201, 'kitchen', ['kitchen', 'tv']]);
  await next('the app says kitchen');
  assert.strictEqual(aps().event, 'start');
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('e') }, till);
  await next('its token');
  // Its switch.
  await hello({ mode: 'kitchen', prefs: { kitchen: false } });
  await next('switched off');
  assert.deepStrictEqual([aps().event, aps()['dismissal-date'] <= aps().timestamp], ['end', true]);
  db.tickets.push(ticket('c'));
  live.touched(OFFICE);
  await quietFor('off is off');
  await hello({ prefs: { kitchen: true } });
  await next('switched on, the mode left out: as it was');
  assert.strictEqual(aps().event, 'start');
  // A plan without a kitchen screen.
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('f') }, till);
  await next('its token');
  db.plan = 'tap';
  notices.changed(OFFICE);
  await next('locked');
  assert.strictEqual(aps().event, 'end');
  assert.deepStrictEqual(events().filter((e) => e === 'told'), [], 'and never an ordinary one beside a box');
  ok('the box follows the mode, whoever changed it, the switch and the plan, with Go open or closed');
  w.close();
}

async function ordinaryKitchen() {
  const w = await world();
  const { db, sent, live, next, quietFor, phone, events } = w;
  const kitchen = phone(PHONE, 'android');
  phone(`${PHONE}-epos`, 'android', {}, { mode: 'epos' });
  phone(`${PHONE}-old`, 'android', {}, { mode: null, device_id: 'old' });
  db.bo_go_device_modes.push({ office: OFFICE, device_id: 'old', mode: 'kitchen', running: 'kitchen' });
  phone(`${PHONE}-off`, 'android', { kitchen: false });
  phone(`${PHONE}-other-app`, 'android', { orders: true }, { app: 'scrumvx' });
  const a = ticket('a', { ticketNo: '14', tableNumber: 7 });
  db.tickets.push(a);
  live.touched(OFFICE);
  const first = await next('a new order');
  assert.deepStrictEqual(first, {
    token: PHONE,
    notification: { title: 'New order', body: 'Order 14 · Table 7' },
    data: { kind: 'kitchen', id: 'a' },
    android: { priority: 'HIGH', notification: { channel_id: 'vesopa_kitchen', color: '#536D08', tag: 'kitchen-a' } },
    apns: { payload: { aps: { sound: 'default' } } },
  });
  live.touched(OFFICE);
  await quietFor('once, and only to the one kitchen screen whose Go knows of it');
  // Two orders in one look are two notifications; being made is none; Ready takes the first one's place.
  db.tickets.push(ticket('b', { ticketNo: '15' }), ticket('c', { ticketNo: '16' }));
  live.touched(OFFICE);
  await until('one for each', () => sent.length === 3);
  await live.act({ o: OFFICE, k: 'order', i: 'b', a: 'start' });
  await sleep(180);
  assert.strictEqual(sent.length, 3, 'being made rings nobody');
  a.stations[0] = { station: 'kp1', status: 'done', doneAt: new Date() };
  live.touched(OFFICE);
  await until('ready', () => sent.length === 4);
  assert.deepStrictEqual([sent[3].message.notification.title, sent[3].message.android.notification.tag], ['Ready to go out', 'kitchen-a']);
  assert.ok(sent.every((s) => s.message.token === PHONE));
  // An iPhone with no boxes (before iOS 17.2) is told the same way.
  phone(IPHONE, 'ios');
  notices.changed(OFFICE);
  await sleep(150);
  assert.strictEqual(sent.length, 4, 'not of what was there before it');
  db.tickets.push(ticket('d'));
  live.touched(OFFICE);
  await until('both', () => sent.length === 6);
  assert.deepStrictEqual(sent.slice(4).map((s) => s.message.token).sort(), [IPHONE, PHONE].sort());
  // Go was deleted from the phone.
  w.answers.next = (m) => (m.token === PHONE ? 'gone' : 'ok');
  db.tickets.push(ticket('e'));
  live.touched(OFFICE);
  await until('refused', () => kitchen.disabled_at);
  assert.ok(events().every((e) => e === 'told'));
  ok('Android, and an iPhone with no boxes: one ordinary notification for each new order and each Ready');
  w.close();

  // Firebase cannot be reached for a moment: the order is told of when it can be, once.
  const f = await world();
  f.phone(PHONE, 'android');
  let down = 2;
  f.answers.next = () => (down-- > 0 ? 'later' : 'ok');
  f.db.tickets.push(ticket('a'));
  f.live.touched(OFFICE);
  await until('told', () => f.sent.some((s) => s.r === 'ok'));
  f.live.touched(OFFICE);
  await sleep(200);
  assert.deepStrictEqual(f.sent.map((s) => s.r), ['later', 'later', 'ok']);
  ok('a new order that Firebase could not take is tried again');
  f.close();

  // Nobody was a kitchen screen for an hour: the next one is not told of all that came meanwhile.
  const l = await world();
  const d = l.phone(PHONE, 'android');
  l.db.tickets.push(ticket('a'));
  l.live.touched(OFFICE);
  await l.next('told');
  d.mode = 'epos';
  notices.changed(OFFICE);
  l.clock.skew += 3600000;
  for (let i = 0; i < 5; i++) l.db.tickets.push(ticket(`m${i}`));
  l.live.touched(OFFICE);
  await l.quietFor('an EPOS now');
  d.mode = 'kitchen';
  l.clock.skew += 600000;
  notices.changed(OFFICE);
  await l.quietFor('a kitchen again: what is there already is on its board');
  ok('a device made a kitchen screen is told only of what comes from then on');
  l.close();
}

async function stuck() {
  // One order, and Go swiped out of the app switcher: the box's token never comes.
  const w = await world({ everyMs: 1 });
  const { db, sent, live, post, phone, aps, next, minutes, events } = w;
  phone(IPHONE, 'ios');
  await post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  db.tickets.push(ticket('a', { ticketNo: '14', tableNumber: 7 }));
  live.touched(OFFICE);
  await next('a start');
  await minutes(87);
  assert.deepStrictEqual(events(), ['start', 'asked', 'asked', 'asked'], 'one box, and three times Go is asked for its token');
  assert.deepStrictEqual(sent[1].message, { token: IPHONE, data: { kind: 'live.tokens' }, apns: { headers: { 'apns-push-type': 'background', 'apns-priority': '5' }, payload: { aps: { 'content-available': 1 } } } }, 'and shows nothing for it');
  assert.deepStrictEqual(sent.map((s) => s.minute), [0, 1, 5, 15]);
  // Go is opened: it reports the box, which is then put right.
  assert.strictEqual((await post('/api/push/live', { token: IPHONE, platform: 'ios', boxes: { orders: HEX('b'), cast: null } })).status, 201);
  await until('put right', () => events().includes('update'));
  assert.deepStrictEqual([aps().event, aps().alert, sent[sent.length - 1].message.apns.live_activity_token], ['update', undefined, HEX('b')]);
  await minutes(5);
  assert.strictEqual(events().filter((e) => e === 'start').length, 1);
  w.close();

  const five = await world({ everyMs: 1 });
  five.phone(IPHONE, 'ios');
  await five.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  five.db.tickets.push(ticket('a'));
  five.live.touched(OFFICE);
  await five.next('a start');
  await five.minutes(300);
  assert.deepStrictEqual(five.events(), ['start', 'asked', 'asked', 'asked']);
  ok('one order whose box\'s token does not come for five hours is one box, not one every half hour');

  // The server started again: the box is still known.
  const again = createGoLive({ pool: five.pool, secret: SECRET, tv: five.svc, kitchen: five.kitchen, now: five.now, everyMs: 1, settleMs: 2, log: { warn() {} }, firebase: () => true, languageOf: async () => 'en', send: async (message) => { five.sent.push({ message }); return 'ok'; } });
  five.db.tickets.push(ticket('b', { placedAt: new Date(five.now()) }));
  again.touched(OFFICE);
  await until('told', () => five.events().includes('told'));
  assert.strictEqual(five.events().filter((e) => e === 'start').length, 1);
  // Go says that none stands there: the next order may start one.
  assert.strictEqual((await five.post('/api/push/live', { token: IPHONE, platform: 'ios', boxes: { orders: 'zz' } })).status, 400);
  await five.post('/api/push/live', { token: IPHONE, platform: 'ios', boxes: { orders: null } });
  await until('one more', () => five.events().filter((e) => e === 'start').length === 2);
  // It has only just been started: none seen yet is not none.
  await five.post('/api/push/live', { token: IPHONE, platform: 'ios', boxes: { orders: null } });
  await five.minutes(5);
  assert.strictEqual(five.events().filter((e) => e === 'start').length, 2);
  // Nor is a box forgotten before Apple has taken it off the Lock Screen: twelve hours.
  five.db.tickets.length = 0;
  five.clock.skew += 11 * 3600000;
  await five.minutes(1);
  assert.strictEqual(box(five.db).state, 'starting');
  five.clock.skew += 3600000;
  await five.minutes(1);
  assert.strictEqual(five.db.bo_push_live_boxes.length, 0);
  ok('a restart starts no second one; Go saying that none stands, or twelve hours, does');
  five.close();

  // New orders meanwhile.
  const m = await world({ everyMs: 1 });
  const d = m.phone(IPHONE, 'ios');
  await m.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  const a = ticket('a', { ticketNo: '14' });
  m.db.tickets.push(a);
  m.live.touched(OFFICE);
  await m.next('a start');
  m.clock.skew += 60000;
  m.db.tickets.push(ticket('b', { ticketNo: '15', placedAt: new Date(m.now()) }));
  m.live.touched(OFFICE);
  await until('asked', () => m.events().includes('asked'));
  await sleep(60);
  assert.deepStrictEqual(m.events(), ['start', 'asked'], 'the token may still come');
  await m.minutes(2);
  assert.deepStrictEqual(m.events(), ['start', 'asked', 'told'], 'it did not: said in the ordinary way, once');
  assert.deepStrictEqual([m.sent[2].message.notification, m.sent[2].message.data], [{ title: 'New order', body: 'Order 15 · Counter' }, { kind: 'kitchen', id: 'b' }]);
  a.stations[0] = { station: 'kp1', status: 'done', doneAt: new Date(m.now()) };
  m.live.touched(OFFICE);
  await until('ready', () => m.events().length === 4);
  assert.deepStrictEqual(m.sent[3].message.notification, { title: 'Ready to go out', body: 'Order 14 · Counter' });
  await m.minutes(1);
  assert.strictEqual(m.events().length, 4);
  // Ready pressed on that box, which cannot say so: the phone that pressed it is not rung for it.
  await m.live.act({ o: OFFICE, k: 'order', i: 'b', a: 'ready', d: bo.hash(IPHONE).slice(0, 10) });
  await m.minutes(2);
  assert.strictEqual(m.events().filter((e) => e === 'told').length, 2, 'its own press');
  // Switched off, or an EPOS: not a word.
  d.prefs = JSON.stringify({ kitchen: false });
  notices.changed(OFFICE);
  m.db.tickets.push(ticket('c', { placedAt: new Date(m.now()) }));
  m.live.touched(OFFICE);
  await m.minutes(1);
  Object.assign(d, { prefs: '{}', mode: 'epos' });
  notices.changed(OFFICE);
  m.db.tickets.push(ticket('e', { placedAt: new Date(m.now()) }));
  m.live.touched(OFFICE);
  await m.minutes(1);
  assert.strictEqual(m.events().filter((e) => e === 'told').length, 2);
  d.mode = 'kitchen';
  notices.changed(OFFICE);
  await sleep(50);
  // A Go from before the modes, on an iPad set to kitchen: it is told as well.
  Object.assign(d, { mode: null, device_id: 'ipad-1' });
  m.db.bo_go_device_modes.push({ office: OFFICE, device_id: 'ipad-1', mode: 'kitchen', running: 'kitchen' });
  notices.changed(OFFICE);
  await sleep(50);
  const older = m.events().length;
  m.db.tickets.push(ticket('o', { placedAt: new Date(m.now()) }));
  m.live.touched(OFFICE);
  await until('told', () => m.events().length > older);
  assert.strictEqual(m.events()[older], 'told');
  // The token has come: the box says it from now on.
  await m.post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('b') });
  await until('an update', () => m.events().includes('update'));
  const n = m.events().filter((e) => e === 'told').length;
  m.db.tickets.push(ticket('f', { ticketNo: '19', placedAt: new Date(m.now()) }));
  m.live.touched(OFFICE);
  await until('in the box', () => m.sent[m.sent.length - 1].message.apns.payload.aps['content-state']?.number === '19');
  assert.strictEqual(m.events().filter((e) => e === 'told').length, n);
  assert.strictEqual(m.events().filter((e) => e === 'start').length, 1);
  ok('while the box cannot be changed, each new order and each Ready is one ordinary notification');
  m.close();

  // The TV's box is the same.
  const tv = await world({ everyMs: 1 });
  tv.phone(IPHONE, 'ios', {}, { mode: 'epos' });
  await tv.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  const { json } = await tv.post('/till/play/cast/token', { role: 'kitchen', tv: 'Counter TV', fcm: IPHONE, platform: 'ios' });
  await tv.socket(json.token);
  await tv.next('a start');
  await tv.minutes(87);
  assert.deepStrictEqual(tv.events(), ['start', 'asked', 'asked', 'asked']);
  // Stopped, and Go opened much later: the box still goes.
  await tv.post('/live/act', { t: json.act.stop }, { token: null });
  await tv.minutes(45);
  await tv.post('/api/push/live/activity', { token: IPHONE, kind: 'cast', update: HEX('d') });
  await until('ended', () => tv.events().includes('end'));
  assert.strictEqual(tv.db.bo_push_live_boxes.length, 0);
  ok('and so is the TV\'s box: one, however long, and ended when it can be');
  tv.close();
}

async function signedOut() {
  const w = await world();
  const { db, sent, live, post, aps, next, quietFor, events } = w;
  const hello = async (token, o) => {
    assert.strictEqual((await post('/api/push/device', { token, platform: 'ios', app: 'go', mode: 'kitchen', prefs: { kitchen: true }, ...o }, o && o.as)).status, 201);
    await post('/api/push/live', { token, platform: 'ios', start: START }, o && o.as);
  };
  await hello(IPHONE);
  db.tickets.push(ticket('a'));
  live.touched(OFFICE);
  await next('a start');
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('b') });
  await next('its token');
  // Somebody else's sign-in cannot take it away.
  const other = { token: jwt.sign({ scope: 'terminal', office: OTHER }, SECRET) };
  await post('/api/push/device/remove', { token: IPHONE }, other);
  assert.strictEqual(box(db).state, 'on');
  await post('/api/push/device/remove', { token: IPHONE });
  assert.deepStrictEqual([db.bo_push_live.length, db.bo_push_live_boxes.length], [0, 0]);
  db.tickets.push(ticket('b'));
  live.touched(OFFICE);
  await quietFor('signed out');
  await hello(IPHONE);
  await next('signed in again');
  assert.strictEqual(aps().event, 'start');
  ok('signed out: nothing more; signed in again: its box is back with the next order');

  // Switched to another venue, whether or not it could say goodbye to this one.
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('d') });
  await next('its token');
  await hello(IPHONE, { as: other });
  assert.deepStrictEqual([db.bo_push_devices[0].office, db.bo_push_live_boxes.length], [OTHER, 0]);
  db.tickets.push(ticket('theirs', { office: OTHER, tableNumber: 3 }));
  live.touched(OTHER);
  await next('the other venue\'s');
  assert.deepStrictEqual([aps().event, aps()['content-state'].place, box(db).office], ['start', 'Table 3', OTHER]);
  assert.ok(sent.length && events().every((e) => e !== 'told'), 'and no ordinary notification beside any of it');
  w.close();
  // A row left behind by the server before this one, of a venue it is not in.
  const l = await world();
  l.phone(IPHONE, 'ios');
  l.db.bo_push_live_boxes.push({ token_hash: bo.hash(IPHONE), kind: 'orders', office: OTHER, ref: '', state: 'on', update_token: HEX('9'), started_ms: Date.now(), until_ms: null });
  l.db.tickets.push(ticket('a'));
  await l.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  await l.next('a start');
  assert.deepStrictEqual([l.events(), box(l.db).office], [['start'], OFFICE]);
  ok('another venue: its own orders and its own box, at once');

  // Its seat was given back on the Devices page: it cannot sign out by itself any more.
  await l.post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('b') });
  await l.next('its token');
  l.db.bo_push_devices[0].seat_id = 'seat-9';
  l.db.bo_till_seats.push({ id: 'seat-9', office: OFFICE, device_id: 'ipad', released_at: new Date() });
  await l.minutes(1);
  await l.next('taken away');
  assert.strictEqual(l.aps().event, 'end');
  assert.ok(l.db.bo_push_devices[0].disabled_at);
  l.db.tickets.push(ticket('b'));
  l.live.touched(OFFICE);
  await l.quietFor('signed out by the back office');
  ok('a device signed out in the back office loses its box and is told no more');
  l.close();

  // Firebase gave the iPad another token: one iPad, one box.
  const m = await world();
  const NEW = 'an-iphone:'.padEnd(60, 'n');
  m.phone(IPHONE, 'ios');
  await m.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  m.db.tickets.push(ticket('a'));
  m.live.touched(OFFICE);
  await m.next('a start');
  await m.post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('b') });
  await m.next('its token');
  // An older Go says it only by the start token, a new one by its device id.
  m.phone(NEW, 'ios');
  await m.post('/api/push/live', { token: NEW, platform: 'ios', start: START });
  assert.deepStrictEqual([m.db.bo_push_live.map((r) => r.token), box(m.db, bo.hash(NEW)).update_token, box(m.db)], [[NEW], HEX('b'), undefined]);
  assert.ok(m.db.bo_push_devices[0].disabled_at);
  m.db.tickets.push(ticket('b', { ticketNo: '15' }));
  m.live.touched(OFFICE);
  const up = await m.next('the same box');
  assert.deepStrictEqual([up.token, up.apns.live_activity_token, m.events().filter((e) => e === 'start').length], [NEW, HEX('b'), 1]);
  m.db.bo_push_devices[1].device_id = 'ipad-1';
  const NEWER = 'an-iphone:'.padEnd(60, 'q');
  await m.post('/api/push/device', { token: NEWER, platform: 'ios', app: 'go', device_id: 'ipad-1', mode: 'kitchen', prefs: { kitchen: true } });
  assert.deepStrictEqual(m.db.bo_push_devices.map((x) => Boolean(x.disabled_at)), [true, true, false]);
  assert.strictEqual(box(m.db, bo.hash(NEWER)).update_token, HEX('b'));
  await m.post('/api/push/live', { token: NEWER, platform: 'ios', start: START });
  assert.strictEqual(box(m.db, bo.hash(NEWER)).state, 'on');
  // Deleted and put back: the same iPad, but its boxes were deleted with Go.
  const BACK = 'an-iphone:'.padEnd(60, 'z');
  m.caughtUp();
  await m.post('/api/push/device', { token: BACK, platform: 'ios', app: 'go', device_id: 'ipad-1', mode: 'kitchen', prefs: { kitchen: true } });
  await m.post('/api/push/live', { token: BACK, platform: 'ios', start: { orders: HEX('7') } });
  await until('a new box', () => m.sent.some((s) => s.message.token === BACK && s.message.apns.payload.aps.event === 'start'));
  assert.strictEqual(m.sent.filter((s) => s.message.token === BACK && s.message.apns.live_activity_token === HEX('7')).length, 1);
  ok('another token from Firebase is the same iPad: its box goes with it, and no second one starts');
  m.close();
}

async function swiped() {
  const w = await world();
  const { db, live, post, aps, next, quietFor, phone, clock } = w;
  phone(IPHONE, 'ios');
  await post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  db.tickets.push(ticket('a'));
  live.touched(OFFICE);
  await next('a start');
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('b') });
  await next('its token');
  assert.strictEqual((await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: null, was: 'zz' })).status, 400);
  assert.deepStrictEqual(await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: null, was: HEX('9') }), { status: 200, json: { ok: true } });
  assert.strictEqual(box(db).state, 'on');
  db.tickets.push(ticket('b', { ticketNo: '9' }));
  live.touched(OFFICE);
  await next('the good box goes on');
  assert.deepStrictEqual([aps().event, aps()['content-state'].number], ['update', '9']);
  clock.skew += 6 * 60000;
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: null, was: HEX('b') });
  assert.strictEqual(box(db).state, 'gone');
  db.tickets.push(ticket('c'));
  live.touched(OFFICE);
  await quietFor('swiped away');
  ok('an old copy swiped away changes nothing; the box itself swiped away stays away');
  w.close();

  // After seven and a half hours a new box takes over, once the old one is ended.
  const r = await world();
  r.phone(IPHONE, 'ios');
  await r.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  const t = ticket('a');
  r.db.tickets.push(t);
  r.live.touched(OFFICE);
  await r.next('a start');
  await r.post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('b') });
  await r.next('its token');
  r.sent.length = 0;
  r.caughtUp();
  r.clock.skew += 7.6 * 3600000;
  t.placedAt = new Date(r.now());
  const answers = ['failed', 'unsure', 'ok'];
  r.answers.next = () => answers.shift() || 'ok';
  await r.minutes(3);
  assert.deepStrictEqual(r.events(), ['end', 'end', 'end', 'start']);
  ok('at the change of box the old one is ended first, tried again until it is');
  r.close();
}

async function crossing() {
  const w = await world();
  const { db, live, post, phone, events, aps, answers } = w;
  phone(IPHONE, 'ios');
  await post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  await sleep(100);
  // Firebase is slow: the box's token is here before its answer is.
  let answer;
  let asked = false;
  answers.next = () => { asked = true; return new Promise((go) => { answer = go; }); };
  db.tickets.push(ticket('a'));
  live.touched(OFFICE);
  await until('being sent', () => asked);
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('b') });
  answers.next = null;
  answer('ok');
  await until('an update', () => events().includes('update'));
  assert.deepStrictEqual([box(db).state, box(db).update_token], ['on', HEX('b')]);
  db.tickets.push(ticket('b', { ticketNo: '15' }));
  live.touched(OFFICE);
  await until('the next one', () => aps()['content-state'].number === '15');
  assert.strictEqual(events().filter((e) => e === 'start').length, 1);
  // An update to a box Go has just replaced is refused: the new one is not taken for swiped away.
  asked = false;
  answers.next = () => { asked = true; return new Promise((go) => { answer = go; }); };
  db.tickets.push(ticket('c'));
  live.touched(OFFICE);
  await until('being sent', () => asked);
  await post('/api/push/live/activity', { token: IPHONE, kind: 'orders', update: HEX('d') });
  answers.next = null;
  answer('gone');
  await until('the kept box', () => w.sent[w.sent.length - 1].message.apns.live_activity_token === HEX('d'));
  assert.deepStrictEqual([box(db).state, box(db).update_token], ['on', HEX('d')]);
  w.close();

  // No answer in time: it may be there. A plain refusal: it is not.
  for (const [said, starts] of [['unsure', 1], ['failed', 2]]) {
    const u = await world();
    u.phone(IPHONE, 'ios');
    await u.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
    u.answers.next = (m) => (m.apns.live_activity_token ? said : 'ok');
    u.db.tickets.push(ticket('a'));
    u.live.touched(OFFICE);
    await until('a start', () => u.events().includes('start'));
    await sleep(80);
    u.answers.next = null;
    u.live.touched(OFFICE);
    await sleep(200);
    assert.strictEqual(u.events().filter((e) => e === 'start').length, starts, said);
    assert.strictEqual(box(u.db).state, 'starting');
    u.close();
  }
  ok('a slow Firebase loses no token and starts no second box; a refusal is tried again');
}

async function tvSwitch() {
  const w = await world();
  const { db, sent, live, post, socket, phone, next, quietFor, aps } = w;
  const d = phone(IPHONE, 'ios', {}, { mode: 'epos' });
  await post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  const { json } = await post('/till/play/cast/token', { role: 'customer', tv: 'Counter TV', fcm: IPHONE, platform: 'ios' });
  await socket(json.token);
  await next('its box, on an EPOS too');
  assert.strictEqual(aps()['attributes-type'], 'CastAttributes');
  await post('/api/push/live/activity', { token: IPHONE, kind: 'cast', update: HEX('d') });
  await next('its token');
  d.prefs = JSON.stringify({ tv: false });
  notices.changed(OFFICE);
  await next('switched off');
  assert.deepStrictEqual([aps().event, aps()['dismissal-date'] <= aps().timestamp], ['end', true]);
  assert.ok(live.casts.get(json.id).on && !live.casts.get(json.id).over, 'the TV goes on');
  db.tickets.push(ticket('a'));
  live.touched(OFFICE);
  await quietFor('off');
  // Android: told once that it is over, then nothing, and shown again when it is switched on.
  const a = phone(PHONE, 'android', {}, { mode: 'epos' });
  notices.changed(OFFICE);
  const two = await post('/till/play/cast/token', { role: 'kitchen', tv: 'Bar TV', fcm: PHONE, platform: 'android' });
  await socket(two.json.token);
  assert.strictEqual((await next('on')).data.on, '1');
  a.prefs = JSON.stringify({ tv: false });
  notices.changed(OFFICE);
  assert.strictEqual((await next('off')).data.on, '0');
  db.tickets.push(ticket('b'));
  live.touched(OFFICE);
  await quietFor('no more');
  assert.ok(live.casts.has(two.json.id));
  a.prefs = '{}';
  notices.changed(OFFICE);
  assert.strictEqual((await next('on again')).data.on, '1');
  assert.ok(sent.length);
  ok('the TV\'s own switch: its box goes, the TV stays on, in any mode');
  w.close();
}

/** A TV goes on while the phone that put it there does not stay the same. */
async function tvMoves() {
  const w = await world();
  const { db, sent, live, post, socket, next, quietFor } = w;
  const hello = (token, platform, as) => post('/api/push/device', { token, platform, app: 'go', mode: 'epos' }, as);
  await hello(PHONE, 'android');
  const { json } = await post('/till/play/cast/token', { role: 'customer', tv: 'Counter TV', fcm: PHONE, platform: 'android' });
  await socket(json.token);
  assert.strictEqual((await next('on')).data.on, '1');
  await post('/api/push/device/remove', { token: PHONE });
  assert.strictEqual((await next('signed out')).data.on, '0');
  await hello(PHONE, 'android', { token: jwt.sign({ scope: 'terminal', office: OTHER }, SECRET) });
  db.tickets.push(ticket('a'));
  live.touched(OFFICE);
  await quietFor('the phone is another venue\'s now');
  assert.ok(live.casts.get(json.id).on, 'the TV goes on');
  assert.strictEqual(sent.length, 2);
  w.close();
  ok('a phone that went to another venue hears no more of the first one\'s TV');

  // Firebase gave the iPad another token while its box stands.
  const m = await world();
  const NEW = 'an-iphone:'.padEnd(60, 'n');
  const own = (token) => m.post('/api/push/device', { token, platform: 'ios', app: 'go', device_id: 'ipad-1', mode: 'epos' });
  await own(IPHONE);
  await m.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  const tv = (await m.post('/till/play/cast/token', { role: 'customer', tv: 'Counter TV', fcm: IPHONE, platform: 'ios' })).json;
  await m.socket(tv.token);
  await m.next('a start');
  await m.post('/api/push/live/activity', { token: IPHONE, kind: 'cast', update: HEX('d') });
  await m.next('its token');
  await own(NEW);
  await m.post('/api/push/live', { token: NEW, platform: 'ios', start: START });
  await m.post('/live/act', { t: tv.act.stop }, { token: null });
  await until('the box goes with the TV', () => m.events().includes('end'));
  const { message } = m.sent.find((s) => s.message.apns.payload.aps.event === 'end');
  assert.deepStrictEqual([message.token, message.apns.live_activity_token, m.db.bo_push_live_boxes.length], [NEW, HEX('d'), 0]);
  assert.strictEqual(m.db.bo_live_casts[0].token, NEW);
  m.close();

  // The TV is off, its box cannot be ended yet, and this server starts again.
  const r = await world();
  r.phone(IPHONE, 'ios', {}, { mode: 'epos' });
  await r.post('/api/push/live', { token: IPHONE, platform: 'ios', start: START });
  const off = (await r.post('/till/play/cast/token', { role: 'customer', tv: 'Counter TV', fcm: IPHONE, platform: 'ios' })).json;
  await r.socket(off.token);
  await r.next('a start');
  await r.post('/live/act', { t: off.act.stop }, { token: null });
  Object.assign(r.db.bo_push_live_boxes[0], { state: 'on', update_token: HEX('d') });
  const after = await world({ db: r.db });
  await after.live.resume();
  await after.live.sweep();
  await until('ended after the restart', () => after.events().includes('end'));
  assert.strictEqual(after.db.bo_push_live_boxes.length, 0);
  r.close();
  after.close();
  ok('and its box goes when the TV does, with another token from Firebase or after a restart');
}

async function safety() {
  const w = await world();
  const { db, post, live, sent } = w;
  // A signed button of this venue cannot touch another's order.
  db.tickets.push(ticket('theirs', { office: OTHER }));
  assert.deepStrictEqual((await post('/live/act', { t: signAct(SECRET, { office: OFFICE, kind: 'order', id: 'theirs', act: 'ready' }) }, { token: null })).json, { ok: true });
  await post('/live/act', { t: signAct(SECRET, { office: OFFICE, kind: 'order', id: 'theirs', act: 'start' }) }, { token: null });
  assert.strictEqual(db.tickets[0].stations[0].status, 'open');
  assert.strictEqual(db.bo_live_orders.length, 0);
  // Nor its TV.
  const theirs = live.begin(OTHER, { role: 'kitchen', tv: 'Their TV', fcm: PHONE, platform: 'android' });
  await post('/live/act', { t: signAct(SECRET, { office: OFFICE, kind: 'tv', id: theirs.id, act: 'customer' }) }, { token: null });
  assert.strictEqual(live.casts.get(theirs.id).role, 'kitchen');
  // Guessing: sixty tries a minute from one address, and then no more.
  let refused = 0;
  for (let i = 0; i < 70; i++) if ((await post('/live/act', { t: 'a.b' }, { token: null, ip: '10.9.9.9' })).status === 429) refused++;
  assert.strictEqual(refused, 10);
  assert.strictEqual((await post('/live/act', { t: 'a.b' }, { token: null, ip: '10.9.9.8' })).status, 401);
  ok('one venue\'s button never touches another\'s order or TV, and guessing is limited');

  // The tables are missing: casting works, nothing throws, nothing is sent.
  db.broken = true;
  live.casts.clear();
  const { json } = await post('/till/play/cast/token', { role: 'kitchen', tv: 'TV', fcm: PHONE, platform: 'android' });
  assert.ok(json.token && json.id);
  await live.paid({ id: 'x', email: OFFICE, total_minor: 5 });
  await live.paid(null);
  await live.sweep();
  w.close();
  const none = await world({ firebase: false });
  none.phone(IPHONE, 'ios');
  none.db.tickets.push(ticket('a'));
  none.live.touched(OFFICE);
  await none.live.paid({ id: 'bill-a', email: OFFICE, total_minor: 5 });
  await sleep(100);
  assert.strictEqual(none.sent.length + sent.length, 0);
  none.close();
  ok('no tables and no Firebase: no box, and nothing breaks');
}

async function ordinary() {
  const fs = require('fs'); const os = require('os'); const path = require('path');
  const { privateKey } = require('crypto').generateKeyPairSync('rsa', { modulusLength: 2048, privateKeyEncoding: { type: 'pkcs8', format: 'pem' }, publicKeyEncoding: { type: 'spki', format: 'pem' } });
  const file = path.join(os.tmpdir(), `fcm-${process.pid}.json`);
  fs.writeFileSync(file, JSON.stringify({ project_id: 'p', client_email: 'e@p', private_key: privateKey }));
  process.env.FCM_SA_FILE = file;
  const real = global.fetch;
  const bodies = [];
  global.fetch = async (url, o) => { if (/oauth2/.test(url)) return { ok: true, json: async () => ({ access_token: 'x', expires_in: 3600 }) }; bodies.push(JSON.parse(o.body)); return { ok: true }; };
  try {
    const push = require('../src/loyalty_push');
    const say = (kind) => ({ title: 'T', body: 'B', url: '/v2/', id: `${kind}-1`, kind });
    for (const [kind, color] of [['orders', '#536D08'], ['sales', '#1E7F4B'], ['refunds', '#BE3136'], ['offline', '#A85F00'], ['daily', '#2463BE']]) {
      assert.strictEqual(await push.sendFcm({ endpoint: 't' }, say(kind), { which: 'go' }), 'ok');
      const { message } = bodies.pop();
      assert.deepStrictEqual(message.android, { notification: { channel_id: `vesopa_${kind}`, color, tag: `${kind}-1` } });
      assert.deepStrictEqual(message.notification, { title: 'T', body: 'B' }, 'an older Go still shows it');
      assert.deepStrictEqual(message.apns, { payload: { aps: { sound: 'default' } } }, 'heard on an iPhone and iPad');
      assert.deepStrictEqual(message.data, { id: `${kind}-1`, link: '', url: '/v2/', open: '', kind });
    }
    await push.sendFcm({ endpoint: 't' }, { ...say('sales'), image: 'https://x/y.png' });
    const club = bodies.pop().message;
    assert.deepStrictEqual([club.android, club.apns], [{ notification: { image: 'https://x/y.png' } }, undefined], 'a club\'s own app: as before');
    await push.sendFcm({ endpoint: 't' }, say('delivery'), { which: 'go' });
    assert.deepStrictEqual(bodies.pop().message.android, { notification: {} });
    // No answer in time is not a no: the message may be on its way.
    const late = () => { const e = new Error('too late'); e.name = 'TimeoutError'; throw e; };
    const answers = global.fetch;
    global.fetch = async (url, o) => (/oauth2/.test(url) ? answers(url, o) : late());
    assert.strictEqual(await push.sendFcmMessage({ token: 't' }, { which: 'go' }), 'unsure');
    global.fetch = async () => { throw new Error('no network'); };
    assert.strictEqual(await push.sendFcmMessage({ token: 't' }, { which: 'go' }), 'later');
    global.fetch = async (url) => (/oauth2/.test(url) ? late() : { ok: false, status: 401 });
    assert.strictEqual(await push.sendFcmMessage({ token: 't' }, { which: 'go' }), 'later', 'refused, and then no new sign-in: it never went');
    // What is wrong with the message or the phone, and what is wrong with Firebase or us.
    const { warn } = console;
    console.warn = () => {};
    try {
      for (const [status, text, want] of [[400, 'bad image', 'failed'], [400, 'The registration token is not valid', 'gone'], [404, '', 'gone'], [403, 'SENDER_ID_MISMATCH', 'failed'], [429, '', 'later'], [503, '', 'later']]) {
        global.fetch = async (url, o) => (/oauth2/.test(url) ? answers(url, o) : { ok: false, status, text: async () => text });
        assert.strictEqual(await push.sendFcmMessage({ token: 't' }, { which: 'go' }), want, `${status} ${text}`);
      }
    } finally { console.warn = warn; }
  } finally { global.fetch = real; fs.unlinkSync(file); }
  assert.strictEqual(placeOf({ tableNumber: 7 }, { table: 'Bwrdd' }), 'Bwrdd 7');
  assert.strictEqual(placeOf({ note: 'Rhys' }, { counter: 'Counter' }), 'Rhys', 'Go: a bill by name');
  assert.strictEqual(placeOf({ ticketNo: 'A1B2C3', note: 'nut allergy' }, { counter: 'Counter' }), 'Counter', 'a till\'s note is not a name');
  ok('ordinary notifications: a channel, a colour, a tag and a sound for Go, nothing new for a club\'s app; whose fault a failure is is said');
}

(async () => {
  console.log('Live notifications\n');
  await signatures();
  await android();
  await iphone();
  await iphoneTv();
  await pretendFirebase(async () => {
    await modes();
    await ordinaryKitchen();
    await stuck();
    await signedOut();
    await swiped();
    await crossing();
    await tvSwitch();
    await tvMoves();
  });
  await safety();
  await ordinary();
  console.log(`\n${passed} checks passed`);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
