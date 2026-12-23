/**
 * Vesopa Play's own application in Vesopa Auth (owner, 2026-12-23: "set up the
 * Vesopa Play sign-in with the proper logo").
 *
 *     node scripts/play-client.js <logo.png> [<secret-file>]
 *
 * "Connect with Vesopa" on play.vesopa.com (vesopa_server/src/play_connect.js)
 * signs people in with it. The logo is made by make_play_logo.py.
 */

require('./lib/own-client').run({
  script: 'play-client.js',
  slug: 'vesopa-play',
  name: 'Vesopa Play',
  description: "Connects your venue's Spotify or Apple Music to the till and Vesopa Go.",
  homepage: 'https://play.vesopa.com/',
  redirects: ['https://play.vesopa.com/connect/callback'],
});
