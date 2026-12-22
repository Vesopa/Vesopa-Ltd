'use strict';
/*
 * go.vesopa.com and passport.vesopa.com in Welsh: /cy/ and the pages under it on
 * each, made from the English pages in vesopa_go/web/site and web/passport and
 * the Welsh in vesopa_go/web/cy.
 *
 *   node vesopa_go/tool/build_welsh_site.js           # write them
 *   node vesopa_go/tool/build_welsh_site.js --check   # fail if they are out of date
 *
 * The sites are plain files, so this runs before each upload (go-site.yml runs
 * it too). Edit the English page, or the Welsh in web/cy/*.json, then run it;
 * never edit a cy/ folder by hand. It also puts Cymraeg, and the links search
 * engines follow between the two languages, into the English pages, between
 * the marks <!--cy--> and <!--/cy-->, and lists both in sitemap.xml.
 */
const fs = require('fs');
const path = require('path');
const { createWelsh } = require('../../shared/welsh/welsh');

const WORDS = path.join(__dirname, '..', 'web', 'cy');
const CHECK = process.argv.includes('--check');
// Left in English: /install (its version labels are stamped on the server),
// /bd (venues in Bangladesh), the screens a TV opens, and the previews.
const SKIP = /^(cy|install|bd|preview|app|img|js|css|media)(\/|$)/;

let stale = 0; let total = 0;
for (const [SITE, BASE] of [[path.join(__dirname, '..', 'web', 'site'), 'https://go.vesopa.com'], [path.join(__dirname, '..', 'web', 'passport'), 'https://passport.vesopa.com']]) {
const pages = [];
(function find(dir, at) {
  for (const f of fs.readdirSync(dir, { withFileTypes: true })) {
    if (f.isDirectory()) { if (!SKIP.test(at + f.name)) find(path.join(dir, f.name), `${at}${f.name}/`); }
    else if (f.name === 'index.html') pages.push(`/${at}`);
  }
})(SITE, '');
const listed = new Set(pages.map((p) => p.replace(/\/$/, '') || '/'));

const welsh = createWelsh({
  cookie: false,
  dict: path.join(WORDS, 'cy.json'),
  live: path.join(WORDS, 'cy-live.json'),
  isPublic: (p) => listed.has(p.replace(/\/$/, '') || '/'),
  isNever: (p) => /\.[a-z0-9]{2,11}$/i.test(p),
  origin: () => BASE,
  // The header was already full: the switch is CY / EN there, and the gaps close
  // up a little to make its room, so nothing moves to a second row.
  css: 'header.top .lang-switch{color:var(--text,#f2efe6);font-weight:700;font-size:14px;text-decoration:none;white-space:nowrap;padding:8px 2px}header.top .lang-switch:hover{color:var(--lime,#a5c715)}'
    + 'header.top .lang-switch .ls-full{display:none}header.top .lang-switch .ls-short{display:inline}'
    + '@media(min-width:1000px){header.top .wrap{gap:10px}header.top nav.links{gap:17px}html[lang=cy] header.top .wrap{gap:9px}html[lang=cy] header.top nav.links{gap:13px;font-size:14px}html[lang=cy] header.top .get-app{display:none}}'
    + '@media(min-width:1000px) and (max-width:1160px){header.top nav.links{gap:12px;font-size:14px}html[lang=cy] header.top nav.links{gap:10px;font-size:13px}}'
    + '@media(max-width:760px){header.top .lang-switch{margin-left:auto}header.top .lang-switch~.btn,header.top .lang-switch~.sound-btn,header.top .lang-switch~.acc-wrap{margin-left:0}}'
    + '@media(max-width:380px){header.top .wrap{gap:5px}header.top .lang-switch{font-size:13px;padding:8px 0}header.top .btn.small{padding-left:9px;padding-right:9px;font-size:13px}}',
  places: [[/(<header class="top"[\s\S]*?<\/nav>)/, (link, [all]) => `${all}\n    <!--cy-->${link()}<!--/cy-->`]],
});

const write = (file, text) => {
  const old = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;
  if (old === text) return;
  stale += 1;
  if (CHECK) { console.log(`out of date: ${path.relative(SITE, file)}`); return; }
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
};
const marked = (html) => html.replace(/\n?[ \t]*<!--cy-->[\s\S]*?<!--\/cy-->/g, '');
// decorate() writes its head lines last thing before </head>: mark them too.
const markHead = (html) => html.replace(/<link rel="alternate" hreflang="en-GB"[\s\S]*?<\/style>\n(?=<\/head>)/, (s) => `<!--cy-->${s.trimEnd()}<!--/cy-->\n`);

// One file of words for both; passport_site.py sends go's copy.
if (BASE === 'https://go.vesopa.com') write(path.join(SITE, 'js', 'welsh.js'), welsh.client);
for (const p of pages) {
  const file = path.join(SITE, p, 'index.html');
  const english = marked(fs.readFileSync(file, 'utf8')).replace(/\r\n/g, '\n');
  let cy = welsh.translate(english, p);
  cy = cy.replace(/<head([^>]*)>/i, (m) => `${m}\n<script src="/js${welsh.clientUrl}"></script>`);
  write(path.join(SITE, 'cy', p, 'index.html'), welsh.decorate(cy, { lang: 'cy', path: p, base: BASE }).replace(/<!--\/?cy-->/g, ''));
  write(file, markHead(welsh.decorate(english, { lang: 'en', path: p, base: BASE })));
}

const map = path.join(SITE, 'sitemap.xml');
const old = marked(fs.readFileSync(map, 'utf8')).replace(/\r\n/g, '\n');
const seen = [...old.matchAll(/<url><loc>([^<]+)<\/loc>(?:<xhtml:link[^>]*>)*<lastmod>([^<]+)<\/lastmod><\/url>/g)].filter((m) => !m[1].startsWith(`${BASE}/cy/`));
write(map, `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n${seen.flatMap(([, loc, mod]) => {
  const p = loc.slice(BASE.length);
  if (!listed.has(p.replace(/\/$/, '') || '/')) return [`  <url><loc>${loc}</loc><lastmod>${mod}</lastmod></url>`];
  const alt = `<xhtml:link rel="alternate" hreflang="en-GB" href="${loc}"/><xhtml:link rel="alternate" hreflang="cy" href="${BASE}/cy${p}"/><xhtml:link rel="alternate" hreflang="x-default" href="${loc}"/>`;
  return [loc, `${BASE}/cy${p}`].map((u) => `  <url><loc>${u}</loc>${alt}<lastmod>${mod}</lastmod></url>`);
}).join('\n')}\n</urlset>\n`);

total += pages.length;
}
console.log(`${total} pages in Welsh${stale ? `, ${stale} files ${CHECK ? 'out of date' : 'written'}` : ', all up to date'}`);
if (CHECK && stale) process.exit(1);
