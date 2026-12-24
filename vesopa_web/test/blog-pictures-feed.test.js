/**
 * Blog pictures and the RSS feed (owner, 2026-12-24: "The sitemap RSS is not
 * updated accordingly ... load a thumbnail first instead of loading the full
 * images or skeleton").
 *
 *     node --test test/blog-pictures-feed.test.js
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const express = require('express');

const SITE = 'https://vesopaepos.com';
const UPLOADS = path.join(__dirname, '..', 'public', 'uploads');
const NAME = `zz-test-${process.pid}.png`;
process.env.BLOG_IMG_CACHE = fs.mkdtempSync(path.join(os.tmpdir(), 'blog-img-'));

// A database of three posts: one edited, one with characters XML minds, one scheduled.
const post = (o) => ({ id: 1, kind: 'post', body: '<p>Words</p>', cover_url: null, author: null, tags: null, layout: 'standard', excerpt: 'Short', ...o });
const LIVE_POSTS = [
  post({ id: 2, slug: 'new-one', title: 'Fish & <Chips> \u0007', tags: 'epos, tap to pay', cover_url: `/uploads/${NAME}`, body: `<p><a href="/pricing">Prices</a></p><figure><img src="/uploads/${NAME}" alt="A &quot;till&quot;"></figure>`, published_at: new Date('2026-12-20T12:00:00Z'), updated_at: new Date('2026-12-20T12:00:00Z') }),
  post({ id: 1, slug: 'edited', title: 'Edited since', tags: 'epos', published_at: new Date('2026-08-01T12:00:00Z'), updated_at: new Date('2026-12-22T09:30:00Z') }),
];
const asked = [];
const dbPath = path.join(__dirname, '..', 'src', 'db.js');
require.cache[dbPath] = {
  id: dbPath, filename: dbPath, loaded: true,
  exports: { pool: { async query(sql, params) {
    asked.push(sql);
    if (/SELECT tags FROM/.test(sql)) return [LIVE_POSTS.map((p) => ({ tags: p.tags }))];
    if (/COUNT\(\*\)/.test(sql)) return [[{ total: LIVE_POSTS.length }]];
    if (/SELECT \* FROM blog_posts/.test(sql)) return [LIVE_POSTS.filter((p) => p.slug === params[0])];
    if (/id <> \?/.test(sql) || /UPDATE/.test(sql)) return [[]];
    if (/FROM blog_posts/.test(sql)) return [LIVE_POSTS];
    return [[]];
  } } },
};

let sharp = null;
try { sharp = require('sharp'); } catch { /* optional */ }
const { picture, bodyPictures, prepare } = require('../src/blog-images');
const { buildFeed, watchFeed } = require('../src/blog-feed');

test.before(async () => {
  if (sharp) await sharp({ create: { width: 1600, height: 900, channels: 3, background: '#a5c715' } }).png().toFile(path.join(UPLOADS, NAME));
});
test.after(() => {
  fs.rmSync(path.join(UPLOADS, NAME), { force: true });
  fs.rmSync(process.env.BLOG_IMG_CACHE, { recursive: true, force: true });
});

function serve() {
  const app = express();
  app.engine('ejs', (_f, opts, cb) => cb(null, JSON.stringify({ body: opts.bodyHtml || '' })));
  app.set('view engine', 'ejs');
  app.set('views', path.join(__dirname, '..', 'views'));
  app.use((_req, res, next) => { res.locals.SITE_URL = SITE; next(); });
  app.use('/', require('../src/routes/blog-pages').blogPagesRouter);
  app.use('/', require('../src/routes/pages').pagesRouter);
  return new Promise((resolve) => { const s = app.listen(0, () => resolve({ s, base: `http://127.0.0.1:${s.address().port}` })); });
}

test('the feed carries every post with its picture, words, author, tags and dates', async () => {
  const { s, base } = await serve();
  try {
    const r = await fetch(`${base}/blog/feed.xml`);
    assert.match(r.headers.get('content-type'), /application\/rss\+xml/);
    assert.equal(r.headers.get('last-modified'), 'Tue, 22 Dec 2026 09:30:00 GMT', 'the newest change, not the newest post');
    const xml = await r.text();
    assert.equal((xml.match(/<item>/g) || []).length, 2);
    assert.match(xml, /<atom:link href="https:\/\/vesopaepos\.com\/blog\/feed\.xml" rel="self"/);
    assert.match(xml, /rel="hub"/);
    assert.match(xml, /<lastBuildDate>Tue, 22 Dec 2026 09:30:00 GMT<\/lastBuildDate>/);
    assert.match(xml, /<title>Fish &amp; &lt;Chips&gt; <\/title>/, 'escaped, and the control character gone');
    assert.match(xml, /<category>tap to pay<\/category>/);
    assert.match(xml, /<dc:creator>Vesopa Software Ltd<\/dc:creator>/);
    assert.match(xml, /<a href="https:\/\/vesopaepos\.com\/pricing">/, 'addresses a reader elsewhere can follow');
    if (sharp) assert.match(xml, new RegExp(`<enclosure url="${SITE}/uploads/${NAME}" length="[1-9]\\d*" type="image/png"/>`));
    // http.get, as fetch() adds "Cache-Control: no-cache" of its own, which asks for a 200.
    const again = await new Promise((ok, no) => { require('http').get(`${base}/blog/feed.xml`, { headers: { 'If-None-Match': r.headers.get('etag') } }, (x) => { x.resume(); ok(x.statusCode); }).on('error', no); });
    assert.equal(again, 304);
  } finally { s.close(); }
});

test('an empty blog is still a feed', () => {
  assert.match(buildFeed([], SITE), /<channel>[\s\S]*<\/channel>/);
});

test('reading a post is not an edit', async () => {
  const { s, base } = await serve();
  try {
    await fetch(`${base}/blog/edited`);
    assert.match(asked.find((q) => /UPDATE blog_posts/.test(q)), /views = views \+ 1, updated_at = updated_at/);
  } finally { s.close(); }
});

test('the sitemap gives true dates, only what is live, and the covers', async () => {
  const { s, base } = await serve();
  try {
    const xml = await (await fetch(`${base}/sitemap.xml`)).text();
    const entry = (loc) => (xml.match(/<url>[\s\S]*?<\/url>/g) || []).find((u) => u.includes(`<loc>${SITE}${loc}</loc>`));
    assert.match(entry('/blog/edited'), /<lastmod>2026-12-22</);
    assert.match(entry('/blog/new-one'), /<lastmod>2026-12-20</);
    assert.match(entry('/blog/new-one'), new RegExp(`<image:loc>${SITE}/uploads/${NAME}</image:loc>`));
    assert.match(entry('/blog'), /<lastmod>2026-12-22</);
    assert.match(entry('/blog/tag/tap-to-pay'), /<lastmod>2026-12-20</);
    assert.doesNotMatch(entry('/pricing'), /<lastmod>/, 'no made-up "today"');
    assert.match(asked.filter((q) => /cover_url, tags/.test(q)).pop(), /published_at, created_at\) <= NOW\(\)/, 'a scheduled post is not listed yet');
    assert.match(await (await fetch(`${base}/robots.txt`)).text(), /Sitemap: https:\/\/vesopaepos\.com\/blog\/feed\.xml/);
  } finally { s.close(); }
});

test('a picture comes small first, then in the width the screen needs', { skip: !sharp }, async () => {
  const { s, base } = await serve();
  try {
    await prepare([`/uploads/${NAME}`]);
    const html = picture(`/uploads/${NAME}`, { ratio: '16 / 9', sizes: '380px' });
    assert.match(html, /--tiny:url\(data:image\/webp;base64,/);
    assert.match(html, /loading="lazy"/);
    assert.match(html, /width="1600" height="900"/);
    const small = /srcset="(\S+) 480w/.exec(html)[1];
    const r = await fetch(base + small);
    assert.equal(r.headers.get('content-type'), 'image/webp');
    assert.match(r.headers.get('cache-control'), /immutable/);
    assert.equal((await sharp(Buffer.from(await r.arrayBuffer())).metadata()).width, 480);
    // Any other width, file or folder is not made.
    for (const u of [`/blog-img/481/${NAME}.webp`, '/blog-img/480/none.png.webp', '/blog-img/480/..%2F..%2F.env.webp', `/blog-img/480/${NAME}`]) {
      assert.equal((await fetch(base + u)).status, 404, u);
    }
    // The first picture of a page is not lazy.
    assert.match(picture(`/uploads/${NAME}`, { eager: true }), /fetchpriority="high"/);
  } finally { s.close(); }
});

test('a cover of another shape is shown whole', () => {
  assert.match(picture('/assets/v2/logo.png', { ratio: '16 / 9' }), /class="bl-pic is-fit"/);
});

test("pictures in a post keep their words; ones it cannot measure are left alone", { skip: !sharp }, () => {
  const html = bodyPictures(`<p>a</p><img src="/uploads/${NAME}" alt="A &quot;till&quot; &amp; tray" loading="lazy"><img src="https://x.test/a.png" alt="b" loading="lazy">`, '760px');
  assert.match(html, /alt="A &quot;till&quot; &amp; tray"/);
  assert.match(html, /srcset=/);
  assert.match(html, /<img src="https:\/\/x\.test\/a\.png" alt="b" loading="lazy">/);
});

test('the hub is told once for each change, and again if it could not be reached', async () => {
  let row = { n: 2, edited: 'a' };
  let down = true;
  const calls = [];
  const w = watchFeed({ pool: { query: async () => [[row]] }, live: '1', site: SITE, ping: async (site) => { calls.push(site); if (down) throw new Error('down'); } });
  try {
    assert.equal(await w.look(), false);
    down = false;
    assert.equal(await w.look(), true);
    assert.equal(await w.look(), false);
    row = { n: 3, edited: 'b' };
    assert.equal(await w.look(), true);
    assert.equal(calls.length, 3);
  } finally { w.stop(); }
  assert.equal(watchFeed({ pool: {}, live: '1', site: 'http://localhost:5065' }), null, "never from a developer's copy");
});
