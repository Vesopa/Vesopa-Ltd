'use strict';
/**
 * Welsh for auth.vesopa.com: the sign-in, the account pages, the developer
 * portal and the policies. src/welsh/welsh.js does the work (canonical copy:
 * shared/welsh); the Welsh is src/welsh/cy.json (pages and policies) and
 * src/welsh/cy-live.json (messages).
 *
 * The home page, the developer guide and the policies have Welsh addresses
 * under /cy/. Everything else keeps its one address, because applications,
 * providers and emails link to it, and follows the person's choice: Cymraeg on
 * the page, or ui_locales=cy from the application that sent them.
 *
 * Only finished HTML pages are touched. The protocol (tokens, keys, userinfo,
 * the discovery document) and every JSON answer go out exactly as they were,
 * and the staff pages under /admin stay in English.
 */
const path = require('path');
const config = require('./config');
const { createWelsh } = require('./welsh/welsh');

/** Pages for anybody, which a search engine may list; /sitemap.xml has the same ones. */
const PUBLIC = ['/', '/docs', '/policies', '/privacy', '/cookies', '/terms', '/acceptable-use', '/data-processing', '/retention', '/security', '/your-data-rights'];
const listed = new Set(PUBLIC);
const isPublic = (p) => listed.has(p);
const isNever = (p) => /^\/(admin|api|health|webauthn|jwks\.json|\.well-known|privacy\/v1|oauth\/(token|native|userinfo|revoke|introspect))(\/|$)/.test(p)
  || /\.[a-z0-9]{2,11}$/i.test(p);

const welsh = createWelsh({
  dict: path.join(__dirname, 'welsh', 'cy.json'),
  live: path.join(__dirname, 'welsh', 'cy-live.json'),
  isPublic,
  isNever,
  origin: () => config.issuer,
  nonce: (req) => req.res.locals.nonce,
  css: '.lang-switch{font-size:14px;font-weight:600;text-decoration:none;color:inherit;white-space:nowrap}.lang-switch:hover{text-decoration:underline}'
    + '.auth-card>.lang-switch{position:absolute;top:24px;right:24px;font-size:13px}'
    + '.site-nav a.lang-switch{display:inline-flex;align-items:center}'
    // Welsh words are longer: close the menu up a little on a small tablet.
    + '@media(max-width:699px){body .site-nav a:not(.btn-sm){padding-left:5px;padding-right:5px;letter-spacing:0}}'
    + '@media(max-width:820px){html[lang=cy] body .site-nav{gap:0}html[lang=cy] body .site-nav a:not(.btn-sm){padding-left:5px;padding-right:5px;font-size:11px;letter-spacing:0}}'
    + '.topbar-right .lang-switch{padding:6px 8px}@media(max-width:560px){.topbar-right .lang-switch .ls-full,.site-nav .lang-switch .ls-full{display:none}.topbar-right .lang-switch .ls-short,.site-nav .lang-switch .ls-short{display:inline}}',
  places: [
    [/(<nav class="site-nav"[\s\S]*?)(\s*)(<a class="btn-sm"|<\/nav>)/, (link, [, nav, gap, end]) => `${nav}${gap}${link()}${gap}${end}`],
    [/<div class="topbar-right">/, (link, [all]) => `${all}\n    ${link()}`],
    [/<div class="auth-card[^"]*">/, (link, [all]) => `${all}\n    ${link()}`],
    [/(<footer class="site-foot">\s*<nav[^>]*>[\s\S]*?)(\s*)(<\/nav>)/, (link, [, foot, gap, end]) => `${foot}${gap}  ${link()}${gap}${end}`],
  ],
});

/** GET /sitemap.xml: robots.txt has always named it. Each page in both languages. */
function sitemap(req, res) {
  const urls = PUBLIC.flatMap((p) => {
    const cy = `/cy${p}`;
    const both = [['en-GB', p], ['cy', cy], ['x-default', p]].map(([l, u]) => `<xhtml:link rel="alternate" hreflang="${l}" href="${config.issuer}${u}"/>`).join('');
    return [p, cy].map((u) => `  <url><loc>${config.issuer}${u}</loc>${both}</url>`);
  });
  res.type('application/xml').send(`<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n${urls.join('\n')}\n</urlset>\n`);
}

module.exports = { welsh, sitemap, PUBLIC };
