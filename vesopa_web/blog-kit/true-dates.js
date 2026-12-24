// Once, with the fix of 2026-12-24: until then every visit to a post moved its updated_at,
// so "last changed" meant "last read". Puts it back to the day the post was written or went
// live, whichever is later. Runs on the server from the vesopaepos.com app folder; touches
// no other column. node true-dates.js <backup file>
const fs = require('fs'), path = require('path');
const APP = process.cwd();
for (const f of ['.env', '.env.production']) { const p = path.join(APP, f); if (fs.existsSync(p)) { try { process.loadEnvFile(p); } catch (e) { console.error(f, e.message); } } }
const { pool } = require(path.join(APP, 'src/db'));
(async () => {
  try {
    const [all] = await pool.query('SELECT id, slug, created_at, published_at, updated_at FROM blog_posts ORDER BY id');
    fs.writeFileSync(process.argv[2], JSON.stringify(all)); console.log('backup rows', all.length);
    const [r] = await pool.query('UPDATE blog_posts SET updated_at = GREATEST(created_at, COALESCE(published_at, created_at))');
    console.log('dates put right', r.changedRows, 'of', all.length);
  } catch (e) { console.error('NOTHING CHANGED', e.message); process.exitCode = 1; }
  await pool.end();
})();
