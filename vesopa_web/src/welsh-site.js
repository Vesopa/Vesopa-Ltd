'use strict';
/**
 * Welsh for vesopaepos.com: https://vesopaepos.com/cy/ and every page under it,
 * and the account, basket, orders and payment pages for a visitor who reads in
 * Welsh. src/welsh/welsh.js does the work (canonical copy: shared/welsh); the
 * Welsh itself is src/welsh/cy.json (pages) and src/welsh/cy-live.json (what
 * the scripts and the form answers say).
 */
const path = require('path');
const { createWelsh } = require('./welsh/welsh');
const cardMachines = require('./card-machines');
const hardware = require('./hardware-catalogue');

/** Blog posts that have Welsh (src/welsh/blog-posts.json; their words are cy-blog.json). The others stay English. */
const POSTS = new Set(require('./welsh/blog-posts.json').map((slug) => `/blog/${slug}`));

/** Pages with a Welsh address of their own; the sitemap lists the same ones. */
const PUBLIC = new Set([
  '/', '/pricing', '/hardware', '/trial', '/card-machines', '/help', '/blog', '/about', '/download', '/training', '/career',
  '/privacy', '/terms', '/refund', '/cookies', '/legal', '/payments-security', '/acceptable-use', '/complaints', '/international', '/company',
  ...cardMachines.LIST.map((c) => `/${c.slug}`), ...hardware.PRODUCTS.map((p) => `/hardware/${p.slug}`),
]);
const clean = (p) => (p.length > 1 ? p.replace(/\/+$/, '') : p);
const isPublic = (p) => PUBLIC.has(clean(p)) || POSTS.has(clean(p));
// The admin panel, the APIs and the files stay as they are.
const isNever = (p) => /^\/(admin|api|webhooks|app|health|\.well-known|received_)(\/|$)/.test(p) || /\.[a-z0-9]{2,11}$/i.test(p);

const welsh = createWelsh({
  dict: [path.join(__dirname, 'welsh', 'cy.json'), path.join(__dirname, 'welsh', 'cy-blog.json')],
  live: path.join(__dirname, 'welsh', 'cy-live.json'),
  isPublic,
  isNever,
  origin: (req) => req.res.locals.SITE_URL || 'https://vesopaepos.com',
  // The words of a post with no Welsh: left alone (views/blog-*.ejs mark them).
  own: ['bl-own'],
  css: '.header_right .lang-switch{display:inline-flex;align-items:center;justify-content:center;min-height:40px;padding:0 10px;margin-right:4px;border-radius:10px;color:#fff;font-weight:600;font-size:15px;text-decoration:none;white-space:nowrap}'
    + '.header_right .lang-switch:hover{color:#a5c715;background:rgba(165,199,21,.14)}'
    + '@media(max-width:1180px){.header_right .lang-switch{padding:0 8px;font-size:14px;margin-right:0}.header_right .lang-switch .ls-full{display:none}.header_right .lang-switch .ls-short{display:inline}}'
    // Welsh words are longer: the row closes up a little rather than wrap.
    + '@media(min-width:1181px) and (max-width:1300px){html[lang=cy] .header_right_menu .menu_item_desktop,html[lang=cy] .header_right .menu_item_desktop{padding-left:7px;padding-right:7px;font-size:14px}html[lang=cy] .header_right .menu_get_button{padding-left:14px;padding-right:14px;font-size:14px}html[lang=cy] .header_right .lang-switch{padding:0 6px;font-size:14px}}'
    + '@media(min-width:901px) and (max-width:1040px){html[lang=cy] .header_right_menu .menu_item_desktop,html[lang=cy] .header_right .menu_item_desktop.hdr-account{padding-left:4px;padding-right:4px;font-size:13px}html[lang=cy] .header_right .menu_get_button{padding:9px 9px;font-size:13px}html[lang=cy] .header_left_img{max-width:115px}}',
  places: [
    [/<div class="header_right">/, (link, [all]) => `${all}\n                    ${link()}`],
    [/<\/nav>(\s*<\/div>\s*<div class="header_mobile_menu_bottom">)/, (link, [, rest]) => `    ${link('menu_item_desktop', '<i class="fa fa-globe" aria-hidden="true"></i>')}\n                </nav>${rest}`],
  ],
});

module.exports = { welsh, isPublic, PUBLIC: [...PUBLIC] };
