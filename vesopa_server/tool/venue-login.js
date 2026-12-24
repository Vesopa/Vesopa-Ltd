/**
 * Can this address sign in to the back office and set up a till?
 *
 *     node tool/venue-login.js <email>          read only
 *     node tool/venue-login.js <email> --fix    make it work
 *     node tool/venue-login.js <email> --fix --twin   also add the other Gmail spelling
 *
 * Signing in with Vesopa (src/backoffice_auth.js linkAndFind) finds the
 * back-office user by its linked Vesopa subject, else by the exact email
 * address in the Vesopa token. A venue set up as name@googlemail.com whose
 * Vesopa token says name@gmail.com (Google's own spelling) matches nothing.
 * Both spellings are looked at here.
 *
 * --fix, and only for this address: an unapproved user is approved; with
 * --twin, when the only user is under the other Gmail spelling, a second login
 * under this spelling is added at the same venue (only when the Vesopa token
 * is known to carry that spelling: auth's scripts/login-check.js); when
 * there is none but a venue has this address as its contact, the venue's
 * login is created as admin.js does at venue set-up (no password: Vesopa
 * only). Nothing else is changed.
 */
require('dotenv').config();
const mysql = require('mysql2/promise');

const email = String(process.argv[2] || '').trim().toLowerCase();
const fix = process.argv.includes('--fix');
const twin = process.argv.includes('--twin');

function spellings(e) {
  const [local, domain] = e.split('@');
  if (domain === 'gmail.com' || domain === 'googlemail.com') return [`${local}@gmail.com`, `${local}@googlemail.com`];
  return [e];
}

async function main() {
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) throw new Error('usage: node tool/venue-login.js <email> [--fix]');
  const pool = mysql.createPool({
    host: process.env.DB_HOST || '127.0.0.1', port: Number(process.env.DB_PORT || 3306), user: process.env.DB_USER,
    password: process.env.DB_PASSWORD, database: process.env.DB_NAME || 'vesopa_eposdb', connectionLimit: 2, charset: 'utf8mb4',
  });
  const all = spellings(email);
  const marks = all.map(() => '?').join(',');
  const [users] = await pool.query(
    `SELECT u.id, u.email, u.approved, u.role, u.office_id, u.vesopa_sub IS NOT NULL AS linked,
            o.name AS office_name, o.status AS office_status
       FROM backoffice_users u LEFT JOIN offices o ON o.id = u.office_id
      WHERE LOWER(u.email) IN (${marks})`, all);
  const [offices] = await pool.query(
    `SELECT id, name, contact_email, status FROM offices WHERE LOWER(contact_email) IN (${marks})`, all);
  for (const o of offices) console.log(`venue ${o.id} ${o.name}: contact ${o.contact_email}, ${o.status || 'active'}`);
  for (const u of users) {
    console.log(`login ${u.id} ${u.email}: approved ${u.approved}, role ${u.role}, venue ${u.office_id} ${u.office_name || ''} (${u.office_status || 'active'}), ${u.linked ? 'linked to a Vesopa account' : 'not linked yet'}`);
  }
  if (!users.length) console.log('no back-office login for this address');
  // Vesopa support (src/sites.js): opens every company, and is given a login at
  // Vesopa's own office at the first sign-in, so "no login" is normal for them.
  const [support] = await pool.query(
    `SELECT email FROM bo_support_staff WHERE LOWER(email) IN (${marks})`, all).catch(() => [[]]);
  console.log(support.length ? 'on the Vesopa support list: opens every company' : 'not on the Vesopa support list');
  if (support.length && !users.length) {
    // The same row linkAndFind (src/backoffice_auth.js) takes the home office from.
    const [[home]] = await pool.query(
      `SELECT u.office_id, o.name, o.status FROM backoffice_users u LEFT JOIN offices o ON o.id = u.office_id
        WHERE u.role = 'admin' AND u.office_id IS NOT NULL ORDER BY u.id DESC LIMIT 1`);
    console.log(home
      ? `first sign-in makes their login at venue ${home.office_id} ${home.name || ''} (${home.status || 'active'})`
      : 'first sign-in will FAIL: no platform admin has an office to put their login at');
  }

  if (fix) {
    for (const u of users.filter((x) => x.approved !== 'Y')) {
      await pool.execute("UPDATE backoffice_users SET approved = 'Y' WHERE id = ?", [u.id]);
      console.log(`fixed: login ${u.id} approved`);
    }
    for (const s of all) {
      if (users.some((u) => u.email.toLowerCase() === s)) continue;
      if (users.length && !twin) continue;
      const twin = users.find((u) => u.office_id);
      const venue = twin ? { id: twin.office_id, name: twin.office_name } : offices[0];
      if (!venue) continue;
      await pool.execute(
        `INSERT INTO backoffice_users (email, name, company, approved, role, office_id)
         VALUES (?, ?, ?, 'Y', 'office', ?)`,
        [s, venue.name, venue.name, venue.id]);
      console.log(`fixed: login added for ${s} at venue ${venue.id} ${venue.name}`);
    }
  }
  await pool.end();
}

main().catch((e) => { console.error(e.message); process.exit(1); });
