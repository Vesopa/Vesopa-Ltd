// Runs on the server from the vesopaepos.com app folder. Adds new posts, and rewrites only
// the posts named after the backup file (their words and pictures, never their date). Deletes nothing.
const fs = require('fs'), path = require('path');
const APP = process.cwd();
for (const f of ['.env', '.env.production']) { const p = path.join(APP, f); if (fs.existsSync(p)) { try { process.loadEnvFile(p); } catch (e) { console.error(f, e.message); } } }
const { pool } = require(path.join(APP, 'src/db'));
(async () => {
  const posts = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
  const [all] = await pool.query('SELECT * FROM blog_posts ORDER BY id');
  fs.writeFileSync(process.argv[3], JSON.stringify(all)); console.log('backup rows', all.length);
  const rewrite = new Set(process.argv.slice(4));
  const owner = all[all.length - 1].owner_admin_id;
  const c = await pool.getConnection();
  try {
    await c.beginTransaction();
    for (const p of posts) {
      if (all.some((r) => r.slug === p.slug)) {
        if (!rewrite.has(p.slug)) { console.log('exists, left as it is', p.slug); continue; }
        await c.query('UPDATE blog_posts SET title = ?, excerpt = ?, body = ?, cover_url = ?, tags = ?, seo_title = ?, seo_description = ? WHERE slug = ?',
          [p.title, p.excerpt, p.body, p.cover_url, p.tags, p.seo_title || null, p.seo_description, p.slug]);
        console.log('rewritten', p.slug); continue;
      }
      // A post with no date goes out as of now, with a second between two of one run so their order holds.
      const [y, m, d] = p.date ? p.date.split('-').map(Number) : [];
      const at = p.date ? new Date(Math.min(new Date(y, m - 1, d, 12), Date.now())) : new Date(Date.now() - 1000 * (posts.length - posts.indexOf(p)));
      const [r] = await c.query(`INSERT INTO blog_posts (slug,title,kind,version,excerpt,body,cover_url,author,tags,seo_title,seo_description,layout,is_featured,status,published_at,owner_admin_id)
        VALUES (?,?,'post',NULL,?,?,?,'Vesopa Software Ltd',?,?,?,'standard',0,'published',?,?)`,
      [p.slug, p.title, p.excerpt, p.body, p.cover_url, p.tags, p.seo_title || null, p.seo_description, at, owner]);
      console.log('added', r.insertId, p.date || at.toISOString(), p.slug);
    }
    await c.commit();
  } catch (e) { await c.rollback(); console.error('ROLLED BACK', e.message); process.exitCode = 1; }
  c.release(); await pool.end();
})();
