/**
 * The logo of each of Vesopa's own applications (owner, 2026-12-25: "on each
 * application available in Vesopa Auth needs to have the logo properly").
 *
 *     node scripts/app-logos.js                      every one that has none
 *     node scripts/app-logos.js --replace <slug>     and that one in any case
 *
 * scripts/app-logos/<slug>.png is that application's official icon, copied
 * from its own project. A logo somebody has set is left alone. Safe to run
 * again: the second time, each one has one.
 *
 * Go and Scrum V Express began as copies of the till's row
 * (schema_028_vesopa_go_client.sql, schema_031), its logo included. A logo's
 * file is named after the client it was given to (src/logos.js), so one that
 * was only copied can be told from one that was set, and counts as none.
 *
 * The log of the workflow that runs this is public: an application that is not
 * ours is counted, never named.
 */

const fs = require('fs');
const path = require('path');

const db = require('../src/db');
const logos = require('../src/logos');

const ART = path.join(__dirname, 'app-logos');
const PUBLIC = path.join(__dirname, '..', 'public');

const slugs = () => fs.readdirSync(ART).filter((f) => f.endsWith('.png')).map((f) => f.slice(0, -4)).sort();

/** It has a logo of its own: given to it, and the file is still there. */
const hasOwn = (app) => path.basename(app.logo_path).startsWith(`${app.client_id}-`)
  && fs.existsSync(path.join(PUBLIC, app.logo_path));

async function run(args, say = console.log) {
  const ours = slugs();
  const replace = args.filter((a) => a !== '--replace');
  const unknown = replace.filter((slug) => !ours.includes(slug));
  if (unknown.length || (replace.length && args[0] !== '--replace')) {
    throw new Error(`usage: node scripts/app-logos.js [--replace <slug>], one of ${ours.join(', ')}`);
  }

  for (const slug of ours) {
    /* eslint-disable no-await-in-loop -- a couple of dozen, once */
    const app = await db.one(
      'SELECT id, client_id, logo_path FROM applications WHERE slug = ? AND deleted_at IS NULL', [slug],
    );
    if (!app) { say(`${slug}: not here`); continue; }
    const own = app.logo_path && hasOwn(app);
    if (own && !replace.includes(slug)) { say(`${slug}: has one`); continue; }
    // Not this application's file to delete, which store() would do.
    if (app.logo_path && !own) await db.execute("UPDATE applications SET logo_path = '' WHERE id = ?", [app.id]);
    await logos.store(app.id, app.client_id, fs.readFileSync(path.join(ART, `${slug}.png`)), 'image/png');
    say(`${slug}: set`);
    /* eslint-enable no-await-in-loop */
  }

  const others = await db.query(
    `SELECT logo_path FROM applications WHERE deleted_at IS NULL AND slug NOT IN (${ours.map(() => '?').join(', ')})`, ours,
  );
  say(`other applications, left alone: ${others.length} (${others.filter((a) => !a.logo_path).length} with no logo)`);
}

if (require.main === module) {
  run(process.argv.slice(2)).then(() => db.close()).catch(async (error) => {
    console.error('failed:', error.message);
    await db.close().catch(() => {});
    process.exit(1);
  });
}

module.exports = { run, slugs };
