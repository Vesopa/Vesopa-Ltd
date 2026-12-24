/**
 * Welsh for play.vesopa.com (owner, 2026-12-22): https://play.vesopa.com/cy/,
 * /cy/guide, /cy/connect, /cy/player and /cy/alexa, and the pages between them (sign-in,
 * choosing a venue, back from Spotify), which keep one address and follow the
 * visitor's choice, the vesopa_lang cookie.
 *
 * The pages stay written in English. welsh/welsh.js swaps each sentence as the
 * finished page goes out; welsh/welsh-client.js does what the page's own script
 * writes later. Both are copies, unchanged, of shared/welsh, the engine of
 * Vesopa's other websites. The words are welsh/cy.json (pages) and
 * welsh/cy-live.json (scripts and answers), keyed by the English exactly.
 * WELSH_MISSES=<file> writes down every sentence that has none.
 */
'use strict';

const path = require('path');
const { createWelsh } = require('./welsh/welsh');
const { PLAY_HOST, hostOf, js } = require('./play_site');

const PUBLIC = new Set(['/', '/guide', '/connect', '/player', '/alexa']);
const FOLLOW = new Set(['/connect/vesopa', '/connect/callback', '/connect/venue', '/alexa/start', '/alexa/callback', '/alexa/do', '/alexa/return', '/spotify/oauth/callback', '/spotify/callback', '/spotify/done']);
const isPublic = (p) => PUBLIC.has(p);
// Everything else on the server (the till's routes, Amazon's, JSON, files) is not a page of this site.
const isNever = (p) => !PUBLIC.has(p) && !FOLLOW.has(p);

const welsh = createWelsh({
  dict: path.join(__dirname, 'welsh', 'cy.json'),
  live: path.join(__dirname, 'welsh', 'cy-live.json'),
  isPublic,
  isNever,
  origin: () => `https://${PLAY_HOST}`,
  places: [[/<!--lang-->/, (link) => link()]],
});

/** The finished Welsh page's own picture for a shared link, and its facts for search engines in Welsh. */
function forSharing(html) {
  const page = (/<link rel="canonical" href="([^"]+)"/.exec(html) || [])[1];
  const say = (k, v) => (typeof v !== 'string' ? (Array.isArray(v) && k !== 'inLanguage' ? v.map((x) => say(k, x)) : v && typeof v === 'object' && !Array.isArray(v) ? told(v) : v)
    : ['name', 'description', 'featureList'].includes(k) ? welsh.tr(v) : v.replace(/(\/home\/og[a-z-]*)\.jpg/, '$1-cy.jpg'));
  const told = (o) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, say(k, v)]));
  return html
    .replace(/(<meta (?:property="og:image"|name="twitter:image") content="[^"]*\/home\/og[a-z-]*)\.jpg/g, '$1-cy.jpg')
    .replace('<meta property="og:locale:alternate" content="cy_GB">', '<meta property="og:locale:alternate" content="en_GB">')
    .replace(/(<script type="application\/ld\+json">)([\s\S]*?)(<\/script>)/, (whole, open, body, close) => {
      const data = told(JSON.parse(body));
      for (const x of data['@graph']) if (x['@type'] === 'WebPage') Object.assign(x, { '@id': `${page}#page`, url: page, inLanguage: 'cy' });
      return open + js(data) + close;
    });
}

function welshOnPlay(req, res, next) {
  if (hostOf(req) !== PLAY_HOST) return next();
  const send = res.send.bind(res);
  // Put on before the engine's own, so it is given the page the engine finished.
  res.send = (body) => {
    if (req.lang === 'cy' && typeof body === 'string' && /^<!doctype html>/i.test(body)) {
      try { body = forSharing(body); } catch (e) { console.error('[play] Welsh page', e.message); }
    }
    return send(body);
  };
  return welsh.middleware(req, res, next);
}

module.exports = { welshOnPlay, welsh, PUBLIC };
