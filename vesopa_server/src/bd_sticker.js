/**
 * A Bangladesh venue's pay sticker, A5 (owner, 2026-12-11: design "A1"):
 * Vesopa Go on the lime band, the venue's name, its permanent QR in the
 * middle with currency symbols either side, "Scan to pay" in English and
 * Bangla, then Apple Pay, Google Pay and the card, wallet and bank marks.
 *
 * One drawing, three outputs, so the three never disagree:
 *   svg  for admin.vesopa.com to show
 *   pdf  vector, A5, through pdfkit
 *   png  300 dpi, through ImageMagick (`convert`, as qr_pay.js's link card)
 *
 * Every word is drawn as outlines (fontkit), so nothing depends on fonts
 * being installed where the file is opened. Fonts: Inter and Hind Siliguri,
 * SIL Open Font License (assets/sticker/OFL-*.txt).
 *
 * Units: CSS px of the 559 x 794 design (96 px to the inch). A5 is
 * 148 x 210 mm: 419.53 x 595.28 pt in the PDF (x 0.75), 1748 x 2480 px at
 * 300 dpi in the PNG.
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');

const DIR = path.join(__dirname, '..', 'assets', 'sticker');
const W = 559;
const H = 794;
const LIME = '#A5C715';
const INK = '#1d1d1b';

let fonts = null;
function loadFonts() {
  if (fonts) return fonts;
  const fontkit = require('fontkit');
  const inter = fontkit.openSync(path.join(DIR, 'Inter.ttf'));
  fonts = {
    black: inter.getVariation({ wght: 800 }),
    bold: inter.getVariation({ wght: 700 }),
    bangla: fontkit.openSync(path.join(DIR, 'HindSiliguri-SemiBold.ttf')),
  };
  return fonts;
}

/** A PNG's pixel size, from its header. */
function pngSize(buf) {
  return { w: buf.readUInt32BE(16), h: buf.readUInt32BE(20) };
}

const LOGOS = {};
function logo(name) {
  if (!LOGOS[name]) {
    const buf = fs.readFileSync(path.join(DIR, 'logos', `${name}.png`));
    LOGOS[name] = { buf, file: path.join(DIR, 'logos', `${name}.png`), ...pngSize(buf) };
  }
  return LOGOS[name];
}

/** The lime-band Vesopa wordmark as path pieces in its own units. */
let wordmark = null;
function wordmarkPieces() {
  if (wordmark) return wordmark;
  const svg = fs.readFileSync(path.join(DIR, 'wordmark-onlime.svg'), 'utf8');
  const pieces = [];
  for (const m of svg.matchAll(/<(path|polygon)\b([^>]*)\/?>/g)) {
    const attrs = m[2];
    const fill = (attrs.match(/fill="([^"]+)"/) || [])[1] || '#000000';
    let d = (attrs.match(/\sd="([^"]+)"/) || [])[1];
    if (m[1] === 'polygon') {
      const pts = ((attrs.match(/points="([^"]+)"/) || [])[1] || '').trim().split(/[\s,]+/).map(Number);
      if (pts.length < 4) continue;
      d = `M${pts[0]} ${pts[1]}` + pts.slice(2).reduce((s, v, i) => s + (i % 2 ? ` ${v}` : `L${v}`), '') + 'Z';
    }
    if (d && !/^M\s*[\d.]+\s*,\s*[\d.]+\s*$/.test(d.trim())) pieces.push({ d, fill });
  }
  wordmark = { pieces, box: [40.5, 151.4, 259.1, 37.3] };
  return wordmark;
}

/**
 * `text` set in `font` at `size`, as one SVG path: left edge `x`, baseline `y`.
 * Returns { d, width }.
 */
function textPath(font, text, size, x, y) {
  const run = font.layout(String(text));
  const s = size / font.unitsPerEm;
  let pen = 0;
  let d = '';
  run.glyphs.forEach((g, i) => {
    const pos = run.positions[i];
    const p = g.path.scale(s, -s).translate(x + (pen + pos.xOffset) * s, y - pos.yOffset * s);
    d += p.toSVG();
    pen += pos.xAdvance;
  });
  return { d, width: pen * s };
}

function width(font, text, size) {
  return font.layout(String(text)).advanceWidth * size / font.unitsPerEm;
}

/** Where CSS puts the baseline of a line box `lineHeight` tall starting at `top`. */
function baseline(font, size, lineHeight, top) {
  const asc = font.hhea ? font.hhea.ascent : font.ascent;
  const desc = Math.abs(font.hhea ? font.hhea.descent : font.descent);
  const em = font.unitsPerEm;
  const content = (asc + desc) / em * size;
  return top + (lineHeight - content) / 2 + asc / em * size;
}

/** Centred text, shrunk to fit `max` px wide, as a path item. */
function centred(font, text, size, top, lineHeight, fill, { max = W - 56, min = size } = {}) {
  let s = size;
  let words = String(text);
  while (s > min && width(font, words, s) > max) s -= 1;
  while (words.length > 1 && width(font, words, s) > max) words = words.slice(0, -2) + '…';
  const w = width(font, words, s);
  const t = textPath(font, words, s, (W - w) / 2, baseline(font, s, lineHeight * (s / size), top));
  return { t: 'path', d: t.d, fill };
}

// What A1's marks are sized by (gen.py `mark`): about the same area each.
function markSize(name) {
  const { w, h } = logo(name);
  const r = w / h;
  const hh = Math.max(16, Math.min(28, Math.round(Math.sqrt(720 / r))));
  return { w: Math.round(hh * r), h: hh };
}

function logoRow(groups, centreY, { gap = 20, groupGap = 36 } = {}) {
  const sized = groups.map((g) => g.map((name) => ({ name, ...markSize(name) })));
  const widths = sized.map((g) => g.reduce((a, m) => a + m.w, 0) + gap * (g.length - 1));
  let x = (W - (widths.reduce((a, b) => a + b, 0) + groupGap * (groups.length - 1))) / 2;
  const items = [];
  sized.forEach((g, gi) => {
    g.forEach((m, i) => {
      items.push({ t: 'img', name: m.name, x, y: centreY - m.h / 2, w: m.w, h: m.h });
      x += m.w + (i < g.length - 1 ? gap : 0);
    });
    if (gi < sized.length - 1) x += groupGap;
  });
  return items;
}

const CURRENCIES = '৳$€£¥₹₩₺₱₦₫₪₽₿';

/**
 * The drawing, in back-to-front order.
 * @param o.venue  the venue's name as customers know it
 * @param o.url    what the QR opens (the venue's permanent pay link)
 */
function scene({ venue, url }) {
  const f = loadFonts();
  const qr = require('./qr').encode(url);
  const items = [];
  items.push({ t: 'rect', x: 0, y: 0, w: W, h: H, fill: '#ffffff' });

  // The lime band: the wordmark and "Go", centred.
  items.push({ t: 'rect', x: 0, y: 0, w: W, h: 74, fill: LIME });
  const goW = width(f.black, 'Go', 26);
  const markW = 139;
  const x0 = (W - (markW + 10 + goW)) / 2;
  const wm = wordmarkPieces();
  items.push({ t: 'g', x: x0, y: 27, s: markW / wm.box[2], ox: wm.box[0], oy: wm.box[1], pieces: wm.pieces });
  items.push({ t: 'path', d: textPath(f.black, 'Go', 26, x0 + markW + 10, baseline(f.black, 26, 26, 24)).d, fill: INK });

  // The venue.
  items.push(centred(f.black, venue || 'Your venue', 30, 98, 33, INK, { min: 18 }));

  // The QR, centred, with currency symbols either side (A1's `scatter`).
  const top = 149;
  for (let side = 0; side < 2; side++) {
    for (let r = 0; r < 7; r++) {
      const x = side === 0 ? (r % 2 === 0 ? 20 : 66) : (r % 2 === 0 ? 494 : 448);
      const y = top + 8 + r * 48;
      const ch = CURRENCIES[(side * 7 + r) % CURRENCIES.length];
      const font = f.black.hasGlyphForCodePoint(ch.codePointAt(0)) ? f.bold : f.bangla;
      const cw = width(font, ch, 26);
      const t = textPath(font, ch, 26, x + (34 - cw) / 2, baseline(font, 26, 26, y));
      items.push({ t: 'path', d: t.d, fill: INK, opacity: 0.26, rotate: (r + side) % 2 === 0 ? -8 : 8, cx: x + 17, cy: y + 13 });
    }
  }
  const box = 334;
  const bx = (W - box) / 2;
  items.push({ t: 'rect', x: bx + 1.5, y: top + 1.5, w: box - 3, h: box - 3, r: 20.5, fill: '#ffffff', stroke: INK, sw: 3 });
  // 24 px of white inside the frame: two to three modules of quiet zone.
  const qs = box - 6 - 48;
  items.push({ t: 'qr', matrix: qr.matrix, x: bx + 27, y: top + 27, size: qs, fill: INK });

  // Scan to pay.
  items.push(centred(f.black, 'Scan to pay', 26, 501, 28.6, INK));
  items.push(centred(f.bangla, 'স্ক্যান করে পেমেন্ট করুন', 17, 529.6, 23, '#5f5f5a'));

  // Apple Pay and Google Pay, then cards and wallets, then UK and Bangladesh banks.
  const ap = logo('applepay');
  const gp = logo('googlepay');
  const apW = 34 * ap.w / ap.h;
  const gpW = 34 * gp.w / gp.h;
  const px = (W - (apW + 44 + gpW)) / 2;
  items.push({ t: 'img', name: 'applepay', x: px, y: 631, w: apW, h: 34 });
  items.push({ t: 'img', name: 'googlepay', x: px + apW + 44, y: 631, w: gpW, h: 34 });
  items.push(...logoRow([['visa', 'mastercard', 'amex', 'unionpay'], ['bkash', 'nagad', 'rocket', 'upay']], 709));
  items.push(...logoRow([['chase', 'barclays', 'revolut', 'directdebit'], ['dbbl', 'citybank', 'brac', 'islami']], 750));
  return items;
}

function qrPath(matrix, x, y, size) {
  const n = matrix.length;
  const m = size / n;
  let d = '';
  for (let r = 0; r < n; r++) {
    for (let c = 0; c < n; c++) {
      if (matrix[r][c]) d += `M${(x + c * m).toFixed(2)} ${(y + r * m).toFixed(2)}h${m.toFixed(2)}v${m.toFixed(2)}h-${m.toFixed(2)}z`;
    }
  }
  return d;
}

const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');

function toSvg(items, { title = 'Pay sticker' } = {}) {
  let out = `<svg xmlns="http://www.w3.org/2000/svg" width="148mm" height="210mm" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(title)}">`;
  for (const it of items) {
    if (it.t === 'rect') {
      out += `<rect x="${it.x}" y="${it.y}" width="${it.w}" height="${it.h}"${it.r ? ` rx="${it.r}"` : ''} fill="${it.fill}"${it.stroke ? ` stroke="${it.stroke}" stroke-width="${it.sw}"` : ''}/>`;
    } else if (it.t === 'path') {
      const rot = it.rotate ? ` transform="rotate(${it.rotate} ${it.cx} ${it.cy})"` : '';
      out += `<path d="${it.d}" fill="${it.fill}"${it.opacity ? ` fill-opacity="${it.opacity}"` : ''}${rot}/>`;
    } else if (it.t === 'g') {
      out += `<g transform="translate(${it.x} ${it.y}) scale(${it.s}) translate(${-it.ox} ${-it.oy})">`
        + it.pieces.map((p) => `<path d="${p.d}" fill="${p.fill}" fill-rule="evenodd"/>`).join('') + '</g>';
    } else if (it.t === 'qr') {
      out += `<path d="${qrPath(it.matrix, it.x, it.y, it.size)}" fill="${it.fill}" shape-rendering="crispEdges"/>`;
    } else if (it.t === 'img') {
      out += `<image x="${it.x.toFixed(2)}" y="${it.y.toFixed(2)}" width="${it.w.toFixed(2)}" height="${it.h.toFixed(2)}" href="data:image/png;base64,${logo(it.name).buf.toString('base64')}"/>`;
    }
  }
  return out + '</svg>';
}

function toPdf(items, { title = 'Pay sticker' } = {}) {
  const PDFDocument = require('pdfkit');
  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({ size: [419.53, 595.28], margin: 0, info: { Title: title, Author: 'Vesopa' } });
    const out = [];
    doc.on('data', (d) => out.push(d));
    doc.on('end', () => resolve(Buffer.concat(out)));
    doc.on('error', reject);
    doc.scale(419.53 / W);
    for (const it of items) {
      doc.save();
      if (it.t === 'rect') {
        if (it.r) doc.roundedRect(it.x, it.y, it.w, it.h, it.r); else doc.rect(it.x, it.y, it.w, it.h);
        if (it.stroke) doc.lineWidth(it.sw).fillAndStroke(it.fill, it.stroke); else doc.fill(it.fill);
      } else if (it.t === 'path') {
        if (it.rotate) doc.rotate(it.rotate, { origin: [it.cx, it.cy] });
        doc.fillOpacity(it.opacity || 1).path(it.d).fill(it.fill);
      } else if (it.t === 'g') {
        doc.translate(it.x, it.y).scale(it.s).translate(-it.ox, -it.oy);
        for (const p of it.pieces) doc.path(p.d).fill(p.fill, 'even-odd');
      } else if (it.t === 'qr') {
        doc.path(qrPath(it.matrix, it.x, it.y, it.size)).fill(it.fill);
      } else if (it.t === 'img') {
        doc.image(logo(it.name).buf, it.x, it.y, { width: it.w, height: it.h });
      }
      doc.restore();
    }
    doc.end();
  });
}

/** 300 dpi PNG through ImageMagick: the vectors drawn, then the logos laid on. */
function toPng(items) {
  const k = 1748 / W;
  const pxW = 1748;
  const pxH = Math.round(H * k);
  const draws = [];
  const comps = [];
  for (const it of items) {
    if (it.t === 'rect') {
      const shape = it.r ? `roundrectangle ${it.x},${it.y} ${it.x + it.w},${it.y + it.h} ${it.r},${it.r}` : `rectangle ${it.x},${it.y} ${it.x + it.w},${it.y + it.h}`;
      draws.push(`scale ${k},${k} fill '${it.fill}' ${it.stroke ? `stroke '${it.stroke}' stroke-width ${it.sw}` : "stroke 'none'"} ${shape}`);
    } else if (it.t === 'path') {
      const rot = it.rotate ? `translate ${it.cx},${it.cy} rotate ${it.rotate} translate ${-it.cx},${-it.cy} ` : '';
      draws.push(`scale ${k},${k} ${rot}fill '${it.fill}' fill-opacity ${it.opacity || 1} fill-rule nonzero stroke 'none' path '${it.d}'`);
    } else if (it.t === 'g') {
      for (const p of it.pieces) {
        draws.push(`scale ${k},${k} translate ${it.x},${it.y} scale ${it.s},${it.s} translate ${-it.ox},${-it.oy} fill '${p.fill}' fill-rule evenodd stroke 'none' path '${p.d}'`);
      }
    } else if (it.t === 'qr') {
      draws.push(`scale ${k},${k} fill '${it.fill}' stroke 'none' path '${qrPath(it.matrix, it.x, it.y, it.size)}'`);
    } else if (it.t === 'img') {
      comps.push('(', logo(it.name).file, '-resize', `${Math.round(it.w * k)}x${Math.round(it.h * k)}!`, ')',
        '-geometry', `+${Math.round(it.x * k)}+${Math.round(it.y * k)}`, '-composite');
    }
  }
  const args = ['-size', `${pxW}x${pxH}`, 'xc:white', ...draws.flatMap((d) => ['-draw', d]), ...comps,
    '-units', 'PixelsPerInch', '-density', '300', 'png:-'];
  return new Promise((resolve, reject) => {
    const p = spawn('convert', args);
    const out = [];
    let err = '';
    p.stdout.on('data', (d) => out.push(d));
    p.stderr.on('data', (d) => { err += d; });
    p.on('error', reject);
    p.on('close', (code) => (code === 0 && out.length ? resolve(Buffer.concat(out)) : reject(new Error(err.slice(0, 300) || 'convert failed'))));
  });
}

module.exports = { scene, toSvg, toPdf, toPng, W, H };
