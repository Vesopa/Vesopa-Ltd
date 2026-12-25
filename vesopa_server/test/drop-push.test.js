'use strict';
/**
 * Vesopa Drop's live order notifications (src/drop_push.js, drop_push_send.js).
 * Runs against a real MariaDB/MySQL (skips when none is reachable), with an
 * Apple and a Google of its own on this machine: nothing leaves it.
 */
process.env.NODE_ENV = 'test'; // the sweep is run by hand here, not by the clock

const assert = require('assert');
const crypto = require('crypto');
const fs = require('fs');
const http = require('http');
const http2 = require('http2');
const os = require('os');
const path = require('path');
const express = require('express');
const jwt = require('jsonwebtoken');
const mysql = require('mysql2/promise');

const push = require('../src/drop_push');
const { createSender, tryKeys } = require('../src/drop_push_send');
const { dropAccountRoutes } = require('../src/drop_accounts');

const DB = process.env.DROP_PUSH_TEST_DB || 'vesopa_drop_push_selftest';
const USER = process.env.DINEIN_TEST_USER || 'root';
const PASS = process.env.DINEIN_TEST_PASS || '';
const HOST = process.env.DINEIN_TEST_HOST || '127.0.0.1';

let passed = 0;
let failed = 0;
async function check(name, fn) {
  try {
    await fn();
    passed++;
    console.log(`  ok  ${name}`);
  } catch (e) {
    failed++;
    console.error(`  FAIL  ${name}`);
    console.error(`        ${String(e.stack).split('\n').slice(0, 14).join('\n        ')}`);
    process.exitCode = 1;
  }
}

// ------------------------------------------------------------- Apple and Google, here

/** APNs: HTTP/2, one POST per message. `answer(token, n)` decides, else it is a yes. */
async function fakeApple(settings = {}) {
  const got = [];
  const apple = { got, answer: null, sessions: 0, open: 0 };
  const server = http2.createServer({ settings });
  server.on('session', (s) => {
    apple.sessions++;
    apple.open++;
    s.on('close', () => { apple.open--; });
    s.on('error', () => {});
  });
  server.on('stream', (stream, headers) => {
    let raw = '';
    stream.on('error', () => {});
    stream.on('data', (c) => { raw += c; });
    stream.on('end', async () => {
      if (stream.aborted || stream.destroyed || !raw) return; // the connection was cut
      const token = headers[':path'].replace('/3/device/', '');
      const r = { token, method: headers[':method'], path: headers[':path'], headers, body: JSON.parse(raw), at: Date.now() / 1000 };
      got.push(r);
      const a = (apple.answer && await apple.answer(token, r)) || { status: 200 };
      if (a.cut) stream.session.destroy();
      if (a.hang || stream.destroyed) return;
      stream.respond({ ':status': a.status, 'apns-id': 'x' });
      stream.end(a.reason ? JSON.stringify({ reason: a.reason }) : '');
    });
  });
  await new Promise((r) => { server.listen(0, '127.0.0.1', r); });
  apple.url = `http://127.0.0.1:${server.address().port}`;
  apple.close = () => server.close();
  return apple;
}

async function fakeGoogle() {
  const google = { got: [], signIns: [], answer: null, signInAnswer: null };
  const server = http.createServer((req, res) => {
    let raw = '';
    req.on('data', (c) => { raw += c; });
    req.on('end', async () => {
      if (req.url === '/token') {
        google.signIns.push(new URLSearchParams(raw));
        const a = google.signInAnswer || { status: 200, body: { access_token: `access-${google.signIns.length}`, expires_in: 3600 } };
        res.writeHead(a.status, { 'Content-Type': 'application/json' });
        return res.end(JSON.stringify(a.body || {}));
      }
      const r = { url: req.url, method: req.method, auth: req.headers.authorization, body: JSON.parse(raw), at: Date.now() / 1000 };
      google.got.push(r);
      const a = (google.answer && await google.answer(r)) || { status: 200, body: { name: 'x' } };
      res.writeHead(a.status, { 'Content-Type': 'application/json' });
      return res.end(JSON.stringify(a.body || {}));
    });
  });
  await new Promise((r) => { server.listen(0, '127.0.0.1', r); });
  google.url = `http://127.0.0.1:${server.address().port}`;
  google.close = () => { server.closeAllConnections(); server.close(); };
  return google;
}

function call(base, url, body, { ip, raw } = {}) {
  return new Promise((resolve, reject) => {
    const payload = raw === undefined ? JSON.stringify(body) : raw;
    const req = http.request(base + url, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload), ...(ip ? { 'X-Forwarded-For': ip } : {}),
      },
    }, (res) => {
      let text = '';
      res.on('data', (c) => { text += c; });
      res.on('end', () => {
        let parsed = text;
        try { parsed = JSON.parse(text); } catch { /* not JSON */ }
        resolve({ status: res.statusCode, body: parsed });
      });
    });
    req.on('error', reject);
    req.end(payload);
  });
}

// The restaurants' own tables, as much of them as this module reads. The status
// list and the delivery columns are the schema's (schema_menu_dinein*.sql).
const VENUE_TABLES = `
CREATE TABLE offices (id INT PRIMARY KEY, name VARCHAR(255) NOT NULL) ENGINE=InnoDB;
CREATE TABLE dinein_venue (office_id INT PRIMARY KEY, slug VARCHAR(80), display_name VARCHAR(120)) ENGINE=InnoDB;
CREATE TABLE dinein_orders (
  id INT AUTO_INCREMENT PRIMARY KEY, public_id CHAR(32) NOT NULL, office_id INT NOT NULL,
  status ENUM('awaiting_payment','placed','accepted','ready','served','rejected','cancelled') NOT NULL DEFAULT 'placed',
  status_note VARCHAR(300) NULL, total_minor INT NOT NULL DEFAULT 0,
  placed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  fulfilment VARCHAR(12) NULL, delivery_state VARCHAR(12) NULL, driver_name VARCHAR(120) NULL,
  UNIQUE KEY (public_id)) ENGINE=InnoDB AUTO_INCREMENT=101;
`;

async function main() {
  console.log('\nVesopa Drop order notifications\n');
  let admin;
  try {
    admin = await mysql.createConnection({ host: HOST, user: USER, password: PASS, multipleStatements: true });
  } catch (e) {
    console.log('  -- no database reachable, skipping (' + e.code + ')');
    return;
  }
  await admin.query(`DROP DATABASE IF EXISTS \`${DB}\``);
  await admin.query(`CREATE DATABASE \`${DB}\` CHARACTER SET utf8mb4`);
  await admin.end();
  const conn = await mysql.createConnection({ host: HOST, user: USER, password: PASS, database: DB, multipleStatements: true });
  await conn.query(VENUE_TABLES);
  await conn.query("INSERT INTO offices VALUES (1, 'Vesopa Ltd'), (2, 'Kebab House'), (3, 'Pontardawe RFC')");
  await conn.query("INSERT INTO dinein_venue VALUES (1, 'vesopa-kitchen', 'The Vesopa Kitchen'), (2, 'kebab-house', ' '), (3, 'pontardawe-rfc', 'Pontardawe RFC')");
  const schema = fs.readFileSync(path.join(__dirname, '..', 'schema', 'schema_drop_push.sql'), 'utf8');

  const apple = await fakeApple();
  const sandbox = await fakeApple();
  const google = await fakeGoogle();
  const p8 = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const rsa = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
  const pem = (k) => k.export({ type: 'pkcs8', format: 'pem' });
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'drop-push-'));
  const saFile = path.join(dir, 'sa.json');
  fs.writeFileSync(saFile, JSON.stringify({ project_id: 'drop-test', client_email: 'sender@drop-test.example', private_key: pem(rsa.privateKey) }));
  const env = { APNS_KEY_ID: 'KEY1234567', APNS_TEAM_ID: 'TEAM123456', APNS_PRIVATE_KEY: pem(p8.privateKey).split('\n').join('\\n'), FCM_SA_FILE: saFile };

  const logs = [];
  const warn = (text) => logs.push(text);
  const senderWith = (more = {}, e = env) => createSender({
    env: e, apnsProduction: apple.url, apnsSandbox: sandbox.url, fcm: google.url, googleSignIn: `${google.url}/token`, timeoutMs: 400, warn, ...more,
  });
  const sender = senderWith();
  const newPool = () => mysql.createPool({ host: HOST, user: USER, password: PASS, database: DB, connectionLimit: 10 });
  const pool = newPool();

  const servers = [];
  async function serve(router, { parsedAlready = false } = {}) {
    const app = express();
    app.set('trust proxy', 1); // as server.js
    if (parsedAlready) app.use(express.json({ limit: '1mb', verify: (req, _res, buf) => { req.rawBody = buf; } }));
    app.use(router);
    const s = await new Promise((r) => { const l = app.listen(0, '127.0.0.1', () => r(l)); });
    servers.push(s);
    return `http://127.0.0.1:${s.address().port}`;
  }
  const noLimit = () => true;
  const base = await serve(push.dropPushRoutes({ pool, sender, allow: noLimit, warn }));
  const post = (what, body, o) => call(base, `/api/public/drop/push/${what}`, body, o);
  const { sweep, clean } = push.createSweep({ pool, sender, warn });

  // ---- small helpers

  let made = 0;
  const hex = (n = 64) => crypto.randomBytes(n / 2).toString('hex');
  const fcmToken = () => `${crypto.randomBytes(11).toString('base64url')}:APA91b${crypto.randomBytes(100).toString('base64url')}`;
  async function order({ status = 'placed', delivery = false, state = delivery ? 'waiting' : null, office = 1, driver = null, note = null } = {}) {
    const pid = crypto.createHash('md5').update(`order${++made}`).digest('hex');
    const [r] = await conn.query(
      'INSERT INTO dinein_orders (public_id, office_id, status, fulfilment, delivery_state, driver_name, status_note) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [pid, office, status, delivery ? 'delivery' : null, state, driver, note]
    );
    return { id: r.insertId, pid };
  }
  const move = (o, set) => conn.query('UPDATE dinein_orders SET ? WHERE id = ?', [set, o.id]);
  const watch = async (o, token, kind = 'apns') => {
    const r = await post('watch', { kind, token, order: o.pid });
    assert.strictEqual(r.status, 200, JSON.stringify(r.body));
    return r.body;
  };
  const rowsOf = async (o) => (await conn.query('SELECT * FROM drop_push_watch WHERE dinein_order_id = ? ORDER BY id', [o.id]))[0];
  const rowOf = async (o) => (await rowsOf(o))[0];
  /** Let the waiting time of every row that is waiting pass. */
  const wait = () => conn.query('UPDATE drop_push_watch SET next_try_at = UTC_TIMESTAMP() WHERE next_try_at IS NOT NULL');
  const fresh = async () => {
    await conn.query('DELETE FROM drop_push_watch');
    for (const f of [apple, sandbox, google]) { f.got.length = 0; f.answer = null; }
    google.signInAnswer = null;
    logs.length = 0;
  };
  /** The iPhone has a live card, and the first silent push that puts it right has gone. */
  async function liveCard(o, token) {
    const live = hex(160);
    assert.deepStrictEqual((await post('live', { token, order: o.pid, live_token: live })).body, { ok: true });
    await sweep();
    apple.got.length = 0;
    return live;
  }
  const topics = (list) => list.map((r) => r.headers['apns-push-type']);
  const near = (n, want, by = 5) => assert.ok(Math.abs(Number(n) - want) <= by, `${n} is not near ${want}`);

  // ------------------------------------------------------------- before the schema

  await check('before the table exists: the routes say so in plain words, the sweep is quiet, signing in works', async () => {
    const o = await order();
    for (const [what, body] of [
      ['watch', { kind: 'apns', token: hex(), order: o.pid }],
      ['live', { token: hex(), order: o.pid, live_token: null }],
      ['off', { token: hex() }],
    ]) {
      const r = await post(what, body);
      assert.strictEqual(r.status, 503, what);
      assert.deepStrictEqual(r.body, { error: 'Order updates are not available just now.' });
    }
    assert.deepStrictEqual(await sweep(), { missing: true });
    assert.deepStrictEqual(logs, []);
    // On the clock: said once, however often it looks.
    const said = [];
    const real = console.warn;
    console.warn = (t) => said.push(t);
    try {
      const own = newPool();
      const running = push.startDropPush({ pool: own, sender, every: 10 });
      assert.strictEqual(push.startDropPush({ pool: own, sender, every: 10 }), null, 'started twice');
      await new Promise((r) => { setTimeout(r, 200); });
      running.stop();
      await own.end();
    } finally {
      console.warn = real;
    }
    assert.deepStrictEqual(said, ['[drop push] waiting for schema_drop_push.sql: no order notifications until then']);
    // Through the router the live server mounts.
    const drop = await serve(dropAccountRoutes({ pool, secret: 's', sendMail: async () => true }));
    assert.strictEqual((await call(drop, '/api/public/drop/signout', {})).status, 200);
    // process.env has no keys here, so it is 503 before the table is even asked for.
    assert.strictEqual((await call(drop, '/api/public/drop/push/watch', { kind: 'apns', token: hex(), order: o.pid })).status, 503);
    assert.strictEqual((await call(drop, '/api/public/drop/push/off', { token: hex() })).status, 503);
  });

  await check('the schema runs twice, changes no other table, and holds the longest addresses', async () => {
    const tables = async () => (await conn.query('SHOW TABLES'))[0].map((r) => Object.values(r)[0]).sort();
    const before = await tables();
    await conn.query(schema);
    const o = await order();
    await conn.query(
      "INSERT INTO drop_push_watch (dinein_order_id, kind, token, token_hash, live_token, last_key, created_at) VALUES (?, 'fcm', ?, ?, ?, 'placed', UTC_TIMESTAMP())",
      [o.id, 'x'.repeat(4096), 'h'.repeat(64), 'a'.repeat(512)]
    );
    await conn.query(schema);
    assert.deepStrictEqual((await tables()).filter((t) => !before.includes(t)), ['drop_push_watch']);
    const row = await rowOf(o);
    assert.strictEqual(row.token.length, 4096);
    assert.strictEqual(row.live_token.length, 512);
    const [fk] = await conn.query('SELECT CONSTRAINT_NAME FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = ?', [DB]);
    assert.strictEqual(fk.length, 0);
  });

  // ------------------------------------------------------------- the words

  await check('every row of the stage table, word for word', async () => {
    const K = 'The Vesopa Kitchen';
    const row = (x) => ({ id: 412, public_id: 'p'.repeat(32), venue_name: K, status_note: null, driver_name: null, fulfilment: null, delivery_state: null, ...x });
    const D = { fulfilment: 'delivery', delivery_state: 'waiting' };
    const table = [
      // collection
      [{ status: 'awaiting_payment' }, 'paying', 'Waiting for payment', `${K} gets your order once you have paid.`, 0, 4, 'active', false, false],
      [{ status: 'placed' }, 'placed', 'Sent to the restaurant', `Waiting for ${K} to accept it.`, 1, 4, 'active', false, false],
      [{ status: 'accepted' }, 'accepted', 'Being prepared', `${K} is making your order.`, 2, 4, 'active', true, false],
      [{ status: 'ready' }, 'ready', 'Ready to collect', `Order 412 is ready at ${K}.`, 3, 4, 'active', true, false],
      [{ status: 'served' }, 'served', 'Collected. Enjoy!', `Thank you for ordering from ${K}.`, 4, 4, 'done', false, true],
      // delivery
      [{ ...D, status: 'awaiting_payment' }, 'paying', 'Waiting for payment', `${K} gets your order once you have paid.`, 0, 5, 'active', false, false],
      [{ ...D, status: 'placed' }, 'placed', 'Sent to the restaurant', `Waiting for ${K} to accept it.`, 1, 5, 'active', false, false],
      [{ ...D, status: 'accepted' }, 'accepted', 'Being prepared', `${K} is making your order.`, 2, 5, 'active', true, false],
      [{ ...D, status: 'ready', delivery_state: 'assigned' }, 'packed', 'Ready, waiting for the driver', `Order 412 is packed at ${K}.`, 3, 5, 'active', false, false],
      [{ ...D, status: 'served' }, 'packed', 'Ready, waiting for the driver', `Order 412 is packed at ${K}.`, 3, 5, 'active', false, false],
      [{ ...D, status: 'accepted', delivery_state: 'out', driver_name: ' Sam  Jones ' }, 'out', 'On its way to you', 'Sam is bringing your order.', 4, 5, 'active', true, false],
      [{ ...D, status: 'served', delivery_state: 'out' }, 'out', 'On its way to you', 'Your driver is on the way.', 4, 5, 'active', true, false],
      [{ ...D, status: 'ready', delivery_state: 'delivered' }, 'delivered', 'Delivered. Enjoy!', `Thank you for ordering from ${K}.`, 5, 5, 'done', true, true],
      [{ ...D, status: 'ready', delivery_state: 'failed' }, 'failed', 'The driver could not deliver', `Please call ${K} about order 412.`, 4, 5, 'problem', true, false],
      // stopped: status wins over the driver, as in the app
      [{ ...D, status: 'rejected', delivery_state: 'failed', status_note: ' Out of\nbread. ' }, 'rejected', 'The restaurant could not take this order', 'Out of bread.', 2, 5, 'stopped', true, true],
      [{ status: 'rejected' }, 'rejected', 'The restaurant could not take this order', `Please call ${K} if you need help.`, 2, 4, 'stopped', true, true],
      [{ status: 'cancelled', status_note: 'Cancelled by the customer' }, 'cancelled', 'Order cancelled', 'Cancelled by the customer', 2, 4, 'stopped', true, true],
      [{ status: 'cancelled' }, 'cancelled', 'Order cancelled', `Please call ${K} if you need help.`, 2, 4, 'stopped', true, true],
    ];
    for (const [o, key, headline, detail, stage, stages, state, alert, finished] of table) {
      const r = row(o);
      assert.strictEqual(push.keyOf(r), key, JSON.stringify(o));
      // 2: the step it had reached, which the stopped ones keep.
      const m = push.messageOf(r, key, push.STAGES[key].stage == null ? { stage: 2 } : {});
      assert.deepStrictEqual(m, {
        order: 'p'.repeat(32), number: 412, restaurant: K, delivery: o.fulfilment === 'delivery', key, headline, detail, stage, stages, state, alert, finished,
      });
    }
    assert.deepStrictEqual(new Set(table.map((t) => t[1])), new Set(Object.keys(push.STAGES)), 'a stage is not covered');
    // A restaurant with no name still makes sentences.
    assert.strictEqual(push.messageOf(row({ venue_name: null, status: 'accepted' }), 'accepted').detail, 'The restaurant is making your order.');
    assert.strictEqual(push.messageOf(row({ venue_name: null, status: 'placed' }), 'placed').detail, 'Waiting for the restaurant to accept it.');
  });

  /** The app's own half, when this server sits in the whole repository. */
  const appSource = (file) => {
    const at = path.join(__dirname, '..', '..', 'vesopa_drop', 'lib', 'data', file);
    return fs.existsSync(at) ? fs.readFileSync(at, 'utf8') : null;
  };

  await check('the app has the same headline, sentence and step for every stage', async () => {
    const src = appSource('orders.dart');
    if (!src) return;
    const between = (from, to) => src.slice(src.indexOf(from), src.indexOf(to, src.indexOf(from)));
    // "'ready' || 'packed' => 3," as [['ready', 'packed'], '3'].
    const arms = (text) => [...text.matchAll(/((?:'\w+'(?:\s*\|\|\s*)?)+|_)\s*=>\s*([\s\S]*?),\n/g)]
      .map(([, keys, value]) => [[...keys.matchAll(/\w+/g)].map(([k]) => (k === '_' ? 'placed' : k)), value]);
    const o = { number: 412, venue: 'Kebab House' };
    const said = (text) => text.replaceAll('$number', '412').replace(/\$(venue|starting)/g, 'Kebab House').replaceAll('${delivery!.driver}', 'Sam');
    const seen = { detail: new Set(), stage: new Set() };
    for (const [keys, value] of arms(between('String detailAt(', '  /// How many steps'))) {
      const sentences = [...value.matchAll(/'((?:[^'\\]|\\.){15,})'/g)].map(([, t]) => said(t)).filter((t) => !t.startsWith('['));
      for (const key of keys) {
        seen.detail.add(key);
        const mine = key === 'out' ? [push.STAGES.out.detail(o), push.STAGES.out.detail({ ...o, driver: 'Sam' })] : [push.STAGES[key].detail(o)];
        assert.deepStrictEqual(sentences.sort(), mine.sort(), key);
      }
    }
    for (const [keys, value] of arms(between('int get stage =>', '  /// `active`'))) {
      for (const key of keys) {
        if (push.STAGES[key].stage == null) continue; // the app works it out from the order's times
        seen.stage.add(key);
        assert.strictEqual(Number(value), push.STAGES[key].stage, key);
      }
    }
    for (const [key, s] of Object.entries(push.STAGES)) {
      assert.ok(src.includes(`'${s.headline}'`), `${key}: ${s.headline}`);
      assert.ok(seen.detail.has(key), `${key}: no sentence in the app`);
      if (s.stage != null) assert.ok(seen.stage.has(key), `${key}: no step in the app`);
    }
  });

  await check('a restaurant is called what the app calls it, not what its tills do', async () => {
    const src = appSource('pilot.dart');
    if (src) {
      const theirs = [...src.matchAll(/'([\w-]+)': PilotVenue\(\s*name: '([^']+)'/g)].map(([, slug, name]) => [slug, name]);
      assert.deepStrictEqual([...push.DROP_NAMES], theirs);
    }
    await conn.query(schema);
    await fresh();
    const o = await order({ status: 'placed', office: 3 });
    const [iphone, android] = [hex(), fcmToken()];
    await watch(o, iphone);
    await watch(o, android, 'fcm');
    await move(o, { status: 'accepted' });
    await sweep();
    assert.strictEqual(apple.got[0].body.aps.alert.body, 'Scrum V Café & Bistro is making your order.');
    assert.strictEqual(google.got[0].body.message.data.restaurant, 'Scrum V Café & Bistro');
    assert.strictEqual(google.got[0].body.message.data.detail, 'Scrum V Café & Bistro is making your order.');
  });

  // ------------------------------------------------------------- the routes

  await check('watch: what is asked for must make sense', async () => {
    await fresh();
    const o = await order();
    const bads = [
      {}, { kind: 'apns', order: o.pid }, { kind: 'web', token: hex(), order: o.pid }, { kind: 'apns', token: 'not hex at all!!', order: o.pid },
      { kind: 'apns', token: 'ab12', order: o.pid }, { kind: 'apns', token: 'a'.repeat(201), order: o.pid }, { kind: 'fcm', token: 'short', order: o.pid },
      { kind: 'fcm', token: 'a b'.repeat(20), order: o.pid }, { kind: 'fcm', token: 'x'.repeat(4097), order: o.pid }, { kind: 'fcm', token: { a: 1 }, order: o.pid },
      { kind: 'apns', token: hex(), order: "x' OR 1=1" }, { kind: 'apns', token: hex() },
    ];
    for (const b of bads) {
      const r = await post('watch', b);
      assert.strictEqual(r.status, 400, JSON.stringify(b).slice(0, 80));
      assert.ok(/^[A-Z][a-zA-Z' ]+\.$/.test(r.body.error), r.body.error);
    }
    assert.strictEqual((await post('watch', { kind: 'apns', token: hex(), order: 'z'.repeat(32) })).status, 404);
    assert.strictEqual((await post('watch', null, { raw: '{"kind":' })).status, 400);
    assert.strictEqual((await post('watch', { kind: 'apns', token: hex(), order: o.pid, more: 'x'.repeat(9000) })).status, 400);
    assert.strictEqual((await rowsOf(o)).length, 0);
    // The longest Android address is fine.
    assert.strictEqual((await post('watch', { kind: 'fcm', token: 'x'.repeat(4096), order: o.pid })).status, 200);
    assert.strictEqual((await rowOf(o)).token.length, 4096);
  });

  await check('watch: behind server.js, which has read the body already, the size still counts', async () => {
    const o = await order();
    const inner = await serve(push.dropPushRoutes({ pool, sender, allow: noLimit, warn }), { parsedAlready: true });
    const ok = await call(inner, '/api/public/drop/push/watch', { kind: 'apns', token: hex(), order: o.pid });
    assert.deepStrictEqual([ok.status, ok.body], [200, { ok: true, key: 'placed', finished: false }]);
    assert.strictEqual((await call(inner, '/api/public/drop/push/watch', { kind: 'apns', token: hex(), order: o.pid, more: 'x'.repeat(9000) })).status, 400);
  });

  await check('watch: the stage it is at counts as told, and asking again keeps everything', async () => {
    await fresh();
    const o = await order({ status: 'accepted' });
    const token = hex();
    assert.deepStrictEqual(await watch(o, token), { ok: true, key: 'accepted', finished: false });
    await sweep();
    assert.strictEqual(apple.got.length, 0, 'told what the person was looking at');
    const live = await liveCard(o, token);
    await move(o, { status: 'ready' });
    // Asked again before the sweep has seen the change: it still has to be told.
    assert.strictEqual((await watch(o, token.toUpperCase())).key, 'ready');
    const rows = await rowsOf(o);
    assert.strictEqual(rows.length, 1, 'the same phone twice');
    assert.strictEqual(rows[0].last_key, 'accepted');
    assert.strictEqual(rows[0].live_token, live);
    await sweep();
    assert.strictEqual(apple.got.length, 1);
    assert.strictEqual(apple.got[0].body.aps['content-state'].headline, 'Ready to collect');
  });

  await check('watch: a finished order answers finished and keeps nothing', async () => {
    await fresh();
    for (const [o, key] of [
      [{ status: 'served' }, 'served'], [{ status: 'cancelled' }, 'cancelled'], [{ status: 'rejected' }, 'rejected'],
      [{ status: 'ready', delivery: true, state: 'delivered' }, 'delivered'],
    ]) {
      const made1 = await order(o);
      assert.deepStrictEqual(await watch(made1, hex()), { ok: true, key, finished: true });
      assert.strictEqual((await rowsOf(made1)).length, 0);
    }
    // But a phone already following is still told how it ended.
    const o = await order({ status: 'ready' });
    const token = fcmToken();
    await watch(o, token, 'fcm');
    await move(o, { status: 'served' });
    assert.strictEqual((await watch(o, token, 'fcm')).finished, true);
    await sweep();
    assert.deepStrictEqual(google.got.map((g) => g.body.message.data.key), ['served']);
  });

  await check('watch: two at once make one row', async () => {
    await fresh();
    const o = await order();
    const token = hex();
    const all = await Promise.all(Array.from({ length: 8 }, () => post('watch', { kind: 'apns', token, order: o.pid })));
    assert.deepStrictEqual(all.map((r) => r.status), Array(8).fill(200));
    assert.strictEqual((await rowsOf(o)).length, 1);
  });

  await check('limits: 6 devices an order, 20 unfinished orders a device', async () => {
    await fresh();
    const o = await order();
    const phones = Array.from({ length: 7 }, () => hex());
    for (const t of phones.slice(0, 6)) await watch(o, t);
    const r = await post('watch', { kind: 'apns', token: phones[6], order: o.pid });
    assert.strictEqual(r.status, 429);
    assert.strictEqual(r.body.error, 'This order is already being followed on 6 devices.');
    await watch(o, phones[0]); // one of the six may ask again
    const busy = hex();
    let first = null;
    for (let i = 0; i < 20; i++) {
      const x = await order();
      first = first || x;
      await watch(x, busy);
    }
    const extra = await order();
    assert.strictEqual((await post('watch', { kind: 'apns', token: busy, order: extra.pid })).status, 429);
    // One finishes, and there is room again.
    await move(first, { status: 'served' });
    await sweep();
    await watch(extra, busy);
  });

  await check('limits: 60 calls in ten minutes from one connection, and others go on', async () => {
    const limited = await serve(push.dropPushRoutes({ pool, sender, warn }));
    const off = (ip) => call(limited, '/api/public/drop/push/off', { token: hex() }, { ip });
    for (let i = 0; i < 60; i++) assert.strictEqual((await off('10.0.0.1')).status, 200);
    const r = await off('10.0.0.1');
    assert.strictEqual(r.status, 429);
    assert.ok(/^Too many requests/.test(r.body.error));
    assert.strictEqual((await off('1.2.3.4, 10.0.0.1')).status, 429, 'an address the caller made up counts for nothing');
    assert.strictEqual((await off('10.0.0.2')).status, 200);
  });

  await check('limits: the window passes, and only so many connections are remembered', async () => {
    const allow = push.callLimit(2, 1000, 3);
    assert.deepStrictEqual([allow('a', 0), allow('a', 1), allow('a', 2), allow('a', 1000), allow('a', 1001)], [true, true, false, true, true]);
    for (let i = 0; i < 50; i++) allow(`c${i}`, 1100);
    assert.strictEqual(allow.size(), 3);
    allow('later', 5000);
    assert.strictEqual(allow.size(), 1, 'old windows are let go');
    const from = (ip) => push.connectionOf({ ip });
    assert.strictEqual(from('::ffff:10.1.2.3'), '10.1.2.3');
    assert.strictEqual(from('2a00:1:2:3:4:5:6:7'), '2a00:1:2:3');
    assert.strictEqual(from('2a00:1:2:3::9'), '2a00:1:2:3');
    assert.strictEqual(from('2a00:1::9'), '2a00:1:0:0');
    assert.strictEqual(from('::1'), '0:0:0:0');
    assert.strictEqual(from(undefined), '');
  });

  await check('live: only for an order this device follows; null when the card was closed', async () => {
    await fresh();
    const o = await order();
    const token = hex();
    assert.strictEqual((await post('live', { token, order: o.pid, live_token: hex(160) })).status, 404);
    await watch(o, token);
    assert.strictEqual((await post('live', { token: hex(), order: o.pid, live_token: hex(160) })).status, 404);
    assert.strictEqual((await post('live', { token, order: o.pid, live_token: 'zz' })).status, 400);
    assert.strictEqual((await post('live', { token, order: o.pid, live_token: 'a'.repeat(513) })).status, 400);
    assert.strictEqual((await post('live', { token, order: 'no', live_token: null })).status, 400);
    assert.deepStrictEqual((await post('live', { token, order: o.pid, live_token: 'AB'.repeat(256) })).body, { ok: true });
    assert.strictEqual((await rowOf(o)).live_token, 'ab'.repeat(256));
    assert.deepStrictEqual((await post('live', { token, order: o.pid, live_token: null })).body, { ok: true });
    assert.strictEqual((await rowOf(o)).live_token, null);
    await sweep();
    assert.strictEqual(apple.got.length, 0, 'a closed card was sent to');
    await move(o, { status: 'accepted' });
    await sweep();
    assert.deepStrictEqual(topics(apple.got), ['alert'], 'a closed card is not a no to notifications');
  });

  await check('live: a new card is put right once, without a sound; the same one again is nothing new', async () => {
    await fresh();
    // The restaurant accepts by itself before Apple has given the card its address.
    const o = await order({ status: 'placed' });
    const token = hex();
    await watch(o, token);
    await move(o, { status: 'accepted' });
    await sweep();
    assert.deepStrictEqual(topics(apple.got), ['alert']);
    const live = hex(160);
    await post('live', { token, order: o.pid, live_token: live });
    await sweep();
    assert.deepStrictEqual(topics(apple.got), ['alert', 'liveactivity']);
    assert.strictEqual(apple.got[1].body.aps['content-state'].headline, 'Being prepared');
    assert.strictEqual(apple.got[1].body.aps.alert, undefined, 'said twice');
    assert.strictEqual(apple.got[1].headers['apns-priority'], '5');
    await post('live', { token, order: o.pid, live_token: live });
    await sweep();
    assert.strictEqual(apple.got.length, 2);
    assert.strictEqual((await rowOf(o)).next_try_at, null);
  });

  await check('live: a card that gets its address while the plain alert is on its way is put right too', async () => {
    await fresh();
    const o = await order({ status: 'ready' });
    const token = hex();
    const live = hex(160);
    await watch(o, token);
    await move(o, { status: 'served', status_note: null });
    await move(o, { status: 'rejected' }); // any ending that alerts
    apple.answer = async (t) => {
      if (t === token) await post('live', { token, order: o.pid, live_token: live });
      return { status: 200 };
    };
    await sweep();
    assert.strictEqual((await rowOf(o)).finished_at, null);
    await sweep();
    assert.deepStrictEqual(topics(apple.got), ['alert', 'liveactivity']);
    assert.strictEqual(apple.got[1].body.aps.event, 'end');
    assert.strictEqual(apple.got[1].body.aps.alert, undefined);
    assert.ok((await rowOf(o)).finished_at);
  });

  await check('off: one order, or the whole device, and only that device', async () => {
    await fresh();
    const [a, b] = [await order(), await order()];
    const [me, other] = [hex(), fcmToken()];
    for (const o of [a, b]) { await watch(o, me); await watch(o, other, 'fcm'); }
    assert.strictEqual((await post('off', { token: 'x' })).status, 400);
    assert.strictEqual((await post('off', { token: me, order: 'bad id' })).status, 400);
    assert.strictEqual((await rowsOf(a)).length + (await rowsOf(b)).length, 4, 'a slip must not switch everything off');
    assert.deepStrictEqual((await post('off', { token: me, order: 'z'.repeat(32) })).body, { ok: true });
    assert.strictEqual((await rowsOf(a)).length + (await rowsOf(b)).length, 4);
    assert.deepStrictEqual((await post('off', { token: me, order: a.pid })).body, { ok: true });
    assert.deepStrictEqual([(await rowsOf(a)).length, (await rowsOf(b)).length], [1, 2]);
    assert.deepStrictEqual((await post('off', { token: me.toUpperCase() })).body, { ok: true });
    assert.deepStrictEqual((await rowsOf(b)).map((r) => r.kind), ['fcm']);
    assert.deepStrictEqual((await post('off', { token: other })).body, { ok: true });
    assert.deepStrictEqual((await post('off', { token: other })).body, { ok: true }, 'twice is fine');
    await move(a, { status: 'accepted' });
    await sweep();
    assert.strictEqual(apple.got.length + google.got.length, 0);
  });

  await check('no keys: watch says so, off still works, rows wait untold and the rest of the sweep goes on', async () => {
    await fresh();
    const o = await order();
    const none = senderWith({}, {});
    const noKeys = await serve(push.dropPushRoutes({ pool, sender: none, allow: noLimit, warn }));
    for (const [kind, token] of [['apns', hex()], ['fcm', fcmToken()]]) {
      const r = await call(noKeys, '/api/public/drop/push/watch', { kind, token, order: o.pid });
      assert.deepStrictEqual([r.status, r.body], [503, { error: 'Order updates are not available just now.' }]);
    }
    assert.strictEqual((await call(noKeys, '/api/public/drop/push/off', { token: hex() })).status, 200);
    // Keys that are there but broken count as none.
    assert.strictEqual(senderWith({}, { ...env, APNS_PRIVATE_KEY: 'rubbish' }).ready('apns'), false);
    assert.strictEqual(senderWith({}, { ...env, APNS_PRIVATE_KEY: '', APNS_KEY_PATH: path.join(dir, 'gone.p8') }).ready('apns'), false);
    assert.strictEqual(senderWith({}, { ...env, FCM_SA_FILE: path.join(dir, 'gone.json') }).ready('fcm'), false);
    // A key in a file beside the app, as the live server has it.
    fs.writeFileSync(path.join(dir, 'key.p8'), pem(p8.privateKey));
    assert.strictEqual(senderWith({}, { ...env, APNS_PRIVATE_KEY: '', APNS_KEY_PATH: path.join(dir, 'key.p8') }).ready('apns'), true);
    await watch(o, hex());
    await watch(o, fcmToken(), 'fcm');
    await move(o, { status: 'accepted' });
    const half = push.createSweep({ pool, sender: senderWith({}, { ...env, FCM_SA_FILE: '' }), warn });
    await half.sweep();
    assert.strictEqual(apple.got.length, 1);
    assert.strictEqual(google.got.length, 0);
    // The keys come back, and so does the message.
    await sweep();
    assert.strictEqual(google.got.length, 1);
  });

  // ------------------------------------------------------------- what is sent, exactly

  await check('iPhone alert: the exact message, address and headers', async () => {
    await fresh();
    const o = await order({ status: 'placed' });
    const token = hex().toUpperCase();
    await watch(o, token);
    await move(o, { status: 'accepted' });
    await sweep();
    assert.strictEqual(apple.got.length, 1);
    const [r] = apple.got;
    assert.strictEqual(r.method, 'POST');
    assert.strictEqual(r.path, `/3/device/${token}`);
    assert.strictEqual(r.headers['apns-topic'], 'com.vesopa.drop');
    assert.strictEqual(r.headers['apns-push-type'], 'alert');
    assert.strictEqual(r.headers['apns-priority'], '10');
    assert.strictEqual(r.headers['apns-collapse-id'], `drop-${o.id}`);
    near(r.headers['apns-expiration'], r.at + 3600);
    const claims = jwt.verify(r.headers.authorization.replace(/^bearer /, ''), p8.publicKey, { algorithms: ['ES256'], complete: true });
    assert.strictEqual(claims.header.kid, 'KEY1234567');
    assert.strictEqual(claims.payload.iss, 'TEAM123456');
    assert.deepStrictEqual(r.body, {
      aps: { alert: { title: 'Being prepared', body: 'The Vesopa Kitchen is making your order.' }, sound: 'default', 'thread-id': o.pid },
      order: o.pid,
      key: 'accepted',
    });
    assert.strictEqual(sandbox.got.length, 0);
  });

  await check('Live Activity: the exact messages, moving, silent and ending', async () => {
    await fresh();
    const o = await order({ status: 'accepted', delivery: true, office: 2 });
    const token = hex();
    await watch(o, token);
    const live = await liveCard(o, token);
    const card = (headline, detail, stage, state) => ({ headline, detail, stage, stages: 5, state });

    await move(o, { status: 'ready' }); // packed: quiet
    await sweep();
    let r = apple.got[0];
    assert.strictEqual(apple.got.length, 1);
    assert.strictEqual(r.path, `/3/device/${live}`);
    assert.strictEqual(r.headers['apns-topic'], 'com.vesopa.drop.push-type.liveactivity');
    assert.strictEqual(r.headers['apns-push-type'], 'liveactivity');
    assert.strictEqual(r.headers['apns-priority'], '5');
    assert.strictEqual(r.headers['apns-collapse-id'], undefined);
    near(r.body.aps.timestamp, r.at);
    near(r.body.aps['stale-date'], r.at + 7200);
    assert.deepStrictEqual(r.body, {
      aps: {
        timestamp: r.body.aps.timestamp,
        event: 'update',
        'content-state': card('Ready, waiting for the driver', `Order ${o.id} is packed at Kebab House.`, 3, 'active'),
        'stale-date': r.body.aps['stale-date'],
      },
    });

    await move(o, { delivery_state: 'out', driver_name: 'Sam Jones' });
    await sweep();
    r = apple.got[1];
    assert.strictEqual(apple.got.length, 2, 'the plain alert was sent as well');
    assert.strictEqual(r.headers['apns-priority'], '10');
    assert.deepStrictEqual(r.body, {
      aps: {
        timestamp: r.body.aps.timestamp,
        event: 'update',
        'content-state': card('On its way to you', 'Sam is bringing your order.', 4, 'active'),
        'stale-date': r.body.aps['stale-date'],
        alert: { title: 'On its way to you', body: 'Sam is bringing your order.', sound: 'default' },
      },
    });

    await move(o, { delivery_state: 'delivered' });
    await sweep();
    r = apple.got[2];
    assert.deepStrictEqual(topics(apple.got.slice(2)), ['liveactivity', 'alert'], 'an ending card has no sound of its own');
    assert.strictEqual(r.headers['apns-priority'], '10');
    assert.strictEqual(r.body.aps.event, 'end');
    near(r.body.aps['dismissal-date'], r.at + 900);
    assert.deepStrictEqual(r.body.aps['content-state'], card('Delivered. Enjoy!', 'Thank you for ordering from Kebab House.', 5, 'done'));
    assert.strictEqual(r.body.aps.alert, undefined);
    assert.strictEqual(apple.got[3].token, token);
    assert.deepStrictEqual(apple.got[3].body.aps.alert, { title: 'Delivered. Enjoy!', body: 'Thank you for ordering from Kebab House.' });
    // Integers, as Swift's Codable wants them.
    for (const n of [r.body.aps.timestamp, r.body.aps['stale-date'], r.body.aps['dismissal-date']]) assert.ok(Number.isInteger(n));
    await sweep();
    assert.strictEqual(apple.got.length, 4, 'told again after it was over');
  });

  await check('Android: the exact message, data only, every value a string', async () => {
    await fresh();
    const o = await order({ status: 'accepted', delivery: true });
    const token = fcmToken();
    await watch(o, token, 'fcm');
    await move(o, { delivery_state: 'out', driver_name: 'Sam' });
    await sweep();
    assert.strictEqual(google.got.length, 1);
    const [r] = google.got;
    assert.strictEqual(r.method, 'POST');
    assert.strictEqual(r.url, '/v1/projects/drop-test/messages:send');
    assert.strictEqual(r.auth, 'Bearer access-1');
    near(r.body.message.data.at, r.at);
    assert.deepStrictEqual(r.body, {
      message: {
        token,
        data: {
          type: 'order', order: o.pid, number: String(o.id), restaurant: 'The Vesopa Kitchen', delivery: '1', key: 'out', headline: 'On its way to you',
          detail: 'Sam is bringing your order.', stage: '4', stages: '5', state: 'active', alert: '1', at: r.body.message.data.at,
        },
        android: { priority: 'HIGH', ttl: '3600s', collapse_key: `drop-${o.id}` },
      },
    });
    for (const v of Object.values(r.body.message.data)) assert.strictEqual(typeof v, 'string');
    assert.strictEqual(google.signIns.length, 1);
    assert.strictEqual(google.signIns[0].get('grant_type'), 'urn:ietf:params:oauth:grant-type:jwt-bearer');
    const claims = jwt.verify(google.signIns[0].get('assertion'), rsa.publicKey, { algorithms: ['RS256'] });
    assert.deepStrictEqual([claims.iss, claims.scope, claims.aud], ['sender@drop-test.example', 'https://www.googleapis.com/auth/firebase.messaging', 'https://oauth2.googleapis.com/token']);
  });

  await check('DROP_APNS_TOPIC names another app, for both kinds of message', async () => {
    await fresh();
    const o = await order();
    const token = hex();
    await watch(o, token);
    const own = push.createSweep({ pool, sender: senderWith({}, { ...env, DROP_APNS_TOPIC: 'com.example.other' }), warn });
    await move(o, { status: 'accepted' });
    await own.sweep();
    await post('live', { token, order: o.pid, live_token: hex(160) });
    await own.sweep();
    assert.deepStrictEqual(apple.got.map((r) => r.headers['apns-topic']), ['com.example.other', 'com.example.other.push-type.liveactivity']);
  });

  // ------------------------------------------------------------- a whole order, stage by stage

  const story = async (first, steps) => {
    await fresh();
    const o = await order(first);
    const [plain, carded, android] = [hex(), hex(), fcmToken()];
    await watch(o, plain);
    await watch(o, carded);
    await watch(o, android, 'fcm');
    const live = await liveCard(o, carded);
    for (const [set, key, stage, state, alerts, end] of steps) {
      apple.got.length = 0;
      google.got.length = 0;
      await move(o, set);
      await sweep();
      await sweep();
      const at = `at ${key}`;
      assert.deepStrictEqual(apple.got.filter((r) => r.token === plain).map((r) => r.body.key), alerts ? [key] : [], at);
      // The card makes the sound itself, except when it ends.
      const aloud = end && alerts;
      assert.deepStrictEqual(apple.got.filter((r) => r.token === carded).map((r) => r.body.key), aloud ? [key] : [], `${at}: once, and once only`);
      const cards = apple.got.filter((r) => r.token === live);
      assert.strictEqual(cards.length, 1, at);
      const { aps } = cards[0].body;
      assert.deepStrictEqual([aps['content-state'].stage, aps['content-state'].state, aps.event, !!aps.alert], [stage, state, end ? 'end' : 'update', alerts && !end], at);
      assert.strictEqual(google.got.length, 1, at);
      const d = google.got[0].body.message.data;
      assert.deepStrictEqual([d.key, d.stage, d.state, d.alert], [key, String(stage), state, alerts ? '1' : '0'], at);
      for (const r of await rowsOf(o)) assert.deepStrictEqual([r.last_key, r.tries, r.next_try_at, !!r.finished_at], [key, 0, null, !!end], at);
    }
  };

  await check('a collection: awaiting payment, paid, accepted, ready, collected', () => story({ status: 'awaiting_payment' }, [
    [{ status: 'placed' }, 'placed', 1, 'active', false],
    [{ status: 'accepted' }, 'accepted', 2, 'active', true],
    [{ status: 'ready' }, 'ready', 3, 'active', true],
    [{ status: 'served' }, 'served', 4, 'done', false, true],
  ]));

  await check('a delivery: accepted, packed, failed, back with the restaurant, out again, delivered', () => story({ status: 'placed', delivery: true }, [
    [{ status: 'accepted' }, 'accepted', 2, 'active', true],
    [{ status: 'ready', delivery_state: 'assigned', driver_name: 'Sam' }, 'packed', 3, 'active', false],
    [{ delivery_state: 'out' }, 'out', 4, 'active', true],
    [{ delivery_state: 'failed' }, 'failed', 4, 'problem', true],
    [{ delivery_state: 'assigned', driver_name: 'Alex' }, 'packed', 3, 'active', false],
    [{ delivery_state: 'out' }, 'out', 4, 'active', true],
    [{ delivery_state: 'delivered' }, 'delivered', 5, 'done', true, true],
  ]));

  await check('a delivery taken before it was marked ready, that failed: "Being prepared" is not news twice', () => story({ status: 'accepted', delivery: true }, [
    [{ delivery_state: 'out' }, 'out', 4, 'active', true],
    [{ delivery_state: 'failed' }, 'failed', 4, 'problem', true],
    [{ delivery_state: 'waiting' }, 'accepted', 2, 'active', false],
    [{ delivery_state: 'out' }, 'out', 4, 'active', true],
  ]));

  await check('rung up on a till before the driver leaves is packed, not finished', () => story({ status: 'accepted', delivery: true }, [
    [{ status: 'served' }, 'packed', 3, 'active', false],
    [{ delivery_state: 'out' }, 'out', 4, 'active', true],
  ]));

  await check('refused: the restaurant\'s own words, and the step it had reached', async () => {
    await story({ status: 'accepted', note: null }, [[{ status: 'rejected', status_note: 'The kitchen has closed.' }, 'rejected', 2, 'stopped', true, true]]);
    assert.strictEqual(google.got[0].body.message.data.detail, 'The kitchen has closed.');
    await story({ status: 'placed' }, [[{ status: 'cancelled' }, 'cancelled', 1, 'stopped', true, true]]);
    assert.strictEqual(google.got[0].body.message.data.detail, 'Please call The Vesopa Kitchen if you need help.');
    await story({ status: 'awaiting_payment', delivery: true }, [[{ status: 'cancelled' }, 'cancelled', 0, 'stopped', true, true]]);
    // A refund of a delivery is both rejected and failed (delivery.js): refused wins.
    await story({ status: 'ready', delivery: true, state: 'out' }, [[{ status: 'rejected', delivery_state: 'failed' }, 'rejected', 4, 'stopped', true, true]]);
  });

  await check('stages passed between two looks: only the newest is told', async () => {
    await story({ status: 'placed' }, [[{ status: 'ready' }, 'ready', 3, 'active', true]]);
    await story({ status: 'awaiting_payment' }, [[{ status: 'served' }, 'served', 4, 'done', false, true]]);
    await fresh();
    const o = await order();
    await watch(o, hex());
    for (const status of ['accepted', 'ready']) await move(o, { status });
    await sweep();
    assert.deepStrictEqual(apple.got.map((r) => r.body.key), ['ready']);
  });

  // ------------------------------------------------------------- when it goes wrong

  await check('the card is gone: forgotten, and the plain alert says it instead', async () => {
    for (const a of [{ status: 410, reason: 'ExpiredToken' }, { status: 410, reason: 'Unregistered' }, { status: 400, reason: 'BadDeviceToken' }]) {
      await fresh();
      const o = await order();
      const token = hex();
      await watch(o, token);
      const live = await liveCard(o, token);
      apple.answer = (t) => (t === live ? a : null);
      sandbox.answer = () => a;
      await move(o, { status: 'accepted' });
      await sweep();
      assert.deepStrictEqual(apple.got.map((r) => r.token), [live, token], a.reason);
      assert.strictEqual(apple.got[1].body.key, 'accepted');
      const row = await rowOf(o);
      assert.deepStrictEqual([row.live_token, row.next_try_at], [null, null]);
      // A quiet stage with a dead card says nothing at all.
      await post('live', { token, order: o.pid, live_token: live });
      apple.got.length = 0;
      await sweep();
      assert.deepStrictEqual(apple.got.map((r) => r.token), [live]);
      assert.strictEqual((await rowOf(o)).live_token, null);
    }
  });

  await check('a passing failure is tried again with growing gaps, alerts once, and stops when it is through', async () => {
    await fresh();
    const o = await order();
    const token = hex();
    await watch(o, token);
    const live = await liveCard(o, token);
    apple.answer = (t) => (t === live && apple.got.length < 3 ? { status: 503, reason: 'ServiceUnavailable' } : null);
    await move(o, { status: 'accepted' });
    await sweep();
    let row = await rowOf(o);
    assert.deepStrictEqual([row.last_key, row.tries], ['accepted', 1]);
    await sweep();
    assert.strictEqual(apple.got.length, 1, 'tried again without waiting');
    await wait();
    await sweep();
    assert.strictEqual((await rowOf(o)).tries, 2);
    await wait();
    await sweep();
    row = await rowOf(o);
    assert.deepStrictEqual([row.tries, row.next_try_at], [0, null]);
    await wait();
    await sweep();
    assert.deepStrictEqual(topics(apple.got), ['liveactivity', 'liveactivity', 'liveactivity'], 'the plain alert as well');
    assert.ok(apple.got.every((r) => r.body.aps.alert), 'the one that got through must make its sound');
  });

  await check('the gaps grow, then it is given up; the last try falls back to the plain alert', async () => {
    await fresh();
    assert.deepStrictEqual(push.GAPS, [...push.GAPS].sort((a, b) => a - b));
    const o = await order();
    const token = hex();
    await watch(o, token);
    const live = await liveCard(o, token);
    apple.answer = () => ({ status: 503, reason: 'ServiceUnavailable' });
    await move(o, { status: 'accepted' });
    const gaps = [];
    for (let i = 0; i < 12; i++) {
      await sweep();
      const [[g]] = await conn.query('SELECT TIMESTAMPDIFF(SECOND, UTC_TIMESTAMP(), next_try_at) AS s FROM drop_push_watch WHERE dinein_order_id = ?', [o.id]);
      if (g.s != null) gaps.push(Number(g.s));
      await wait();
    }
    assert.strictEqual(gaps.length, push.GAPS.length);
    gaps.forEach((g, i) => near(g, push.GAPS[i], 2));
    assert.deepStrictEqual(apple.got.map((r) => r.token), [...Array(push.MAX_TRIES).fill(live), token]);
    // Given up on that stage, not on the phone.
    apple.answer = null;
    apple.got.length = 0;
    await move(o, { status: 'ready' });
    await sweep();
    assert.deepStrictEqual(apple.got.map((r) => r.token), [live]);
  });

  await check('a newer stage replaces one that is still being tried', async () => {
    await fresh();
    const o = await order();
    await watch(o, hex());
    apple.answer = () => ({ status: 429, reason: 'TooManyRequests' });
    await move(o, { status: 'accepted' });
    await sweep();
    apple.answer = null;
    await move(o, { status: 'ready' });
    await sweep(); // at once: it does not wait for the old one's gap
    await wait();
    await sweep();
    assert.deepStrictEqual(apple.got.map((r) => r.body.key), ['accepted', 'ready']);
  });

  await check('the way an order ends is tried again too, and only then is it finished', async () => {
    await fresh();
    const o = await order({ status: 'ready', delivery: true, state: 'out' });
    await watch(o, fcmToken(), 'fcm');
    google.answer = () => ({ status: 503 });
    await move(o, { delivery_state: 'delivered' });
    await sweep();
    assert.strictEqual((await rowOf(o)).finished_at, null);
    google.answer = null;
    await wait();
    await sweep();
    assert.ok((await rowOf(o)).finished_at);
    assert.deepStrictEqual(google.got.map((r) => r.body.message.data.key), ['delivered', 'delivered']);

    // The card took its end, the notification that makes the sound did not get through.
    await fresh();
    const refused = await order({ status: 'accepted' });
    const token = hex();
    await watch(refused, token);
    await liveCard(refused, token);
    let down = true;
    apple.answer = (t) => (t === token && down ? { status: 503, reason: 'ServiceUnavailable' } : null);
    await move(refused, { status: 'rejected' });
    await sweep();
    assert.strictEqual((await rowOf(refused)).finished_at, null);
    down = false;
    await wait();
    await sweep();
    assert.ok((await rowOf(refused)).finished_at);
    assert.deepStrictEqual(topics(apple.got), ['liveactivity', 'alert', 'liveactivity', 'alert']);
  });

  await check('a server that died half way: the message goes when its claim runs out', async () => {
    await fresh();
    const o = await order();
    await watch(o, hex());
    await move(o, { status: 'accepted' });
    // As the claim leaves it, with nobody there to send.
    await conn.query("UPDATE drop_push_watch SET last_key = 'accepted', last_stage = 2, tries = 1, next_try_at = UTC_TIMESTAMP() + INTERVAL 90 SECOND WHERE dinein_order_id = ?", [o.id]);
    await sweep();
    assert.strictEqual(apple.got.length, 0);
    await wait();
    await sweep();
    assert.deepStrictEqual(apple.got.map((r) => r.body.key), ['accepted']);
  });

  await check('a phone that is gone: every row of it goes, nobody else\'s', async () => {
    for (const [kind, token, dead] of [
      ['apns', hex(), { status: 410, reason: 'Unregistered' }],
      ['apns', hex(), { status: 400, reason: 'DeviceTokenNotForTopic' }],
      ['fcm', fcmToken(), { status: 404, body: { error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } } }],
      ['fcm', fcmToken(), { status: 400, body: { error: { message: 'The registration token is not a valid FCM registration token' } } }],
    ]) {
      await fresh();
      const [a, b] = [await order(), await order()];
      const other = hex();
      await watch(a, token, kind);
      await watch(b, token, kind);
      await watch(a, other);
      apple.answer = (t) => (t === token ? dead : null);
      google.answer = () => dead;
      await move(a, { status: 'accepted' });
      await sweep();
      assert.deepStrictEqual((await rowsOf(a)).map((r) => r.token), [other]);
      assert.strictEqual((await rowsOf(b)).length, 0);
    }
  });

  await check('a fault of ours is not a phone that is gone', async () => {
    for (const [kind, token, no] of [
      ['apns', hex(), { status: 400, reason: 'BadTopic' }],
      ['fcm', fcmToken(), { status: 400, body: { error: { message: 'Invalid value at message.android' } } }],
      ['fcm', fcmToken(), { status: 403, body: { error: { details: [{ errorCode: 'SENDER_ID_MISMATCH' }] } } }],
    ]) {
      await fresh();
      const o = await order();
      await watch(o, token, kind);
      apple.answer = () => no;
      google.answer = () => no;
      await move(o, { status: 'accepted' });
      await sweep();
      await wait();
      await sweep();
      assert.strictEqual(apple.got.length + google.got.length, 1, 'asked again for the same no');
      assert.strictEqual((await rowsOf(o)).length, 1);
    }
    // A card Apple will not take for our own fault: the plain alert still goes.
    await fresh();
    const o = await order();
    const token = hex();
    await watch(o, token);
    const live = await liveCard(o, token);
    apple.answer = (t) => (t === live ? { status: 400, reason: 'TopicDisallowed' } : null);
    await move(o, { status: 'accepted' });
    await sweep();
    assert.deepStrictEqual(topics(apple.got), ['liveactivity', 'alert']);
    assert.strictEqual((await rowOf(o)).live_token, live);
  });

  await check('an app run from Xcode is reached through Apple\'s sandbox', async () => {
    await fresh();
    const o = await order();
    const token = hex();
    await watch(o, token);
    apple.answer = () => ({ status: 400, reason: 'BadDeviceToken' });
    await move(o, { status: 'accepted' });
    await sweep();
    assert.deepStrictEqual([apple.got.length, sandbox.got.length], [1, 1]);
    assert.deepStrictEqual(sandbox.got[0].body, apple.got[0].body);
    assert.strictEqual((await rowOf(o)).next_try_at, null);
    // Neither knows it, or our key may not even ask the sandbox: it is gone.
    for (const s of [{ status: 400, reason: 'BadDeviceToken' }, { status: 403, reason: 'BadEnvironmentKeyInToken' }]) {
      const x = await order();
      await watch(x, hex());
      sandbox.answer = () => s;
      await move(x, { status: 'accepted' });
      await sweep();
      assert.strictEqual((await rowsOf(x)).length, 0, s.reason);
    }
    // APNS_ENV=sandbox asks nobody else.
    await fresh();
    await watch(await order({ status: 'placed' }), hex());
    await conn.query("UPDATE dinein_orders SET status = 'ready' WHERE id = (SELECT MAX(dinein_order_id) FROM drop_push_watch)");
    await push.createSweep({ pool, sender: senderWith({}, { ...env, APNS_ENV: 'sandbox' }), warn }).sweep();
    assert.deepStrictEqual([apple.got.length, sandbox.got.length], [0, 1]);
  });

  await check('Google\'s access runs out: signed in again, once, and sent', async () => {
    await fresh();
    const own = push.createSweep({ pool, sender: senderWith(), warn });
    const before = google.signIns.length;
    const orders = [];
    for (let i = 0; i < 6; i++) {
      const o = await order();
      await watch(o, fcmToken(), 'fcm');
      await move(o, { status: 'accepted' });
      orders.push(o);
    }
    await own.sweep();
    assert.strictEqual(google.got.length, 6);
    assert.strictEqual(google.signIns.length - before, 1, 'one sign-in for them all');
    const old = google.got[0].auth;
    google.got.length = 0;
    google.answer = (r) => (r.auth === old ? { status: 401 } : null);
    await move(orders[0], { status: 'ready' });
    await own.sweep();
    assert.strictEqual(google.got.length, 2);
    assert.strictEqual((await rowOf(orders[0])).next_try_at, null);
    // Sign-in itself down: later, not gone.
    google.signInAnswer = { status: 500 };
    google.got.length = 0;
    await move(orders[1], { status: 'ready' });
    await push.createSweep({ pool, sender: senderWith(), warn }).sweep();
    assert.strictEqual(google.got.length, 0);
    assert.strictEqual((await rowOf(orders[1])).tries, 1);
  });

  await check('no answer at all: timed out, tried later, and one that hangs does not hold up the rest', async () => {
    await fresh();
    const [slow, o] = [await order(), await order()];
    const stuck = hex();
    await watch(slow, stuck);
    await watch(o, hex());
    apple.answer = (t) => (t === stuck ? { hang: true } : null);
    await move(slow, { status: 'accepted' });
    await move(o, { status: 'accepted' });
    const t = Date.now();
    await sweep();
    assert.ok(Date.now() - t < 2000);
    assert.strictEqual(apple.got.length, 2);
    assert.strictEqual((await rowOf(slow)).tries, 1);
    assert.strictEqual((await rowOf(o)).tries, 0);
    apple.answer = null;
    await wait();
    await sweep();
    assert.strictEqual((await rowOf(slow)).tries, 0);
  });

  await check('Apple cannot be reached: a few tries, the rest wait for the next sweep, Android is not held up', async () => {
    await fresh();
    const list = [];
    for (let i = 0; i < 20; i++) {
      const o = await order();
      await watch(o, hex());
      await move(o, { status: 'accepted' });
      list.push(o);
    }
    const a = await order();
    await watch(a, fcmToken(), 'fcm');
    await move(a, { status: 'accepted' });
    const down = push.createSweep({ pool, sender: senderWith({ apnsProduction: 'http://127.0.0.1:1' }), warn });
    await down.sweep();
    const [[n]] = await conn.query("SELECT SUM(last_key = 'accepted') AS tried, SUM(last_key = 'placed') AS untouched FROM drop_push_watch WHERE kind = 'apns'");
    assert.ok(Number(n.tried) >= 3 && Number(n.tried) <= 9, `tried ${n.tried}`);
    assert.strictEqual(Number(n.tried) + Number(n.untouched), 20);
    assert.strictEqual(google.got.length, 1);
    await wait();
    await sweep();
    assert.strictEqual(new Set(apple.got.map((r) => r.token)).size, 20);
    assert.strictEqual(apple.got.length, 20);
  });

  await check('one connection to Apple for a sweep, and none left open', async () => {
    await fresh();
    for (let i = 0; i < 25; i++) {
      const o = await order();
      await watch(o, hex());
      await move(o, { status: 'accepted' });
    }
    const before = apple.sessions;
    await sweep();
    assert.strictEqual(apple.got.length, 25);
    assert.strictEqual(apple.sessions - before, 1);
    await new Promise((r) => { setTimeout(r, 50); });
    assert.strictEqual(apple.open, 0);
    // Nothing to tell: Apple is not even called.
    await sweep();
    assert.strictEqual(apple.sessions - before, 1);
  });

  await check('Apple lets one message at a time through at first: the others queue, none is lost', async () => {
    await fresh();
    const narrow = await fakeApple({ maxConcurrentStreams: 1 });
    const own = push.createSweep({ pool, sender: senderWith({ apnsProduction: narrow.url }), warn });
    for (let i = 0; i < 15; i++) {
      const o = await order();
      await watch(o, hex());
      await move(o, { status: 'accepted' });
    }
    await own.sweep();
    narrow.close();
    assert.strictEqual(new Set(narrow.got.map((r) => r.token)).size, 15);
    assert.strictEqual(narrow.got.length, 15);
    assert.strictEqual(narrow.sessions, 1);
  });

  await check('the connection is cut half way: a new one carries on, and what was lost goes later', async () => {
    await fresh();
    for (let i = 0; i < 20; i++) {
      const o = await order();
      await watch(o, hex());
      await move(o, { status: 'accepted' });
    }
    const before = apple.sessions;
    const cut = new Set();
    apple.answer = (t) => {
      if (apple.got.length !== 8) return null;
      cut.add(t);
      return { cut: true };
    };
    await sweep();
    assert.ok(apple.sessions - before >= 1 && cut.size === 1);
    apple.answer = null;
    for (let i = 0; i < 3; i++) { await wait(); await sweep(); }
    assert.strictEqual(new Set(apple.got.map((r) => r.token)).size, 20);
    const [[left]] = await conn.query("SELECT COUNT(*) AS n FROM drop_push_watch WHERE last_key <> 'accepted' OR next_try_at IS NOT NULL");
    assert.strictEqual(Number(left.n), 0);
  });

  await check('one bad row does not stop the others', async () => {
    await fresh();
    const [a, b, c] = [await order(), await order(), await order()];
    for (const o of [a, b, c]) { await watch(o, hex()); await move(o, { status: 'accepted' }); }
    const broken = Object.create(pool);
    const badId = (await rowOf(b)).id;
    broken.query = (sql, args) => {
      if (/SELECT w\.id AS watch_id/.test(sql) && args[0] === badId) return Promise.reject(Object.assign(new Error('secret words'), { code: 'ER_TEST' }));
      return pool.query(sql, args);
    };
    await push.createSweep({ pool: broken, sender, warn }).sweep();
    assert.strictEqual(apple.got.length, 2);
    assert.deepStrictEqual(logs, ['one device: ER_TEST']);
  });

  await check('an order that has been deleted takes its rows with it', async () => {
    await fresh();
    const o = await order();
    await watch(o, hex());
    await conn.query('DELETE FROM dinein_orders WHERE id = ?', [o.id]);
    await sweep();
    assert.strictEqual((await rowsOf(o)).length, 0);
    assert.strictEqual(apple.got.length, 0);
  });

  await check('two servers sweeping at the same moment send each thing once', async () => {
    const others = [newPool(), newPool(), newPool()];
    const sweeps = others.map((p) => push.createSweep({ pool: p, sender: senderWith(), warn }));
    for (let round = 0; round < 3; round++) {
      await fresh();
      const orders = [];
      for (let i = 0; i < 15; i++) {
        const o = await order();
        await watch(o, hex());
        await watch(o, fcmToken(), 'fcm');
        orders.push(o);
      }
      apple.answer = async () => { await new Promise((r) => { setTimeout(r, 5); }); return { status: 503 }; };
      await conn.query("UPDATE dinein_orders SET status = 'accepted' WHERE id >= ?", [orders[0].id]);
      await Promise.all(sweeps.map((s) => s.sweep()));
      assert.strictEqual(apple.got.length, 15);
      assert.strictEqual(google.got.length, 15);
      // The second tries race as well.
      apple.answer = null;
      await wait();
      await Promise.all(sweeps.map((s) => s.sweep()));
      assert.strictEqual(apple.got.length, 30);
      assert.strictEqual(new Set(apple.got.map((r) => r.token)).size, 15);
      assert.strictEqual(google.got.length, 15);
    }
    await Promise.all(others.map((p) => p.end()));
  });

  await check('a slow sweep is never joined by a second one', async () => {
    await fresh();
    const o = await order();
    await watch(o, hex());
    await move(o, { status: 'accepted' });
    apple.answer = async () => { await new Promise((r) => { setTimeout(r, 100); }); return { status: 200 }; };
    const [a, b] = [sweep(), sweep()];
    assert.strictEqual(a, b);
    await a;
    assert.strictEqual(apple.got.length, 1);
    assert.notStrictEqual(sweep(), a);
    await sweep();
  });

  await check('more rows than one read holds are all looked at', async () => {
    await fresh();
    const o = await order({ status: 'accepted' });
    const rows = Array.from({ length: 1203 }, (_, i) => [o.id, 'fcm', `t${i}`, crypto.createHash('sha256').update(`t${i}`).digest('hex'), 'accepted', 2, new Date()]);
    await conn.query('INSERT INTO drop_push_watch (dinein_order_id, kind, token, token_hash, last_key, last_stage, created_at) VALUES ?', [rows]);
    const last = await order();
    await watch(last, hex());
    await move(last, { status: 'accepted' });
    await sweep();
    assert.strictEqual(apple.got.length, 1);
    const [plan] = await conn.query('EXPLAIN SELECT w.id FROM drop_push_watch w WHERE w.finished_at IS NULL AND w.id > 0 ORDER BY w.id LIMIT 500');
    assert.ok(plan[0].key, 'the sweep reads the whole table');
  });

  // ------------------------------------------------------------- what is kept, and said

  await check('clean-up: a day after it finished, and within 3 days whatever happens', async () => {
    await fresh();
    const o = await order();
    const add = async (name, finishedHours, createdHours) => {
      await conn.query(
        'INSERT INTO drop_push_watch (dinein_order_id, kind, token, token_hash, last_key, finished_at, created_at)'
          + " VALUES (?, 'apns', ?, ?, 'placed', UTC_TIMESTAMP() - INTERVAL ? HOUR, UTC_TIMESTAMP() - INTERVAL ? HOUR)",
        [o.id, name, name, finishedHours, createdHours]
      );
    };
    await add('new', null, 0);
    await add('two days, not finished', null, 48);
    await add('nearly three days', null, 72);
    await add('finished an hour ago', 1, 3);
    await add('finished yesterday', 25, 26);
    await clean();
    assert.deepStrictEqual((await rowsOf(o)).map((r) => r.token), ['new', 'two days, not finished', 'finished an hour ago']);
    // The sweep does it by itself when it starts.
    await add('finished yesterday', 25, 26);
    await push.createSweep({ pool, sender, warn }).sweep();
    assert.ok(!(await rowsOf(o)).some((r) => r.token === 'finished yesterday'));
    // Asking again does not make a row live longer.
    const p = await order();
    const token = hex();
    await watch(p, token);
    await conn.query('UPDATE drop_push_watch SET created_at = UTC_TIMESTAMP() - INTERVAL 70 HOUR WHERE dinein_order_id = ?', [p.id]);
    await watch(p, token);
    const [[age]] = await conn.query('SELECT TIMESTAMPDIFF(HOUR, created_at, UTC_TIMESTAMP()) AS h FROM drop_push_watch WHERE dinein_order_id = ?', [p.id]);
    assert.strictEqual(Number(age.h), 70);
  });

  await check('nothing that is logged names a device, a person or an order', async () => {
    await fresh();
    const real = console.warn;
    const said = [];
    console.warn = (...a) => said.push(a.join(' '));
    try {
      const loud = createSender({ env, apnsProduction: apple.url, apnsSandbox: sandbox.url, fcm: google.url, googleSignIn: `${google.url}/token`, timeoutMs: 400 });
      const own = push.createSweep({ pool, sender: loud });
      const o = await order({ driver: 'Sam Secret', note: 'A secret note' });
      const [token, android] = [hex(), fcmToken()];
      await watch(o, token);
      await watch(o, android, 'fcm');
      apple.answer = () => ({ status: 500, reason: 'InternalServerError' });
      google.answer = (r) => ({ status: 500, body: { error: r.body.message.token } });
      await move(o, { status: 'accepted' });
      for (let i = 0; i < 4; i++) { await own.sweep(); await wait(); }
      // A database that breaks under a route.
      const broken = { query: () => Promise.reject(Object.assign(new Error(token), { code: 'ER_BROKEN', sql: token })) };
      const url = await serve(push.dropPushRoutes({ pool: broken, sender: loud, allow: noLimit }));
      const r = await call(url, '/api/public/drop/push/watch', { kind: 'apns', token, order: o.pid });
      assert.deepStrictEqual([r.status, r.body], [500, { error: 'Something went wrong. Please try again.' }]);
      const all = said.join('\n');
      for (const secret of [token, android, o.pid, 'Secret', 'secret', String(o.id)]) assert.ok(!all.includes(secret), all);
    } finally {
      console.warn = real;
    }
    assert.deepStrictEqual([...new Set(said)].sort(), said.sort(), 'the same thing said twice');
    assert.deepStrictEqual(said, ['[drop push] APNs 500 InternalServerError', '[drop push] FCM 500', '[drop push] watch: ER_BROKEN']);
  });

  await check('mounted by drop_accounts.js, with the table there, it works beside signing in', async () => {
    await fresh();
    const keep = { ...process.env };
    Object.assign(process.env, env);
    try {
      const drop = await serve(dropAccountRoutes({ pool, secret: 's', sendMail: async () => true }));
      const o = await order({ status: 'accepted' });
      const token = hex();
      const r = await call(drop, '/api/public/drop/push/watch', { kind: 'apns', token, order: o.pid });
      assert.deepStrictEqual([r.status, r.body], [200, { ok: true, key: 'accepted', finished: false }]);
      assert.deepStrictEqual((await call(drop, '/api/public/drop/push/off', { token })).body, { ok: true });
      assert.strictEqual((await call(drop, '/api/public/drop/signout', {})).status, 200);
    } finally {
      for (const k of Object.keys(env)) if (!(k in keep)) delete process.env[k];
    }
  });

  await check('a staging copy of live has live\'s devices and keys, and tells nobody', async () => {
    for (const [name, on, copy] of [
      ['vesopa_eposdb', undefined, false], ['vesopa_eposdb_staging', undefined, true], ['vesopa_eposdb_staging', '1', false],
      ['vesopa_staging_db', undefined, false], [undefined, undefined, false],
    ]) assert.strictEqual(push.isCopy({ DB_NAME: name, DROP_PUSH_ON_STAGING: on }), copy, `${name} ${on}`);

    await fresh();
    const token = hex();
    const o = await order({ status: 'accepted' });
    await watch(o, token); // copied from live, where the phone asked for it
    const keep = { ...process.env };
    const say = console.warn;
    const said = [];
    Object.assign(process.env, env, { DB_NAME: 'vesopa_eposdb_staging' });
    console.warn = (text) => said.push(text);
    const fake = global.setInterval;
    let look = null;
    global.setInterval = (fn) => { look = fn; return { unref() {} }; };
    const own = newPool();
    try {
      const drop = await serve(push.dropPush({ pool: own }));
      await move(o, { status: 'rejected' });
      await look();
      assert.strictEqual((await rowOf(o)).last_key, 'accepted', 'the copy took the change for told');
      assert.strictEqual((await call(drop, '/api/public/drop/push/watch', { kind: 'apns', token, order: o.pid })).status, 503);
      assert.strictEqual((await call(drop, '/api/public/drop/push/off', { token })).status, 200);
      assert.ok(said.some((text) => /staging copy/.test(text)));
    } finally {
      global.setInterval = fake;
      console.warn = say;
      for (const k of [...Object.keys(env), 'DB_NAME']) if (k in keep) process.env[k] = keep[k]; else delete process.env[k];
      await own.end();
    }
    assert.strictEqual(apple.got.length + sandbox.got.length + google.got.length, 0);
  });

  await check('after a deploy: Apple and Google are asked whether they take the keys, and no phone hears of it', async () => {
    await fresh();
    const settings = { env, apnsProduction: apple.url, apnsSandbox: sandbox.url, fcm: google.url, googleSignIn: `${google.url}/token`, timeoutMs: 400 };
    const unknown = () => ({ status: 400, reason: 'BadDeviceToken' });
    apple.answer = unknown;
    sandbox.answer = unknown;
    google.answer = () => ({ status: 400, body: { error: { message: 'The registration token is not a valid FCM registration token' } } });
    assert.deepStrictEqual(await tryKeys(settings), { 'iPhone alert': 'taken', 'iPhone live card': 'taken', Android: 'taken' });
    assert.deepStrictEqual(apple.got.map((r) => r.headers['apns-topic']), ['com.vesopa.drop', 'com.vesopa.drop.push-type.liveactivity']);

    // A key of another team, and an account with no right to send.
    apple.answer = () => ({ status: 403, reason: 'InvalidProviderToken' });
    google.answer = () => ({ status: 403, body: {} });
    assert.deepStrictEqual(await tryKeys(settings), {
      'iPhone alert': 'not taken: APNs 403 InvalidProviderToken', 'iPhone live card': 'not taken: APNs 403 InvalidProviderToken', Android: 'not taken: FCM 403',
    });
    // A key that may not send for this app.
    apple.answer = () => ({ status: 400, reason: 'TopicDisallowed' });
    assert.strictEqual((await tryKeys(settings))['iPhone alert'], 'not taken: APNs 400 TopicDisallowed');

    assert.deepStrictEqual(await tryKeys({ ...settings, env: {} }), {
      'iPhone alert': 'no key in .env', 'iPhone live card': 'no key in .env', Android: 'no key in .env',
    });
    const gone = await tryKeys({ ...settings, env: { ...env, APNS_PRIVATE_KEY: '', APNS_KEY_PATH: path.join(dir, 'none.p8'), FCM_SA_FILE: path.join(dir, 'none.json') } });
    assert.deepStrictEqual([gone['iPhone alert'], gone.Android], ['no key (APNS_KEY_PATH cannot be read: ENOENT)', 'no key (FCM_SA_FILE cannot be read: ENOENT)']);
  });

  await check('on the clock: a change is told by itself, and the clock keeps nothing alive', async () => {
    await fresh();
    const own = newPool();
    const o = await order();
    await watch(o, hex());
    const running = push.startDropPush({ pool: own, sender, every: 20 });
    await move(o, { status: 'accepted' });
    for (let i = 0; i < 50 && !apple.got.length; i++) await new Promise((r) => { setTimeout(r, 20); });
    running.stop();
    await sweep();
    await new Promise((r) => { setTimeout(r, 60); });
    await own.end();
    assert.deepStrictEqual(apple.got.map((r) => r.body.key), ['accepted']);
  });

  for (const s of servers) { s.closeAllConnections(); s.close(); }
  apple.close();
  sandbox.close();
  google.close();
  fs.rmSync(dir, { recursive: true, force: true });
  await pool.end();
  await conn.query(`DROP DATABASE \`${DB}\``);
  await conn.end();
  console.log(`\n  ${passed} passed, ${failed} failed\n`);
}

main().catch((e) => { console.error(e); process.exitCode = 1; });
