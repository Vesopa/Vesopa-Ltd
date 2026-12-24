'use strict';
/**
 * Blog pictures: a tiny one first, then the right size when it is needed
 * (owner, 2026-12-24: "load a thumbnail first instead of loading the full
 * images or skeleton maybe then on visibility to the users load the full image").
 *
 * The posts' pictures are up to 1.5 MB and 2700 px wide, and a card 380 px wide
 * was sent the same file as the article. Now each picture in public/uploads:
 *
 *   1. shows at once as a 24 px blur of itself, written into the page (about
 *      200 bytes), over a skeleton, in a box that already has the right shape;
 *   2. loads as WebP in the width the screen needs, from
 *      /blog-img/<width>/<file>.webp?v=<version>, only as it is scrolled to.
 *
 * Copies are made the first time they are asked for and kept in .cache/blog-img.
 * They need the `sharp` package. Without it (it is optional, so an install that
 * could not fetch it still runs) every address answers with the picture as it
 * was uploaded, and the skeleton stands in for the blur.
 */
const crypto = require('crypto');
const fs = require('fs');
const fsp = require('fs/promises');
const path = require('path');
const express = require('express');
const { imageSize } = require('./blog-seo');

const UPLOADS = path.join(__dirname, '..', 'public', 'uploads');
const CACHE = process.env.BLOG_IMG_CACHE || path.join(__dirname, '..', '.cache', 'blog-img');

/** The only widths made, so nobody can ask the server for a thousand sizes. */
const WIDTHS = [480, 800, 1200, 1600];
const TINY = 24;
/** Longest a page waits for a blur it does not have yet; it is ready next time. */
const TINY_WAIT_MS = 250;

let sharp = null;
try {
  sharp = require('sharp');
  sharp.cache(false);
  sharp.concurrency(1);
} catch {
  console.warn('[blog-images] sharp is not installed: pictures are sent as uploaded');
}

/** The file name of a picture this can resize, or null: only names in public/uploads. */
function uploadName(url) {
  const m = /^\/uploads\/([\w-][\w.-]*\.(?:png|jpe?g))$/i.exec(String(url || ''));
  return m ? m[1] : null;
}

/** Changes when the file does, so a copy can be kept for a year. */
function versionOf(name) {
  try {
    const s = fs.statSync(path.join(UPLOADS, name));
    return crypto.createHash('sha1').update(`${s.size}:${Math.round(s.mtimeMs)}`).digest('hex').slice(0, 10);
  } catch {
    return null;
  }
}

// ---- Making the copies ------------------------------------------------------

// Two at a time: the box also runs the back office.
let running = 0;
const waiting = [];
function turn(job) {
  return new Promise((resolve, reject) => {
    const go = () => {
      running += 1;
      job().then(resolve, reject).finally(() => {
        running -= 1;
        if (waiting.length) waiting.shift()();
      });
    };
    if (running < 2) go(); else waiting.push(go);
  });
}

const making = new Map();

/** The WebP of one picture at one width: from the cache, or made and kept. */
function copyOf(name, width, version) {
  const file = path.join(CACHE, `${name}.${version}.${width}.webp`);
  if (making.has(file)) return making.get(file);
  const job = fsp.readFile(file).catch(() => turn(async () => {
    const out = await sharp(path.join(UPLOADS, name))
      .rotate()
      .resize({ width, withoutEnlargement: true })
      .webp({ quality: width === TINY ? 40 : 80 })
      .toBuffer();
    try {
      await fsp.mkdir(CACHE, { recursive: true });
      const part = `${file}.${process.pid}.part`;
      await fsp.writeFile(part, out);
      await fsp.rename(part, file);
    } catch (e) {
      // A full or read-only disk costs the cache, never the picture.
      console.error('[blog-images] could not keep a copy:', e.message);
    }
    return out;
  })).finally(() => making.delete(file));
  making.set(file, job);
  return job;
}

// ---- The blur in the page ---------------------------------------------------

const tiny = new Map(); // `${name}:${version}` -> data URI

function loadTiny(name, version) {
  const key = `${name}:${version}`;
  if (!sharp || tiny.has(key)) return null;
  return copyOf(name, TINY, version)
    .then((b) => tiny.set(key, `data:image/webp;base64,${b.toString('base64')}`))
    .catch((e) => {
      console.error(`[blog-images] ${name}: ${e.message}`);
      tiny.set(key, ''); // a broken file is not tried on every page
    });
}

/** Has the blurs of these pictures ready, or gives up after TINY_WAIT_MS. */
async function prepare(urls) {
  const jobs = [];
  for (const url of new Set(urls)) {
    const name = uploadName(url);
    const version = name && versionOf(name);
    const job = version && loadTiny(name, version);
    if (job) jobs.push(job);
  }
  if (!jobs.length) return;
  let timer;
  await Promise.race([Promise.all(jobs), new Promise((r) => { timer = setTimeout(r, TINY_WAIT_MS); })]);
  clearTimeout(timer);
}

/**
 * Makes the blur of every live post's pictures when the site starts, so the
 * first visitor gets blurs too and not only the skeleton. One after another, in
 * the background; ones already in the cache cost a file read each.
 */
async function warm(pool, live) {
  if (!sharp) return 0;
  const [posts] = await pool.query(`SELECT cover_url, body FROM blog_posts WHERE ${live} ORDER BY published_at DESC`);
  const urls = new Set(posts.flatMap((p) => [p.cover_url, ...bodyImages(p.body)]));
  let n = 0;
  for (const url of urls) {
    const name = uploadName(url);
    const version = name && versionOf(name);
    if (version) { await loadTiny(name, version); n += 1; }
  }
  return n;
}

// ---- What the pages print ---------------------------------------------------

const attr = (v) => String(v).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

/** { src, srcset, width, height, tiny } of a picture; srcset is null for one that is not in public/uploads. */
function sources(url) {
  const name = uploadName(url);
  const version = name && versionOf(name);
  const size = imageSize(url);
  if (!version || !size) return { src: url, srcset: null, tiny: '', ...(size || {}) };
  const at = (w) => `/blog-img/${w}/${name}.webp?v=${version}`;
  const widths = WIDTHS.filter((w) => w < size.width);
  // The widest copy is never wider than the upload, and is labelled with its true width.
  const top = WIDTHS[widths.length] || null;
  const set = widths.map((w) => `${at(w)} ${w}w`);
  if (top) set.push(`${at(top)} ${size.width}w`);
  return { src: url, srcset: set.join(', '), ...size, tiny: tiny.get(`${name}:${version}`) || '' };
}

/**
 * One picture, as HTML.
 *
 *   sizes   how wide it is drawn, for the browser to pick a copy
 *   eager   the first picture of a page: loaded at once, before the others
 *   ratio   a card's shape ("16 / 9"). A picture of another shape is shown
 *           whole inside it, over its own blur, instead of losing its edges
 *   extra   attributes an author gave a picture inside a post
 */
function picture(url, { alt = '', sizes = '100vw', eager = false, ratio = null, extra = '', className = '' } = {}) {
  if (!url) return '';
  const s = sources(url);
  const known = s.width && s.height;
  const fit = ratio && known && Math.abs(s.width / s.height / ratioOf(ratio) - 1) > 0.04;
  const style = [
    ratio ? `aspect-ratio:${ratio}` : known ? `aspect-ratio:${s.width}/${s.height};max-width:${s.width}px` : '',
    s.tiny ? `--tiny:url(${s.tiny})` : '',
  ].filter(Boolean).join(';');
  return `<span class="bl-pic${fit ? ' is-fit' : ''}${known || ratio ? '' : ' is-free'}${className ? ` ${className}` : ''}"${style ? ` style="${style}"` : ''}>`
    + `<img src="${attr(s.src)}"${s.srcset ? ` srcset="${attr(s.srcset)}" sizes="${attr(sizes)}"` : ''} alt="${attr(alt)}"`
    + `${known ? ` width="${s.width}" height="${s.height}"` : ''}`
    + `${eager ? ' fetchpriority="high"' : ' loading="lazy"'} decoding="async"${extra}></span>`;
}

function ratioOf(text) {
  const [w, h] = String(text).split('/').map(Number);
  return w / (h || 1);
}

const unescape = (v) => v.replace(/&quot;/g, '"').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');

/** The addresses of the pictures in a post's (already sanitised) body. */
function bodyImages(html) {
  return [...String(html).matchAll(/<img\b[^>]*?\ssrc="([^"]*)"/g)].map((m) => unescape(m[1]));
}

/**
 * The pictures of a post's body, each in its box. Takes the sanitiser's output,
 * where every attribute is double-quoted and escaped. A picture the author gave
 * a width, or one from another site, keeps what it has.
 */
function bodyPictures(html, sizes) {
  return String(html).replace(/<img\b([^>]*)>/g, (whole, attrs) => {
    const a = {};
    for (const m of attrs.matchAll(/\s([a-z]+)="([^"]*)"/g)) a[m[1]] = unescape(m[2]);
    const size = imageSize(a.src);
    if (!size || a.style || (a.width && Number(a.width) !== size.width)) return whole;
    return picture(a.src, { alt: a.alt || '', sizes, extra: a.title ? ` title="${attr(a.title)}"` : '' });
  });
}

// ---- /blog-img/<width>/<file>.webp -------------------------------------------

const blogImagesRouter = express.Router();

blogImagesRouter.get('/blog-img/:width/:file', async (req, res, next) => {
  const width = Number(req.params.width);
  const name = uploadName(`/uploads/${String(req.params.file).replace(/\.webp$/, '')}`);
  if (!WIDTHS.includes(width) || !name || !/\.webp$/.test(req.params.file)) return next();
  const version = versionOf(name);
  if (!version) return next();
  const original = `/uploads/${name}`;
  if (!sharp) return res.set('Cache-Control', 'no-cache').redirect(302, original);
  try {
    const body = await copyOf(name, width, version);
    // Kept for a year only at the address that names this version of the file.
    res.set('Cache-Control', req.query.v === version ? 'public, max-age=31536000, immutable' : 'public, max-age=3600');
    return res.type('image/webp').send(body);
  } catch (e) {
    console.error(`[blog-images] ${name}: ${e.message}`);
    return res.set('Cache-Control', 'no-cache').redirect(302, original);
  }
});

module.exports = { blogImagesRouter, prepare, warm, picture, bodyImages, bodyPictures, sources, WIDTHS };
