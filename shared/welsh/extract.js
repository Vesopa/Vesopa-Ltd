'use strict';
/*
 * Lists every English sentence of a site's pages, as welsh.js will ask for it.
 *   node extract.js <site folder> --pages <file|dir>… --scripts <file|dir>…
 * Prints JSON: { pages: {key: file}, scripts: {string: file} }.
 */
const fs = require('fs');
const path = require('path');
const { walkHtml, wordAttrs, attr, decode, norm, hasWords } = require('./welsh');

const args = process.argv.slice(2);
const root = args.shift();
const mode = { pages: [], scripts: [], skip: [] };
let cur = null;
for (const a of args) { if (a.startsWith('--')) cur = mode[a.slice(2)]; else cur.push(a); }
const files = (list, ext) => {
  const out = [];
  const add = (p) => {
    const full = path.join(root, p);
    if (mode.skip.some((s) => p.replace(/\\/g, '/').startsWith(s))) return;
    if (fs.statSync(full).isDirectory()) fs.readdirSync(full).forEach((f) => add(path.join(p, f)));
    else if (ext.test(p)) out.push(p.replace(/\\/g, '/'));
  };
  list.forEach(add);
  return out;
};
const wordy = (s) => hasWords(s.replace(/\{\d+\}|<\/?\d+\/?>|<br>/g, ''));

/** String literals of some JavaScript that read like words for a person. */
function strings(js, all) {
  const out = [];
  const src = js.replace(/\/\*[\s\S]*?\*\//g, ' ').replace(/(^|[^:"'`\\])\/\/[^\n]*/g, '$1');
  const re = /'((?:\\.|[^'\\\n])*)'|"((?:\\.|[^"\\\n])*)"|`((?:\\.|[^`\\])*)`/g;
  let m;
  while ((m = re.exec(src))) {
    let s = m[1] !== undefined ? m[1] : m[2] !== undefined ? m[2] : m[3];
    s = s.replace(/\\n/g, ' ').replace(/\\u([0-9a-f]{4})/gi, (_, h) => String.fromCharCode(parseInt(h, 16))).replace(/\\(.)/g, '$1');
    if (m[3] !== undefined) {
      if (/<[a-z]/i.test(s)) { out.push(...fromHtml(s.replace(/\$\{((?:[^{}]|\{[^{}]*\})*)\}/g, (_, x) => { out.push(...strings(x)); return '\ue002'; }))); continue; }
      s = s.replace(/\$\{((?:[^{}]|\{[^{}]*\})*)\}/g, (_, x) => { out.push(...strings(x)); return '\ue002'; });
    } else if (/<[a-z][^>]*>/i.test(s)) { out.push(...fromHtml(s)); continue; }
    s = number(norm(s));
    if (!wordy(s)) continue;
    const plain = s.replace(/\{\d+\}/g, '').trim();
    if (!all) {
      if (/^[\w./:#?=&%@,;+*\-[\](){}|\\^$!~<>"'`]*$/.test(plain) && !/^[A-Z][a-z]+[.!?…:]?$/.test(plain)) continue; // codes, paths, class names
      if (/^(SELECT|INSERT|UPDATE|DELETE|CREATE|ALTER|WITH|SHOW|use strict|FROM|WHERE|AND |ORDER|LEFT JOIN|INNER JOIN)\b/.test(plain)) continue;
      if (/^[a-z0-9_-]+( [a-z0-9_-]+)*$/.test(plain) && !/ (is|the|a|to|not|your|of|was|and|on|in|for|by|per) /.test(` ${plain} `)) continue; // class lists
      if (/^[.#[]|[{}]\s*$|=>|::|\bpx\b|rgba?\(|translate|^M[\d.]/.test(plain)) continue;
    }
    out.push(s);
  }
  return out;
}
const number = (s) => { let n = 0; return s.replace(/\ue002/g, () => `{${++n}}`); };

function fromHtml(html) {
  const out = [];
  walkHtml(html, {
    seg(key) { const k = number(key); if (wordy(k)) out.push(k); return ''; },
    tag(raw, name) {
      for (const a of wordAttrs(raw, name)) { const k = number(norm(decode(attr(raw, a)))); if (wordy(k)) out.push(k); }
      return raw;
    },
  });
  return out;
}

const pages = {}; const scripts = {};
const put = (to, k, f) => { if (!to[k]) to[k] = []; if (!to[k].includes(f)) to[k].push(f); };
for (const f of files(mode.pages, /\.(ejs|html)$/)) {
  let src = fs.readFileSync(path.join(root, f), 'utf8');
  src = src.replace(/<%#[\s\S]*?%>/g, ''); // comments are skipped by the reader itself
  // Strings a template chooses between ("Paid" : "Not paid").
  src = src.replace(/<%([-=]?)([\s\S]*?)[-_]?%>/g, (_, kind, code) => {
    for (const s of strings(code)) put(pages, s, f);
    return kind ? '\ue002' : '<x-cut>';
  });
  // Values inside a tag must not end it early.
  for (const k of fromHtml(src)) put(pages, k, f);
  for (const m of src.matchAll(/<script(?![^>]*(?:src=|ld\+json))[^>]*>([\s\S]*?)<\/script>/g)) for (const s of strings(m[1])) put(scripts, s, f);
}
for (const f of files(mode.scripts, /\.(js|cjs|mjs|json)$/)) for (const s of strings(fs.readFileSync(path.join(root, f), 'utf8'))) put(scripts, s, f);
process.stdout.write(JSON.stringify({ pages, scripts }, null, 1));
