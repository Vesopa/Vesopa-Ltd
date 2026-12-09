/**
 * Colour one venue's till keys by what they do (Nicky, 2026-12-09: "Can we
 * colour code this on screen pages, products one colour. Functions another
 * colour, and navigation another colour"). Owner: only the venue opened
 * today, Alltwen RFC; no other venue is touched.
 *
 *     node tool/venue-key-colours.js <office>           read only: what would change
 *     node tool/venue-key-colours.js <office> --apply   change it
 *
 * <office> is the venue's login email, as the tills ask for its screens
 * (/api/till/screens?office=). Only that venue's keys change, and only their
 * fill: the label, picture, text colour (left to the till's contrast) and
 * place stay. Blank keys are left alone. Before anything changes, every
 * key's old fill is written to backups/key-colours-<office>-<time>.json
 * beside the app, and `--restore <that file>` puts them back.
 *
 * The tills pick the new colours up the next time they load their screens
 * (sign-on, or the back office saving any screen).
 */
require('dotenv').config();
const fs = require('fs');
const path = require('path');
const mysql = require('mysql2/promise');

const COLOURS = {
  product: '#4b57e8', // blue: most of the venue's products already were
  page: '#a5c715', // navigation, lime: as every page key already was
  function: '#ce7a0a', // orange: Pay, Void, Sign on and the rest
  modifier: '#0f9e8e', // teal: keys that open a modifier choice
};

const office = String(process.argv[2] || '').trim().toLowerCase();
const apply = process.argv.includes('--apply');
const restoreAt = process.argv.indexOf('--restore');
const restoreFile = restoreAt > 0 ? process.argv[restoreAt + 1] : null;

async function main() {
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(office)) {
    throw new Error('usage: node tool/venue-key-colours.js <office email> [--apply | --restore <file>]');
  }
  const pool = mysql.createPool({
    host: process.env.DB_HOST || '127.0.0.1', port: Number(process.env.DB_PORT || 3306), user: process.env.DB_USER,
    password: process.env.DB_PASSWORD, database: process.env.DB_NAME || 'vesopa_eposdb', connectionLimit: 2, charset: 'utf8mb4',
  });
  try {
    const [[venue]] = await pool.query(
      'SELECT id, name FROM offices WHERE LOWER(contact_email) = ? LIMIT 1', [office]);
    console.log(venue ? `venue ${venue.id} ${venue.name} (${office})` : `office ${office}`);

    if (restoreFile) {
      const saved = JSON.parse(fs.readFileSync(restoreFile, 'utf8'));
      if (saved.office !== office) throw new Error(`${restoreFile} is for ${saved.office}, not ${office}`);
      let n = 0;
      for (const k of saved.keys) {
        const [r] = await pool.execute(
          'UPDATE epos_screen_buttons SET fill = ? WHERE id = ? AND office = ?', [k.fill, k.id, office]);
        n += r.affectedRows;
      }
      console.log(`restored ${n} keys from ${restoreFile}`);
      return;
    }

    const [keys] = await pool.query(
      `SELECT b.id, b.kind, b.fill, s.name AS screen
         FROM epos_screen_buttons b JOIN epos_screens s ON s.id = b.screen_id
        WHERE b.office = ? AND s.office = ?`, [office, office]);
    if (!keys.length) throw new Error(`no screen keys for ${office}`);
    const change = keys.filter((k) => COLOURS[k.kind] && (k.fill || '').toLowerCase() !== COLOURS[k.kind]);
    for (const kind of Object.keys(COLOURS)) {
      const all = keys.filter((k) => k.kind === kind);
      if (!all.length) continue;
      const moving = change.filter((k) => k.kind === kind).length;
      console.log(`${kind}: ${all.length} keys, ${moving} to ${COLOURS[kind]}`);
    }
    console.log(`${keys.length - keys.filter((k) => COLOURS[k.kind]).length} blank keys left as they are`);
    if (!apply) { console.log('read only: add --apply to change them'); return; }
    if (!change.length) { console.log('nothing to change'); return; }

    const dir = path.join(__dirname, '..', 'backups');
    fs.mkdirSync(dir, { recursive: true });
    const file = path.join(dir, `key-colours-${office.replace(/[^a-z0-9.@_-]/g, '_')}-${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
    fs.writeFileSync(file, JSON.stringify({ office, at: new Date().toISOString(), keys: keys.map(({ id, kind, fill, screen }) => ({ id, kind, fill, screen })) }, null, 1));
    console.log(`old colours saved: ${file}`);

    let n = 0;
    for (const [kind, fill] of Object.entries(COLOURS)) {
      const [r] = await pool.execute(
        'UPDATE epos_screen_buttons SET fill = ? WHERE office = ? AND kind = ?', [fill, office, kind]);
      n += r.affectedRows;
    }
    console.log(`changed: ${n} keys at ${office}; nothing else touched`);
  } finally {
    await pool.end();
  }
}

main().catch((e) => { console.error(e.message || e); process.exit(1); });
