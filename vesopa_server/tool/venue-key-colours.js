/**
 * Colour one venue's till keys by what they do (Nicky, 2026-12-09: "Can we
 * colour code this on screen pages, products one colour. Functions another
 * colour, and navigation another colour"). Owner: only the venue opened
 * today, Alltwen RFC; no other venue is touched.
 *
 *     node tool/venue-key-colours.js <office>           read only: what would change
 *     node tool/venue-key-colours.js <office> --apply   change it
 *     node tool/venue-key-colours.js <office> --check   read only: the backups and
 *         what has happened to each saved key since
 *     node tool/venue-key-colours.js <office> --undo [file]   put the venue's own
 *         colours back from a backup (the oldest one if no file is named), but
 *         only on keys still in this tool's colour: a key the venue recoloured
 *         since is left as it is. The colours now are saved first.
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
const check = process.argv.includes('--check');
const undoAt = process.argv.indexOf('--undo');
const undo = undoAt > 0;
const undoArg = undo && process.argv[undoAt + 1] && !process.argv[undoAt + 1].startsWith('--') ? process.argv[undoAt + 1] : null;
const BACKUPS = path.join(__dirname, '..', 'backups');
const safeOffice = (o) => o.replace(/[^a-z0-9.@_-]/g, '_');

/** Every key-colours backup on the server, oldest first: [{ file, office, at, keys }]. */
function backups() {
  let names = [];
  try { names = fs.readdirSync(BACKUPS).filter((n) => /^key-colours-.*\.json$/.test(n)); } catch { return []; }
  return names.map((n) => {
    const file = path.join(BACKUPS, n);
    try { const j = JSON.parse(fs.readFileSync(file, 'utf8')); return { file, office: j.office, at: j.at, keys: j.keys || [] }; }
    catch { return { file, office: '?', at: '', keys: [] }; }
  }).sort((a, b) => String(a.at).localeCompare(String(b.at)));
}

/** "#4b57e8 x40, #a5c715 x3" */
function tally(list) {
  const m = new Map();
  for (const k of list) { const f = (k.fill || '(none)').toLowerCase(); m.set(f, (m.get(f) || 0) + 1); }
  return [...m].sort((a, b) => b[1] - a[1]).map(([f, n]) => `${f} x${n}`).join(', ') || '-';
}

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

    if (check || undo) {
      const all = backups();
      console.log(`key-colours backups on the server: ${all.length}`);
      for (const b of all) console.log(`  ${path.basename(b.file)}  ${b.office}  ${b.at}  ${b.keys.length} keys`);
      const mine = all.filter((b) => b.office === office);
      if (!mine.length) { console.log(`no backup for ${office}: this tool never changed its keys`); return; }
      const [rows] = await pool.query('SELECT id, kind, fill FROM epos_screen_buttons WHERE office = ?', [office]);
      const now = new Map(rows.map((r) => [String(r.id), r]));
      let pick = mine[0];
      if (undoArg) {
        pick = mine.find((b) => b.file === undoArg || path.basename(b.file) === path.basename(undoArg));
        if (!pick) throw new Error(`${undoArg} is not a backup for ${office}`);
      }
      const plan = [];
      for (const b of mine) {
        let gone = 0; let same = 0; let ours = 0; let edited = 0;
        for (const k of b.keys) {
          const cur = now.get(String(k.id));
          if (!cur) { gone++; continue; }
          const fill = (cur.fill || '').toLowerCase();
          if (fill === (k.fill || '').toLowerCase()) same++;
          else if (COLOURS[cur.kind] && fill === COLOURS[cur.kind]) { ours++; if (b === pick) plan.push({ id: cur.id, kind: cur.kind, fill: k.fill }); }
          else edited++;
        }
        console.log(`\n${path.basename(b.file)} (${b.at})`);
        for (const kind of Object.keys(COLOURS)) {
          const ks = b.keys.filter((k) => k.kind === kind);
          if (ks.length) console.log(`  saved ${kind} keys (${ks.length}): ${tally(ks)}`);
        }
        console.log(`  since then: ${same} keys as saved, ${ours} still in this tool's colour, ${edited} recoloured by the venue, ${gone} no longer there (screen re-saved or key removed)`);
      }
      const nowKeys = rows.filter((r) => COLOURS[r.kind]);
      console.log(`\nnow at ${office}:`);
      for (const kind of Object.keys(COLOURS)) {
        const ks = nowKeys.filter((k) => k.kind === kind);
        if (ks.length) console.log(`  ${kind} keys (${ks.length}): ${tally(ks)}`);
      }
      if (!undo) { console.log(`\nread only. --undo would put back ${plan.length} keys from ${path.basename(pick.file)}`); return; }
      if (!plan.length) { console.log('\nnothing to put back'); return; }
      fs.mkdirSync(BACKUPS, { recursive: true });
      const before = path.join(BACKUPS, `key-colours-${safeOffice(office)}-${new Date().toISOString().replace(/[:.]/g, '-')}-before-undo.json`);
      fs.writeFileSync(before, JSON.stringify({ office, at: new Date().toISOString(), undo_of: path.basename(pick.file),
        keys: rows.map(({ id, kind, fill }) => ({ id, kind, fill })) }, null, 1));
      console.log(`\ncolours now saved: ${before}`);
      let n = 0;
      for (const k of plan) {
        const [r] = await pool.execute(
          'UPDATE epos_screen_buttons SET fill = ? WHERE id = ? AND office = ? AND LOWER(fill) = ?',
          [k.fill, k.id, office, COLOURS[k.kind]]);
        n += r.affectedRows;
      }
      console.log(`put back: ${n} keys at ${office} from ${path.basename(pick.file)}; keys the venue recoloured since are left as they are`);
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

    fs.mkdirSync(BACKUPS, { recursive: true });
    const file = path.join(BACKUPS, `key-colours-${safeOffice(office)}-${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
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
