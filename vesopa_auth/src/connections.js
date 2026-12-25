/**
 * Services a venue has connected to its back office, such as Xero (owner,
 * 2026-12-25: "Xero is also connected with Vesopa Auth then why not showing
 * Xero inside auth.vesopa.com?").
 *
 * WHY THEY ARE TOLD TO US. Xero is not an application here: a venue connects
 * it in the back office, with Xero's own sign-in. And this server never reads
 * a product's database. So the back office tells us, with
 * POST /api/app/venue-connections (routes/appapi.js), and /account/apps lists
 * what we were told under "Connected services".
 *
 * WHAT IS KEPT: the service, the venue, the name of its account there (the
 * Xero organisation), whether it still works, where it is managed, and the
 * addresses of the people who may see it. Never a token or a key: nothing
 * here can reach the service.
 *
 * WHO SEES IT: an account whose own verified address is on that list. Not a
 * recovery address, which is often somebody else's.
 */

const fs = require('fs');
const path = require('path');

const db = require('./db');
const { normaliseEmail } = require('./normalise');

/**
 * The services we can show. Each logo is the service's own file, as they
 * publish it (public/brand/services/README.md says where it came from and its
 * rules). With no file there, the first letter of the name is shown instead.
 */
const logo = (file) => (fs.existsSync(path.join(__dirname, '..', 'public', file)) ? file : '');
const SERVICES = new Map([
  ['xero', { name: 'Xero', logo_path: logo('/brand/services/xero.svg') }],
]);

/** Applications that may tell us, by slug: first-party and confidential. */
const SENDERS = new Set(['vesopa-backoffice']);

const MAX_CONNECTIONS = 50;
const MAX_PEOPLE = 100;

/* The same statements as schema/schema_032_venue_connections.sql. */
const TABLES = [
  `CREATE TABLE IF NOT EXISTS venue_connections (
    id             INT UNSIGNED NOT NULL AUTO_INCREMENT,
    application_id INT UNSIGNED NOT NULL,
    service        VARCHAR(32)  CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
    venue_email    VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
    venue_name     VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL DEFAULT '',
    account_name   VARCHAR(160) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL DEFAULT '',
    state          ENUM('connected','reconnect') NOT NULL,
    manage_url     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
    created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    UNIQUE KEY uq_venue_connection (application_id, service, venue_email),
    CONSTRAINT fk_venue_connection_app FOREIGN KEY (application_id) REFERENCES applications (id) ON DELETE CASCADE
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`,
  `CREATE TABLE IF NOT EXISTS venue_connection_people (
    connection_id INT UNSIGNED NOT NULL,
    email_norm    VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
    PRIMARY KEY (connection_id, email_norm),
    KEY idx_venue_connection_person (email_norm),
    CONSTRAINT fk_venue_connection_person FOREIGN KEY (connection_id) REFERENCES venue_connections (id) ON DELETE CASCADE
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`,
];

let ready = null;
function ensure() {
  ready ||= (async () => {
    for (const sql of TABLES) await db.execute(sql); // eslint-disable-line no-await-in-loop -- two, in order
  })().catch((error) => { ready = null; throw error; });
  return ready;
}

class InvalidConnection extends Error {}

/** One line of plain text: no control characters, none that turn text around. */
const line = (value, max) => (typeof value === 'string' ? value : '')
  .replace(/[\p{Cc}\u2028\u2029\u200e\u200f\u202a-\u202e\u2066-\u2069]/gu, ' ')
  .replace(/\s+/g, ' ').trim().slice(0, max);

/** An address on a site the application signs people in to: never anywhere else. */
function manageUrl(value, origins) {
  let url;
  try { url = new URL(typeof value === 'string' ? value : ''); } catch { return null; }
  return origins.has(url.origin) && !url.username && !url.password && url.href.length <= 300 ? url.href : null;
}

/** Everything is checked before anything is written. */
function read(list, origins) {
  if (!Array.isArray(list) || !list.length || list.length > MAX_CONNECTIONS) {
    throw new InvalidConnection(`connections must be a list of 1 to ${MAX_CONNECTIONS}.`);
  }
  return list.map((given, i) => {
    const c = given && typeof given === 'object' ? given : {};
    const wrong = (what) => new InvalidConnection(`connections[${i}]: ${what}`);
    if (!SERVICES.has(c.service)) throw wrong('service is not one we know.');
    const venueEmail = typeof c.venue_email === 'string' ? normaliseEmail(c.venue_email) : null;
    if (!venueEmail) throw wrong('venue_email is not an email address.');
    if (!['connected', 'reconnect', 'none'].includes(c.state)) throw wrong('state must be connected, reconnect or none.');
    const key = { service: c.service, venueEmail, state: c.state };
    if (c.state === 'none') return key;

    const url = manageUrl(c.manage_url, origins);
    if (!url) throw wrong("manage_url is not on one of this application's own sites.");
    if (!Array.isArray(c.people) || c.people.length > MAX_PEOPLE) throw wrong(`people must be a list of up to ${MAX_PEOPLE}.`);
    return {
      ...key,
      manageUrl: url,
      venueName: line(c.venue_name, 120),
      accountName: line(c.account_name, 160),
      people: [...new Set(c.people.map((p) => (typeof p === 'string' ? normaliseEmail(p) : null)).filter(Boolean))],
    };
  });
}

/**
 * What an application says is connected. An entry it sends as 'none' is taken
 * away; one it does not mention is left as it was. Only ever its own entries.
 * Answers { saved, removed, changed }: changed is what the audit log is told.
 */
async function save(application, list) {
  const uris = await db.query('SELECT uri FROM application_redirect_uris WHERE application_id = ?', [application.id]);
  const origins = new Set(uris.map((row) => { try { return new URL(row.uri).origin; } catch { return ''; } })
    .filter((origin) => /^https?:/.test(origin)));
  const entries = read(list, origins);

  await ensure();
  return db.transaction(async (tx) => {
    const out = { saved: 0, removed: 0, changed: [] };
    for (const e of entries) {
      /* eslint-disable no-await-in-loop -- a venue at a time, in one transaction */
      const where = [application.id, e.service, e.venueEmail];
      const before = await tx.one(
        'SELECT id, state FROM venue_connections WHERE application_id = ? AND service = ? AND venue_email = ? FOR UPDATE', where,
      );
      if (!before || before.state !== e.state) {
        if (before || e.state !== 'none') out.changed.push({ service: e.service, venue: e.venueEmail, state: e.state });
      }
      if (e.state === 'none') {
        if (before) await tx.execute('DELETE FROM venue_connections WHERE id = ?', [before.id]);
        out.removed += before ? 1 : 0;
        continue;
      }
      await tx.execute(
        `INSERT INTO venue_connections (application_id, service, venue_email, venue_name, account_name, state, manage_url)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE venue_name = VALUES(venue_name), account_name = VALUES(account_name),
           state = VALUES(state), manage_url = VALUES(manage_url)`,
        [...where, e.venueName, e.accountName, e.state, e.manageUrl],
      );
      const row = await tx.one(
        'SELECT id FROM venue_connections WHERE application_id = ? AND service = ? AND venue_email = ?', where,
      );
      await tx.execute('DELETE FROM venue_connection_people WHERE connection_id = ?', [row.id]);
      for (const email of e.people) {
        await tx.execute('INSERT INTO venue_connection_people (connection_id, email_norm) VALUES (?, ?)', [row.id, email]);
      }
      out.saved += 1;
      /* eslint-enable no-await-in-loop */
    }
    return out;
  });
}

/** The connections this account may see, for /account/apps. */
async function forUser(userId) {
  await ensure();
  const rows = await db.query(
    `SELECT DISTINCT c.id, c.service, c.venue_name, c.venue_email, c.account_name, c.state, c.manage_url
       FROM user_identities i
       JOIN venue_connection_people p ON p.email_norm = i.identifier_norm
       JOIN venue_connections c ON c.id = p.connection_id
       JOIN applications a ON a.id = c.application_id AND a.status = 'active' AND a.deleted_at IS NULL
      WHERE i.user_id = ? AND i.type = 'email' AND i.is_recovery = 0
        AND i.verified_at IS NOT NULL AND i.revoked_at IS NULL
      ORDER BY c.service, c.venue_name, c.id`,
    [userId],
  );
  return rows.filter((row) => SERVICES.has(row.service)).map((row) => ({ ...row, ...SERVICES.get(row.service) }));
}

module.exports = { save, forUser, SERVICES, SENDERS, TABLES, InvalidConnection };
