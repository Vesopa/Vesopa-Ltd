/**
 * Delivery and Restaurant mode (src/delivery.js), against a real database.
 *
 * Same harness as dinein.test.js: a scratch MariaDB/MySQL schema built from
 * the real schema files, the real routers mounted on a real HTTP server, and
 * a recording `broadcast` standing in for the tills' socket. Postcodes are
 * answered without the network (postcodes._setFetch).
 *
 *   DINEIN_TEST_USER=... DINEIN_TEST_PASS=... node test/delivery.test.js
 *
 * With no database reachable it says so and exits 0, like the other suites.
 */
'use strict';

const assert = require('assert');
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');

const express = require('express');
const mysql = require('mysql2/promise');
const jwt = require('jsonwebtoken');

const { dineinRoutes } = require('../src/dinein');
const { deliveryRoutes } = require('../src/delivery');
const { groupRoutes } = require('../src/dinein_groups');
const { publicLimits } = require('../src/public_limits');
const { dineinOtpRoutes, hashCode } = require('../src/dinein_otp');
const postcodes = require('../src/postcodes');

const DB = process.env.DELIVERY_TEST_DB || 'vesopa_delivery_selftest';
const USER = process.env.DINEIN_TEST_USER || 'root';
const PASS = process.env.DINEIN_TEST_PASS || '';
const HOST = process.env.DINEIN_TEST_HOST || '127.0.0.1';
const SECRET = 'delivery-test-secret';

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
    console.error(`        ${e.message}`);
    process.exitCode = 1;
  }
}

const CAFE = { id: 801, email: 'cafe@delivery.test', name: 'Scrum V Test Café' };
const OTHER = { id: 802, email: 'other@delivery.test', name: 'Another Venue' };

// Positions for the fake postcode service.
const PLACES = {
  'SA8 4EG': { latitude: 51.717502, longitude: -3.850214 }, // the café
  'SA8 4AA': { latitude: 51.7230, longitude: -3.8600 }, // under a mile away
  'SA1 1AA': { latitude: 51.647989, longitude: -3.923604 }, // ~5.6 miles
};
postcodes._setFetch(async (url) => {
  const pc = decodeURIComponent(url.split('/postcodes/')[1]);
  if (pc === 'SA9 9ZZ') throw new Error('connect ECONNREFUSED');
  const p = PLACES[pc];
  if (!p) return { ok: false, status: 404, json: async () => ({ status: 404 }) };
  return { ok: true, status: 200, json: async () => ({ result: { postcode: pc, ...p } }) };
});

function staffTokenFor(userId, office) {
  return jwt.sign({ scope: 'delivery-staff', sub: userId, officeId: office.id, office: office.email }, SECRET, { expiresIn: '1h' });
}
function tillTokenFor(office) {
  return jwt.sign({ scope: 'terminal', office: office.email, officeId: office.id, commissionedBy: office.email }, SECRET, { expiresIn: '1h' });
}

function call(base, method, url, { token, body } = {}) {
  return new Promise((resolve, reject) => {
    const payload = body === undefined ? null : JSON.stringify(body);
    const req = http.request(base + url, {
      method,
      headers: {
        Accept: 'application/json',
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

function callWith(base, method, url, { headers = {}, body } = {}) {
  return new Promise((resolve, reject) => {
    const payload = body === undefined ? null : JSON.stringify(body);
    const req = http.request(base + url, {
      method,
      headers: {
        Accept: 'application/json', ...headers,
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

const LEGACY = `
CREATE TABLE offices (
  id INT PRIMARY KEY, name VARCHAR(255) NOT NULL, contact_email VARCHAR(255) NOT NULL,
  status VARCHAR(16) NULL DEFAULT 'active', UNIQUE KEY uq_office_email (contact_email)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE TABLE bo_products (
  id INT AUTO_INCREMENT PRIMARY KEY, email VARCHAR(255) NOT NULL, pluid INT NOT NULL,
  product_name VARCHAR(255) NOT NULL, price DOUBLE NOT NULL DEFAULT 0,
  tax_percentage DOUBLE NOT NULL DEFAULT 0, allergens TEXT NULL, is_modifier TINYINT(1) NOT NULL DEFAULT 0
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE TABLE backoffice_users (
  id INT AUTO_INCREMENT PRIMARY KEY, email VARCHAR(190) NOT NULL, name VARCHAR(120) NULL,
  approved CHAR(1) NOT NULL DEFAULT 'Y', role VARCHAR(16) NULL, office_id INT NULL,
  role_id INT NULL, vesopa_sub VARCHAR(190) NULL, vesopa_linked_at DATETIME NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE TABLE bo_user_roles (
  id INT AUTO_INCREMENT PRIMARY KEY, office VARCHAR(190) NULL, display_name VARCHAR(80) NOT NULL,
  permissions TEXT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE TABLE bo_push_devices (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, office VARCHAR(190) NOT NULL,
  user_id VARCHAR(64) NULL, role VARCHAR(32) NULL, app VARCHAR(16) NOT NULL DEFAULT 'go',
  platform VARCHAR(16) NOT NULL, token TEXT NOT NULL, token_hash CHAR(64) NOT NULL,
  prefs VARCHAR(255) NULL, created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_ok_at TIMESTAMP NULL, fail_count INT NOT NULL DEFAULT 0, disabled_at TIMESTAMP NULL,
  UNIQUE KEY by_token (token_hash)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
`;

async function runScript(conn, sql) {
  const parts = sql.split(/^DELIMITER\s+(\S+)\s*$/m);
  let buffer = parts[0];
  for (let i = 1; i < parts.length; i += 2) {
    const delim = parts[i];
    const chunk = parts[i + 1] || '';
    if (delim === ';') { buffer += chunk; continue; }
    if (buffer.trim()) await conn.query(buffer);
    buffer = '';
    for (const statement of chunk.split(delim)) {
      if (statement.trim()) await conn.query(statement);
    }
  }
  if (buffer.trim()) await conn.query(buffer);
}

async function main() {
  console.log('\nDelivery\n');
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
  await conn.query(LEGACY);
  const schemaDir = path.join(__dirname, '..', 'schema');
  const dinein = fs.readdirSync(schemaDir).filter((f) => /^schema_menu_dinein.*\.sql$/.test(f)).sort();
  for (const file of ['schema_layout.sql', 'schema_floor_designer.sql', 'schema_screens.sql', 'schema_screens_modifiers.sql', ...dinein,
    'schema_barclaycard.sql', 'schema_dojo_settings.sql', 'schema_dojo_online_checkout.sql', 'schema_teya.sql',
    // Re-runnable: applying it twice must change nothing.
    'schema_menu_dinein_delivery.sql']) {
    await runScript(conn, fs.readFileSync(path.join(schemaDir, file), 'utf8'));
  }
  await conn.query('ALTER TABLE dinein_items ADD COLUMN allergens TEXT NULL').catch(() => {});

  for (const o of [CAFE, OTHER]) {
    await conn.execute('INSERT INTO offices (id, name, contact_email) VALUES (?, ?, ?)', [o.id, o.name, o.email]);
  }
  await conn.query(
    'INSERT INTO bo_products (email, pluid, product_name, price) VALUES ' +
      "(?, 10, 'Full breakfast', 9.5), (?, 11, 'Latte', 3.2), (?, 900, 'Delivery charge', 2.5), (?, 10, 'Other dish', 5)",
    [CAFE.email, CAFE.email, CAFE.email, OTHER.email]
  );
  // The venue, published and taking orders, its hours not enforced (the
  // hours have their own suite), delivery still off.
  await conn.query(
    "INSERT INTO dinein_venue (office_id, slug, display_name, is_published, ordering_open, schedule_enabled, postcode)" +
      " VALUES (?, 'scrum-v', 'Scrum V Café', 1, 1, 0, 'SA8 4EG'), (?, 'other', 'Other', 1, 1, 0, 'SA1 1AA')",
    [CAFE.id, OTHER.id]
  );
  const [sec] = await conn.query("INSERT INTO dinein_sections (office_id, name) VALUES (?, 'Breakfast')", [CAFE.id]);
  const [i1] = await conn.query('INSERT INTO dinein_items (section_id, office_id, plu_id) VALUES (?, ?, 10)', [sec.insertId, CAFE.id]);
  const [i2] = await conn.query('INSERT INTO dinein_items (section_id, office_id, plu_id) VALUES (?, ?, 11)', [sec.insertId, CAFE.id]);
  const breakfast = i1.insertId;
  const latte = i2.insertId;

  // People: a manager (Manager role with delivery.manage), two drivers, a
  // member of staff with no delivery permission, and the other venue's manager.
  const [rm] = await conn.query("INSERT INTO bo_user_roles (office, display_name, permissions) VALUES (?, 'Manager', ?)", [CAFE.email, JSON.stringify(['dashboard.view', 'delivery.manage'])]);
  const [rd] = await conn.query("INSERT INTO bo_user_roles (office, display_name, permissions) VALUES (?, 'Driver', ?)", [CAFE.email, JSON.stringify(['delivery.drive'])]);
  const [rs] = await conn.query("INSERT INTO bo_user_roles (office, display_name, permissions) VALUES (?, 'Staff', ?)", [CAFE.email, JSON.stringify(['dashboard.view'])]);
  const addUser = async (email, name, office, roleId) => (await conn.query(
    "INSERT INTO backoffice_users (email, name, role, office_id, role_id) VALUES (?, ?, 'office', ?, ?)",
    [email, name, office.id, roleId]
  ))[0].insertId;
  const managerId = await addUser('manager@cafe.test', 'Mia Manager', CAFE, rm.insertId);
  const driverId = await addUser('dai@cafe.test', 'Dai Jones', CAFE, rd.insertId);
  const driver2Id = await addUser('bethan@cafe.test', 'Bethan Rees', CAFE, rd.insertId);
  const staffId = await addUser('sam@cafe.test', 'Sam Staff', CAFE, rs.insertId);
  const otherManagerId = await addUser('boss@other.test', 'Other Boss', OTHER, null);

  const pool = mysql.createPool({ host: HOST, user: USER, password: PASS, database: DB, waitForConnections: true, connectionLimit: 6 });
  const sent = [];
  const broadcast = (message, options = {}) => sent.push({ message, options });
  const pushes = [];

  const app = express();
  app.use(express.json());
  const dineinRouter = dineinRoutes({ pool, broadcast, secret: SECRET });
  // As server.js mounts them: the limits ahead of every router they guard.
  app.use(publicLimits());
  app.use(groupRoutes({ pool, emailOf: dineinRouter.internals.emailOf, cleanSlug: dineinRouter.internals.cleanSlug }));
  app.use(dineinRouter);
  app.use(dineinOtpRoutes({ pool, secret: SECRET }));
  // Card payments: off unless a test turns the fake checkout on. The real
  // providers are dinein's own code and its own suites.
  let fakeCard = false;
  const internals = {
    ...dineinRouter.internals,
    payMethodFor: async (email) => (fakeCard ? { provider: 'dojo', key: 'sk_sandbox_test' } : dineinRouter.internals.payMethodFor(email)),
    startCardPayment: async (method, args) => {
      await pool.execute("UPDATE dinein_orders SET pay_status = 'pending', dojo_intent_id = 'pi_test' WHERE id = ?", [args.orderId]);
      return 'https://pay.example/checkout/pi_test';
    },
  };
  const claimsFor = { 'good-token': { sub: 'vesopa-mia', email: 'manager@cafe.test', email_verified: true },
    'staff-token': { sub: 'vesopa-sam', email: 'sam@cafe.test', email_verified: true },
    'stranger-token': { sub: 'vesopa-x', email: 'nobody@nowhere.test', email_verified: true } };
  app.use(deliveryRoutes({
    pool, broadcast, secret: SECRET, dinein: internals,
    verifyIdToken: async (t) => { if (!claimsFor[t]) throw new Error('bad token'); return claimsFor[t]; },
    vesopa: { enabled: true, issuer: 'https://auth.example', clientId: 'scrumv-express-test' },
    issueToken: (u, secret) => jwt.sign({ sub: u.id, email: u.email, name: u.name, role: u.role, officeId: u.officeId }, secret, { expiresIn: '12h' }),
    sendFcm: async (ch, payload) => { pushes.push({ ch, payload }); return 'ok'; },
  }));
  app.use((err, _req, res, _next) => {
    console.error('        server error:', err.message);
    res.status(500).json({ error: err.message });
  });
  const server = app.listen(0);
  await new Promise((r) => server.once('listening', r));
  const base = 'http://127.0.0.1:' + server.address().port;

  const manager = staffTokenFor(managerId, CAFE);
  const driver = staffTokenFor(driverId, CAFE);
  const driver2 = staffTokenFor(driver2Id, CAFE);
  const staffNoDelivery = staffTokenFor(staffId, CAFE);
  const otherManager = staffTokenFor(otherManagerId, OTHER);
  const till = tillTokenFor(CAFE);

  const order = (extra = {}) => ({
    name: 'Rhys Evans', phone: '07700 900123',
    address: { line1: '12 Herbert Street', town: 'Pontardawe', postcode: 'sa8 4aa' },
    instructions: 'Blue door', pay: 'cash',
    lines: [{ item_id: breakfast, qty: 1 }],
    ...extra,
  });

  try {
    // ---------------------------------------------------------------- settings
    await check('delivery starts switched off, and the public is told so', async () => {
      const r = await call(base, 'GET', '/api/public/dinein/venue/scrum-v/delivery');
      assert.strictEqual(r.status, 200);
      assert.strictEqual(r.body.available, false);
      const o = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order() });
      assert.strictEqual(o.status, 403);
    });

    await check('a driver cannot open the delivery settings', async () => {
      const r = await call(base, 'GET', '/api/delivery/staff/settings', { token: driver });
      assert.strictEqual(r.status, 403);
    });

    await check('staff with no delivery permission are signed out of Restaurant mode', async () => {
      const r = await call(base, 'GET', '/api/delivery/staff/me', { token: staffNoDelivery });
      assert.strictEqual(r.status, 403);
      assert.strictEqual(r.body.signed_out, true);
    });

    await check('a manager switches delivery on; the venue is placed from its postcode', async () => {
      const r = await call(base, 'PUT', '/api/delivery/staff/settings', {
        token: manager,
        body: { delivery_open: true, radius_miles: 3, fee_plu: 900, min_order_minor: 800, free_over_minor: 3000, minutes: 40, pay_card: true, pay_cash: true },
      });
      assert.strictEqual(r.status, 200, JSON.stringify(r.body));
      assert.strictEqual(r.body.delivery_open, true);
      assert.strictEqual(r.body.venue.located, true);
      assert.strictEqual(r.body.fee_product.price_minor, 250);
      assert.strictEqual(r.body.radius_miles, 3);
      assert.ok(sent.some((m) => m.message.type === 'dinein.updated'), 'the menus were told to re-read');
    });

    await check('settings refuse nonsense, and keep at least one way to pay', async () => {
      for (const body of [{ radius_miles: 100 }, { minutes: 2 }, { min_order_minor: -5 }, { fee_plu: 12345 }, { pay_card: false, pay_cash: false }, { postcode: 'nonsense' }]) {
        const r = await call(base, 'PUT', '/api/delivery/staff/settings', { token: manager, body });
        assert.strictEqual(r.status, 400, JSON.stringify(body));
      }
    });

    await check('the public sees the fee, the minimum and how to pay', async () => {
      const r = await call(base, 'GET', '/api/public/dinein/venue/scrum-v/delivery');
      assert.strictEqual(r.body.available, true);
      assert.strictEqual(r.body.fee_minor, 250);
      assert.strictEqual(r.body.min_order_minor, 800);
      assert.strictEqual(r.body.free_over_minor, 3000);
      assert.deepStrictEqual(r.body.pay, { card: false, cash: true }, 'no card set-up, so card is not offered');
    });

    // ---------------------------------------------------------------- postcodes
    await check('a postcode is checked against the radius', async () => {
      const near = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/check', { body: { postcode: 'sa84aa' } });
      assert.strictEqual(near.status, 200);
      assert.strictEqual(near.body.postcode, 'SA8 4AA');
      assert.strictEqual(near.body.within, true);
      const far = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/check', { body: { postcode: 'SA1 1AA' } });
      assert.strictEqual(far.body.within, false);
    });

    await check('a malformed, unknown or unanswerable postcode is said as such', async () => {
      const bad = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/check', { body: { postcode: 'hello' } });
      assert.strictEqual(bad.status, 400);
      const unknown = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/check', { body: { postcode: 'SA9 9ZY' } });
      assert.strictEqual(unknown.status, 404);
      const down = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/check', { body: { postcode: 'SA9 9ZZ' } });
      assert.strictEqual(down.status, 503, 'service down is "try again", not "we do not deliver"');
    });

    // ---------------------------------------------------------------- ordering
    await check('an address outside the radius is refused with the distances', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order({ address: { line1: '1 High St', postcode: 'SA1 1AA' } }) });
      assert.strictEqual(r.status, 422);
      assert.strictEqual(r.body.out_of_area, true);
    });

    await check('a basket under the minimum is refused', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order({ lines: [{ item_id: latte, qty: 1 }] }) });
      assert.strictEqual(r.status, 422);
      assert.strictEqual(r.body.below_minimum, true);
    });

    await check('card is refused while the venue has no card payments set up', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order({ pay: 'card' }) });
      assert.strictEqual(r.status, 409);
    });

    await check('name, phone and street are required', async () => {
      for (const o of [order({ name: '' }), order({ phone: '12' }), order({ address: { postcode: 'SA8 4AA' } }), order({ pay: 'cheque' })]) {
        const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: o });
        assert.strictEqual(r.status, 400);
      }
    });

    let cash;
    await check('a cash delivery is priced on the server, fee included, and reaches the till', async () => {
      sent.length = 0;
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', {
        body: order({ lines: [{ item_id: breakfast, qty: 1, price: 1 }] }), // a client price is ignored
      });
      assert.strictEqual(r.status, 201, JSON.stringify(r.body));
      assert.strictEqual(r.body.delivery_fee_minor, 250);
      assert.strictEqual(r.body.total_minor, 950 + 250);
      assert.strictEqual(r.body.status, 'placed');
      cash = r.body;
      const [[row]] = await pool.query('SELECT * FROM dinein_orders WHERE public_id = ?', [r.body.public_id]);
      assert.strictEqual(row.table_label, 'Deliver Rhys Evans');
      assert.strictEqual(row.fulfilment, 'delivery');
      assert.strictEqual(row.delivery_state, 'waiting');
      assert.strictEqual(row.delivery_postcode, 'SA8 4AA');
      assert.strictEqual(row.cash_due_minor, 1200);
      assert.match(row.note, /DELIVERY to 12 Herbert Street, Pontardawe, SA8 4AA/);
      assert.match(row.note, /Cash on delivery: £12\.00/);
      const [lines] = await pool.query('SELECT plu_id, unit_price_minor FROM dinein_order_lines WHERE dinein_order_id = ? ORDER BY id', [row.id]);
      assert.deepStrictEqual(lines.map((l) => [l.plu_id, l.unit_price_minor]), [[10, 950], [900, 250]], 'the fee is a line for the fee product');
      assert.ok(sent.some((m) => m.message.type === 'dinein.order' && m.options.office === CAFE.email), 'the till was told');
    });

    await check('the till lists the delivery like any order with no table', async () => {
      const r = await call(base, 'GET', '/till/dinein/orders?status=placed,accepted,ready', { token: till });
      assert.strictEqual(r.status, 200);
      const o = r.body.find((x) => x.public_id === cash.public_id);
      assert.ok(o, 'on the till');
      assert.strictEqual(o.kiosk_number, cash.number, 'taken as a counter order');
    });

    await check('delivery is free over the venue amount: no fee line', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order({ lines: [{ item_id: breakfast, qty: 4 }] }) });
      assert.strictEqual(r.status, 201);
      assert.strictEqual(r.body.delivery_fee_minor, 0);
      assert.strictEqual(r.body.total_minor, 3800);
    });

    await check('the customer tracker shows the delivery', async () => {
      const r = await call(base, 'GET', '/api/public/dinein/order/' + cash.public_id);
      assert.strictEqual(r.status, 200);
      assert.strictEqual(r.body.delivery.state, 'waiting');
      assert.strictEqual(r.body.delivery.fee_minor, 250);
      assert.strictEqual(r.body.delivery.cash_due_minor, 1200);
    });

    await check('a collection order is untouched by delivery (no fulfilment, no delivery block)', async () => {
      await pool.query('UPDATE dinein_venue SET collection_open = 1 WHERE office_id = ?', [CAFE.id]);
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', { body: { name: 'Ann', phone: '07700900999', lines: [{ item_id: latte, qty: 1 }] } });
      assert.strictEqual(r.status, 201);
      const t = await call(base, 'GET', '/api/public/dinein/order/' + r.body.public_id);
      assert.strictEqual(t.body.delivery, null);
      const [[row]] = await pool.query('SELECT fulfilment FROM dinein_orders WHERE public_id = ?', [r.body.public_id]);
      assert.strictEqual(row.fulfilment, null);
    });

    await check('a card delivery waits for payment, owes no cash, and is not on the till yet', async () => {
      fakeCard = true;
      sent.length = 0;
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order({ pay: 'card' }) });
      fakeCard = false;
      assert.strictEqual(r.status, 201, JSON.stringify(r.body));
      assert.strictEqual(r.body.status, 'awaiting_payment');
      assert.strictEqual(r.body.pay_url, 'https://pay.example/checkout/pi_test');
      const [[row]] = await pool.query('SELECT cash_due_minor, note FROM dinein_orders WHERE public_id = ?', [r.body.public_id]);
      assert.strictEqual(row.cash_due_minor, 0);
      assert.match(row.note, /Paying online by card/);
      assert.ok(!sent.some((m) => m.message.type === 'dinein.order'), 'the till hears only once it is paid');
    });

    // ---------------------------------------------------------------- Restaurant mode
    await check('the manager sees the delivery; a driver sees nothing not given to them', async () => {
      const m = await call(base, 'GET', '/api/delivery/staff/orders', { token: manager });
      assert.strictEqual(m.status, 200);
      const o = m.body.orders.find((x) => x.public_id === cash.public_id);
      assert.ok(o);
      assert.strictEqual(o.kind, 'delivery');
      assert.strictEqual(o.delivery.address, '12 Herbert Street, Pontardawe');
      assert.ok(!m.body.orders.some((x) => x.status === 'awaiting_payment'), 'unpaid card orders are not shown');
      const d = await call(base, 'GET', '/api/delivery/staff/orders', { token: driver });
      assert.strictEqual(d.status, 200);
      assert.strictEqual(d.body.orders.length, 0);
    });

    await check('another venue cannot see or touch the order', async () => {
      const r = await call(base, 'GET', '/api/delivery/staff/orders', { token: otherManager });
      assert.ok(!r.body.orders.some((x) => x.public_id === cash.public_id));
      const a = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/accepted`, { token: otherManager });
      assert.strictEqual(a.status, 404);
    });

    await check('a driver cannot accept orders', async () => {
      const r = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/accepted`, { token: driver });
      assert.strictEqual(r.status, 403);
    });

    await check('a delivery cannot be sent out before it is accepted', async () => {
      const r = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/assign`, { token: manager, body: { driver_id: driverId } });
      assert.strictEqual(r.status, 409);
      assert.match(r.body.error, /accept/i);
    });

    await check('the manager accepts it, by the till\'s own rules (once only)', async () => {
      const r = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/accepted`, { token: manager });
      assert.strictEqual(r.status, 200, JSON.stringify(r.body));
      assert.strictEqual(r.body.status, 'accepted');
      const again = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/accepted`, { token: manager });
      assert.strictEqual(again.status, 409);
    });

    await check('the drivers list has the drivers and the manager, not staff without the permission', async () => {
      const r = await call(base, 'GET', '/api/delivery/staff/drivers', { token: manager });
      assert.strictEqual(r.status, 200);
      const ids = r.body.drivers.map((d) => d.id).sort();
      assert.deepStrictEqual(ids, [managerId, driverId, driver2Id].sort());
    });

    await check('a driver from another venue cannot be given the job', async () => {
      const r = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/assign`, { token: manager, body: { driver_id: otherManagerId } });
      assert.strictEqual(r.status, 400);
    });

    await check('assigning sends it to that driver, and their phone is told', async () => {
      await pool.query("INSERT INTO bo_push_devices (office, user_id, app, platform, token, token_hash, prefs) VALUES (?, ?, 'scrumvx', 'android', 'fcm-token-dai-0123456789', 'h1', '{}')", [CAFE.email, String(driverId)]);
      const r = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/assign`, { token: manager, body: { driver_id: driverId } });
      assert.strictEqual(r.status, 200, JSON.stringify(r.body));
      assert.strictEqual(r.body.delivery_state, 'assigned');
      await new Promise((ok) => setTimeout(ok, 50));
      assert.strictEqual(pushes.length, 1);
      assert.match(pushes[0].payload.body, /collect £12\.00 cash/);
      const mine = await call(base, 'GET', '/api/delivery/staff/orders', { token: driver });
      assert.strictEqual(mine.body.orders.length, 1);
      const theirs = await call(base, 'GET', '/api/delivery/staff/orders', { token: driver2 });
      assert.strictEqual(theirs.body.orders.length, 0);
    });

    await check('another driver cannot pick up a job that is not theirs', async () => {
      const r = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/pickup`, { token: driver2 });
      assert.strictEqual(r.status, 404);
    });

    await check('picked up: on the way; delivered needs the cash confirmed', async () => {
      const notYet = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/delivered`, { token: driver, body: { cash_collected: true } });
      assert.strictEqual(notYet.status, 409, 'cannot deliver before picking up');
      const p = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/pickup`, { token: driver });
      assert.strictEqual(p.status, 200);
      assert.strictEqual(p.body.delivery_state, 'out');
      const noCash = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/delivered`, { token: driver, body: {} });
      assert.strictEqual(noCash.status, 400);
      assert.strictEqual(noCash.body.cash_due_minor, 1200);
      const d = await call(base, 'POST', `/api/delivery/staff/orders/${cash.number}/delivered`, { token: driver, body: { cash_collected: true } });
      assert.strictEqual(d.status, 200, JSON.stringify(d.body));
    });

    await check('delivered but not yet on a till bill: it stays on the tills to be rung up', async () => {
      const [[row]] = await pool.query('SELECT status, delivery_state, cash_collected, status_note FROM dinein_orders WHERE id = ?', [cash.number]);
      assert.strictEqual(row.status, 'accepted');
      assert.strictEqual(row.delivery_state, 'delivered');
      assert.strictEqual(row.cash_collected, 1);
      assert.match(row.status_note, /£12\.00 cash is with Dai\./);
      const t = await call(base, 'GET', '/api/public/dinein/order/' + cash.public_id);
      assert.strictEqual(t.body.delivery.state, 'delivered');
      assert.strictEqual(t.body.delivery.driver, 'Dai', 'the customer sees the first name only');
    });

    await check('delivered when already on a till bill: the till\'s order is served too', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order() });
      const id = r.body.number;
      await call(base, 'POST', `/api/delivery/staff/orders/${id}/accepted`, { token: manager });
      const link = await call(base, 'POST', `/till/dinein/orders/${id}/link`, { token: till, body: { order_id: 'SALE-77' } });
      assert.strictEqual(link.status, 200, JSON.stringify(link.body));
      await call(base, 'POST', `/api/delivery/staff/orders/${id}/assign`, { token: manager, body: { driver_id: driver2Id } });
      await call(base, 'POST', `/api/delivery/staff/orders/${id}/pickup`, { token: driver2 });
      const d = await call(base, 'POST', `/api/delivery/staff/orders/${id}/delivered`, { token: driver2, body: { cash_collected: true } });
      assert.strictEqual(d.status, 200);
      const [[row]] = await pool.query('SELECT status FROM dinein_orders WHERE id = ?', [id]);
      assert.strictEqual(row.status, 'served');
    });

    await check('a failed delivery says why, and can be sent again with someone else', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order() });
      const id = r.body.number;
      await call(base, 'POST', `/api/delivery/staff/orders/${id}/accepted`, { token: manager });
      await call(base, 'POST', `/api/delivery/staff/orders/${id}/assign`, { token: manager, body: { driver_id: driverId } });
      await call(base, 'POST', `/api/delivery/staff/orders/${id}/pickup`, { token: driver });
      const noReason = await call(base, 'POST', `/api/delivery/staff/orders/${id}/failed`, { token: driver, body: {} });
      assert.strictEqual(noReason.status, 400);
      const f = await call(base, 'POST', `/api/delivery/staff/orders/${id}/failed`, { token: driver, body: { reason: 'Nobody home' } });
      assert.strictEqual(f.status, 200);
      const re = await call(base, 'POST', `/api/delivery/staff/orders/${id}/assign`, { token: manager, body: { driver_id: driver2Id } });
      assert.strictEqual(re.status, 200);
      const mine = await call(base, 'GET', '/api/delivery/staff/orders', { token: driver });
      assert.ok(!mine.body.orders.some((o) => o.id === id), 'gone from the first driver');
    });

    await check('a rejected cash delivery is refused by the till rules, and the customer sees it', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order() });
      const rej = await call(base, 'POST', `/api/delivery/staff/orders/${r.body.number}/rejected`, { token: manager, body: { note: 'Kitchen closing' } });
      assert.strictEqual(rej.status, 200);
      const t = await call(base, 'GET', '/api/public/dinein/order/' + r.body.public_id);
      assert.strictEqual(t.body.status, 'rejected');
      assert.strictEqual(t.body.status_note, 'Kitchen closing');
    });

    await check('the menu\'s sold-out switch stops the dish being ordered', async () => {
      const m = await call(base, 'GET', '/api/delivery/staff/menu', { token: manager });
      assert.strictEqual(m.status, 200);
      assert.strictEqual(m.body.sections[0].items.length, 2);
      const off = await call(base, 'POST', `/api/delivery/staff/menu/items/${breakfast}/available`, { token: manager, body: { available: false } });
      assert.strictEqual(off.status, 200);
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order() });
      assert.strictEqual(r.status, 409);
      await call(base, 'POST', `/api/delivery/staff/menu/items/${breakfast}/available`, { token: manager, body: { available: true } });
      const other = await call(base, 'POST', `/api/delivery/staff/menu/items/${breakfast}/available`, { token: otherManager, body: { available: false } });
      assert.strictEqual(other.status, 404, 'not another venue\'s dish');
    });

    await check('a back-office session is given to managers only', async () => {
      const m = await call(base, 'POST', '/api/delivery/staff/session', { token: manager });
      assert.strictEqual(m.status, 200);
      const claims = jwt.verify(m.body.token, SECRET);
      assert.strictEqual(claims.sub, managerId);
      assert.strictEqual(claims.officeId, CAFE.id);
      assert.strictEqual(claims.scope, undefined, 'a plain session, gated by the role');
      const d = await call(base, 'POST', '/api/delivery/staff/session', { token: driver });
      assert.strictEqual(d.status, 403);
    });

    await check('a phone registers for notifications under its person', async () => {
      const r = await call(base, 'POST', '/api/delivery/staff/push', { token: driver2, body: { token: 'fcm-token-bethan-0123456789', platform: 'ios' } });
      assert.strictEqual(r.status, 201);
      const [[row]] = await pool.query("SELECT user_id, app, prefs FROM bo_push_devices WHERE token = 'fcm-token-bethan-0123456789'");
      assert.strictEqual(row.user_id, String(driver2Id));
      assert.strictEqual(row.app, 'scrumvx');
      assert.deepStrictEqual(JSON.parse(row.prefs), { orders: false }, 'a driver is not told of every order');
    });

    // ---------------------------------------------------------------- sign-in
    await check('Restaurant mode signs in with a Vesopa account', async () => {
      const r = await call(base, 'POST', '/api/delivery/staff/signin', { body: { id_token: 'good-token' } });
      assert.strictEqual(r.status, 200, JSON.stringify(r.body));
      assert.strictEqual(r.body.me.can.manage, true);
      assert.strictEqual(r.body.me.venue.id, CAFE.id);
      const me = await call(base, 'GET', '/api/delivery/staff/me', { token: r.body.token });
      assert.strictEqual(me.status, 200);
    });

    await check('sign-in is refused for a bad token, a stranger, and staff without delivery', async () => {
      assert.strictEqual((await call(base, 'POST', '/api/delivery/staff/signin', { body: { id_token: 'forged' } })).status, 401);
      assert.strictEqual((await call(base, 'POST', '/api/delivery/staff/signin', { body: { id_token: 'stranger-token' } })).status, 403);
      const s = await call(base, 'POST', '/api/delivery/staff/signin', { body: { id_token: 'staff-token' } });
      assert.strictEqual(s.status, 403);
      assert.match(s.body.error, /Driver role/);
    });

    await check('a role taken away bites at once, not when the token expires', async () => {
      await pool.query('UPDATE backoffice_users SET role_id = ? WHERE id = ?', [rs.insertId, driver2Id]);
      const r = await call(base, 'GET', '/api/delivery/staff/orders', { token: driver2 });
      assert.strictEqual(r.status, 403);
      await pool.query('UPDATE backoffice_users SET role_id = ? WHERE id = ?', [rd.insertId, driver2Id]);
    });

    await check('a forged or foreign token is not a staff token', async () => {
      assert.strictEqual((await call(base, 'GET', '/api/delivery/staff/orders', { token: till })).status, 401);
      const forged = jwt.sign({ scope: 'delivery-staff', sub: managerId, officeId: CAFE.id }, 'wrong-secret');
      assert.strictEqual((await call(base, 'GET', '/api/delivery/staff/orders', { token: forged })).status, 401);
    });

    // ---------------------------------------------------------------- accounts
    let diner;
    await check('a customer keeps addresses on their account', async () => {
      const reg = await call(base, 'POST', '/api/public/dinein/account/register', { body: { slug: 'scrum-v', email: 'rhys@example.test', password: 'a-long-password', name: 'Rhys' } });
      assert.ok([200, 201].includes(reg.status), JSON.stringify(reg.body));
      diner = reg.body.token;
      const add = await call(base, 'POST', '/api/public/dinein/account/addresses', { token: diner, body: { label: 'Home', line1: '12 Herbert Street', postcode: 'sa84aa' } });
      assert.strictEqual(add.status, 201);
      assert.strictEqual(add.body.postcode, 'SA8 4AA');
      const bad = await call(base, 'POST', '/api/public/dinein/account/addresses', { token: diner, body: { line1: 'x', postcode: 'no' } });
      assert.strictEqual(bad.status, 400);
      const list = await call(base, 'GET', '/api/public/dinein/account/addresses', { token: diner });
      assert.strictEqual(list.body.addresses.length, 1);
      const anon = await call(base, 'GET', '/api/public/dinein/account/addresses');
      assert.strictEqual(anon.status, 401);
    });

    await check('a signed-in delivery is linked to the account and in its history', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { token: diner, body: order() });
      assert.strictEqual(r.status, 201);
      const mine = await call(base, 'GET', '/api/public/dinein/account/orders', { token: diner });
      assert.strictEqual(mine.status, 200);
      const list = Array.isArray(mine.body) ? mine.body : mine.body.orders;
      assert.ok(list.some((o) => o.public_id === r.body.public_id));
    });

    await check('deleting the account needs the password, and removes it', async () => {
      const wrong = await call(base, 'POST', '/api/public/dinein/account/delete', { token: diner, body: { password: 'nope' } });
      assert.strictEqual(wrong.status, 403);
      const ok = await call(base, 'POST', '/api/public/dinein/account/delete', { token: diner, body: { password: 'a-long-password' } });
      assert.strictEqual(ok.status, 200);
      const [[n]] = await pool.query("SELECT COUNT(*) AS n FROM dinein_diners WHERE email = 'rhys@example.test'");
      assert.strictEqual(Number(n.n), 0);
      const [[a]] = await pool.query('SELECT COUNT(*) AS n FROM dinein_diner_addresses');
      assert.strictEqual(Number(a.n), 0);
      const after = await call(base, 'GET', '/api/public/dinein/account/addresses', { token: diner });
      assert.strictEqual(after.status, 401, 'the old token no longer opens anything');
    });

    // ------------------------------------------------------------ group baskets
    const groupHeaders = (key) => ({ 'X-Group-Key': key });
    const gcall = (method, url, key, body) => callWith(base, method, url, { headers: groupHeaders(key), body });
    let group;
    let guest;
    await check('a host starts a group basket and gets a code', async () => {
      await pool.query('UPDATE dinein_venue SET collection_open = 1 WHERE office_id = ?', [CAFE.id]);
      const none = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/group', { body: {} });
      assert.strictEqual(none.status, 400);
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/group', { body: { name: 'Rhys' } });
      assert.strictEqual(r.status, 201, JSON.stringify(r.body));
      assert.match(r.body.code, /^[A-Z2-9]{6}$/);
      assert.ok(r.body.key.length > 20);
      group = r.body;
      const [[row]] = await pool.query('SELECT key_hash FROM dinein_group_members WHERE id = ?', [r.body.member_id]);
      assert.notStrictEqual(row.key_hash, r.body.key, 'only a hash of the key is kept');
    });

    await check('a friend joins by code (any case) and adds their own lines', async () => {
      const bad = await call(base, 'POST', '/api/public/dinein/group/ZZZZZZ/join', { body: { name: 'X' } });
      assert.strictEqual(bad.status, 404);
      const j = await call(base, 'POST', '/api/public/dinein/group/' + group.code.toLowerCase() + '/join', { body: { name: 'Cerys' } });
      assert.strictEqual(j.status, 201, JSON.stringify(j.body));
      assert.strictEqual(j.body.venue.slug, 'scrum-v');
      guest = j.body;
      const put = await gcall('PUT', `/api/public/dinein/group/${group.code}/lines`, guest.key, { lines: [{ item_id: latte, qty: 2, note: 'oat milk' }] });
      assert.strictEqual(put.status, 200, JSON.stringify(put.body));
      const mine = put.body.members.find((m) => m.you);
      assert.strictEqual(mine.name, 'Cerys');
      assert.strictEqual(mine.subtotal_minor, 640, 'priced on the server: 2 x £3.20');
      await gcall('PUT', `/api/public/dinein/group/${group.code}/lines`, group.key, { lines: [{ item_id: breakfast, qty: 1 }] });
    });

    await check('everyone sees the whole basket; a stranger without a key sees nothing', async () => {
      const r = await gcall('GET', '/api/public/dinein/group/' + group.code, guest.key);
      assert.strictEqual(r.status, 200);
      assert.strictEqual(r.body.members.length, 2);
      assert.strictEqual(r.body.total_minor, 950 + 640);
      assert.strictEqual(r.body.members[0].host, true);
      assert.strictEqual(r.body.members[0].items, undefined, "another member's raw lines are not sent");
      const stranger = await gcall('GET', '/api/public/dinein/group/' + group.code, 'not-a-key');
      assert.strictEqual(stranger.status, 403);
    });

    await check('only the host can lock; a locked basket takes no changes or joiners', async () => {
      const no = await gcall('POST', `/api/public/dinein/group/${group.code}/lock`, guest.key, {});
      assert.strictEqual(no.status, 403);
      const lock = await gcall('POST', `/api/public/dinein/group/${group.code}/lock`, group.key, {});
      assert.strictEqual(lock.status, 200);
      assert.strictEqual(lock.body.status, 'locked');
      const put = await gcall('PUT', `/api/public/dinein/group/${group.code}/lines`, guest.key, { lines: [{ item_id: latte, qty: 9 }] });
      assert.strictEqual(put.status, 409);
      const late = await call(base, 'POST', `/api/public/dinein/group/${group.code}/join`, { body: { name: 'Late' } });
      assert.strictEqual(late.status, 409);
    });

    await check('only the host can check out the group', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', {
        body: { name: 'Cerys', phone: '07700 900456', group_code: group.code, group_key: guest.key, lines: [] },
      });
      assert.strictEqual(r.status, 403);
    });

    let groupOrder;
    await check('checkout makes ONE ordinary order with every line, noted for whom', async () => {
      const before = sent.length;
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', {
        body: { name: 'Rhys', phone: '07700 900123', group_code: group.code, group_key: group.key,
          // Whatever the phone sends as lines is ignored: the group's are used.
          lines: [{ item_id: latte, qty: 50 }] },
      });
      assert.strictEqual(r.status, 201, JSON.stringify(r.body));
      assert.strictEqual(r.body.total_minor, 950 + 640);
      groupOrder = r.body;
      const [lines] = await pool.query(
        'SELECT l.name, l.qty, l.note FROM dinein_order_lines l JOIN dinein_orders o ON o.id = l.dinein_order_id WHERE o.public_id = ? ORDER BY l.id',
        [r.body.public_id]
      );
      assert.deepStrictEqual(lines.map((l) => [l.qty, l.note]), [[1, 'For Rhys'], [2, 'For Cerys - oat milk']]);
      assert.ok(sent.length > before, 'the tills were told');
      const g = await gcall('GET', '/api/public/dinein/group/' + group.code, guest.key);
      assert.strictEqual(g.body.status, 'ordered');
      assert.strictEqual(g.body.order_public_id, r.body.public_id, 'friends can follow the order');
    });

    await check('a second checkout of the same group is refused, so no duplicate', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', {
        body: { name: 'Rhys', phone: '07700 900123', group_code: group.code, group_key: group.key },
      });
      assert.strictEqual(r.status, 409);
      assert.strictEqual(r.body.public_id, groupOrder.public_id);
      const [[n]] = await pool.query("SELECT COUNT(*) AS n FROM dinein_orders WHERE customer_name = 'Rhys' AND note LIKE '%collection%' AND placed_at > NOW() - INTERVAL 1 MINUTE");
      assert.strictEqual(Number(n.n), 1);
    });

    await check('two checkouts at the same moment still make one order', async () => {
      const h = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/group', { body: { name: 'Owain' } });
      await gcall('PUT', `/api/public/dinein/group/${h.body.code}/lines`, h.body.key, { lines: [{ item_id: latte, qty: 1 }] });
      const body = { name: 'Owain', phone: '07700 900789', group_code: h.body.code, group_key: h.body.key };
      const [a, b] = await Promise.all([
        call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', { body }),
        call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', { body }),
      ]);
      assert.deepStrictEqual([a.status, b.status].sort(), [201, 409]);
      const [[n]] = await pool.query("SELECT COUNT(*) AS n FROM dinein_orders WHERE customer_name = 'Owain'");
      assert.strictEqual(Number(n.n), 1);
    });

    await check('a failed checkout gives the basket back to fix and try again', async () => {
      const h = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/group', { body: { name: 'Gethin' } });
      await gcall('PUT', `/api/public/dinein/group/${h.body.code}/lines`, h.body.key, { lines: [{ item_id: latte, qty: 1 }] });
      const noPhone = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', {
        body: { name: 'Gethin', phone: '', group_code: h.body.code, group_key: h.body.key },
      });
      assert.strictEqual(noPhone.status, 400);
      const g = await gcall('GET', '/api/public/dinein/group/' + h.body.code, h.body.key);
      assert.strictEqual(g.body.status, 'open');
      const ok = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', {
        body: { name: 'Gethin', phone: '07700 900111', group_code: h.body.code, group_key: h.body.key },
      });
      assert.strictEqual(ok.status, 201, JSON.stringify(ok.body));
    });

    await check('a group can be delivered, through the delivery checkout', async () => {
      const h = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/group', { body: { name: 'Nia' } });
      await gcall('PUT', `/api/public/dinein/group/${h.body.code}/lines`, h.body.key, { lines: [{ item_id: breakfast, qty: 2 }] });
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', {
        body: order({ name: 'Nia', group_code: h.body.code, group_key: h.body.key, lines: undefined }),
      });
      assert.strictEqual(r.status, 201, JSON.stringify(r.body));
      const [[o]] = await pool.query('SELECT fulfilment FROM dinein_orders WHERE public_id = ?', [r.body.public_id]);
      assert.strictEqual(o.fulfilment, 'delivery');
    });

    await check('a group of another venue cannot be checked out here', async () => {
      const h = await call(base, 'POST', '/api/public/dinein/venue/other/group', { body: { name: 'Ffion' } });
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/order', {
        body: { name: 'Ffion', phone: '07700 900222', group_code: h.body.code, group_key: h.body.key },
      });
      assert.strictEqual(r.status, 404);
    });

    // ------------------------------------------------------------ collected, prices, team
    await check('a collection order can be marked collected (served), by the till rules', async () => {
      const id = groupOrder.number;
      const early = await call(base, 'POST', `/api/delivery/staff/orders/${id}/served`, { token: manager, body: {} });
      assert.strictEqual(early.status, 409, 'not before it is accepted');
      assert.strictEqual((await call(base, 'POST', `/api/delivery/staff/orders/${id}/accepted`, { token: manager, body: {} })).status, 200);
      assert.strictEqual((await call(base, 'POST', `/api/delivery/staff/orders/${id}/ready`, { token: manager, body: {} })).status, 200);
      const done = await call(base, 'POST', `/api/delivery/staff/orders/${id}/served`, { token: manager, body: {} });
      assert.strictEqual(done.status, 200, JSON.stringify(done.body));
      const [[o]] = await pool.query('SELECT status FROM dinein_orders WHERE id = ?', [id]);
      assert.strictEqual(o.status, 'served');
      const driverTry = await call(base, 'POST', `/api/delivery/staff/orders/${id}/served`, { token: driver, body: {} });
      assert.strictEqual(driverTry.status, 403);
    });

    await check('a manager changes a dish price: the till product changes too', async () => {
      const bad = await call(base, 'PUT', `/api/delivery/staff/menu/items/${latte}/price`, { token: manager, body: { price_minor: -5 } });
      assert.strictEqual(bad.status, 400);
      const no = await call(base, 'PUT', `/api/delivery/staff/menu/items/${latte}/price`, { token: driver, body: { price_minor: 350 } });
      assert.strictEqual(no.status, 403);
      const other = await call(base, 'PUT', `/api/delivery/staff/menu/items/${latte}/price`, { token: otherManager, body: { price_minor: 1 } });
      assert.strictEqual(other.status, 404);
      const r = await call(base, 'PUT', `/api/delivery/staff/menu/items/${latte}/price`, { token: manager, body: { price_minor: 350 } });
      assert.strictEqual(r.status, 200, JSON.stringify(r.body));
      const [[p]] = await pool.query('SELECT price FROM bo_products WHERE email = ? AND pluid = 11', [CAFE.email]);
      assert.strictEqual(Number(p.price), 3.5);
      const menu = await call(base, 'GET', '/api/delivery/staff/menu', { token: manager });
      const item = menu.body.sections.flatMap((s) => s.items).find((i) => i.id === latte);
      assert.strictEqual(item.price_minor, 350);
      await pool.query('UPDATE bo_products SET price = 3.2 WHERE email = ? AND pluid = 11', [CAFE.email]);
    });

    // ------------------------------------- launch review (2026-12-17) fixes
    await check('a password sign-in to an account made with a code is a plain no, not a crash', async () => {
      await pool.execute("INSERT INTO dinein_diners (office_id, email, pass_hash, email_verified_at, last_seen) VALUES (?, 'codeonly@example.test', NULL, NOW(), NOW())", [CAFE.id]);
      const r = await call(base, 'POST', '/api/public/dinein/account/login', { body: { slug: 'scrum-v', email: 'codeonly@example.test', password: 'anything-at-all' } });
      assert.strictEqual(r.status, 401, JSON.stringify(r.body));
    });

    const proveEmail = async (email) => {
      const code = '424242';
      const salt = crypto.randomBytes(16).toString('hex');
      const pub = crypto.randomBytes(16).toString('hex');
      await pool.execute(
        "INSERT INTO dinein_otp (public_id, office_id, channel, destination, code_hash, code_salt, expires_at) VALUES (?, ?, 'email', ?, ?, ?, NOW() + INTERVAL 10 MINUTE)",
        [pub, CAFE.id, email, hashCode(code, salt), salt]
      );
      return call(base, 'POST', '/api/public/dinein/otp/verify', { body: { challenge: pub, code } });
    };

    await check('somebody who registers an address that is not theirs loses it when the owner proves it', async () => {
      const squat = await call(base, 'POST', '/api/public/dinein/account/register', { body: { slug: 'scrum-v', email: 'owner@example.test', password: 'squatters-password' } });
      assert.strictEqual(squat.status, 200, JSON.stringify(squat.body));
      // Make sure the squatter's token is from an earlier second than the proof.
      await new Promise((r) => setTimeout(r, 1100));
      const proved = await proveEmail('owner@example.test');
      assert.strictEqual(proved.status, 200, JSON.stringify(proved.body));
      assert.strictEqual(proved.body.account.has_password, false, 'the squatter\'s password is gone');
      const login = await call(base, 'POST', '/api/public/dinein/account/login', { body: { slug: 'scrum-v', email: 'owner@example.test', password: 'squatters-password' } });
      assert.strictEqual(login.status, 401);
      const old = await call(base, 'GET', '/api/public/dinein/account/orders', { token: squat.body.token });
      assert.strictEqual(old.status, 401, 'the token from before the proof no longer opens the account');
      const steal = await call(base, 'POST', '/api/public/dinein/account/password', { token: squat.body.token, body: { password: 'a-new-password' } });
      assert.strictEqual(steal.status, 401, 'nor sets a password on it');
      const mine = await call(base, 'GET', '/api/public/dinein/account/orders', { token: proved.body.token });
      assert.strictEqual(mine.status, 200);
      // Proving it again does not sign the owner out of their other phones.
      await new Promise((r) => setTimeout(r, 1100));
      const again = await proveEmail('owner@example.test');
      assert.strictEqual(again.status, 200);
      const still = await call(base, 'GET', '/api/public/dinein/account/orders', { token: proved.body.token });
      assert.strictEqual(still.status, 200);
    });

    await check('a fraction of a dish is not sold at a fraction of the price', async () => {
      const r = await call(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { body: order({ lines: [{ item_id: order().lines[0].item_id, qty: 1.5 }] }) });
      assert.strictEqual(r.status, 201, JSON.stringify(r.body));
      const [lines] = await pool.query('SELECT l.qty FROM dinein_order_lines l JOIN dinein_orders o ON o.id = l.dinein_order_id WHERE o.public_id = ?', [r.body.public_id]);
      assert.strictEqual(Number(lines[0].qty), 1, 'one and a half is one, at the price of one');
    });

    await check('the same order sent twice with one Idempotency-Key is placed once', async () => {
      const headers = { 'Idempotency-Key': 'launch-test-' + Date.now() };
      const [a, b] = await Promise.all([
        callWith(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { headers, body: order() }),
        callWith(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { headers, body: order() }),
      ]);
      assert.strictEqual(a.status, 201, JSON.stringify(a.body));
      assert.strictEqual(b.status, 201, JSON.stringify(b.body));
      assert.strictEqual(a.body.public_id, b.body.public_id);
      const [[n]] = await pool.query('SELECT COUNT(*) AS n FROM dinein_orders WHERE public_id = ?', [a.body.public_id]);
      assert.strictEqual(Number(n.n), 1);
      const fresh = await callWith(base, 'POST', '/api/public/dinein/venue/scrum-v/delivery/order', { headers: { 'Idempotency-Key': 'another-' + Date.now() }, body: order() });
      assert.notStrictEqual(fresh.body.public_id, a.body.public_id, 'a new key is a new order');
    });

    await check('password guessing is cut off', async () => {
      let last;
      for (let i = 0; i < 11; i++) {
        last = await call(base, 'POST', '/api/public/dinein/account/login', { body: { slug: 'scrum-v', email: 'target@example.test', password: 'guess-' + i } });
      }
      assert.strictEqual(last.status, 429);
      assert.match(last.body.error, /Too many tries/);
    });

    await check('the team list shows who may manage and who may drive', async () => {
      const no = await call(base, 'GET', '/api/delivery/staff/team', { token: driver });
      assert.strictEqual(no.status, 403);
      const r = await call(base, 'GET', '/api/delivery/staff/team', { token: manager });
      assert.strictEqual(r.status, 200);
      const by = Object.fromEntries(r.body.team.map((t) => [t.name, t]));
      assert.strictEqual(by['Mia Manager'].manage, true);
      assert.strictEqual(by['Mia Manager'].you, true);
      assert.strictEqual(by['Dai Jones'].manage, false);
      assert.strictEqual(by['Dai Jones'].drive, true);
      assert.strictEqual(by['Sam Staff'].drive, false);
      assert.strictEqual(by['Other Boss'], undefined, 'nobody from another venue');
    });
  } finally {
    server.close();
    await pool.end();
    await conn.end();
  }
  console.log(`\n  ${passed} passed, ${failed} failed\n`);
}

main().catch((e) => {
  console.error('  FAIL  the test itself fell over');
  console.error(e);
  process.exitCode = 1;
});
