/**
 * The test venue, from making one to practising in it (2026-12-23).
 *
 *   node test/practice-venue-flow.test.js
 *
 * The owner: "Vesopa back office is not showing the creation of proper flow of
 * the existing venues test venue ... syncing of the test venue should work as
 * well. Choosing the venue should be more easy using the Vesopa Go in the
 * settings of the same Vesopa account venues but should require managers pin."
 *
 *   1. What a trainee does in the practice venue is recorded there, and is
 *      still thrown away if it ever reaches the live one.
 *   2. The copy is all or nothing, and leaves somebody able to sign on.
 *   3. The nightly sync, its switch, and one venue failing.
 *   4. A Go device changing venue: whose PIN, which venues, what comes back.
 */
'use strict';

const assert = require('assert');
const http = require('http');
const express = require('express');
const jwt = require('jsonwebtoken');

const demo = require('../src/demo_venue');
const training = require('../src/training');
const { recordSale } = require('../src/sales');
const { commerceRoutes } = require('../src/commerce');
const { goVenueRoutes, TRIES } = require('../src/go_venues');
const { issueTerminalToken, issueToken } = require('../src/auth');

const SECRET = 'practice-venue-secret';
let passed = 0;
async function check(name, fn) {
  try { await fn(); passed++; console.log(`  ok  ${name}`); } catch (e) {
    console.error(`FAIL  ${name}\n      ${e.stack}`);
    process.exitCode = 1;
  }
}

const ARMS = 'arms@venue.test';
const INN = 'inn@venue.test';
const FAR = 'far@venue.test';
const ARMS_TEST = 'demo.1@vesopa.invalid';

/** A small MySQL: the statements these files send, over plain arrays, with real transactions. */
function world() {
  const db = {
    offices: [
      { id: 1, name: 'The Arms', contact_email: ARMS, status: 'active', demo_of: null },
      { id: 2, name: 'The Inn', contact_email: INN, status: 'active', demo_of: null },
      { id: 3, name: 'Far Away', contact_email: FAR, status: 'active', demo_of: null },
    ],
    bo_products: [
      { id: 10, email: ARMS, name: 'Lager' }, { id: 11, email: ARMS, name: 'Chips' }, { id: 12, email: INN, name: 'Cider' },
    ],
    epos_promotions: [{ id: 30, office: ARMS, name: '2 for 5' }, { id: 31, office: INN, name: 'Theirs' }],
    epos_promotion_products: [{ promotion_id: 30, pluid: 101 }, { promotion_id: 30, pluid: 102 }, { promotion_id: 31, pluid: 101 }],
    epos_orders: [{ id: 'live-1', email: ARMS }],
    bo_clarks: [
      { id: 20, email: ARMS, pluid: 1, clark_name: 'Mo', pin_code: '1111', active: 1, training: 0, permission_group_id: 5 },
      { id: 21, email: ARMS, pluid: 2, clark_name: 'Sam', pin_code: '2222', active: 1, training: 0, permission_group_id: 6 },
      // In no group, so unrestricted on a till: still never a manager here.
      { id: 22, email: ARMS, pluid: 3, clark_name: 'New starter', pin_code: '3333', active: 1, training: 1, permission_group_id: null },
      { id: 23, email: ARMS, pluid: 4, clark_name: 'Left', pin_code: '4444', active: 0, training: 0, permission_group_id: 5 },
      { id: 24, email: INN, pluid: 1, clark_name: 'Di', pin_code: '9999', active: 1, training: 0, permission_group_id: null },
    ],
    epos_permission_groups: [{ id: 5, email: ARMS, is_manager: 1 }, { id: 6, email: ARMS, is_manager: 0 }],
    backoffice_users: [
      { id: 7, email: 'owner@venue.test', approved: 'Y' },
      { id: 8, email: 'vesopa.staff@venue.test', approved: 'Y' },
    ],
    bo_till_seats: [],
    bo_demo_sync: [],
  };
  const columns = {
    bo_products: ['id', 'email', 'name'],
    epos_promotions: ['id', 'office', 'name'],
    epos_promotion_products: ['promotion_id', 'pluid'],
    epos_orders: ['id', 'email'],
    bo_clarks: ['id', 'email', 'pluid', 'clark_name', 'pin_code', 'active', 'training', 'permission_group_id'],
  };
  let nextId = 500;
  const state = { failInsertInto: null };
  const officeWhere = (f) => [db.offices.filter(f).map((o) => ({ ...o }))];

  async function run(sql, p = []) {
    const t = sql.replace(/\s+/g, ' ').trim();
    let m;
    if (/information_schema\.COLUMNS/.test(t)) {
      return [(columns[p[0]] || []).map((name) => ({ name, extra: name === 'id' && p[0] !== 'epos_orders' ? 'auto_increment' : '' }))];
    }
    if (/^CREATE TABLE IF NOT EXISTS bo_demo_sync/.test(t)) return [{}];
    if (/FROM offices WHERE contact_email = \?$/.test(t)) return officeWhere((o) => o.contact_email === p[0]);
    if (/FROM offices WHERE id = \?$/.test(t)) return officeWhere((o) => o.id === Number(p[0]));
    if (/FROM offices WHERE demo_of = \?$/.test(t)) return officeWhere((o) => o.demo_of === Number(p[0]));
    if (/^INSERT INTO offices/.test(t)) {
      db.offices.push({ id: nextId++, name: p[0], contact_email: p[1], status: 'active', demo_of: p[2], demo_refreshed_at: null });
      return [{ affectedRows: 1 }];
    }
    if ((m = /^UPDATE offices SET (demo_refreshed_at|demo_reset_at) = NOW\(\) WHERE id = \?$/.exec(t))) {
      db.offices.find((o) => o.id === p[0])[m[1]] = new Date();
      return [{}];
    }
    if (/SELECT auto_sync, last_ok_at/.test(t)) return [db.bo_demo_sync.filter((r) => r.demo_id === p[0])];
    if (/^INSERT INTO bo_demo_sync/.test(t)) {
      let row = db.bo_demo_sync.find((r) => r.demo_id === p[0]);
      if (!row) db.bo_demo_sync.push(row = { demo_id: p[0], auto_sync: 1, last_error: null, error_at: null });
      if (/auto_sync/.test(t)) row.auto_sync = p[1];
      else if (/VALUES \(\?, \?, NOW\(\)\)/.test(t)) { row.last_error = p[1]; row.error_at = new Date(); } else { row.last_error = null; row.error_at = null; }
      return [{}];
    }
    if (/^SELECT l\.contact_email AS live/.test(t)) {
      return [db.offices.filter((d) => d.demo_of != null).filter((d) => {
        const s = db.bo_demo_sync.find((r) => r.demo_id === d.id);
        return (!s || s.auto_sync) && (!d.demo_refreshed_at || d.demo_refreshed_at < p[0]) && (!s || !s.error_at || s.error_at < p[1]);
      }).map((d) => ({ live: db.offices.find((o) => o.id === d.demo_of).contact_email, name: d.name }))];
    }
    if ((m = /^SELECT \* FROM `(\w+)` WHERE `(\w+)` = \?( AND \(.*training.*\))?$/.exec(t))) {
      return [(db[m[1]] || []).filter((r) => r[m[2]] === p[0] && (!m[3] || Number(r.training) === 1)).map((r) => ({ ...r }))];
    }
    if ((m = /^SELECT \* FROM `(\w+)` WHERE `(\w+)` IN \(\?(, \?)*\)$/.exec(t))) {
      return [db[m[1]].filter((r) => p.includes(r[m[2]])).map((r) => ({ ...r }))];
    }
    if ((m = /^DELETE FROM `(\w+)` WHERE `(\w+)` IN \(SELECT `(\w+)` FROM `(\w+)` WHERE `(\w+)` = \?\)$/.exec(t))) {
      const gone = new Set(db[m[4]].filter((r) => r[m[5]] === p[0]).map((r) => r[m[3]]));
      db[m[1]] = db[m[1]].filter((r) => !gone.has(r[m[2]]));
      return [{}];
    }
    if ((m = /^SELECT COUNT\(\*\) AS n FROM `(\w+)` WHERE `(\w+)` = \?$/.exec(t))) {
      return [[{ n: (db[m[1]] || []).filter((r) => r[m[2]] === p[0]).length }]];
    }
    if ((m = /^INSERT INTO `(\w+)` \((.+?)\) VALUES/.exec(t))) {
      if (state.failInsertInto === m[1]) throw new Error(`Duplicate entry in ${m[1]}`);
      const row = {};
      m[2].split(',').forEach((c, i) => { row[c.trim().replace(/`/g, '')] = p[i]; });
      if (row.id === undefined) row.id = nextId++;
      db[m[1]].push(row);
      return [{ insertId: row.id }];
    }
    if ((m = /^DELETE FROM `(\w+)` WHERE `(\w+)` = \?$/.exec(t))) {
      db[m[1]] = db[m[1]].filter((r) => r[m[2]] !== p[0]);
      return [{}];
    }
    if (/^UPDATE `bo_clarks` SET `default_screen_id`/.test(t)) return [{}];
    if (/^SELECT training FROM bo_clarks WHERE id = \? AND email = \?$/.test(t)) return [db.bo_clarks.filter((c) => c.id === p[0] && c.email === p[1])];
    if (/^SELECT training FROM bo_clarks WHERE email = \? AND pin_code = \?/.test(t)) return [db.bo_clarks.filter((c) => c.email === p[0] && c.pin_code === p[1])];
    if (/FROM bo_clarks c LEFT JOIN epos_permission_groups g/.test(t)) {
      assert.match(t, /COALESCE\(c\.training, 0\) = 0/);
      return [db.bo_clarks.filter((c) => c.email === p[0] && c.active === 1 && c.training === 0).map((c) => ({
        id: c.id, name: c.clark_name, pin: c.pin_code, grp: c.permission_group_id,
        is_manager: (db.epos_permission_groups.find((g) => g.id === c.permission_group_id) || {}).is_manager,
      }))];
    }
    if (/^SELECT id, approved FROM backoffice_users/.test(t)) return [db.backoffice_users.filter((u) => u.email === p[0])];
    if (/^SELECT id FROM bo_till_seats WHERE office = \? AND device_id = \? AND released_at IS NULL$/.test(t)) {
      return [db.bo_till_seats.filter((s) => s.office === p[0] && s.device_id === p[1] && !s.released)];
    }
    throw new Error(`unhandled: ${t}`);
  }

  const pool = {
    db, state, query: run, execute: run,
    async getConnection() {
      let before;
      return {
        query: run, execute: run, release() {},
        async beginTransaction() { before = structuredClone(db); },
        async commit() { before = null; },
        async rollback() { for (const k of Object.keys(db)) db[k] = before[k]; },
      };
    },
  };
  return pool;
}

const testOffice = (pool) => pool.db.offices.find((o) => o.demo_of === 1);
const at = (pool, table, office) => pool.db[table].filter((r) => (r.email || r.office) === office);

function serve(router) {
  const app = express();
  app.use(express.json());
  app.use(router);
  app.use((err, _q, res, _n) => res.status(500).json({ error: err.message }));
  return new Promise((resolve) => {
    const srv = http.createServer(app).listen(0, '127.0.0.1', () => {
      const base = `http://127.0.0.1:${srv.address().port}`;
      resolve({
        close: () => srv.close(),
        async call(method, path, token, body) {
          const r = await fetch(base + path, {
            method,
            headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
            body: body === undefined ? undefined : JSON.stringify(body),
          });
          return { status: r.status, body: await r.json() };
        },
      });
    });
  });
}

(async () => {
  console.log('The test venue\n');

  await check('a trainee\'s work in the practice venue is kept, and in the live one still is not', async () => {
    const pool = world();
    // The shape every till and Go sends: marked, or only the trainee's id or PIN.
    for (const body of [{ training: true }, { staff_id: 22 }, { clerk_pin: '3333' }]) {
      assert.strictEqual(await training.isTrainingSale(pool, ARMS, body), true, 'live');
      assert.strictEqual(await training.isTrainingSale(pool, ARMS_TEST, body), false, 'practice');
    }
    assert.strictEqual(await training.isTrainingSale(pool, ARMS, { staff_id: 20 }), false);
    // Only the reserved address is a practice one, not a venue that mentions it.
    assert.strictEqual(training.isPracticeOffice('vesopa.invalid@venue.test'), false);
  });

  // A test card brings no money in (2026-12-25): its sale was in the takings,
  // the Z and the member's points like any other.
  const testCard = (minor, tip = 0) => ({ method: 'card', amount_minor: minor, reference: 'test:pi_1', gratuity_minor: tip });
  const cash = (minor) => ({ method: 'cash', amount_minor: minor, reference: null });
  const closed = { closed_at: '2026-12-25T12:00:00Z', total_minor: 1000 };

  await check('a sale paid with test cards alone is thrown away live, and kept in the practice venue', async () => {
    const pool = world();
    const sale = { ...closed, id: 'test-sale', payments: [testCard(400), testCard(600)] };
    assert.strictEqual(await training.isTrainingSale(pool, ARMS, sale), true);
    assert.strictEqual(await training.isTrainingSale(pool, ARMS_TEST, { ...sale, id: 'practice-sale' }), false);
    // Real money in any part of it, or no way to tell: it counts.
    for (const payments of [
      [testCard(400), cash(600)], [cash(1000)], [{ method: 'card', amount_minor: 1000, reference: 'pi_1' }],
      [{ method: 'card', amount_minor: 1000, reference: null }], [{ method: 'card', amount_minor: 1000, reference: 'manual:test:1' }], [], undefined,
    ]) {
      assert.strictEqual(await training.isTrainingSale(pool, ARMS, { ...closed, id: 'real-sale', payments }), false, JSON.stringify(payments));
    }
    // A bill still open stays on the shared plan, whatever has been paid of it.
    assert.strictEqual(await training.isTrainingSale(pool, ARMS, { id: 'open', payments: [testCard(400)] }), false);
    // A deposit or a voucher somebody named "test:" is not a card.
    assert.strictEqual(await training.isTrainingSale(pool, ARMS, { ...closed, id: 'real-sale', payments: [{ method: 'deposit', amount_minor: 1000, reference: 'test:1' }] }), false);
    // The points an older Go asks for afterwards, or a loyalty card tapped after
    // a newer one's, which marks its own.
    assert.strictEqual(training.wasTestSale('test-sale'), true);
    assert.strictEqual(await training.isTrainingSale(pool, ARMS, { ...sale, id: 'marked-sale', training: true }), true);
    assert.strictEqual(training.wasTestSale('marked-sale'), true);
    for (const id of ['practice-sale', 'real-sale', 'open', undefined, '']) assert.strictEqual(training.wasTestSale(id), false, String(id));
  });

  await check('no points for a sale a test card paid, and the rest go through', async () => {
    const pool = world();
    await training.isTrainingSale(pool, ARMS, { ...closed, id: 'test-sale-2', payments: [testCard(1000)] });
    let asked = 0;
    const app = express();
    app.use(express.json());
    app.use('/api', commerceRoutes({ pool: { getConnection: async () => { asked++; return { rollback: async () => {}, release: () => {} }; } }, broadcast: () => {}, secret: SECRET }));
    const server = await new Promise((ok) => { const s = app.listen(0, () => ok(s)); });
    const till = issueTerminalToken({ officeEmail: ARMS, officeId: 1, email: 'owner@venue.test' }, SECRET);
    const earn = (orderId) => fetch(`http://127.0.0.1:${server.address().port}/api/loyalty/points`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${till}` }, body: JSON.stringify({ kind: 'earn', points: 10, order_id: orderId }),
    }).then((r) => r.status);
    try {
      assert.strictEqual(await earn('test-sale-2'), 409);
      assert.strictEqual(asked, 0);
      await earn('a-real-sale');
      assert.strictEqual(asked, 1);
    } finally { server.close(); }
  });

  await check('part paid with a test card: only the money that came in is filed', async () => {
    const written = async (order) => {
      const rows = [];
      await recordSale({ execute: async (sql, p) => { rows.push([sql, p]); return [{ affectedRows: 1 }]; }, query: async () => [[]] }, order);
      return {
        order: rows.find(([sql]) => sql.includes('INTO epos_orders'))[1],
        payments: rows.filter(([sql]) => sql.includes('INTO epos_payments')).map(([, p]) => [p[1], p[2], p[8]]),
      };
    };
    const sale = (email) => ({ ...closed, id: 'part', email, subtotal_minor: 1000, discount_minor: 0, gratuity_minor: 150, notes: 'Void 1x Cola', payments: [testCard(400, 100), cash(1000)] });
    const live = sale(ARMS);
    const w = await written(live);
    // discount, total, notes; a tenner handed over for the six pounds left.
    assert.deepStrictEqual([w.order[5], w.order[7], w.order[9]], [400, 600, 'Test card payment 4.00: no money was taken\nVoid 1x Cola']);
    assert.deepStrictEqual(w.payments, [['cash', 1000, 600]]);
    // What server.js tells the phones and screens next is this same order.
    assert.deepStrictEqual([live.total_minor, live.gratuity_minor, live.payments.length], [600, 50, 1]);
    // Items came off after a test card paid: nothing is filed below nothing.
    const less = await written({ ...sale(ARMS), id: 'less', total_minor: 300 });
    assert.deepStrictEqual([less.order[5], less.order[7]], [300, 0]);
    const practice = await written(sale(ARMS_TEST));
    assert.deepStrictEqual([practice.order[5], practice.order[7], practice.payments.length], [0, 1000, 2]);
    const plain = await written({ ...sale(ARMS), payments: [cash(1000)] });
    assert.deepStrictEqual([plain.order[5], plain.order[7], plain.order[9]], [0, 1000, 'Void 1x Cola']);
  });

  await check('making one copies the setup and the training accounts, and no sales or real PINs', async () => {
    const pool = world();
    const r = await demo.syncDemo(pool, ARMS);
    assert.strictEqual(r.created, true);
    const office = testOffice(pool).contact_email;
    assert.strictEqual(office, ARMS_TEST);
    assert.deepStrictEqual(at(pool, 'bo_products', office).map((x) => x.name), ['Lager', 'Chips']);
    assert.deepStrictEqual(at(pool, 'bo_clarks', office).map((x) => x.pin_code), ['3333']);
    assert.strictEqual(at(pool, 'epos_orders', office).length, 0);
  });

  await check('a venue with no training account still gets somebody who can sign on, there alone', async () => {
    const pool = world();
    await demo.syncDemo(pool, INN);
    const twin = pool.db.offices.find((o) => o.demo_of === 2).contact_email;
    assert.deepStrictEqual(at(pool, 'bo_clarks', twin).map((c) => [c.clark_name, c.pin_code, c.training]), [[demo.TRAINEE.name, '1234', 1]]);
    assert.strictEqual(at(pool, 'bo_clarks', INN).length, 1, 'the live venue\'s staff are not touched');
    // Shown on the PIN pad, so never the PIN of somebody at the live venue.
    pool.db.bo_clarks.find((c) => c.email === INN).pin_code = '1234';
    await demo.syncDemo(pool, INN);
    assert.deepStrictEqual(at(pool, 'bo_clarks', twin).map((c) => c.pin_code), ['2468']);
  });

  await check('the products an offer covers come with it, and are replaced with it', async () => {
    const pool = world();
    await demo.syncDemo(pool, ARMS);
    await demo.syncDemo(pool, ARMS);
    const offer = at(pool, 'epos_promotions', ARMS_TEST);
    assert.strictEqual(offer.length, 1);
    const covers = (id) => pool.db.epos_promotion_products.filter((r) => r.promotion_id === id).map((r) => r.pluid);
    assert.deepStrictEqual(covers(offer[0].id), [101, 102]);
    assert.deepStrictEqual(covers(30), [101, 102], 'the live offer keeps its own');
    assert.strictEqual(pool.db.epos_promotion_products.length, 5, 'no leftovers, and the other venue\'s is not copied');
  });

  await check('syncing again replaces, never doubles, and keeps the practice sales', async () => {
    const pool = world();
    await demo.syncDemo(pool, ARMS);
    pool.db.epos_orders.push({ id: 'practice-1', email: ARMS_TEST });
    pool.db.bo_products.push({ id: 13, email: ARMS, name: 'Pie' });
    const r = await demo.syncDemo(pool, ARMS);
    assert.strictEqual(r.created, false);
    assert.deepStrictEqual(at(pool, 'bo_products', ARMS_TEST).map((x) => x.name), ['Lager', 'Chips', 'Pie']);
    assert.strictEqual(at(pool, 'epos_orders', ARMS_TEST).length, 1);
    assert.strictEqual(at(pool, 'bo_products', ARMS).length, 3, 'the live venue is only read');
  });

  await check('a double press is one copy', async () => {
    const pool = world();
    await Promise.all([demo.syncDemo(pool, ARMS), demo.syncDemo(pool, ARMS)]);
    assert.strictEqual(pool.db.offices.filter((o) => o.demo_of === 1).length, 1);
    assert.strictEqual(at(pool, 'bo_products', ARMS_TEST).length, 2);
  });

  await check('a copy that fails half way changes nothing, and says so', async () => {
    const pool = world();
    pool.state.failInsertInto = 'bo_clarks';
    await assert.rejects(demo.syncDemo(pool, ARMS), /Duplicate entry/);
    assert.strictEqual(testOffice(pool), undefined, 'no empty venue is left behind');
    pool.state.failInsertInto = null;
    await demo.syncDemo(pool, ARMS);
    pool.state.failInsertInto = 'bo_products';
    await assert.rejects(demo.syncDemo(pool, ARMS), /Duplicate entry/);
    assert.strictEqual(at(pool, 'bo_products', ARMS_TEST).length, 2, 'what was there is still there');
    assert.match((await demo.syncState(pool, testOffice(pool).id)).last_error, /Duplicate entry/);
    pool.state.failInsertInto = null;
    await demo.syncDemo(pool, ARMS);
    assert.strictEqual((await demo.syncState(pool, testOffice(pool).id)).last_error, null);
  });

  await check('every night at four, once, unless it is switched off; one failing does not stop the next', async () => {
    const pool = world();
    await demo.syncDemo(pool, ARMS);
    await demo.syncDemo(pool, INN);
    const yesterday = new Date(Date.now() - 864e5);
    const age = () => pool.db.offices.filter((o) => o.demo_of).forEach((o) => { o.demo_refreshed_at = yesterday; });
    // Four o'clock today, as the fake database's NOW() is this moment.
    const four = new Date(); four.setHours(4, 0, 0, 0);
    const at4 = () => (four > new Date() ? new Date(four - 864e5) : new Date(four));
    const told = [];
    const quiet = { error() {} };
    const tick = demo.startDemoSync({ pool, changed: (o) => told.push(o), log: quiet, now: at4 });
    const noon = demo.startDemoSync({ pool, log: quiet, now: () => { const d = at4(); d.setHours(12); return d; } });
    age();
    assert.strictEqual(await noon(), 0, 'not at noon');
    assert.strictEqual(await tick(), 2);
    assert.deepStrictEqual(told.sort(), pool.db.offices.filter((o) => o.demo_of).map((o) => o.contact_email).sort());
    assert.strictEqual(await tick(), 0, 'once a night');

    age();
    await demo.setAutoSync(pool, testOffice(pool).id, false, 'owner@venue.test');
    assert.strictEqual(await tick(), 1, 'the one switched off is left alone');
    assert.strictEqual((await demo.syncState(pool, testOffice(pool).id)).auto, false);

    age();
    await demo.setAutoSync(pool, testOffice(pool).id, true, 'owner@venue.test');
    pool.db.offices.find((o) => o.id === 1).name = 'The Arms';
    const query = pool.query;
    pool.query = async (sql, p) => {
      if (/FROM offices WHERE contact_email/.test(sql) && p[0] === ARMS) throw new Error('lost');
      return query(sql, p);
    };
    assert.strictEqual(await tick(), 1, 'the other venue is still copied');
    pool.query = query;
  });

  await check('the back office page: none, then made, its counts, its PINs, its switch', async () => {
    const pool = world();
    const s = await serve(demo.demoRoutes({ pool, secret: SECRET }));
    const token = issueToken({ id: 7, email: 'owner@venue.test', officeId: 1 }, SECRET);
    try {
      assert.strictEqual((await s.call('GET', '/api/demo/setup', token)).body.demo, null);
      assert.strictEqual((await s.call('PUT', '/api/demo/settings', token, { auto: false })).status, 404);
      const made = await s.call('POST', '/api/demo/refresh', token);
      assert.strictEqual(made.body.created, true);
      const { body } = await s.call('GET', '/api/demo/setup', token);
      assert.strictEqual(body.demo.auto, true);
      assert.strictEqual(body.demo.counts.products, 2);
      assert.strictEqual(body.demo.counts.sales, 0);
      assert.deepStrictEqual(body.demo.trainees, [{ name: 'New starter', pin: '3333' }]);
      assert.strictEqual((await s.call('PUT', '/api/demo/settings', token, { auto: 'no' })).status, 400);
      assert.strictEqual((await s.call('PUT', '/api/demo/settings', token, { auto: false })).status, 200);
      assert.strictEqual((await s.call('GET', '/api/demo/setup', token)).body.demo.auto, false);
      // The banner's call, asked for by every page, never carries a PIN.
      assert.doesNotMatch(JSON.stringify((await s.call('GET', '/api/demo', token)).body), /3333/);
      const inside = issueToken({ id: 7, email: 'owner@venue.test', officeId: testOffice(pool).id }, SECRET);
      assert.strictEqual((await s.call('POST', '/api/demo/refresh', inside)).status, 400);
    } finally { s.close(); }
  });

  // ---- Vesopa Go changing venue --------------------------------------------

  async function goWorld({ by = 'owner@venue.test', manages = [1, 2] } = {}) {
    const pool = world();
    const seats = pool.db.bo_till_seats;
    const s = await serve(goVenueRoutes({
      pool,
      secret: SECRET,
      sitesFor: async (_db, userId) => (userId === 7
        ? pool.db.offices.filter((o) => manages.includes(o.id) || manages.includes(o.demo_of)).map((o) => ({ ...o, demo: o.demo_of != null }))
        : pool.db.offices.filter((o) => o.id === 3)),
      signInDevice: async (_db, a) => {
        const mine = seats.find((x) => x.office === a.office && x.device_id === a.deviceId && !x.released);
        if (mine) return mine.id;
        if (a.office === INN && pool.innFull) { const e = new Error('full'); e.name = 'SeatLimitError'; e.limit = 1; throw e; }
        const id = `seat-${seats.length + 1}`;
        seats.push({ id, office: a.office, device_id: a.deviceId, kind: a.kind });
        return id;
      },
      releaseSeat: async (_db, a) => { seats.find((x) => x.id === a.seatId).released = true; },
    }));
    seats.push({ id: 'home', office: ARMS, device_id: 'phone', kind: 'go' });
    const token = issueTerminalToken({ officeEmail: ARMS, officeId: 1, email: by }, SECRET, undefined, 'home');
    const unlock = async (t, pin = '1111') => s.call('POST', '/till/venues/unlock', t, { pin });
    const move = async (t, pass, venue, test = false) => s.call('POST', '/till/venues/switch', t, { pass, venue, test, device_id: 'phone', device_name: 'iPhone' });
    return { pool, seats, s, token, unlock, move, open: (office) => seats.filter((x) => x.office === office && !x.released).length };
  }

  await check('only a manager\'s PIN opens the list: not staff, a trainee, a leaver or another venue\'s manager', async () => {
    const g = await goWorld();
    try {
      for (const pin of ['2222', '3333', '4444', '9999', '', undefined]) {
        const r = await g.unlock(g.token, pin === undefined ? null : pin);
        assert.strictEqual(r.status, 403, `PIN ${pin}`);
        assert.strictEqual(r.body.pass, undefined);
      }
      // Six wrong ones: now even the right PIN has to wait.
      assert.strictEqual(TRIES, 6);
      assert.strictEqual((await g.unlock(g.token)).status, 429);
    } finally { g.s.close(); }
  });

  await check('the account\'s venues, each with its test venue, and nobody else\'s', async () => {
    const g = await goWorld();
    try {
      const { body } = await g.unlock(g.token);
      assert.deepStrictEqual(body.venues, [
        { id: 1, name: 'The Arms', current: true, test: { ready: false, current: false } },
        { id: 2, name: 'The Inn', current: false, test: { ready: false, current: false } },
      ]);
      assert.strictEqual((await g.move(g.token, body.pass, 3)).status, 403, 'a venue not on the list');
    } finally { g.s.close(); }
  });

  await check('a device Vesopa set up for a venue never shows Vesopa\'s own venues', async () => {
    for (const by of ['vesopa.staff@venue.test', 'nobody@venue.test', null]) {
      const g = await goWorld({ by });
      try {
        const { body } = await g.unlock(g.token);
        assert.deepStrictEqual(body.venues.map((v) => v.name), ['The Arms'], String(by));
        assert.strictEqual((await g.move(g.token, body.pass, 3)).status, 403);
      } finally { g.s.close(); }
    }
  });

  await check('into the test venue and back: made on first use, the live licence kept, the live manager\'s PIN', async () => {
    const g = await goWorld();
    try {
      const { body: list } = await g.unlock(g.token);
      const { status, body } = await g.move(g.token, list.pass, 1, true);
      assert.strictEqual(status, 200);
      assert.strictEqual(body.user.officeEmail, ARMS_TEST);
      assert.strictEqual(body.test, true);
      assert.deepStrictEqual(body.trainees, [{ name: 'New starter', pin: '3333' }]);
      assert.strictEqual(g.open(ARMS), 1, 'the live licence is still this phone\'s');

      const claims = jwt.verify(body.terminalToken, SECRET);
      assert.strictEqual(claims.scope, 'terminal');
      assert.strictEqual(claims.office, ARMS_TEST);
      // No back-office session for a till PIN.
      assert.strictEqual(body.token, undefined);

      assert.strictEqual((await g.unlock(body.terminalToken, '3333')).status, 403, 'a trainee cannot go back to the real till');
      const back = await g.unlock(body.terminalToken);
      assert.strictEqual(back.body.venues[0].test.current, true);
      assert.strictEqual(back.body.venues[0].current, false);
      const home = await g.move(body.terminalToken, back.body.pass, 1);
      assert.strictEqual(jwt.verify(home.body.terminalToken, SECRET).jti, 'home', 'the same licence again');
      assert.strictEqual(g.open(ARMS_TEST), 0);
    } finally { g.s.close(); }
  });

  await check('to another venue: its licence is taken first, then the old one is given back', async () => {
    const g = await goWorld();
    try {
      const { body: list } = await g.unlock(g.token);
      g.pool.innFull = true;
      const full = await g.move(g.token, list.pass, 2);
      assert.strictEqual(full.status, 409);
      assert.match(full.body.error, /The Inn is in use/);
      assert.strictEqual(g.open(ARMS), 1, 'a refused move leaves the device where it was');
      g.pool.innFull = false;
      const ok = await g.move(g.token, list.pass, 2);
      assert.strictEqual(ok.body.user.officeEmail, INN);
      assert.deepStrictEqual([g.open(ARMS), g.open(INN)], [0, 1]);
    } finally { g.s.close(); }
  });

  await check('a pass is one device\'s venue only, and nothing else opens the switch', async () => {
    const g = await goWorld();
    try {
      const { body: list } = await g.unlock(g.token);
      const other = issueTerminalToken({ officeEmail: INN, officeId: 2, email: 'owner@venue.test' }, SECRET, undefined, 'x');
      assert.strictEqual((await g.move(other, list.pass, 1)).status, 401);
      assert.strictEqual((await g.move(g.token, g.token, 2)).status, 401);
      assert.strictEqual((await g.move(g.token, undefined, 2)).status, 401);
      const session = issueToken({ id: 7, email: 'owner@venue.test', officeId: 1 }, SECRET);
      assert.strictEqual((await g.unlock(session)).status, 401);
    } finally { g.s.close(); }
  });

  console.log(`\n${passed} passed`);
})();
