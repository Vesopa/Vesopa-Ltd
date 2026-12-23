/**
 * What a search engine is told about a blog post (2026-12-23): the article
 * (schema.org BlogPosting), where it sits on the site, and the true size of its
 * cover picture, in the language the page is read in.
 */
const fs = require('fs');
const path = require('path');
const { stripTags } = require('./admin/sanitise');
const { isoDateTime } = require('./admin/util');
const { welsh, isPublic } = require('./welsh-site');

const PUBLIC_DIR = path.join(__dirname, '..', 'public');
const sizes = new Map();

/** { width, height } of a PNG or JPEG in public/, or null: read once, from its header. */
function imageSize(url) {
  const m = /^\/((?:uploads|assets)\/[\w./-]+\.(?:png|jpe?g))$/i.exec(String(url || ''));
  if (!m || m[1].includes('..')) return null;
  if (sizes.has(url)) return sizes.get(url);
  let size = null;
  try {
    const b = fs.readFileSync(path.join(PUBLIC_DIR, m[1]));
    if (b.readUInt32BE(0) === 0x89504e47) size = { width: b.readUInt32BE(16), height: b.readUInt32BE(20) };
    else if (b.readUInt16BE(0) === 0xffd8) {
      for (let i = 2; i < b.length - 9;) {
        if (b[i] !== 0xff) { i += 1; continue; }
        const c = b[i + 1];
        if (c >= 0xc0 && c <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(c)) { size = { width: b.readUInt16BE(i + 7), height: b.readUInt16BE(i + 5) }; break; }
        i += c === 0xff ? 1 : 2 + b.readUInt16BE(i + 2);
      }
    }
  } catch (e) { size = null; }
  sizes.set(url, size);
  return size;
}

function postLd(post, site, lang = 'en') {
  const cy = lang === 'cy' && isPublic(`/blog/${post.slug}`);
  // The Welsh is kept by the sentence as the page prints it, with & as &amp;.
  const say = (s) => (cy ? welsh.tr(String(s || '').replace(/&/g, '&amp;')).replace(/&amp;/g, '&') : String(s || ''));
  const root = cy ? `${site}/cy` : site;
  const url = `${root}/blog/${post.slug}`;
  const size = imageSize(post.cover_url);
  const image = post.cover_url && { '@type': 'ImageObject', url: post.cover_url.startsWith('http') ? post.cover_url : site + post.cover_url, ...size };
  const org = { '@type': 'Organization', name: 'Vesopa Software Ltd', url: 'https://vesopasoftware.com' };
  const published = isoDateTime(post.published_at || post.created_at);
  return {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'BlogPosting', '@id': `${url}#article`, mainEntityOfPage: url, url,
        headline: say(post.title), description: say(post.seo_description || post.excerpt),
        ...(image ? { image } : {}), inLanguage: cy ? 'cy' : 'en-GB',
        datePublished: published, dateModified: isoDateTime(post.updated_at) || published,
        author: post.author && post.author !== org.name ? { '@type': 'Organization', name: post.author } : org, publisher: org,
        ...(post.tags ? { keywords: post.tags } : {}),
        wordCount: stripTags(post.body, 1e9).split(/\s+/).filter(Boolean).length,
      },
      {
        '@type': 'BreadcrumbList',
        itemListElement: [[cy ? 'Hafan' : 'Home', `${root}/`], ['Blog', `${root}/blog`], [say(post.title), url]]
          .map(([name, item], i) => ({ '@type': 'ListItem', position: i + 1, name, item })),
      },
    ],
  };
}

module.exports = { imageSize, postLd };
