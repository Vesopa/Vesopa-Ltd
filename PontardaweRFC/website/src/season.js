/**
 * The club's Christmas and New Year look (Vesopa's owner, 2026-12-25).
 *
 *   christmas  to the end of 25 December: the pitch under floodlights in light snow
 *   newyear    26 December to 6 January: the same ground with fireworks
 *   (none)     from 7 January the site as it always is
 *
 * UK time, by itself. `?season=christmas`, `newyear` or `off` shows one look to
 * whoever opens that address.
 *
 * It dresses each finished page on its way out and touches no page's own code:
 * a picture behind the home page's welcome and behind the banner of the club's
 * other pages, a greeting, and css/season.css. Where a page is not as expected
 * it is sent as it was. Tickets, orders, the legal pages, the app's pages and
 * the news admin are never dressed.
 *
 * The pictures (public/img/season) were made with Gemini: no real person,
 * place or badge is in them. The crest on the page is the club's own artwork.
 */
'use strict';

const LOOKS = {
  christmas: { from: '2026-12-24', wide: 'xmas', banner: 'xmas-rail', cy: 'Nadolig Llawen', en: 'Merry Christmas from the club' },
  newyear: { from: '2026-12-26', wide: 'nye', banner: 'nye-rail', cy: 'Blwyddyn Newydd Dda', en: 'Happy New Year from the club' },
};
const END = '2027-01-07';
const DRESSED = /^\/(club|teams|fixtures|whats-on|clubhouse|membership|contact|archive|news(\/[^/]+)?)?\/?$/;
const VERSION = String(Date.now()).slice(-8);
const PHOTO_END = '</picture></div>';

const ukDay = (t) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(t));

/** The look at that moment, or null. */
function lookAt(t = Date.now()) {
  const day = ukDay(t);
  if (day >= END) return null;
  return Object.keys(LOOKS).reverse().find((k) => day >= LOOKS[k].from) || null;
}

const set = (name, widths) => widths.map((w) => `/img/season/${name}-${w}.webp ${w}w`).join(', ');

function picture(l, home) {
  const img = (name, widths, extra) => `<img src="/img/season/${name}-${widths[1]}.webp" srcset="${set(name, widths)}" sizes="100vw" alt="" ${extra} decoding="async" fetchpriority="high">`;
  return home
    ? `<picture><source media="(max-width: 700px)" srcset="${set(`${l.wide}-tall`, [720, 1080])}" sizes="100vw">${img(l.wide, [1200, 1800, 2700], 'width="2700" height="1507"')}</picture>`
    : `<picture>${img(l.banner, [1000, 1800, 2700], 'width="2700" height="1145"')}</picture>`;
}

/** The page with the look on it, or as it was. */
function dress(html, look) {
  const l = LOOKS[look];
  const home = html.includes('<section class="hero"');
  const banner = !home && html.includes('<section class="page-hero">');
  if (!l || (!home && !banner) || !html.includes('</head>')) return html;
  const air = `<div class="season-pic" aria-hidden="true">${picture(l, home)}</div>${look === 'christmas' ? '<div class="season-snow" aria-hidden="true"></div>' : ''}`;
  let out = html
    .replace('<html lang="en-GB">', `<html lang="en-GB" class="festive festive-${look}">`)
    .replace('</head>', `<link rel="stylesheet" href="/css/season.css?v=${VERSION}">\n</head>`);
  if (home) {
    // The squad's photo gives way, and is not fetched behind the new picture.
    const from = out.indexOf('<div class="hero-photo" aria-hidden="true"><picture');
    const end = from < 0 ? -1 : out.indexOf(PHOTO_END, from);
    if (end > 0) out = out.slice(0, from) + air + out.slice(end + PHOTO_END.length);
    else { const at = out.indexOf('>', out.indexOf('<section class="hero"')) + 1; out = out.slice(0, at) + air + out.slice(at); }
    out = out.replace('<h1 class="hero-title">', `<p class="season-hello reveal"><b lang="cy">${l.cy}</b> <span>${l.en}</span></p>\n      <h1 class="hero-title">`);
  } else {
    out = out.replace('<section class="page-hero">', `<section class="page-hero">${air}`);
  }
  return out;
}

module.exports = (req, res, next) => {
  const asked = req.query && req.query.season;
  const look = asked === 'off' ? null : Object.hasOwn(LOOKS, String(asked)) ? String(asked) : lookAt();
  if (!look || req.method !== 'GET' || !DRESSED.test(req.path)) return next();
  const send = res.send;
  res.send = function (body) {
    res.send = send;
    return send.call(this, typeof body === 'string' && res.statusCode === 200 && /^\s*<!doctype html/i.test(body) ? dress(body, look) : body);
  };
  return next();
};
Object.assign(module.exports, { lookAt, dress, LOOKS });
