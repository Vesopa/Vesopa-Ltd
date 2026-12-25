const test = require('node:test');
const assert = require('node:assert');
const path = require('path');
const ejs = require('ejs');

const draw = (sell) => ejs.renderFile(path.join(__dirname, '..', 'views', 'venue_cards.ejs'), {
  me: { csrf: 'x', name: 'T', roleLabel: 'Owner', apps: '*' }, flash: null, title: 'Card payments', path: '/venues/12/cards', can: (p) => sell || p !== 'licences.sell', roles: { APPS: {} },
  venueId: 12, error: null, providers: {
    tills: 'dojo', online: 'teya', tap: 'stripe',
    available: { tills: { dojo: true, teya: true, barclays: false }, online: { dojo: true, teya: true, barclays: true }, tap: { dojo: true, stripe: true } },
  },
});

test('changing who takes a venue’s cards asks first, naming the old one, the new one and the venue', async () => {
  const html = await draw(true);
  const button = (what, key) => html.split(`name="what" value="${what}"`)[1].split('</form>')[0].match(new RegExp(`<button name="provider" value="${key}"[^>]*>`))[0];
  assert.match(button('tills', 'teya'), /data-confirm="Use Teya in place of Dojo for cards at the tills\? It changes for venue 12 straight away\."/);
  assert.match(button('online', 'dojo'), /data-confirm="Use Dojo in place of Teya for the online menu\?/);
  assert.match(button('tap', 'dojo'), /data-confirm="Use Dojo in place of Stripe for Tap to Pay\?/);
  for (const [what, key] of [['tills', 'dojo'], ['tills', 'barclays'], ['online', 'teya']]) assert.match(button(what, key), / disabled>/);
  // Every button that can be pressed asks.
  for (const b of html.match(/<button name="provider"[^>]*>/g)) assert.ok(/ disabled>/.test(b) || /data-confirm="/.test(b), b);
  assert.doesNotMatch(await draw(false), /name="provider"/);
});
