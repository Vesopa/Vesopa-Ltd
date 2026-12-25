/**
 * The venues an admin keeps at the top ("Your venues", 2026-12-25): a star on a
 * venue's row and page, for that admin only. Kept in this app's own database;
 * the back office never hears of it. The table makes itself on first use, as
 * the code goes live without the schema (tool/deploy_admin_files.py).
 */
const db = require('./db');

let tableReady = null;
function ready() {
  tableReady = tableReady || db.run(
    `CREATE TABLE IF NOT EXISTS adm_venue_stars (
       email      VARCHAR(190) NOT NULL,
       venue_id   INT UNSIGNED NOT NULL,
       starred_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
       PRIMARY KEY (email, venue_id)
     ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`
  ).catch((e) => { tableReady = null; throw e; });
  return tableReady;
}

const who = (email) => String(email).toLowerCase().slice(0, 190);

/** Their starred venue ids. A page never fails for want of its stars. */
async function of(email) {
  try {
    await ready();
    return new Set((await db.all('SELECT venue_id FROM adm_venue_stars WHERE email = ?', [who(email)])).map((r) => Number(r.venue_id)));
  } catch (e) {
    console.warn('[venue_stars]', e.message);
    return new Set();
  }
}

async function set(email, venueId, on) {
  await ready();
  if (on) await db.run('INSERT IGNORE INTO adm_venue_stars (email, venue_id) VALUES (?, ?)', [who(email), venueId]);
  else await db.run('DELETE FROM adm_venue_stars WHERE email = ? AND venue_id = ?', [who(email), venueId]);
}

module.exports = { of, set };
