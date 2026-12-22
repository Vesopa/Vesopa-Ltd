'use strict';
/*
 * Welsh for Vesopa's websites (owner, 2026-12-22).
 *
 * CANONICAL COPY: shared/welsh/welsh.js. tool/sync_welsh.py copies it, with
 * welsh-client.js, into each site; shared/welsh/test fails if a copy drifts.
 *
 * THE ENGLISH IS THE KEY, as in the back office (vesopa_server/public/i18n)
 * and the apps. The pages stay written in English. When a visitor reads in
 * Welsh, the finished HTML passes through here and each SENTENCE is swapped
 * whole, so the word order can be proper Welsh:
 *
 *   <p>Take a <em>break</em> from <%= n %> forms.</p>
 *   key:   Take a <1>break</1> from {1} forms.
 *   Welsh: Cymerwch <1>hoe</1> o {1} ffurflen.
 *
 * <1>…</1> is the first piece of markup in the sentence (<1/> when it is empty,
 * like an icon) and {1} the first value the page fills in; both may move.
 * A sentence with no Welsh stays exactly as it was, byte for byte, so a new
 * page can never break: it only shows English until its Welsh is added.
 *
 * Addresses: public pages live at /cy/... (their own address, so search
 * engines list them, with hreflang both ways). Private pages (accounts,
 * orders, the client portal) keep one address and follow the visitor's choice,
 * kept in the vesopa_lang cookie. English | Cymraeg is added to each page here.
 */
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const COOKIE = 'vesopa_lang';
const VOID = new Set(['br', 'img', 'input', 'hr', 'meta', 'link', 'source', 'wbr', 'area', 'base', 'col', 'embed', 'track']);
const RAW = new Set(['script', 'style', 'textarea', 'svg', 'pre', 'code', 'noscript', 'iframe', 'template']);
const INLINE = new Set(['a', 'abbr', 'b', 'strong', 'em', 'i', 'span', 'small', 'sup', 'sub', 'mark', 'u', 's', 'time', 'cite', 'q', 'br', 'wbr', 'font', 'bdi', 'kbd']);
const ATTRS = ['placeholder', 'title', 'aria-label', 'alt', 'data-label', 'data-tip', 'label', 'data-confirm', 'data-login', 'data-register'];
const META = /^(description|og:title|og:description|og:image:alt|og:site_name|twitter:title|twitter:description|twitter:image:alt|apple-mobile-web-app-title)$/i;

// ---- text ------------------------------------------------------------------

const ENT = {
  amp: '&', quot: '"', apos: "'", nbsp: '\u00a0', lt: '\ue000', gt: '\ue001', copy: '©', reg: '®', trade: '™',
  mdash: '—', ndash: '–', hellip: '…', rsquo: '’', lsquo: '‘', rdquo: '”', ldquo: '“', middot: '·', pound: '£',
  times: '×', rarr: '→', larr: '←', uarr: '↑', darr: '↓', check: '✓', bull: '•', euro: '€', eacute: 'é', deg: '°', shy: '\u00ad',
};
const decode = (s) => s.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (all, e) => {
  if (e[0] === '#') {
    const n = /^#x/i.test(e) ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
    if (n === 60) return '\ue000';
    if (n === 62) return '\ue001';
    return n > 0 && n < 0x110000 ? String.fromCodePoint(n) : all;
  }
  return Object.prototype.hasOwnProperty.call(ENT, e) ? ENT[e] : all;
}).replace(/</g, '\ue000');
const encode = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/\ue000/g, '&lt;').replace(/\ue001/g, '&gt;');
const encodeAttr = (s) => encode(s).replace(/"/g, '&quot;');
const norm = (s) => s.replace(/[\s\u00a0]+/g, ' ').trim();
const hasWords = (s) => /[A-Za-z\u00c0-\u024f]/.test(s);
const escRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

const MONTHS = {
  January: 'Ionawr', February: 'Chwefror', March: 'Mawrth', April: 'Ebrill', May: 'Mai', June: 'Mehefin', July: 'Gorffennaf',
  August: 'Awst', September: 'Medi', October: 'Hydref', November: 'Tachwedd', December: 'Rhagfyr',
  Jan: 'Ion', Feb: 'Chwef', Mar: 'Maw', Apr: 'Ebr', Jun: 'Meh', Jul: 'Gorff', Aug: 'Awst', Sep: 'Medi', Sept: 'Medi', Oct: 'Hyd', Nov: 'Tach', Dec: 'Rhag',
};
const DATE_RE = new RegExp(`\\b(\\d{1,2}) (${Object.keys(MONTHS).sort((a, b) => b.length - a.length).join('|')})\\b(?=[ ,.]|$)`, 'g');
/** "22 December 2026" -> "22 Rhagfyr 2026": dates the page formats itself. */
const YEAR_RE = new RegExp(`^(${Object.keys(MONTHS).filter((m) => m.length > 4 || m === 'May' || m === 'June' || m === 'July').join('|')}) (20\\d\\d)$`);
const dates = (s) => s.replace(DATE_RE, (_, d, m) => `${d} ${MONTHS[m]}`).replace(YEAR_RE, (_, m, y) => `${MONTHS[m]} ${y}`);

// ---- reading HTML ------------------------------------------------------------

const TOKEN = /<!--[\s\S]*?-->|<![^>]*>|<\/?[a-zA-Z][a-zA-Z0-9:-]*(?:"[^"]*"|'[^']*'|[^'">])*>|[^<]+|</g;

function tokens(html, own) {
  const out = [];
  TOKEN.lastIndex = 0;
  let m;
  while ((m = TOKEN.exec(html))) {
    const raw = m[0];
    if (raw[0] !== '<' || raw === '<') { out.push({ t: 'text', raw }); continue; }
    if (raw[1] === '!') { out.push({ t: 'skip', raw }); continue; }
    const name = /^<\/?([a-zA-Z][a-zA-Z0-9:-]*)/.exec(raw)[1].toLowerCase();
    if (raw[1] === '/') { out.push({ t: 'close', name, raw }); continue; }
    const selfClosed = /\/>$/.test(raw) || VOID.has(name);
    const noTr = /\sdata-no-tr(?=[\s=>/])/.test(raw) || (own && own.test(raw));
    if (!selfClosed && (RAW.has(name) || noTr)) {
      // Whole element, to its own closing tag (counting ones nested inside it).
      const re = new RegExp(`<(/?)${name}(?=[\\s>/])(?:"[^"]*"|'[^']*'|[^'">])*>`, 'gi');
      re.lastIndex = TOKEN.lastIndex;
      let depth = 1; let e; let end = html.length;
      while ((e = re.exec(html))) {
        if (e[1]) depth -= 1; else if (!/\/>$/.test(e[0]) && name !== 'script' && name !== 'style' && name !== 'textarea') depth += 1;
        if (!depth) { end = re.lastIndex; break; }
      }
      out.push({ t: 'atom', name, raw: html.slice(m.index, end), open: raw, own: noTr, inline: name === 'svg' || (noTr && INLINE.has(name)) || name === 'code' });
      TOKEN.lastIndex = end;
      continue;
    }
    out.push({ t: selfClosed ? 'void' : 'open', name, raw });
  }
  return out;
}

const isInline = (k) => k.t === 'text' || (k.t === 'atom' ? k.inline : (k.t !== 'skip' && INLINE.has(k.name)));

/** Pair up the tags of an inline run; an unmatched tag splits it. */
function tree(run) {
  const root = { kids: [] };
  const stack = [root];
  for (const k of run) {
    const top = stack[stack.length - 1];
    if (k.t === 'open') { const n = { open: k, kids: [], close: null }; top.kids.push(n); stack.push(n); }
    else if (k.t === 'close') {
      let i = stack.length - 1;
      while (i > 0 && stack[i].open.name !== k.name) i -= 1;
      if (i > 0) { stack[i].close = k; stack.length = i; } else top.kids.push({ leaf: k, stray: true });
    } else top.kids.push({ leaf: k });
  }
  return root;
}
const rawOf = (n) => (n.leaf ? n.leaf.raw : n.open.raw + n.kids.map(rawOf).join('') + (n.close ? n.close.raw : ''));
const textOf = (n) => (n.leaf ? (n.leaf.t === 'text' ? decode(n.leaf.raw) : '') : n.kids.map(textOf).join(''));
const broken = (n) => (n.leaf ? !!n.stray : !n.close || n.kids.some(broken));

/** One sentence as its key: text, with the markup inside it numbered. */
function keyOf(kids) {
  const tags = [];
  const walk = (n) => {
    if (n.leaf) {
      if (n.leaf.t === 'text') return decode(n.leaf.raw).replace(/[<>]/g, '');
      if (n.leaf.name === 'br' || n.leaf.name === 'wbr') return n.leaf.name === 'br' ? '<br>' : '';
      tags.push({ open: n.leaf.raw, close: '' });
      return `<${tags.length}/>`;
    }
    const i = tags.push({ open: n.open.raw, close: n.close.raw });
    const inner = n.kids.map(walk).join('');
    if (!norm(inner)) { tags[i - 1] = { open: rawOf(n), close: '' }; return `<${i}/>`; }
    return `<${i}>${inner}</${i}>`;
  };
  return { key: norm(kids.map(walk).join('')), tags };
}

/**
 * Walk a page. seg(key, tags, raw) is asked for each sentence and returns its
 * new HTML or null; tag(raw, name) may rewrite an opening tag; atom(token) a
 * whole script or drawing.
 */
function walkHtml(html, { seg, tag = (r) => r, atom = (k) => k.raw, own = null }) {
  const out = [];
  const fixTags = (raw) => raw.replace(/<[a-zA-Z][a-zA-Z0-9:-]*(?:"[^"]*"|'[^']*'|[^'">])*>/g, (r) => tag(r, /^<([a-zA-Z][a-zA-Z0-9:-]*)/.exec(r)[1].toLowerCase()));
  // What is typed in a box is the visitor's; its hint and its label are ours.
  const whole = (k) => ((k.name === 'textarea' || k.name === 'svg') && !k.own ? fixTags(k.open) + k.raw.slice(k.open.length) : atom(k));
  const emit = (n) => {
    if (n.leaf) return n.leaf.t === 'atom' ? whole(n.leaf) : (n.leaf.t === 'void' || n.leaf.t === 'open') ? fixTags(n.leaf.raw) : n.leaf.raw;
    return fixTags(n.open.raw) + group(n.kids) + (n.close ? n.close.raw : '');
  };
  const group = (kids) => {
    if (!kids.some((k) => hasWords(textOf(k)))) return kids.map(emit).join('');
    // Words between the tags: the lot is one sentence. Otherwise each tag is its own.
    const own = kids.some((k) => k.leaf && k.leaf.t === 'text' && hasWords(decode(k.leaf.raw)));
    if (!own || kids.some(broken)) {
      return kids.map((k) => (k.leaf && k.leaf.t === 'text' && hasWords(k.leaf.raw) ? one([k]) : emit(k))).join('');
    }
    // Leave the empty tags and spaces at each end where they are.
    let a = 0; let b = kids.length;
    const idle = (k) => !hasWords(textOf(k)) && (k.leaf ? k.leaf.t !== 'text' || !norm(decode(k.leaf.raw)) : true);
    while (a < b && idle(kids[a])) a += 1;
    while (b > a && idle(kids[b - 1])) b -= 1;
    return kids.slice(0, a).map(emit).join('') + one(kids.slice(a, b)) + kids.slice(b).map(emit).join('');
  };
  const one = (kids) => {
    const raw = kids.map(rawOf).join('');
    const { key, tags } = keyOf(kids);
    const lead = /^[\s]*/.exec(raw)[0];
    const tail = raw.length > lead.length ? /[\s]*$/.exec(raw)[0] : '';
    const got = seg(key, tags.map((t) => ({ open: fixTags(t.open), close: t.close })), raw);
    if (got !== null && got !== undefined) return lead + got + tail;
    // Not known as a whole: each piece on its own, so nothing is worse than before.
    if (kids.length > 1) return kids.map((k) => (k.leaf ? (k.leaf.t === 'text' && hasWords(k.leaf.raw) ? one([k]) : emit(k)) : emit(k))).join('');
    return raw;
  };
  let run = [];
  const flush = () => { if (run.length) { out.push(group(tree(run).kids)); run = []; } };
  for (const k of tokens(html, own)) {
    if (isInline(k)) { run.push(k); continue; }
    flush();
    out.push(k.t === 'open' || k.t === 'void' ? fixTags(k.raw) : k.t === 'atom' ? whole(k) : k.raw);
  }
  flush();
  return out.join('');
}

const attr = (raw, name) => {
  const m = new RegExp(`\\s${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)')`, 'i').exec(raw);
  return m ? (m[1] !== undefined ? m[1] : m[2]) : null;
};
const setAttr = (raw, name, value) => raw.replace(new RegExp(`(\\s${name}\\s*=\\s*)(?:"[^"]*"|'[^']*')`, 'i'), (_, p) => `${p}"${value}"`);

/** Which attributes of this tag are words a visitor reads or hears. */
function wordAttrs(raw, name) {
  if (name === 'meta') {
    const k = attr(raw, 'name') || attr(raw, 'property') || '';
    return META.test(k) ? ['content'] : [];
  }
  const list = ATTRS.filter((a) => attr(raw, a) !== null);
  if (name === 'input' && /^(submit|button|reset)$/i.test(attr(raw, 'type') || '') && attr(raw, 'value')) list.push('value');
  return list;
}

// ---- the dictionary ------------------------------------------------------------

function dictionary(map) {
  const exact = new Map();
  const patterns = [];
  for (const [k, v] of Object.entries(map)) {
    if (typeof v !== 'string' || !v) continue;
    const nk = norm(k);
    if (!/\{\d+\}/.test(nk)) { exact.set(nk, v); continue; }
    if (!hasWords(nk.replace(/\{\d+\}|<\/?\d+\/?>/g, ''))) continue;
    const order = []; const ends = [];
    const src = nk.split(/(\{\d+\})/).map((p) => {
      const m = /^\{(\d+)\}$/.exec(p);
      if (!m) return escRe(p);
      const at = order.indexOf(m[1]);
      if (at >= 0) return `\\${at + 1}`;
      order.push(m[1]);
      // "{1} item{2}": the second is only ever an English plural ending.
      if (new RegExp(`[a-z]\\{${m[1]}\\}`).test(nk)) { ends.push(order.length); return '(s|es|)'; }
      return '([^<>]*?)';
    }).join('');
    patterns.push({ re: new RegExp(`^${src}$`), to: v, order, ends, dotted: / [·|] /.test(nk), weight: nk.replace(/\{\d+\}/g, '').length });
  }
  patterns.sort((a, b) => b.weight - a.weight); // the most particular first
  const cache = new Map();
  /**
   * Could these be values the page filled in? "{1} item{2}" is a count, and a
   * pattern of a word or two ("Order {1}") takes a number, a name or words it
   * knows, or it would catch "Order here, skip the queue".
   */
  const fits = (p, m) => p.order.every((_, i) => {
    const v = m[i + 1];
    if (p.ends.includes(i + 1)) return true;
    if (p.ends.length && p.weight < 24) return /^[\d.,]+$/.test(v);
    return p.weight >= 12 || !v || /^[\d£€A-Z\u00c0-\u00de]/.test(v) || exact.has(norm(v));
  });
  // A value may itself be words: "£780 for {the first 12 months}".
  const value = (s) => {
    const n = norm(s); const e = exact.get(n);
    if (e !== undefined) return e;
    if (n.length < 80) for (const p of patterns) {
      const m = p.weight > 5 && p.order.length === 1 && p.re.exec(n);
      if (m && fits(p, m)) return p.to.replace(/\{\d+\}/g, () => m[1]);
    }
    return dates(s);
  };
  /** The Welsh for a key, or null. */
  function lookup(key) {
    const hit = exact.get(key);
    if (hit !== undefined) return hit;
    if (key.length > 1500) return null;
    if (cache.has(key)) return cache.get(key);
    let out = null;
    const fill = (list) => {
      for (const p of list) {
        const m = p.re.exec(key);
        if (m && fits(p, m)) return p.to.replace(/\{(\d+)\}/g, (_, n) => { const i = p.order.indexOf(n); return i < 0 ? '' : value(m[i + 1]); });
      }
      return null;
    };
    const parts = /<\d/.test(key) ? [key] : key.split(/( [·|] )/);
    if (parts.length > 1) {
      // "Trial · due 3 March": a list on one line, unless the line is known as a whole.
      out = fill(patterns.filter((p) => p.dotted));
      if (out === null) {
        const done = parts.map((p, i) => (i % 2 ? p : lookup(p)));
        if (done.some((d, i) => i % 2 === 0 && d !== null)) out = done.map((d, i) => (d === null ? dates(parts[i]) : d)).join('');
      }
    }
    if (out === null) out = fill(patterns);
    if (out === null && !/<\d/.test(key)) {
      // "Mobile app — Android and iPhone, built once": a choice and what it means.
      const two = key.split(' — ');
      if (two.length === 2 && two.every((t) => exact.has(t) || !hasWords(t))) out = two.map((t) => exact.get(t) || t).join(' — ');
      else if (two.length > 2 && exact.has(two[0]) && exact.has(two.slice(1).join(' — '))) out = `${exact.get(two[0])} — ${exact.get(two.slice(1).join(' — '))}`;
    }
    if (out === null) {
      // "Offline." or "/ Dojo" or "Home ·": the words are known, the mark beside them is the page's.
      const m = /^((?:[·/|—] |\d+\. |[“"])?)(.*?)((?: [·/|]|[.:”"])?)$/.exec(key);
      if (m[1] && exact.has(m[2] + m[3])) out = m[1] + exact.get(m[2] + m[3]);
      else if ((m[1] || m[3]) && exact.has(m[2])) out = m[1] + exact.get(m[2]) + m[3];
    }
    if (out === null) { const d = dates(key); if (d !== key) out = d; }
    if (cache.size > 8000) cache.clear();
    cache.set(key, out);
    return out;
  }
  return { lookup, size: exact.size + patterns.length };
}

/** Put a Welsh sentence back into its markup. */
function build(welsh, tags) {
  return welsh.split(/(<\/?\d+\/?>|<br>)/).map((p) => {
    if (p === '<br>') return p;
    const m = /^<(\/?)(\d+)(\/?)>$/.exec(p);
    if (!m) return encode(p);
    const t = tags[Number(m[2]) - 1];
    if (!t) return '';
    return m[1] ? t.close : t.open;
  }).join('');
}

// ---- Vesopa's other sites that read in Welsh too ----------------------------

const GO = /^\/(|(get-started|signup|support|legal|privacy|terms|cookies|refund|payments-security|acceptable-use|complaints|international|company|blog|blog\/vesopa-go|whats-new|link)\/?)$/;
const SISTERS = {
  'https://vesopaepos.com': (p) => !/\.[a-z0-9]{2,11}$|^\/(admin|api|blog\/)/i.test(p),
  'https://vesopasoftware.com': (p) => !/\.[a-z0-9]{2,11}$|^\/api/i.test(p),
  'https://go.vesopa.com': (p) => GO.test(p),
  'https://passport.vesopa.com': (p) => /^\/(flow\/)?$/.test(p),
};
/** https://go.vesopa.com/support -> https://go.vesopa.com/cy/support */
function sister(href) {
  const m = /^(https:\/\/[a-z.]+)(\/[^?#]*)?(.*)$/.exec(href);
  if (!m || !SISTERS[m[1]] || /^\/cy(\/|$)/.test(m[2] || '')) return href;
  return SISTERS[m[1]](m[2] || '/') ? `${m[1]}/cy${m[2] || '/'}${m[3]}` : href;
}

// ---- a site ------------------------------------------------------------------------

/**
 * @param dict      path(s) of the cy.json files for the pages
 * @param live      path of the one for words the page's own scripts write
 * @param isPublic  (path) => true for a page with its own /cy/ address
 * @param isNever   (path) => true for what is never translated (admin, APIs, files)
 * @param places    [[/regex/, (link) => html]] where English | Cymraeg goes; the first that matches, each group once
 * @param nonce     (req) => the page's Content-Security-Policy nonce, where a site has one (auth.vesopa.com)
 * @param cookie    false for a site of plain files (go.vesopa.com): nothing remembers a choice
 * @param own       class names whose words are a person's own (messages, posts): left alone
 * @param origin    (req) => 'https://…'
 */
function createWelsh({ cookie = true, nonce = () => '', dict, live, isPublic, isNever, places, origin, own = [], css = '', localeEn = 'en-GB' }) {
  const read = (f) => JSON.parse(fs.readFileSync(f, 'utf8'));
  const liveMap = live ? read(live) : {};
  const words = dictionary(Object.assign({}, liveMap, ...[].concat(dict).map(read)));
  const client = `window.VESOPA_CY=${JSON.stringify(liveMap)};window.VESOPA_CY_SKIP=${JSON.stringify(own.map((c) => `.${c}`).join(','))};\n`
    + fs.readFileSync(path.join(__dirname, 'welsh-client.js'), 'utf8');
  const ownRe = own.length ? new RegExp(`\\sclass="(?:[^"]*\\s)?(?:${own.map(escRe).join('|')})(?:\\s[^"]*)?"`) : null;
  const clientHash = crypto.createHash('sha256').update(client).digest('hex').slice(0, 10);
  const clientUrl = `/welsh.js?v=${clientHash}`;
  // WELSH_MISSES=<file> on a developer's machine: every sentence still without Welsh, once.
  const missFile = process.env.WELSH_MISSES; const misses = new Set();

  const tr = (s) => { const w = words.lookup(norm(s)); return w === null ? s : w; };
  const miss = (key, where) => {
    if (!missFile || misses.has(key) || !hasWords(key.replace(/<\/?\d+\/?>/g, ''))) return;
    misses.add(key); fs.appendFileSync(missFile, `${JSON.stringify({ key, where })}\n`);
  };

  const localPath = (href) => (/^\/(?!\/)/.test(href) ? href.split(/[?#]/)[0] : null);
  /** /pricing?x=1 -> /cy/pricing?x=1, for pages that have a Welsh address. */
  /** To Vesopa's own sign-in: ask it to speak Welsh too. */
  const signIn = (href) => (/^https:\/\/auth\.vesopa\.com\/(oauth\/)?authorize\?/.test(href) && !/[?&]ui_locales=/.test(href) ? `${href}&ui_locales=cy` : href);
  const cyHref = (href) => {
    const p = localPath(decode(href));
    if (!p || /^\/cy(\/|$)/.test(p) || isNever(p) || !isPublic(p)) return href;
    return p === '/' ? `/cy/${href.slice(1)}` : `/cy${href}`;
  };

  function translate(html, where = '/') {
    return walkHtml(html, {
      own: ownRe,
      seg(key, tags) {
        const w = words.lookup(key);
        if (w === null) { miss(key, where); return null; }
        return build(w, tags);
      },
      tag(raw, name) {
        for (const a of wordAttrs(raw, name)) {
          const v = attr(raw, a);
          const key = norm(decode(v));
          if (!hasWords(key)) continue;
          const w = words.lookup(key);
          if (w === null) miss(key, `${where} @${a}`); else raw = setAttr(raw, a, encodeAttr(w));
        }
        if (name === 'a' && !/\sdata-lang-switch/.test(raw)) {
          const h = attr(raw, 'href');
          if (h) { const c = sister(cyHref(h)); if (c !== h) raw = setAttr(raw, 'href', c); }
        }
        // Words a headline types out one after another: data-words='["…","…"]'.
        const list = attr(raw, 'data-words');
        if (list) {
          try { raw = setAttr(raw, 'data-words', encodeAttr(JSON.stringify(JSON.parse(decode(list)).map(tr)))); } catch (e) { /* not a list */ }
        }
        // "assets/x.webp" is beside the English page, not under /cy/.
        for (const a of ['src', 'href', 'poster', 'data-src']) {
          const v = attr(raw, a);
          if (v && /^[a-z0-9_.-]+(\/|\.[a-z0-9]+$)/i.test(v) && !/^[a-z][a-z0-9+.-]*:/i.test(v)) raw = setAttr(raw, a, where.replace(/[^/]*$/, '') + v);
        }
        if (name === 'html') raw = attr(raw, 'lang') === null ? raw.replace(/^<html/i, '<html lang="cy"') : setAttr(raw, 'lang', 'cy');
        return raw;
      },
      atom(k) {
        // Questions and answers for search engines: the same words as the page.
        if (k.name === 'script' && /application\/ld\+json/.test(k.open) && /FAQPage/.test(k.raw)) {
          try {
            const body = k.raw.slice(k.open.length, k.raw.lastIndexOf('</'));
            const swap = (v) => (typeof v === 'string' ? tr(v) : Array.isArray(v) ? v.map(swap)
              : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([n, x]) => [n, n[0] === '@' || n === 'url' ? x : swap(x)])) : v);
            return `${k.open}${JSON.stringify(swap(JSON.parse(body))).replace(/</g, '\\u003c')}</script>`;
          } catch (e) { return k.raw; }
        }
        return k.raw;
      },
    });
  }

  /** What every page gets, in either language: the other language's address and the switch. */
  function decorate(html, { lang, path: p, query = '', base, nonce: key = '', posted = false }) {
    if (!/<\/head>/i.test(html)) return html;
    const pub = isPublic(p);
    const enUrl = p; const cyUrl = p === '/' ? '/cy/' : `/cy${p}`;
    if (pub) {
      if (lang === 'cy') {
        html = html
          .replace(/(<link rel="canonical" href=")([^"]*)(")/i, `$1${base}${cyUrl}$3`)
          .replace(/(<meta property="og:url" content=")([^"]*)(")/i, `$1${base}${cyUrl}$3`)
          .replace(/(<meta property="og:locale" content=")([^"]*)(")/i, '$1cy_GB$3');
      }
      const alt = `<link rel="alternate" hreflang="${localeEn}" href="${base}${enUrl}">\n<link rel="alternate" hreflang="cy" href="${base}${cyUrl}">\n<link rel="alternate" hreflang="x-default" href="${base}${enUrl}">\n`;
      html = html.replace(/<\/head>/i, () => `${alt}</head>`);
    }
    const other = lang === 'cy' ? 'en' : 'cy';
    const q = new URLSearchParams(query); q.delete('lang');
    // The Welsh address says its own language; English has to undo the remembered choice.
    if (cookie && !(pub && other === 'cy')) q.set('lang', other);
    const href = encodeAttr(`${pub && other === 'cy' ? cyUrl : p}${String(q) ? `?${q}` : ''}`);
    const link = (cls = '', before = '') => (other === 'cy'
      ? `<a class="lang-switch ${cls}" data-lang-switch data-no-tr data-no-router lang="cy" hreflang="cy" href="${href}" title="Darllen yn Gymraeg" aria-label="Cymraeg">${before}<span class="ls-full">Cymraeg</span><span class="ls-short" aria-hidden="true">CY</span></a>`
      : `<a class="lang-switch ${cls}" data-lang-switch data-no-tr data-no-router lang="en" hreflang="en" rel="nofollow" href="${href}" title="Read in English" aria-label="English">${before}<span class="ls-full">English</span><span class="ls-short" aria-hidden="true">EN</span></a>`);
    html = html.replace(/<\/head>/i, () => `<style${key ? ` nonce="${encodeAttr(key)}"` : ''}>.lang-switch .ls-short{display:none}${css}</style>\n</head>`);
    // The answer to a form has no address of its own to go to in the other language.
    if (posted) return html;
    for (const [re, put] of places) html = html.replace(re, (...m) => put(link, m));
    return html;
  }

  /** The finished page, whichever language it is read in. */
  function finish(html, req) {
    const lang = req.lang || 'en';
    const info = { lang, path: req.welshPath || req.path, query: (req.url.split('?')[1] || ''), base: origin(req), nonce: nonce(req), posted: !/^(GET|HEAD)$/.test(req.method || 'GET') };
    if (lang === 'cy') {
      html = translate(html, info.path);
      html = html.replace(/<head([^>]*)>/i, (m) => `${m}\n<script src="${clientUrl}"></script>`);
    }
    return decorate(html, info);
  }

  const cookieOf = (req) => { const m = /(?:^|;\s*)vesopa_lang=(en|cy)(?:;|$)/.exec(req.headers.cookie || ''); return m ? m[1] : ''; };
  const remember = (req, res, lang) => res.append('Set-Cookie', `${COOKIE}=${lang}; Path=/; Max-Age=31536000; SameSite=Lax${req.secure ? '; Secure' : ''}`);

  function middleware(req, res, next) {
    const [rawPath, query = ''] = req.url.split('?');
    if (rawPath === '/welsh.js') {
      res.set('Cache-Control', query === `v=${clientHash}` ? 'public, max-age=31536000, immutable' : 'no-cache');
      return res.type('application/javascript').send(client);
    }
    const reading = req.method === 'GET' || req.method === 'HEAD';
    const m = /^\/cy(\/.*)?$/.exec(rawPath);
    // No "//host" may come out of a /cy// address: that would send a visitor to another site.
    const bare = m ? (m[1] || '/').replace(/^[/\\]+/, '/') : rawPath;
    const go = (to) => { res.set('Cache-Control', 'no-store'); res.vary('Cookie'); return res.redirect(302, to); };
    if (!m && isNever(bare)) return next();

    const params = new URLSearchParams(query);
    const asked = params.get('lang');
    if (reading && (asked === 'en' || asked === 'cy')) {
      params.delete('lang');
      const rest = params.toString() ? `?${params}` : '';
      remember(req, res, asked);
      return go((asked === 'cy' && isPublic(bare) ? (bare === '/' ? '/cy/' : `/cy${bare}`) : bare) + rest);
    }
    const qs = query ? `?${query}` : '';
    const kept = cookieOf(req);
    if (m) {
      if (rawPath === '/cy') return go(`/cy/${qs}`);
      // A picture or script asked for beside a Welsh page is the same file.
      if (isNever(bare) && /\.[a-z0-9]{2,11}$/i.test(bare)) { req.url = bare + qs; return next(); }
      if (isNever(bare) || (!isPublic(bare) && reading)) { if (!isNever(bare)) remember(req, res, 'cy'); return go(bare + qs); }
      if (kept !== 'cy' && reading) remember(req, res, 'cy');
      req.lang = 'cy';
      req.url = bare + qs;
    } else {
      // An application that knows the person's language says so (OpenID Connect's ui_locales).
      const told = reading && !kept ? /^(cy|en)\b/i.exec(params.get('ui_locales') || '') : null;
      if (told) remember(req, res, told[1].toLowerCase());
      req.lang = kept === 'cy' || (told && told[1].toLowerCase() === 'cy') ? 'cy' : 'en';
      if (req.lang === 'cy' && reading && isPublic(bare)) return go((bare === '/' ? '/cy/' : `/cy${bare}`) + qs);
    }
    req.welshPath = bare;
    res.locals.lang = req.lang;
    res.vary('Cookie');

    const send = res.send.bind(res);
    res.send = (body) => {
      const type = String(res.get('Content-Type') || '');
      if (typeof body === 'string' && (type.includes('text/html') || (!type && /^\s*<(!doctype|html)/i.test(body)))) {
        res.send = send;
        try { body = finish(body, req); } catch (e) { console.error('[welsh]', bare, e.message); }
      }
      return send(body);
    };
    if (req.lang === 'cy') {
      const redirect = res.redirect.bind(res);
      res.redirect = (a, b) => (typeof a === 'number' ? redirect(a, signIn(cyHref(String(b)))) : redirect(signIn(cyHref(String(a)))));
    }
    return next();
  }

  /** Static .html pages (vesopasoftware.com), read once and kept until the file changes. */
  function staticHtml(dir) {
    const files = new Map();
    return (req, res, next) => {
      if ((req.method !== 'GET' && req.method !== 'HEAD') || !isPublic(req.path)) return next();
      const name = req.path === '/' ? 'index' : req.path.replace(/^\/|\/$/g, '');
      if (!/^[a-z0-9/-]+$/i.test(name)) return next();
      const file = path.join(dir, `${name}.html`);
      fs.stat(file, (err, st) => {
        if (err) return next();
        const hit = files.get(file);
        const give = (html) => { res.set('Cache-Control', 'public, max-age=0'); res.type('html').send(html); };
        if (hit && hit.at === st.mtimeMs) return give(hit.html);
        return fs.readFile(file, 'utf8', (e2, html) => {
          if (e2) return next(e2);
          files.set(file, { at: st.mtimeMs, html });
          return give(html);
        });
      });
    };
  }

  return { middleware, staticHtml, translate, decorate, tr, clientUrl, client, size: words.size };
}

module.exports = { createWelsh, walkHtml, wordAttrs, attr, decode, encode, norm, hasWords, dictionary, build, dates };
