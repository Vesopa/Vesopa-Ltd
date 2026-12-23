/**
 * Alexa's own application in Vesopa Auth (owner, 2026-12-22: "create another
 * PKCE auth ... with the logo for Alexa like Claude has").
 *
 *     node scripts/alexa-client.js <logo.png> [<secret-file>]
 *
 * Vesopa Play's account linking (vesopa_server/src/alexa_link.js) and
 * play.vesopa.com/alexa sign people in with it, so the consent page and
 * "Connected apps" say Alexa, with its logo, and not the back office.
 */

require('./lib/own-client').run({
  script: 'alexa-client.js',
  slug: 'vesopa-alexa',
  name: 'Alexa',
  description: "Shows your venue's orders and plays its music on Amazon Echo, with Vesopa Play.",
  homepage: 'https://play.vesopa.com/alexa',
  redirects: ['https://backoffice.vesopaepos.com/alexa/callback', 'https://play.vesopa.com/alexa/callback'],
});
