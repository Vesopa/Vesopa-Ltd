/**
 * The test venue, end to end, on the STAGING back office (2026-12-24).
 *
 *   node tool/test-venue-check.js        (in the app's folder on the server)
 *
 * The unit tests run against made-up tables; this runs the real routes over
 * HTTP against the real database: make a venue's test venue, sync it twice,
 * practise in it, move a Vesopa Go device in and out by a manager's PIN, clear
 * it, and prove the venue it was copied from did not change by one row.
 *
 * Refuses any database whose name does not end in _staging. Its output goes to
 * a public log: names of tables and counts only, never a venue, person or PIN.
 */
'use strict';

const crypto = require('crypto');
const path = require('path');

require('dotenv').config({ path: path.join(__dirname, '..', '.env') });
const mysql = require('mysql2/promise');

const demo = require('../src/demo_venue');
const licences = require('../src/licences');
const tillSeats = require('../src/till_seats');
const { issueToken, issueTerminalToken } = require('../src/auth');
const { parsePermissions } = require('../src/permissions');

const SECRET = process.env.JWT_SECRET;
const BASE = `http://127.0.0.1:${process.env.PORT || 4000}`;
const DEVICE = 'test-venue-check';

let bad = 0;
const mask = (s) => String(s).replace(/'[^']*'/g, "'…'").replace(/[^\s@]+@[^\s@]+/g, '<email>').slice(0, 200);
function say(ok, name, detail = '') {
  if (!ok) bad++;
  console.log(`${ok ? '  ok  ' : 'FAIL  '}${name}${detail ? `: ${mask(detail)}` : ''}`);
}

async function call(method, url, token, body) {
  const r = await fetch(BASE + url, {
    method,
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  let j = null;
  try { j = await r.json(); } catch { /* not JSON */ }
  return { status: r.status, body: j };
}

async function main() {
  if (!/_staging$/.test(process.env.DB_NAME || '')) throw new Error('This is for the staging database only.');
  const pool = mysql.createPool({
    host: process.env.DB_HOST || 'localhost', port: Number(process.env.DB_PORT) || 3306,
    user: process.env.DB_USER, password: process.env.DB_PASSWORD, database: process.env.DB_NAME, connectionLimit: 4,
  });
  tillSeats.init && tillSeats.init(pool);

  // A venue with products, somebody who signs in, and a manager on the till;
  // one with Vesopa Go licences first, so the way back can be tried too.
  const [venues] = await pool.query(
    `SELECT o.id, o.contact_email AS office, u.id AS user_id, u.email AS user_email, u.role, r.permissions, r.id AS role_id,
            (SELECT COUNT(*) FROM bo_products p WHERE p.email = o.contact_email) AS products,
            (SELECT COALESCE(MAX(l.seats), 0) FROM bo_licence_limits l
              WHERE l.office = o.contact_email COLLATE utf8mb4_general_ci AND l.kind = 'go') AS go_seats
       FROM offices o JOIN backoffice_users u ON u.office_id = o.id AND u.approved = 'Y'
       LEFT JOIN bo_user_roles r ON r.id = u.role_id
      WHERE o.demo_of IS NULL AND o.status = 'active' AND COALESCE(u.role, 'office') <> 'admin'
      ORDER BY (go_seats > 0) DESC, products DESC`);
  let venue = null;
  let pin = null;
  // The page shows training PINs and changes the test venue: Staff's two keys.
  const may = (v) => v.role_id == null || ['people.staff', 'people.edit'].every((k) => parsePermissions(v.permissions).includes(k));
  for (const v of venues.filter(may)) {
    const [[m]] = await pool.query(
      `SELECT c.pin_code AS pin FROM bo_clarks c
         LEFT JOIN epos_permission_groups g ON g.id = c.permission_group_id AND g.email = c.email
        WHERE c.email = ? AND COALESCE(c.active, 1) = 1 AND COALESCE(c.training, 0) = 0
          AND COALESCE(c.pin_code, '') <> '' AND (c.permission_group_id IS NULL OR g.is_manager = 1) LIMIT 1`, [v.office]);
    if (m && Number(v.products)) { venue = v; pin = String(m.pin); break; }
  }
  if (!venue) throw new Error('No venue on staging has products, a login and a manager PIN.');
  console.log(`venue ${venue.id}: ${venue.products} products, ${venue.go_seats} Go licences`);

  /** Every row the venue has in every table the copy reads or clears. */
  async function fingerprint(office, id) {
    const out = {};
    for (const table of new Set([...demo.SETUP.map((e) => e.table), ...demo.PRACTICE])) {
      const s = await demo.shapeOf(pool, table);
      const entry = demo.SETUP.find((e) => e.table === table);
      if (!s || (!s.tenant && !(entry && entry.childOf))) continue;
      let rows;
      if (s.tenant) [rows] = await pool.query(`SELECT * FROM \`${table}\` WHERE \`${s.tenant}\` = ?`, [s.tenantIsId ? id : office]);
      else {
        const above = await demo.shapeOf(pool, entry.links[entry.childOf]);
        [rows] = await pool.query(
          `SELECT c.* FROM \`${table}\` c JOIN \`${entry.links[entry.childOf]}\` p ON p.\`${above.auto}\` = c.\`${entry.childOf}\` WHERE p.\`${above.tenant}\` = ?`,
          [above.tenantIsId ? id : office]);
      }
      const lines = rows.map((r) => JSON.stringify(r)).sort();
      out[table] = { n: rows.length, hash: crypto.createHash('sha1').update(lines.join('\n')).digest('hex'), rows };
    }
    return out;
  }

  // Making one from nothing, for a venue that has none; and one that breaks
  // half way first, which must leave nothing behind.
  const [fresh] = await pool.query(
    `SELECT o.id, o.contact_email AS office FROM offices o
      WHERE o.demo_of IS NULL AND o.status = 'active' AND NOT EXISTS (SELECT 1 FROM offices d WHERE d.demo_of = o.id)
      ORDER BY (SELECT COUNT(*) FROM bo_products p WHERE p.email = o.contact_email) DESC LIMIT 1`);
  if (!fresh.length) console.log('      every venue here has a test venue already: making one was not tried');
  else {
    const v = fresh[0];
    const was = await fingerprint(v.office, v.id);
    const breaks = {
      query: (...a) => pool.query(...a),
      execute: (...a) => pool.execute(...a),
      async getConnection() {
        const c = await pool.getConnection();
        const run = c.execute.bind(c);
        return {
          query: c.query.bind(c), release: () => c.release(),
          beginTransaction: () => c.beginTransaction(), commit: () => c.commit(), rollback: () => c.rollback(),
          execute: (sql, args) => (/INSERT INTO `bo_clarks`/.test(sql) ? Promise.reject(new Error('stopped on purpose')) : run(sql, args)),
        };
      },
    };
    let why = '';
    try { await demo.syncDemo(breaks, v.office); } catch (e) { why = e.message; }
    say(why === 'stopped on purpose' && !(await demo.demoFor(pool, v.office)), 'a copy that breaks half way leaves no test venue behind', why);
    const t0 = Date.now();
    const { demo: one, created } = await demo.syncDemo(pool, v.office);
    const got = await fingerprint(one.contact_email, one.id);
    const short = Object.keys(was).filter((k) => demo.SETUP.some((e) => e.table === k && !e.dropUnlinked) && k !== 'bo_clarks' && was[k].n !== got[k].n);
    say(created && short.length === 0 && got.bo_clarks.n >= 1, 'one is made from nothing, in full', short.join(', ') || `${got.bo_products.n} products, ${Date.now() - t0} ms`);
    const now = await fingerprint(v.office, v.id);
    say(Object.keys(was).every((k) => was[k].hash === now[k].hash), 'and its live venue did not change');
  }

  const session = issueToken({ id: venue.user_id, email: venue.user_email, role: venue.role || 'office', officeId: venue.id }, SECRET, '30m');
  const limited = venues.find((v) => v.id === venue.id && !may(v));
  if (limited) {
    const theirs = issueToken({ id: limited.user_id, email: limited.user_email, role: limited.role || 'office', officeId: venue.id }, SECRET, '5m');
    const r = await call('POST', '/api/demo/reset', theirs);
    say(r.status === 403, 'a login without the Staff permission is refused', `status ${r.status}`);
  }
  const before = await fingerprint(venue.office, venue.id);
  let seat = null;
  try {
    const first = await call('GET', '/api/demo/setup', session);
    say(first.status === 200, 'the Test venue page reads', `status ${first.status}, ${first.body && first.body.demo ? 'one was there already' : 'none yet'}`);

    let t = Date.now();
    const made = await call('POST', '/api/demo/refresh', session);
    say(made.status === 200, made.body && made.body.created ? 'a test venue is made' : 'the test venue is synced', `status ${made.status}, ${Date.now() - t} ms`);
    if (made.status !== 200) return;
    const twin = await demo.demoFor(pool, venue.office);

    const same = async (label) => {
      const copy = await fingerprint(twin.contact_email, twin.id);
      const off = [];
      for (const e of demo.SETUP) {
        if (!before[e.table]) continue; // not on this server yet, or not a venue's: said once, below
        const want = e.table === 'bo_clarks'
          ? Math.max(1, before.bo_clarks.rows.filter((r) => Number(r.training) === 1).length)
          : before[e.table].n;
        // A Go layout whose screen has gone is left out on purpose.
        if (copy[e.table].n !== want && !(e.dropUnlinked && copy[e.table].n < want)) off.push(`${e.table} ${copy[e.table].n} of ${want}`);
      }
      say(off.length === 0, label, off.length ? off.join(', ') : `${demo.SETUP.length} tables, ${demo.SETUP.reduce((n, e) => n + (copy[e.table] ? copy[e.table].n : 0), 0)} rows`);
      return copy;
    };
    const copy = await same('every setup table is copied in full');
    console.log(`      offers: ${copy.epos_promotions ? copy.epos_promotions.n : 0} with ${copy.epos_promotion_products ? copy.epos_promotion_products.n : 0} products, mix and match: ${copy.bo_mix_match ? copy.bo_mix_match.n : 0} with ${copy.bo_mix_match_products ? copy.bo_mix_match_products.n : 0}`);
    console.log(`      not here: ${demo.SETUP.map((e) => e.table).filter((t) => !before[t]).join(', ') || 'none'}`);

    const stray = [];
    for (const e of demo.SETUP) {
      for (const [column, parent] of Object.entries(e.links || {})) {
        const mine = new Set((copy[parent] ? copy[parent].rows : []).map((r) => r.id));
        const n = (copy[e.table] ? copy[e.table].rows : []).filter((r) => r[column] != null && Number(r[column]) !== 0 && !mine.has(r[column])).length;
        if (n) stray.push(`${e.table}.${column} ${n}`);
      }
    }
    say(stray.length === 0, 'nothing in it points at the live venue', stray.join(', '));

    const page = await call('GET', '/api/demo/setup', session);
    const people = (page.body.demo && page.body.demo.trainees) || [];
    say(people.length > 0 && people.every((p) => p.pin), 'somebody can sign on', `${people.length} training PIN(s)`);

    // Practising, as a till does it.
    const [[item]] = await pool.query('SELECT pluid, product_name FROM bo_products WHERE email = ? AND pluid IS NOT NULL LIMIT 1', [twin.contact_email]);
    const [[trainee]] = await pool.query('SELECT id FROM bo_clarks WHERE email = ? AND training = 1 LIMIT 1', [twin.contact_email]);
    const till = issueTerminalToken({ officeEmail: twin.contact_email, officeId: twin.id, email: venue.user_email }, SECRET, '30m',
      await licences.signInDevice(pool, { office: twin.contact_email, kind: 'go', deviceId: DEVICE, deviceName: DEVICE, by: venue.user_email }));
    const order = (id) => ({
      id, staff_id: trainee.id, training: true, total_minor: 450, subtotal_minor: 450, closed_at: new Date().toISOString(),
      lines: [{ plu_id: item.pluid, name: item.product_name || 'Practice', quantity: 1, unit_price_minor: 450 }],
      payments: [{ method: 'cash', amount_minor: 450 }],
    });
    const sale = crypto.randomUUID();
    const sold = await call('POST', '/till/orders', till, order(sale));
    const [[kept]] = await pool.query('SELECT email FROM epos_orders WHERE id = ?', [sale]);
    say(sold.status === 201 && kept && kept.email === twin.contact_email, 'a practice sale is kept in the test venue', `status ${sold.status}`);
    const bill = crypto.randomUUID();
    await call('POST', '/till/open-bills', till, { id: bill, staff_id: trainee.id, training: true, payload: {} });
    const [[open]] = await pool.query('SELECT COUNT(*) AS n FROM epos_open_bills WHERE id = ?', [bill]);
    say(Number(open.n) === 1, 'an open practice table is shared in the test venue');

    // The live venue still refuses practice work.
    seat = await licences.signInDevice(pool, { office: venue.office, kind: Number(venue.go_seats) ? 'go' : 'till', deviceId: DEVICE, deviceName: DEVICE, by: venue.user_email });
    const liveTill = issueTerminalToken({ officeEmail: venue.office, officeId: venue.id, email: venue.user_email }, SECRET, '30m', seat);
    const stopped = crypto.randomUUID();
    const refused = await call('POST', '/till/orders', liveTill, { ...order(stopped), staff_id: undefined });
    const [[none]] = await pool.query('SELECT COUNT(*) AS n FROM epos_orders WHERE id = ?', [stopped]);
    say(refused.status === 200 && Number(none.n) === 0, 'a training sale sent to the live venue is still recorded nowhere', `status ${refused.status}`);

    t = Date.now();
    const again = await call('POST', '/api/demo/refresh', session);
    say(again.status === 200 && again.body.created === false, 'it syncs again', `status ${again.status}, ${Date.now() - t} ms`);
    await same('and is replaced, not doubled');
    const [[still]] = await pool.query('SELECT COUNT(*) AS n FROM epos_orders WHERE id = ?', [sale]);
    say(Number(still.n) === 1, 'the practice sale is still there after a sync');

    await call('PUT', '/api/demo/settings', session, { auto: false });
    const off = (await call('GET', '/api/demo/setup', session)).body.demo.auto;
    await call('PUT', '/api/demo/settings', session, { auto: true });
    const on = (await call('GET', '/api/demo/setup', session)).body.demo.auto;
    say(off === false && on === true, 'the nightly switch goes off and on');

    // Vesopa Go changing venue.
    const wrong = await call('POST', '/till/venues/unlock', liveTill, { pin: '99999999' });
    say(wrong.status === 403, 'a wrong PIN opens nothing', `status ${wrong.status}`);
    const list = await call('POST', '/till/venues/unlock', liveTill, { pin });
    say(list.status === 200 && list.body.venues[0].id === venue.id && list.body.venues[0].test.ready === true, 'a manager\'s PIN lists the venues', `status ${list.status}, ${list.body.venues ? list.body.venues.length : 0} venue(s)`);
    const move = (token, pass, test) => call('POST', '/till/venues/switch', token, { pass, venue: venue.id, test, device_id: DEVICE, device_name: DEVICE });
    const into = await move(liveTill, list.body.pass, true);
    const staff = into.status === 200 ? await call('GET', '/till/staff', into.body.terminalToken) : { body: [] };
    say(into.status === 200 && into.body.token === undefined && staff.body.length === people.length, 'the device goes into the test venue and gets its staff', `status ${into.status}, ${staff.body.length} staff`);
    if (into.status === 200) {
      const inside = await call('POST', '/till/venues/unlock', into.body.terminalToken, { pin: String(people[0].pin) });
      say(inside.status === 403, 'a training PIN does not bring it back', `status ${inside.status}`);
      const out = await call('POST', '/till/venues/unlock', into.body.terminalToken, { pin });
      const home = await move(into.body.terminalToken, out.body.pass, false);
      if (Number(venue.go_seats)) say(home.status === 200 && home.body.user.officeEmail === venue.office, 'the live venue\'s manager does', `status ${home.status}`);
      else say(home.status === 409, 'a venue with no Go licence is told so', `status ${home.status}`);
    }

    const cleared = await call('POST', '/api/demo/reset', session);
    const after = await fingerprint(twin.contact_email, twin.id);
    const [[lines]] = await pool.query('SELECT (SELECT COUNT(*) FROM epos_order_lines WHERE order_id = ?) + (SELECT COUNT(*) FROM epos_payments WHERE order_id = ?) AS n', [sale, sale]);
    say(Number(lines.n) === 0, 'and leaves no lines or payments behind');
    say(cleared.status === 200 && after.epos_orders.n === 0 && after.epos_open_bills.n === 0 && after.bo_products.n === copy.bo_products.n, 'clearing empties the practice sales and keeps the products', `status ${cleared.status}`);
  } finally {
    await pool.query('UPDATE bo_till_seats SET released_at = NOW(), release_reason = ? WHERE device_id = ? AND released_at IS NULL', [DEVICE, DEVICE]).catch(() => {});
    const now = await fingerprint(venue.office, venue.id);
    const changed = Object.keys(before).filter((k) => before[k].hash !== now[k].hash);
    const how = changed.map((k) => {
      const a = before[k].rows[0] || {}; const b = now[k].rows[0] || {};
      const added = Object.keys(b).filter((c) => !(c in a));
      return `${k} (${before[k].n} rows, now ${now[k].n}${added.length ? `, new column ${added.join(' ')}` : ''})`;
    });
    say(changed.length === 0, 'the live venue did not change by one row', how.join(', ') || `${Object.keys(before).length} tables compared`);
    await pool.end();
  }
}

main().then(() => {
  console.log(bad ? `\n${bad} FAILED` : '\nAll checks passed.');
  process.exit(bad ? 1 : 0);
}, (e) => { console.error('stopped:', mask(e.message)); process.exit(1); });
