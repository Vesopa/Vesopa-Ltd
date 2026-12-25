'use strict';
/**
 * Vesopa Drop accounts (src/drop_accounts.js): one account across every
 * restaurant. Runs against a real MariaDB/MySQL (skips when none is reachable),
 * with the mailer replaced so the codes can be read back.
 */
process.env.NODE_ENV = 'test'; // without the sweep of src/drop_push.js, which has its own tests

const assert = require('assert');
const fs = require('fs');
const path = require('path');
const http = require('http');
const express = require('express');
const mysql = require('mysql2/promise');
const jwt = require('jsonwebtoken');

const { dropAccountRoutes, maskEmail } = require('../src/drop_accounts');

const DB = process.env.DROP_TEST_DB || 'vesopa_drop_accounts_selftest';
const USER = process.env.DINEIN_TEST_USER || 'root';
const PASS = process.env.DINEIN_TEST_PASS || '';
const HOST = process.env.DINEIN_TEST_HOST || '127.0.0.1';
const SECRET = 'drop-test-secret';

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
    console.error(`        ${e.stack.split('\n').slice(0, 3).join('\n        ')}`);
    process.exitCode = 1;
  }
}

function call(base, method, url, { token, body, ip } = {}) {
  return new Promise((resolve, reject) => {
    const payload = body === undefined ? null : JSON.stringify(body);
    const req = http.request(base + url, {
      method,
      headers: {
        Accept: 'application/json',
        ...(ip ? { 'X-Forwarded-For': ip } : {}),
        ...(token ? { Authorization: 'Bearer ' + token } : {}),
        ...(payload ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) } : {}),
      },
    }, (res) => {
      let raw = '';
      res.on('data', (c) => { raw += c; });
      res.on('end', () => {
        let parsed = null;
        try { parsed = JSON.parse(raw); } catch { parsed = raw; }
        resolve({ status: res.statusCode, body: parsed });
      });
    });
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

// The venues' own tables, as much of them as this module reads.
const VENUE_TABLES = `
CREATE TABLE offices (id INT PRIMARY KEY, name VARCHAR(255) NOT NULL) ENGINE=InnoDB;
CREATE TABLE dinein_venue (office_id INT PRIMARY KEY, slug VARCHAR(80), display_name VARCHAR(120)) ENGINE=InnoDB;
CREATE TABLE dinein_orders (
  id INT AUTO_INCREMENT PRIMARY KEY, public_id CHAR(32) NOT NULL, office_id INT NOT NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'placed', total_minor INT NOT NULL DEFAULT 0,
  placed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, UNIQUE KEY (public_id)) ENGINE=InnoDB;
`;

async function main() {
  console.log('\nVesopa Drop accounts\n');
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
  const schema = fs.readFileSync(path.join(__dirname, '..', 'schema', 'schema_drop_accounts.sql'), 'utf8');
  await conn.query(schema);
  await conn.query(schema); // re-runnable
  await conn.query("INSERT INTO offices VALUES (1, 'Pontardawe RFC'), (2, 'Kebab House')");
  await conn.query("INSERT INTO dinein_venue VALUES (1, 'pontardawe-rfc', 'Pontardawe RFC'), (2, 'kebab-house', '')");
  const order = (pid, office, total, ago = 0) => conn.query(
    'INSERT INTO dinein_orders (public_id, office_id, total_minor, placed_at) VALUES (?, ?, ?, NOW() - INTERVAL ? MINUTE)',
    [pid, office, total, ago]
  );
  await order('a'.repeat(32), 1, 950);
  await order('b'.repeat(32), 2, 1200, 5);
  await order('c'.repeat(32), 1, 700, 60 * 5); // five hours old
  await order('d'.repeat(32), 2, 400);

  const pool = mysql.createPool({ host: HOST, user: USER, password: PASS, database: DB, connectionLimit: 5 });
  const sent = [];
  let mailUp = true;
  const app = express();
  app.use(dropAccountRoutes({ pool, secret: SECRET, sendMail: async (m) => { if (!mailUp) return false; sent.push(m); return true; } }));
  app.use((err, req, res, next) => { console.error(err); res.status(500).json({ error: 'server' }); }); // eslint-disable-line no-unused-vars
  const server = await new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
  const base = 'http://127.0.0.1:' + server.address().port;
  const codeOf = (m) => /(\d{6}) is your Vesopa Drop code/.exec(m.subject)[1];

  async function signIn(email, ip) {
    const s = await call(base, 'POST', '/api/public/drop/otp/send', { body: { email }, ip });
    assert.strictEqual(s.status, 200, JSON.stringify(s.body));
    const v = await call(base, 'POST', '/api/public/drop/otp/verify', { body: { challenge: s.body.challenge, code: codeOf(sent[sent.length - 1]) } });
    assert.strictEqual(v.status, 200, JSON.stringify(v.body));
    return v.body;
  }

  let rhys;
  await check('a code is emailed, never stored, and signs in (creating the account)', async () => {
    const s = await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: '  Rhys@Example.co.uk ' }, ip: '10.0.0.1' });
    assert.strictEqual(s.status, 200);
    assert.strictEqual(s.body.masked, 'rh•••@example.co.uk');
    const m = sent[sent.length - 1];
    assert.strictEqual(m.to, 'rhys@example.co.uk');
    const code = codeOf(m);
    const [[row]] = await conn.query('SELECT code_hash FROM drop_otp WHERE public_id = ?', [s.body.challenge]);
    assert.ok(!JSON.stringify(row).includes(code), 'the code is in the table');
    const v = await call(base, 'POST', '/api/public/drop/otp/verify', { body: { challenge: s.body.challenge, code } });
    assert.strictEqual(v.status, 200, JSON.stringify(v.body));
    assert.strictEqual(v.body.account.email, 'rhys@example.co.uk');
    assert.strictEqual(v.body.is_new, true);
    rhys = v.body.token;
  });

  await check('a code works once only', async () => {
    const s = await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'once@example.com' } });
    const code = codeOf(sent[sent.length - 1]);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/verify', { body: { challenge: s.body.challenge, code } })).status, 200);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/verify', { body: { challenge: s.body.challenge, code } })).status, 400);
  });

  await check('five wrong tries and the code is dead, even the right one', async () => {
    const s = await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'guess@example.com' } });
    const code = codeOf(sent[sent.length - 1]);
    const wrongCode = code === '000000' ? '111111' : '000000';
    for (let i = 0; i < 5; i++) {
      assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/verify', { body: { challenge: s.body.challenge, code: wrongCode } })).status, 400);
    }
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/verify', { body: { challenge: s.body.challenge, code } })).status, 429);
  });

  await check('code requests are kept one day only', async () => {
    await conn.query("INSERT INTO drop_otp (public_id, email, code_hash, code_salt, expires_at, ip, created_at) VALUES ('old1', 'old@example.com', 'x', 'y', NOW() - INTERVAL 2 DAY, '10.9.9.9', NOW() - INTERVAL 2 DAY)");
    await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'fresh@example.com' } });
    const [[r]] = await conn.query("SELECT COUNT(*) AS n FROM drop_otp WHERE public_id = 'old1'");
    assert.strictEqual(Number(r.n), 0);
  });

  await check('an expired code is refused', async () => {
    const s = await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'late@example.com' } });
    const code = codeOf(sent[sent.length - 1]);
    await conn.query('UPDATE drop_otp SET expires_at = NOW() - INTERVAL 1 SECOND WHERE public_id = ?', [s.body.challenge]);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/verify', { body: { challenge: s.body.challenge, code } })).status, 400);
  });

  await check('a bad email is refused, and four codes an hour per address', async () => {
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'not an email' } })).status, 400);
    for (let i = 0; i < 4; i++) {
      assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'flood@example.com' }, ip: '10.9.9.' + i })).status, 200);
    }
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'flood@example.com' }, ip: '10.9.9.9' })).status, 429);
  });

  await check('and twelve an hour per connection', async () => {
    for (let i = 0; i < 12; i++) {
      assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: `walk${i}@example.com` }, ip: '10.7.7.7' })).status, 200);
    }
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'walk99@example.com' }, ip: '10.7.7.7' })).status, 429);
  });

  await check('a mail failure says so and stores nothing', async () => {
    mailUp = false;
    const r = await call(base, 'POST', '/api/public/drop/otp/send', { body: { email: 'down@example.com' } });
    mailUp = true;
    assert.strictEqual(r.status, 503);
    const [[n]] = await conn.query("SELECT COUNT(*) AS n FROM drop_otp WHERE email = 'down@example.com'");
    assert.strictEqual(Number(n.n), 0);
  });

  await check('signing in again keeps the same account', async () => {
    const again = await signIn('RHYS@example.co.uk');
    assert.strictEqual(again.is_new, false);
    const [[n]] = await conn.query("SELECT COUNT(*) AS n FROM drop_customers WHERE email = 'rhys@example.co.uk'");
    assert.strictEqual(Number(n.n), 1);
  });

  await check('name and phone are saved; a bad phone is refused', async () => {
    const r = await call(base, 'POST', '/api/public/drop/me', { token: rhys, body: { name: 'Rhys', phone: '07700 900123' } });
    assert.strictEqual(r.status, 200);
    const me = await call(base, 'GET', '/api/public/drop/me', { token: rhys });
    assert.deepStrictEqual(me.body.account, { email: 'rhys@example.co.uk', name: 'Rhys', phone: '07700 900123' });
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/me', { token: rhys, body: { phone: 'call me' } })).status, 400);
  });

  await check('no token, a forged token or a venue diner token is a guest', async () => {
    assert.strictEqual((await call(base, 'GET', '/api/public/drop/me')).status, 401);
    const forged = jwt.sign({ scope: 'drop', sub: 1, v: 1 }, 'wrong-secret');
    assert.strictEqual((await call(base, 'GET', '/api/public/drop/me', { token: forged })).status, 401);
    const diner = jwt.sign({ scope: 'diner', diner: 1, office: 1 }, SECRET);
    assert.strictEqual((await call(base, 'GET', '/api/public/drop/me', { token: diner })).status, 401);
  });

  await check('addresses: add, list, postcode tidied, bad ones refused, delete only your own', async () => {
    const a = await call(base, 'POST', '/api/public/drop/addresses', { token: rhys, body: { label: 'Home', line1: '1 High St', postcode: 'sa84eg' } });
    assert.strictEqual(a.status, 201, JSON.stringify(a.body));
    assert.strictEqual(a.body.postcode, 'SA8 4EG');
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/addresses', { token: rhys, body: { line1: '', postcode: 'SA8 4EG' } })).status, 400);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/addresses', { token: rhys, body: { line1: '2 Road', postcode: 'nope' } })).status, 400);
    const list = await call(base, 'GET', '/api/public/drop/addresses', { token: rhys });
    assert.strictEqual(list.body.addresses.length, 1);
    const other = (await signIn('other@example.com')).token;
    assert.strictEqual((await call(base, 'DELETE', '/api/public/drop/addresses/' + a.body.id, { token: other })).status, 404);
    assert.strictEqual((await call(base, 'DELETE', '/api/public/drop/addresses/' + a.body.id, { token: rhys })).status, 200);
  });

  await check('ten addresses at most', async () => {
    const t = (await signIn('many@example.com')).token;
    for (let i = 0; i < 10; i++) {
      assert.strictEqual((await call(base, 'POST', '/api/public/drop/addresses', { token: t, body: { line1: `${i} Lane`, postcode: 'SA8 4EG' } })).status, 201);
    }
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/addresses', { token: t, body: { line1: 'x', postcode: 'SA8 4EG' } })).status, 409);
  });

  await check('orders from two restaurants link to one account and list together', async () => {
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/orders/link', { token: rhys, body: { order: 'a'.repeat(32) } })).status, 200);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/orders/link', { token: rhys, body: { order: 'b'.repeat(32) } })).status, 200);
    // Linking the same one again is fine.
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/orders/link', { token: rhys, body: { order: 'a'.repeat(32) } })).status, 200);
    const list = await call(base, 'GET', '/api/public/drop/orders', { token: rhys });
    assert.strictEqual(list.status, 200);
    assert.deepStrictEqual(list.body.orders.map((o) => [o.venue_name, o.total_minor]), [['Pontardawe RFC', 950], ['Kebab House', 1200]]);
  });

  await check("somebody else's order, an old order, or a made-up one cannot be linked", async () => {
    const other = (await signIn('other@example.com')).token;
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/orders/link', { token: other, body: { order: 'a'.repeat(32) } })).status, 409);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/orders/link', { token: rhys, body: { order: 'c'.repeat(32) } })).status, 409);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/orders/link', { token: rhys, body: { order: 'z'.repeat(32) } })).status, 404);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/orders/link', { token: rhys, body: { order: "x' OR 1=1" } })).status, 400);
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/orders/link', { body: { order: 'd'.repeat(32) } })).status, 401);
  });

  await check('sign out everywhere ends every token', async () => {
    const t = (await signIn('rhys@example.co.uk')).token;
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/signout', { token: t })).status, 200);
    assert.strictEqual((await call(base, 'GET', '/api/public/drop/me', { token: t })).status, 401);
    assert.strictEqual((await call(base, 'GET', '/api/public/drop/me', { token: rhys })).status, 401);
    rhys = (await signIn('rhys@example.co.uk')).token;
    assert.strictEqual((await call(base, 'GET', '/api/public/drop/orders', { token: rhys })).body.orders.length, 2);
  });

  await check('deleting the account removes it, its addresses and links, but keeps the orders', async () => {
    await call(base, 'POST', '/api/public/drop/addresses', { token: rhys, body: { line1: '3 Hill', postcode: 'SA8 4EG' } });
    assert.strictEqual((await call(base, 'POST', '/api/public/drop/delete', { token: rhys })).status, 200);
    assert.strictEqual((await call(base, 'GET', '/api/public/drop/me', { token: rhys })).status, 401);
    const [[c]] = await conn.query("SELECT COUNT(*) AS n FROM drop_customers WHERE email = 'rhys@example.co.uk'");
    const [[l]] = await conn.query('SELECT COUNT(*) AS n FROM drop_customer_orders');
    const [[o]] = await conn.query('SELECT COUNT(*) AS n FROM dinein_orders');
    assert.strictEqual(Number(c.n), 0);
    assert.strictEqual(Number(l.n), 0);
    assert.strictEqual(Number(o.n), 4);
    // A new sign-in with the same address is a fresh, empty account.
    const fresh = await signIn('rhys@example.co.uk');
    assert.strictEqual(fresh.is_new, true);
    assert.strictEqual((await call(base, 'GET', '/api/public/drop/orders', { token: fresh.token })).body.orders.length, 0);
  });

  await check('maskEmail keeps two letters and the domain', async () => {
    assert.strictEqual(maskEmail('a@b.co'), 'a•••@b.co');
  });

  server.close();
  await pool.end();
  await conn.query(`DROP DATABASE \`${DB}\``);
  await conn.end();
  console.log(`\n  ${passed} passed, ${failed} failed\n`);
}

main().catch((e) => { console.error(e); process.exitCode = 1; });
