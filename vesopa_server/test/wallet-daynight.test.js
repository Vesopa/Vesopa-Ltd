'use strict';

/**
 * Day and night members' cards (src/wallet_daynight.js, venue_looks.js
 * `card`, wallet_apple.js posterGeneric). Pontardawe RFC, 2026-12-17: the
 * card is black from sunset to sunrise at the ground and white by day.
 */

const test = require('node:test');
const assert = require('node:assert');
const path = require('node:path');

const D = require('../src/wallet_daynight');
const A = require('../src/wallet_apple');
const { lookFor } = require('../src/venue_looks');

const look = lookFor('pontardawe-rfc');
const at = (iso) => new Date(iso);
const minutes = (a, b) => Math.abs(a - b) / 60000;

test('sunrise and sunset at the ground are right to a few minutes', () => {
  const { lat, lon } = look.card;
  // Pontardawe, from published tables: 17 Dec 08:15 / 16:04 GMT,
  // 21 Jun 04:57 / 21:37 BST (03:57 / 20:37 UTC).
  assert.ok(minutes(D.sunEvent(at('2026-12-17T12:00:00Z'), lat, lon, true), at('2026-12-17T08:15:00Z')) < 5);
  assert.ok(minutes(D.sunEvent(at('2026-12-17T12:00:00Z'), lat, lon, false), at('2026-12-17T16:04:00Z')) < 5);
  assert.ok(minutes(D.sunEvent(at('2026-06-21T12:00:00Z'), lat, lon, true), at('2026-06-21T03:57:00Z')) < 5);
  assert.ok(minutes(D.sunEvent(at('2026-06-21T12:00:00Z'), lat, lon, false), at('2026-06-21T20:37:00Z')) < 5);
});

test('the phase follows the sun', () => {
  assert.equal(D.phaseFor(look, at('2026-12-17T12:00:00Z')), 'day');
  assert.equal(D.phaseFor(look, at('2026-12-17T18:00:00Z')), 'night');
  assert.equal(D.phaseFor(look, at('2026-12-17T07:00:00Z')), 'night');
  assert.equal(D.phaseFor(look, at('2026-06-21T22:00:00Z')), 'night');
  assert.equal(D.phaseFor(look, at('2026-06-21T05:00:00Z')), 'day');
  // A venue without a day/night card keeps its one look.
  assert.equal(D.phaseFor(lookFor('loughor-rfc'), at('2026-12-17T18:00:00Z')), null);
  assert.equal(D.phaseFor(null), null);
});

test('the next change is the next sunrise or sunset', () => {
  const next = D.nextChange(look.card, at('2026-12-17T18:00:00Z'));
  assert.ok(minutes(next, at('2026-12-18T08:16:00Z')) < 5);
  const after = D.nextChange(look.card, at('2026-12-17T09:00:00Z'));
  assert.ok(minutes(after, at('2026-12-17T16:04:00Z')) < 5);
});

test('the schedule calls back when the phase turns, and stops', async () => {
  let clock = at('2026-12-17T16:03:30Z');
  const seen = [];
  const realSetTimeout = global.setTimeout;
  const pending = [];
  global.setTimeout = (fn, ms) => {
    pending.push({ fn, ms });
    return { unref() {} };
  };
  try {
    const stop = D.startSchedule({
      looks: { 'pontardawe-rfc': look, 'loughor-rfc': lookFor('loughor-rfc') },
      onChange: (slug, _look, phase) => seen.push([slug, phase]),
      now: () => clock,
    });
    assert.equal(pending.length, 1, 'one timer, for the venue with a day/night card');
    // About a minute and a half: sunset plus the minute's slack.
    assert.ok(pending[0].ms > 60000 && pending[0].ms < 5 * 60000, String(pending[0].ms));
    clock = at('2026-12-17T16:06:00Z');
    await pending[0].fn();
    assert.deepEqual(seen, [['pontardawe-rfc', 'night']]);
    stop();
  } finally {
    global.setTimeout = realSetTimeout;
  }
});

const config = { teamId: 'G238FR2ZC9', webServiceUrl: '' };
const member = {
  id: 'cust-1', name: 'Rhys Morgan', card_number: '999800147', member_no: '147',
  points: 342, tier: 'Senior', discount: '10% off', member_since: '2023-08-14',
};
const brandFor = (phase) => ({
  issuer_name: 'Pontardawe RFC',
  look_art: 'pontardawe-rfc',
  look_phase: phase,
  hex_background: look.card[phase].background,
  hex_foreground: look.card[phase].foreground,
  hex_label: look.card[phase].label,
});

test('a day/night card is a poster card on iOS 27, with the old card kept for older phones', () => {
  for (const kind of ['loyalty', 'customer']) {
    const pass = A.buildPassJson({ kind, config, brand: brandFor('night'), subject: member, serial: 's', authToken: 't' });
    assert.ok(pass.posterGeneric, `${kind} has a poster layout`);
    assert.ok(pass.eventTicket, `${kind} keeps the eventTicket fallback`);
    assert.equal(pass.posterGeneric.primaryFields[0].value, 'Rhys Morgan');
    assert.equal(pass.posterGeneric.footerFields[0].label, 'MEMBER NO.');
    assert.equal(pass.posterGeneric.headerFields.length, 1);
    assert.equal(pass.backgroundColor, 'rgb(14, 13, 15)');
  }
  const loyalty = A.buildPassJson({ kind: 'loyalty', config, brand: brandFor('day'), subject: member, serial: 's', authToken: 't' });
  assert.equal(loyalty.posterGeneric.headerFields[0].value, 342);
  assert.equal(loyalty.foregroundColor, 'rgb(63, 0, 0)');
  // The member's name large under their scheme, on the poster and on older
  // iPhones alike; points in the header (owner, 2026-12-17).
  const vp = A.buildPassJson({ kind: 'loyalty', config, brand: brandFor('night'), subject: { ...member, scheme: 'Vice President' }, serial: 's', authToken: 't' });
  assert.equal(vp.posterGeneric.primaryFields[0].label, 'VICE PRESIDENT');
  assert.equal(vp.eventTicket.primaryFields[0].value, 'Rhys Morgan');
  assert.equal(vp.eventTicket.primaryFields[0].label, 'VICE PRESIDENT');
  assert.equal(vp.eventTicket.headerFields[0].key, 'points');
  assert.deepEqual(vp.eventTicket.secondaryFields.map((f) => f.label), ['TIER', 'MEMBER NO.']);
  // The venue's two tiles under the poster card (owner, 2026-12-17).
  const withTiles = A.buildPassJson({ kind: 'loyalty', config, brand: { ...brandFor('night'), google: lookFor('pontardawe-rfc').google },
    subject: member, serial: 's', authToken: 't', link: { url: 'https://example.com/wallet/rewards/t', type: 'membershipBenefits', label: 'Your rewards' } });
  // One action, the type iPhones took without "invalid pass data" (2026-12-18).
  assert.deepEqual(withTiles.featuredActions.map((a) => a.type), ['membershipBenefits']);
  assert.equal(withTiles.featuredActions[0].url, 'https://example.com/wallet/rewards/t');
  // Not for a venue without one, and not for the other kinds of card.
  const plain = A.buildPassJson({ kind: 'loyalty', config, brand: { issuer_name: 'The Crown' }, subject: member, serial: 's', authToken: 't' });
  assert.equal(plain.posterGeneric, undefined);
});

test("each phase's art goes in the pass", () => {
  const assetsDir = path.join(__dirname, '..', 'assets', 'wallet');
  const night = A.artworkFor('loyalty', brandFor('night'), assetsDir);
  const day = A.artworkFor('loyalty', brandFor('day'), assetsDir);
  for (const art of [night, day]) {
    for (const name of ['strip.png', 'strip@2x.png', 'artwork@2x.png', 'artwork@3x.png', 'primaryLogo@2x.png', 'primaryLogo@3x.png', 'icon.png', 'icon@2x.png', 'icon@3x.png', 'logo.png', 'logo@2x.png']) {
      assert.ok(art[name], name);
    }
  }
  assert.notDeepEqual(night['artwork@2x.png'], day['artwork@2x.png']);
  assert.notDeepEqual(night['strip@2x.png'], day['strip@2x.png']);
  // A pass is downloaded at the bar: the whole set stays small.
  const bytes = Object.values(night).reduce((n, b) => n + b.length, 0);
  assert.ok(bytes < 900 * 1024, `${bytes} bytes`);
  // A gift card gets the phase's strip and colours but no poster art.
  const gift = A.artworkFor('giftcard', brandFor('night'), assetsDir);
  assert.equal(gift['artwork@2x.png'], undefined);
});

test('saving the new Google card expires the member\'s old loyalty card (owner, 2026-12-17)', async () => {
  const crypto = require('node:crypto');
  const { privateKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
  const env = {
    GOOGLE_WALLET_ISSUER_ID: '3388000000023197382',
    GOOGLE_WALLET_SA_EMAIL: 'wallet@test.iam.gserviceaccount.com',
    GOOGLE_WALLET_SA_KEY: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    GOOGLE_WALLET_ORIGINS: 'https://example.com',
  };
  const saved = {};
  for (const k of Object.keys(env)) { saved[k] = process.env[k]; process.env[k] = env[k]; }
  const realFetch = global.fetch;
  const calls = [];
  global.fetch = async (url, opts = {}) => {
    calls.push({ url: String(url), method: opts.method, body: opts.body });
    const body = String(url).includes('oauth2') ? { access_token: 't', expires_in: 3600 } : {};
    return { ok: true, status: 200, text: async () => JSON.stringify(body), json: async () => body };
  };
  try {
    const { walletCore } = require('../src/wallet');
    const core = walletCore({ pool: { query: async () => [[]] }, secret: 's', dayNightSchedule: false });
    await core.retireOldCard({ eventType: 'save', objectId: '3388000000023197382.com.pontardawerfc.members.m2' });
    const patch = calls.find((c) => c.method === 'PATCH');
    assert.ok(patch, 'the old card was changed');
    assert.match(patch.url, /\/loyaltyObject\/3388000000023197382\.com\.pontardawerfc\.loyalty\.m2$/);
    assert.deepEqual(JSON.parse(patch.body), { state: 'EXPIRED' });
    // A delete, or a card of any other class, changes nothing.
    calls.length = 0;
    await core.retireOldCard({ eventType: 'del', objectId: '3388000000023197382.com.pontardawerfc.members.m2' });
    await core.retireOldCard({ eventType: 'save', objectId: '3388000000023197382.com.loughorrfc.loyalty.m9' });
    assert.equal(calls.filter((c) => c.method === 'PATCH').length, 0);
  } finally {
    global.fetch = realFetch;
    for (const k of Object.keys(env)) { if (saved[k] === undefined) delete process.env[k]; else process.env[k] = saved[k]; }
  }
});
