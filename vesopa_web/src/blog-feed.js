'use strict';
/**
 * The blog's RSS feed, and telling readers and Google when it changes.
 *
 * 2026-12-24 (owner: "The sitemap RSS is not updated accordingly"). Search
 * Console had last read the feed on 15 December. Three things were wrong:
 *
 *   - it held the newest 30 posts only, with no pictures, no date of its own
 *     and nothing to say a post had been edited;
 *   - nothing told anyone it had changed. It now names a WebSub hub, the way
 *     Google documents for feeds, and the site calls the hub when a post goes
 *     live, is edited, or its scheduled time arrives (watchFeed below);
 *   - every visit to a post moved its updated_at (see routes/blog-pages.js), so
 *     the sitemap said that every post had changed today, every day.
 */
const fs = require('fs');
const path = require('path');
const { imageSize } = require('./blog-seo');
const { sanitiseHtml, stripTags } = require('./admin/sanitise');

const HUB = 'https://pubsubhubbub.appspot.com/';
/** RSS readers cope with this many; past it the oldest drop off, and the sitemap still has them. */
const FEED_LIMIT = 200;
const PUBLIC_DIR = path.join(__dirname, '..', 'public');

const esc = (s) => String(s ?? '')
  // XML 1.0 has no way to write these; one pasted into a title breaks the whole feed.
  .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\ufffe\uffff]/g, '')
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

const when = (v) => { const d = new Date(v || NaN); return Number.isNaN(d.getTime()) ? null : d; };

/** The last time a post changed, as a reader sees it: never before it went live. */
function changedAt(post) {
  const times = [when(post.published_at), when(post.updated_at)].filter(Boolean).map(Number);
  return times.length ? new Date(Math.max(...times)) : when(post.created_at);
}

const newest = (posts) => {
  const times = posts.map(changedAt).filter(Boolean).map(Number);
  return times.length ? new Date(Math.max(...times)) : null;
};

const absolute = (url, site) => (/^https?:/i.test(url) ? url : site + url);

function mimeOf(url) {
  const ext = (/\.([a-z0-9]+)(?:\?|$)/i.exec(url) || [])[1];
  return { png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif', webp: 'image/webp' }[String(ext).toLowerCase()] || null;
}

/** The cover as <enclosure> (which must give its size in bytes) and <media:content>. */
function cover(post, site) {
  const url = post.cover_url;
  const type = url && mimeOf(url);
  if (!type) return '';
  const size = imageSize(url);
  let bytes = 0;
  if (size) { try { bytes = fs.statSync(path.join(PUBLIC_DIR, url)).size; } catch { bytes = 0; } }
  const u = esc(absolute(url, site));
  return (bytes ? `\n      <enclosure url="${u}" length="${bytes}" type="${type}"/>` : '')
    + `\n      <media:content url="${u}" medium="image" type="${type}"${size ? ` width="${size.width}" height="${size.height}"` : ''}/>`;
}

/** The whole article, with addresses a reader on another site can follow. */
function article(post, site) {
  const html = sanitiseHtml(post.body).replace(/\b(href|src)="\/(?!\/)/g, `$1="${site}/`);
  return html ? `\n      <content:encoded><![CDATA[${html.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, '').replace(/]]>/g, ']]]]><![CDATA[>')}]]></content:encoded>` : '';
}

function item(post, site) {
  const url = `${site}/blog/${esc(post.slug)}`;
  const published = when(post.published_at) || when(post.created_at);
  const changed = changedAt(post);
  const tags = String(post.tags || '').split(',').map((t) => t.trim()).filter(Boolean);
  return `    <item>
      <title>${esc(post.title)}</title>
      <link>${url}</link>
      <guid isPermaLink="true">${url}</guid>${published ? `\n      <pubDate>${published.toUTCString()}</pubDate>` : ''}${changed ? `\n      <atom:updated>${changed.toISOString()}</atom:updated>` : ''}
      <dc:creator>${esc(post.author || 'Vesopa Software Ltd')}</dc:creator>${tags.map((t) => `\n      <category>${esc(t)}</category>`).join('')}
      <description>${esc(post.excerpt || stripTags(post.body, 220))}</description>${cover(post, site)}${article(post, site)}
    </item>`;
}

/** The feed as text, from live posts with the newest first. */
function buildFeed(posts, site) {
  const built = newest(posts);
  return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:media="http://search.yahoo.com/mrss/">
  <channel>
    <title>Vesopa EPOS: news, guides and product updates</title>
    <link>${site}/blog</link>
    <atom:link href="${site}/blog/feed.xml" rel="self" type="application/rss+xml"/>
    <atom:link href="${HUB}" rel="hub"/>
    <description>News, guides and product updates from Vesopa EPOS.</description>
    <language>en-GB</language>${built ? `\n    <lastBuildDate>${built.toUTCString()}</lastBuildDate>` : ''}
    <ttl>60</ttl>
    <image>
      <url>${site}/assets/logo/logo.png</url>
      <title>Vesopa EPOS: news, guides and product updates</title>
      <link>${site}/blog</link>
    </image>
${posts.map((p) => item(p, site)).join('\n')}
  </channel>
</rss>
`;
}

// ---- Telling the hub ----------------------------------------------------------

async function pingHub(site) {
  const res = await fetch(HUB, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ 'hub.mode': 'publish', 'hub.url': `${site}/blog/feed.xml` }),
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) throw new Error(`the hub answered ${res.status}`);
}

/**
 * Looks at the live posts every few minutes and calls the hub when they differ
 * from last time. Looking, rather than a call from the Publish button, because
 * posts also change without one: a scheduled post's time comes, or the blog kit
 * writes the rows itself.
 *
 * The first look after a start always calls, so a post published while the site
 * was down is not missed; a call about an unchanged feed does no harm. Only the
 * real site calls: never a developer's copy.
 */
function watchFeed({ pool, live, site, everyMs = 5 * 60_000, ping = pingHub }) {
  if (!site || !/^https:\/\//.test(site)) return null;
  let last = null;
  async function look() {
    try {
      const [[row]] = await pool.query(
        `SELECT COUNT(*) AS n, MAX(updated_at) AS edited, MAX(COALESCE(published_at, created_at)) AS published, COALESCE(SUM(id), 0) AS ids
         FROM blog_posts WHERE ${live}`
      );
      const now = JSON.stringify(row);
      if (!row.n || now === last) return false;
      await ping(site);
      last = now; // only once the hub has it: a failed call is tried again
      console.log(`[blog-feed] told the hub about ${site}/blog/feed.xml (${row.n} posts)`);
      return true;
    } catch (e) {
      console.error('[blog-feed]', e.message);
      return false;
    }
  }
  const first = setTimeout(look, 30_000);
  const timer = setInterval(look, everyMs);
  first.unref(); timer.unref();
  return { look, stop() { clearTimeout(first); clearInterval(timer); } };
}

module.exports = { buildFeed, changedAt, newest, watchFeed, FEED_LIMIT, HUB };
