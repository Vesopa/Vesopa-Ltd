'use strict';

// A venue offer on the members' card (owner, 2026-12-18: Pontardawe RFC's
// Christmas offer, 10% off drinks for members to Christmas Eve, banner C,
// "with the notifications" on Google and Apple).

const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');

const G = require('../src/wallet_google');
const A = require('../src/wallet_apple');
const { offerState } = require('../src/wallet');
const { lookFor } = require('../src/venue_looks');

const { privateKey } = crypto.generateKeyPairSync('rsa', {
  modulusLength: 2048,
  publicKeyEncoding: { type: 'spki', format: 'pem' },
  privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
});
const config = G.readConfig({
  GOOGLE_WALLET_ISSUER_ID: '3388000000023197382',
  GOOGLE_WALLET_SA_EMAIL: 'wallet@example.iam.gserviceaccount.com',
  GOOGLE_WALLET_SA_KEY: privateKey,
  GOOGLE_WALLET_ORIGINS: 'https://backoffice.vesopaepos.com',
});
const pont = lookFor('pontardawe-rfc');
const xmas = pont.google.offer;
const at = (iso) => new Date(iso);
const subject = { id: 'm2', card_number: '999800002', member_no: '00002', name: 'Alex', scheme: 'Vice President', tier: 'Member', points: 105 };
const brandWith = (offer) => ({
  issuer_name: 'Pontardawe RFC', google: pont.google, look_phase: 'day',
  howto_url: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/day/wallet-howto.png?v=2',
  offer_banner_url: pont.card.day.google.offer,
  offer,
});

test('the offer runs from live to the end of its last day, London time', () => {
  assert.equal(offerState({ ...xmas, live: false }, at('2026-12-18T12:00:00Z')).active, false, 'not live: the slot only');
  assert.equal(offerState({ ...xmas, live: true, notify: false }, at('2026-12-18T12:00:00Z')).active, true);
  assert.equal(offerState({ ...xmas, live: true, notify: false }, at('2026-12-24T23:30:00Z')).active, true, 'all of Christmas Eve');
  assert.equal(offerState({ ...xmas, live: true, notify: false }, at('2026-12-25T00:01:00Z')).active, false, 'gone on Christmas Day');
  assert.equal(offerState({ ...xmas, live: '2026-12-20' }, at('2026-12-19T12:00:00Z')).active, false, 'a start date');
  assert.equal(offerState({ ...xmas, live: '2026-12-20' }, at('2026-12-20T09:00:00Z')).active, true);
});

test("Pontardawe's Christmas offer is set up, banner C for day and night", () => {
  assert.equal(xmas.id, 'xmas-2026');
  assert.equal(xmas.until, '2026-12-24');
  assert.match(xmas.body, /10% off drinks/);
  assert.match(pont.card.day.google.offer, /day\/wallet-offer\.png/);
  assert.match(pont.card.night.google.offer, /night\/wallet-offer\.png/);
});

test('Google: the banner in place of the how-to picture, a row, first in the details, and a message', () => {
  const on = G.buildPass({ kind: 'loyalty', config, office: 'o', brand: brandWith(offerState({ ...xmas, live: true, notify: false }, at('2026-12-18T12:00:00Z'))), subject });
  assert.equal(on.klass.imageModulesData[0].id, 'offer');
  assert.match(on.klass.imageModulesData[0].mainImage.sourceUri.uri, /wallet-offer\.png/);
  const rows = on.klass.classTemplateInfo.cardTemplateOverride.cardRowTemplateInfos;
  assert.equal(rows.at(-1).oneItem.item.firstValue.fields[0].fieldPath, "object.textModulesData['offer']");
  assert.equal(on.klass.classTemplateInfo.detailsTemplateOverride.detailsItemInfos[0].item.firstValue.fields[0].fieldPath, "object.textModulesData['offer']");
  const text = on.object.textModulesData.find((m) => m.id === 'offer');
  assert.equal(text.header, 'Christmas offer');
  assert.deepEqual(on.offerMessage, {
    id: 'xmas-2026', header: xmas.headline, body: xmas.body, messageType: 'TEXT',
    displayInterval: { end: { date: '2026-12-24T23:59:59Z' } },
  });
  assert.deepEqual(on.object.messages.map((m) => m.id), ['xmas-2026'], 'the card carries it; the notification is added once by wallet.js');
  // With a points change at the till as well, both messages stay.
  const both = G.buildPass({ kind: 'loyalty', config, office: 'o', brand: brandWith(offerState({ ...xmas, live: true, notify: false }, at('2026-12-18T12:00:00Z'))),
    subject: { ...subject, points_message: { id: 'points-1', header: '+12 points', body: 'b' } } });
  assert.deepEqual(both.object.messages.map((m) => [m.id, m.messageType]), [['xmas-2026', 'TEXT'], ['points-1', 'TEXT_AND_NOTIFY']]);

  const off = G.buildPass({ kind: 'loyalty', config, office: 'o', brand: brandWith(offerState({ ...xmas, live: false, notify: false }, at('2026-12-18T12:00:00Z'))), subject });
  assert.equal(off.klass.imageModulesData[0].id, 'howto');
  assert.equal(off.offerMessage, null);
  assert.equal(off.object.messages, undefined);
  assert.equal(off.object.textModulesData.find((m) => m.id === 'offer'), undefined);
});

test("Google: addMessage is the call that notifies", async () => {
  const calls = [];
  const fetchImpl = async (url, opts = {}) => {
    calls.push({ url: String(url), method: opts.method, body: opts.body });
    const body = String(url).includes('oauth2') ? { access_token: 't', expires_in: 3600 } : {};
    return { ok: true, status: 200, text: async () => JSON.stringify(body) };
  };
  const client = G.makeClient(config, fetchImpl);
  await client.addMessage('customer', '3388000000023197382.com.pontardawerfc.members.m2', { id: 'xmas-2026', header: 'h', body: 'b', messageType: 'TEXT_AND_NOTIFY' });
  const post = calls.find((c) => c.method === 'POST' && c.url.includes('addMessage'));
  assert.match(post.url, /\/genericObject\/3388000000023197382\.com\.pontardawerfc\.members\.m2\/addMessage$/);
  assert.equal(JSON.parse(post.body).message.messageType, 'TEXT_AND_NOTIFY');
});

test('Apple: the offer on the back, notifying only when it is live and approved', () => {
  const apple = (offer) => A.buildPassJson({ kind: 'loyalty', config: { teamId: 'T', webServiceUrl: '' }, brand: brandWith(offer), subject, serial: 's', authToken: 't' });
  const field = (pass) => pass.posterGeneric.backFields.find((f) => f.key === 'offer');
  // Before: the slot, silently, so the offer later is a change Apple shows.
  const slot = field(apple(offerState({ ...xmas, live: false, notify: false }, at('2026-12-18T12:00:00Z'))));
  assert.deepEqual(slot, { key: 'offer', label: 'Offers', value: 'No offers right now' });
  const quiet = field(apple(offerState({ ...xmas, live: true, notify: false }, at('2026-12-18T12:00:00Z'))));
  assert.equal(quiet.value, xmas.body);
  assert.equal(quiet.changeMessage, undefined);
  const loud = field(apple(offerState({ ...xmas, live: true, notify: true }, at('2026-12-18T12:00:00Z'))));
  assert.equal(loud.changeMessage, xmas.appleMessage);
  assert.equal(apple(offerState({ ...xmas, live: false, notify: false }, at('2026-12-18T12:00:00Z'))).posterGeneric.backFields[0].key, 'offer', 'first on the back');
  // A venue without an offer has no slot.
  const none = A.buildPassJson({ kind: 'loyalty', config: { teamId: 'T', webServiceUrl: '' }, brand: { ...brandWith(undefined) }, subject, serial: 's', authToken: 't' });
  assert.equal(field(none), undefined);
});
