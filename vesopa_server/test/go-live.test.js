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
function fakePool() {
  const db = { bo_push_live: [], bo_push_live_boxes: [], bo_live_casts: [], bo_live_orders: [], bo_push_devices: [], tickets: [] };
  const KEYS = { bo_push_live: ['token_hash'], bo_push_live_boxes: ['token_hash', 'kind'], bo_live_casts: ['id'], bo_live_orders: ['ticket_id'], bo_push_devices: ['token_hash'] };
  const run = async (sql, args = []) => {
    if (db.broken) { const e = new Error('no such table'); e.code = 'ER_NO_SUCH_TABLE'; throw e; }
    if (/CREATE TABLE|ALTER TABLE/.test(sql)) return [[]];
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
      if (!had) db[m[1]].push(row);
      else for (const c of cols) if (new RegExp(`\\b${c} = (VALUES|COALESCE)`).test(sql) && !(row[c] == null && /COALESCE/.test(sql) && /^start_/.test(c))) had[c] = row[c];
      return [{ affectedRows: 1 }];
    }
    m = /(SELECT|DELETE|UPDATE).*?\b(bo_\w+)/s.exec(sql);
    const list = m && db[m[2]];
    if (!list) return [[]];
    if (m[1] === 'UPDATE') { for (const r of list) if (r.token_hash === args[args.length - 1]) r[/SET (\w+)/.exec(sql)[1]] = null; return [{}]; }
    const where = (/WHERE ([\s\S]*)$/.exec(sql) || [, ''])[1];
    let i = 0;
    const tests = where.split(/ AND | OR /).filter(Boolean).map((w) => {
      const c = /^\W*(\w+)/.exec(w)[1];
      if (/ IN \(/.test(w)) { const n = (w.match(/\?/g) || []).length; const set = args.slice(i, i + n); i += n; return (r) => set.includes(r[c]); }
      if (/IS NULL/.test(w)) return (r) => r[c] == null;
      if (/<> '/.test(w)) return (r) => r[c] !== /'(\w+)'/.exec(w)[1];
      const v = args[i++];
      return / > /.test(w) ? (r) => r[c] > v : / < /.test(w) ? (r) => r[c] < v : (r) => r[c] === v;
    });
    const hit = (r) => (/ OR /.test(where) ? tests.some((t) => t(r)) : tests.every((t) => t(r)));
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

async function world({ everyMs = 60, goneMs = 90000, firebase = true, modes, language = 'en' } = {}) {
  const pool = fakePool();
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
    pool, secret: SECRET, tv: svc, kitchen, broadcast, now, everyMs, settleMs: 2, goneMs, paidMs: 300, log: { warn() {} },
    firebase: () => firebase, languageOf: async () => language,
    send: async (message, { which }) => { assert.strictEqual(which, 'go'); const r = answers.next ? answers.next(message) : 'ok'; sent.push({ at: Date.now(), message, r }); return r; },
  });
  svc.useLive(live);
  const app = express();
  app.set('trust proxy', 1);
  app.use(express.json());
  const logged = [];
  app.use((req, res, next) => { res.on('finish', () => logged.push([req.path, JSON.stringify(req.body)])); next(); });
  app.use(live.router);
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
  const phone = (token, platform, prefs = {}) => { db.bo_push_devices.push({ token_hash: bo.hash(token), office: OFFICE, platform, token, prefs: JSON.stringify(prefs), user_id: null, disabled_at: null }); };
  const close = () => { for (const c of wss.clients) c.terminate(); wss.close(); server.close(); server.closeAllConnections(); };
  return { pool, db, sent, answers, pushes, clock, now, svc, live, post, socket, claims, phone, logged, close, port };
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
  for (let i = 0; i < 10; i++) { db.tickets.push(ticket(`n${i}`)); live.touched(OFFICE); await sleep(5); }
  await until('the busy moment', () => sent.length === 2);
  assert.ok(sent[1].at - sent[0].at >= 240, `${sent[1].at - sent[0].at} ms apart`);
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
  const { db, sent, live, post, clock, phone } = w;
  const venue = [];
  const aps = (i = sent.length - 1) => sent[i].message.apns.payload.aps;
  const next = async (what) => { const n = sent.length; await until(what, () => sent.length > n); return sent[sent.length - 1].message; };
  const quietFor = async (what, t = 180) => { const n = sent.length; await sleep(t); assert.strictEqual(sent.length, n, what); };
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
  await quietFor('nothing new since it started', 150).catch(() => {}); // it may be told once more
  db.tickets.push(d);
  await live.paid({ id: 'bill-d', email: OFFICE, total_minor: 1000 });
  await until('paid', () => aps()['content-state'].stage === 3);
  assert.deepStrictEqual([aps().event, aps()['content-state'].amount, aps()['content-state'].live, aps()['content-state'].act], ['update', '£10.00', 1, '']);
  await until('back to the live one', () => aps()['content-state'].stage === 0 && aps()['content-state'].place === 'Table 3');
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
  db.bo_push_devices[0].prefs = JSON.stringify({ orders: false });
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
  phone(IPHONE, 'ios', { orders: false });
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
      assert.deepStrictEqual(message.data, { id: `${kind}-1`, link: '', url: '/v2/', open: '', kind });
    }
    await push.sendFcm({ endpoint: 't' }, { ...say('sales'), image: 'https://x/y.png' });
    assert.deepStrictEqual(bodies.pop().message.android, { notification: { image: 'https://x/y.png' } }, 'a club\'s own app: as before');
    await push.sendFcm({ endpoint: 't' }, say('delivery'), { which: 'go' });
    assert.deepStrictEqual(bodies.pop().message.android, { notification: {} });
  } finally { global.fetch = real; fs.unlinkSync(file); }
  assert.strictEqual(placeOf({ tableNumber: 7 }, { table: 'Bwrdd' }), 'Bwrdd 7');
  assert.strictEqual(placeOf({ note: 'Rhys' }, { counter: 'Counter' }), 'Rhys', 'Go: a bill by name');
  assert.strictEqual(placeOf({ ticketNo: 'A1B2C3', note: 'nut allergy' }, { counter: 'Counter' }), 'Counter', 'a till\'s note is not a name');
  ok('ordinary notifications: a channel, a colour and a tag for Go, nothing new for a club\'s app');
}

(async () => {
  console.log('Live notifications\n');
  await signatures();
  await android();
  await iphone();
  await iphoneTv();
  await safety();
  await ordinary();
  console.log(`\n${passed} checks passed`);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
