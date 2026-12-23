/**
 * Welsh for play.vesopa.com (owner, 2026-12-22): https://play.vesopa.com/cy/,
 * /cy/connect, /cy/player and /cy/alexa, and the pages between them (sign-in,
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
const { PLAY_HOST, hostOf } = require('./play_site');

const PUBLIC = new Set(['/', '/connect', '/player', '/alexa']);
const FOLLOW = new Set(['/connect/vesopa', '/connect/callback', '/connect/venue', '/alexa/start', '/alexa/callback', '/alexa/do', '/alexa/return', '/spotify/oauth/callback', '/spotify/callback']);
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

const welshOnPlay = (req, res, next) => (hostOf(req) === PLAY_HOST ? welsh.middleware(req, res, next) : next());

module.exports = { welshOnPlay, welsh, PUBLIC };
