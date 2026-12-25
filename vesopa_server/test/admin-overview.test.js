/**
 * What admin.vesopa.com is told about each venue so it can keep the activated
 * ones apart from those that never started (2026-12-25), against a real
 * MySQL/MariaDB:
 *
 *   * whether a device ever signed in, from any of the three tables, any age;
 *   * when the venue was last used, by a device or by a sale;
 *   * its last 15 days, beside today, which stays as it was;
 *   * who pays and who has only ever had a free trial;
 *   * a table or a column that is not there is an empty part, never an error;
 *   * the sales are found by venue, not by reading every sale there is.
 *
 * SKIPPED when no database is reachable (root, no password, 127.0.0.1).
 */

const assert = require('assert');
const mysql = require('mysql2/promise');
const { overview, RECENT_DAYS, LAST_SALE_DAYS } = require('../src/admin_overview');

const DB = 'vesopa_admin_overview_selftest';

let passed = 0;
async function check(name, fn) {
  try {
    await fn();
    passed++;
    console.log(`  ok  ${name}`);
  } catch (e) {
    console.error(`  FAIL  ${name}`);
    console.error(`        ${e.stack || e.message}`);
    process.exitCode = 1;
  }
}

const VENUES = [
  // id, name
  [1, 'Busy Bar'], [2, 'Quiet Cafe'], [3, 'Till Long Gone'], [4, 'Sold Only'], [5, 'Sold Years Ago'], [6, 'Trial Running'],
  [7, 'Trial Over'], [8, 'Pays Online Not Started'], [9, 'Go Trial'], [10, 'Go Pays'], [11, 'Nothing At All'], [12, 'Demo Office'], [13, 'Paid By Invoice'],
  [14, 'Ahead Of Time'], [15, 'Device And Sale Both Old'], [16, 'Test Sign-up Online'], [17, 'Test Sign-up Go'], [18, 'Cancelled Online Trial'], [19, 'Cancelled Go Trial'],
];
const email = (id) => `Venue${id}@overview.test`;

async function main() {
  console.log('\nThe admin overview\n');
  let root;
  try {
    root = await mysql.createConnection({ host: '127.0.0.1', user: 'root', password: '', multipleStatements: true });
  } catch (e) {
    console.log(`  -- no database reachable, skipping (${e.code || e.message})`);
    return;
  }
  await root.query(`DROP DATABASE IF EXISTS ${DB}; CREATE DATABASE ${DB} CHARACTER SET utf8mb4; USE ${DB};
    CREATE TABLE offices (id INT PRIMARY KEY, name VARCHAR(255) NOT NULL, contact_email VARCHAR(255) NOT NULL,
      status ENUM('active','paused','archived') NOT NULL DEFAULT 'active', plan VARCHAR(64) NULL) ENGINE=InnoDB;`);
  await root.query('INSERT INTO offices (id, name, contact_email, plan) VALUES ?', [VENUES.map(([id, name]) => [id, name, email(id), 'Pro'])]);
  const pool = mysql.createPool({ host: '127.0.0.1', user: 'root', password: '', database: DB, connectionLimit: 4 });
  const by = async () => { const o = await overview(pool); return { o, v: Object.fromEntries(o.venues.map((x) => [x.id, x])) }; };
  const days = (iso) => (Date.now() - new Date(iso)) / 86400e3;

  try {
    await check('a database with nothing but the offices: every new part is empty', async () => {
      const { o, v } = await by();
      assert.strictEqual(o.totals.venues, VENUES.length);
      assert.strictEqual(o.recent_days, RECENT_DAYS);
      for (const x of Object.values(v)) {
        assert.deepStrictEqual([x.device_ever, x.sale_ever, x.last_used_at, x.created_at, x.paying, x.paid_ever, x.trial], [false, false, null, null, false, false, null]);
        assert.deepStrictEqual([x.today, x.recent], [{ orders: 0, total_minor: 0 }, { orders: 0, total_minor: 0 }]);
      }
    });

    await root.query(`
      ALTER TABLE offices ADD COLUMN created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, ADD COLUMN demo_of INT NULL,
        ADD COLUMN paused_at DATETIME NULL, ADD COLUMN pause_reason VARCHAR(255) NULL,
        ADD COLUMN trial_ends_on DATE NULL, ADD COLUMN is_demo TINYINT(1) NOT NULL DEFAULT 0;
      UPDATE offices SET created_at = NOW() - INTERVAL 13 DAY WHERE id = 6;
      UPDATE offices SET trial_ends_on = CURDATE() + INTERVAL 5 DAY WHERE id = 6;
      UPDATE offices SET is_demo = 1 WHERE id = 12;
      CREATE TABLE bo_devices (office VARCHAR(190) COLLATE utf8mb4_general_ci NOT NULL, device_id VARCHAR(64) NOT NULL, kind VARCHAR(24) NOT NULL DEFAULT 'unknown', last_seen_at DATETIME NOT NULL, PRIMARY KEY (office, device_id));
      CREATE TABLE bo_app_installs (office VARCHAR(190) NOT NULL, app VARCHAR(16) NOT NULL, device_id VARCHAR(64) NOT NULL, last_seen_at DATETIME NOT NULL, PRIMARY KEY (office, app, device_id));
      CREATE TABLE bo_device_health (office VARCHAR(190) NOT NULL, device_id VARCHAR(64) NOT NULL, app VARCHAR(32) NULL, updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, PRIMARY KEY (office, device_id));
      INSERT INTO bo_devices VALUES ('${email(1)}', 'PC-1', 'till', NOW() - INTERVAL 9 DAY), ('${email(3).toLowerCase()}', 'PC-3', 'till', NOW() - INTERVAL 90 DAY), ('${email(15)}', 'PC-15', 'till', NOW() - INTERVAL 700 DAY);
      INSERT INTO bo_app_installs VALUES ('${email(2)}', 'till', 'PC-2', NOW() - INTERVAL 16 DAY);
      INSERT INTO bo_device_health (office, device_id, app, updated_at) VALUES ('${email(1)}', 'PC-1', 'till', NOW() - INTERVAL 5 MINUTE);
      CREATE TABLE epos_orders (id INT AUTO_INCREMENT PRIMARY KEY, email VARCHAR(255) NOT NULL, total_minor INT NOT NULL DEFAULT 0, closed_at DATETIME NULL, INDEX idx_orders_email_closed (email, closed_at)) ENGINE=InnoDB;
      INSERT INTO epos_orders (email, total_minor, closed_at) VALUES
        ('${email(1)}', 1000, NOW()), ('${email(1).toLowerCase()}', 250, CURDATE()), ('${email(1)}', 4000, NOW() - INTERVAL 14 DAY), ('${email(1)}', 9000, NOW() - INTERVAL 16 DAY), ('${email(1)}', 7777, NULL),
        ('${email(4)}', 500, NOW() - INTERVAL 40 DAY), ('${email(5)}', 500, NOW() - INTERVAL 3 YEAR), ('${email(11)}', 500, NULL),
        ('${email(14)}', 500, NOW() + INTERVAL 40 DAY), ('${email(15)}', 500, NOW() - INTERVAL ${LAST_SALE_DAYS + 1} DAY);`);

    await check('a device ever, at any age, from any of the three tables', async () => {
      const { v } = await by();
      assert.deepStrictEqual([1, 2, 3, 4, 11].map((i) => v[i].device_ever), [true, true, true, false, false]);
      assert.strictEqual(v[3].device_count, 0, 'quiet for 90 days: not in the count, as before');
      assert.ok(Math.abs(days(v[3].last_used_at) - 90) < 0.1, 'yet the venue says when it was last used');
      assert.ok(days(v[1].last_used_at) < 0.01, 'the newest of the three');
      assert.ok(Math.abs(days(v[2].last_used_at) - 16) < 0.01);
    });

    await check('sales: today as before, the last 15 days, the last one, and whether there ever was one', async () => {
      const { v, o } = await by();
      assert.deepStrictEqual(v[1].today, { orders: 2, total_minor: 1250 });
      assert.deepStrictEqual(v[1].recent, { orders: 3, total_minor: 5250 });
      assert.strictEqual(o.totals.today_minor >= 1250, true);
      assert.ok(v[4].sale_ever && Math.abs(days(v[4].last_used_at) - 40) < 0.1);
      assert.deepStrictEqual([v[5].sale_ever, v[5].last_used_at], [true, null], `older than ${LAST_SALE_DAYS} days: sold once, no date`);
      assert.strictEqual(v[11].sale_ever, false, 'an open bill is not a sale');
      assert.deepStrictEqual([v[14].sale_ever, v[14].last_used_at, v[14].recent.orders], [true, null, 0], 'a till clock in the future is not a use today, nor a sale of the last 15 days');
      assert.deepStrictEqual(v[14].today, { orders: 1, total_minor: 500 }, 'its bills are in today, as they were');
      assert.deepStrictEqual([v[15].sale_ever, v[15].last_used_at], [true, null], 'the device was last heard long before the last sale, whose day is not looked for: no date, not a wrong one');
    });

    await check('when a venue signed up', async () => {
      const { v } = await by();
      assert.ok(Math.abs(days(v[6].created_at) - 13) < 0.1);
    });

    await root.query(`
      CREATE TABLE subscriptions (id INT PRIMARY KEY, office_id INT, amount_minor INT, status VARCHAR(12));
      CREATE TABLE subscription_invoices (id INT PRIMARY KEY, subscription_id INT, office_id INT, amount_minor INT, status VARCHAR(12), paid_at DATETIME NULL);
      INSERT INTO subscriptions VALUES (1, 13, 2900, 'active'), (2, 11, 2900, 'active');
      INSERT INTO subscription_invoices VALUES (1, 1, 13, 2900, 'paid', NOW()), (2, 2, 11, 2900, 'overdue', NULL);
      CREATE TABLE web_subscriptions (id INT PRIMARY KEY, venue_id INT NULL, email VARCHAR(190), status VARCHAR(20), trial_ends_at DATETIME NULL, updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP);
      CREATE TABLE web_sub_invoices (id INT PRIMARY KEY, subscription_id INT, status VARCHAR(16), payment_intent_id VARCHAR(80) NULL);
      INSERT INTO web_subscriptions (id, venue_id, email, status, trial_ends_at) VALUES (1, 8, 'someone@else.test', 'active', NOW() - INTERVAL 20 DAY), (2, NULL, '${email(7)}', 'ended', NOW() - INTERVAL 30 DAY),
        (3, 1, '${email(1)}', 'past_due', NOW() - INTERVAL 40 DAY), (4, 11, '${email(11)}', 'pending_card', NULL),
        (5, 16, '${email(16)}', 'active', NOW() - INTERVAL 20 DAY), (6, 18, '${email(18)}', 'cancelled', NOW() + INTERVAL 9 DAY);
      UPDATE web_subscriptions SET updated_at = NOW() - INTERVAL 3 DAY WHERE id = 6;
      INSERT INTO web_sub_invoices VALUES (1, 1, 'paid', 'pi_3Qabcdefghijkl'), (2, 3, 'open', NULL), (3, 5, 'paid', 'pi_sandbox_abc123');
      CREATE TABLE go_onboarding (office VARCHAR(190) COLLATE utf8mb4_general_ci PRIMARY KEY, licence_status VARCHAR(24) NULL, trial_end DATETIME NULL, environment VARCHAR(12) NULL, updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP);
      INSERT INTO go_onboarding (office, licence_status, trial_end, environment) VALUES ('${email(9)}', 'card_needed', NOW() + INTERVAL 9 DAY, 'live'), ('${email(10)}', 'active', NOW() - INTERVAL 9 DAY, NULL),
        ('${email(17)}', 'active', NOW() - INTERVAL 9 DAY, 'sandbox'), ('${email(19)}', 'canceled', NOW() + INTERVAL 9 DAY, 'live');`);

    await check('who pays, and who has only had a free trial', async () => {
      const { v, o } = await by();
      const day = (n) => new Date(Date.now() + n * 86400e3).toISOString().slice(0, 10);
      const near = (trial, n, over) => { assert.strictEqual(trial.over, over); assert.ok([day(n - 1), day(n), day(n + 1)].includes(trial.ends_on), trial.ends_on); };
      near(v[6].trial, 5, false);
      near(v[7].trial, -30, true);
      near(v[9].trial, 9, false);
      assert.deepStrictEqual(v[12].trial, { ends_on: null, over: false });
      for (const id of [8, 10, 13]) assert.deepStrictEqual([v[id].paying, v[id].paid_ever, v[id].trial], [true, true, null], v[id].name);
      assert.deepStrictEqual([v[1].paying, v[1].paid_ever, v[1].trial.over], [false, false, true], 'the first charge failed: never paid');
      for (const id of [16, 17]) assert.deepStrictEqual([v[id].paying, v[id].paid_ever, v[id].trial.over], [false, false, true], `${v[id].name}: money taken in a sandbox was never paid`);
      near(v[18].trial, -3, true); // the day it was cancelled, not the day it would have ended
      near(v[19].trial, 0, true); // over on that very day
      assert.deepStrictEqual([v[11].paying, v[11].trial, v[11].overdue.count], [false, null, 1], 'billed and overdue is not paying');
      assert.strictEqual(o.totals.overdue_minor, 2900, 'the totals are as they were');
    });

    await check('no query reads every sale there is', async () => {
      const lines = [];
      for (let i = 0; i < 4000; i += 1) lines.push(['old@overview.test', 100, new Date(Date.now() - (30 + i / 40) * 86400e3)]);
      for (let i = 0; i < 4000; i += 1) lines.push([email(5), 100, new Date(Date.now() - (LAST_SALE_DAYS + 30 + i / 40) * 86400e3)]);
      await root.query('INSERT INTO epos_orders (email, total_minor, closed_at) VALUES ?', [lines]);
      await root.query('ANALYZE TABLE epos_orders');
      const conn = await pool.getConnection();
      try {
        await conn.query('FLUSH STATUS');
        await overview(conn);
        const [status] = await conn.query("SHOW SESSION STATUS WHERE Variable_name IN ('Handler_read_next', 'Handler_read_key', 'Handler_read_rnd_next')");
        const read = status.reduce((n, r) => n + Number(r.Value), 0);
        assert.ok(read < 600, `${read} rows read, with 4,000 sales of a venue nobody asked about and 4,000 old ones of one that closed`);
      } finally { conn.release(); }
    });
  } finally {
    await root.query(`DROP DATABASE IF EXISTS ${DB}`).catch(() => {});
    await root.end();
    await pool.end();
  }
  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exitCode = 1; });
