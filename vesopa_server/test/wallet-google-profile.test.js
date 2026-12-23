/**
 * A venue's own Google Wallet profile (owner, 2026-11-19, Loughor RFC): the
 * club's class ids, image/text modules, messages, links, homepage, place,
 * Smart Tap ("hold near reader"), discovery and Google's save/delete
 * callbacks, which are checked against Google's signatures.
 *
 *   node --test test/wallet-google-profile.test.js
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');

const G = require('../src/wallet_google');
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
const loughor = lookFor('loughor-rfc');
const brand = { issuer_name: 'Loughor RFC', program_name: 'Loughor RFC Members', homepage_url: 'https://loughorrfc.site', support_phone: '01792 894109', google: loughor.google };

test("Loughor's classes have the club's own ids, one card per member", () => {
  const l = G.buildPass({ kind: 'loyalty', config, office: 'info@loughorrfc.site', brand, subject: { id: 'm1', card_number: '999800001', name: 'A Member', points: 20 } });
  assert.equal(l.classId, '3388000000023197382.com.loughorrfc.loyalty');
  assert.ok(l.objectId.startsWith('3388000000023197382.com.loughorrfc.loyalty.'));
  const c = G.buildPass({ kind: 'customer', config, office: 'info@loughorrfc.site', brand, subject: { id: 'm1' } });
  assert.equal(c.classId, '3388000000023197382.com.loughorrfc.customers');
  for (const k of [l.klass, c.klass]) assert.equal(k.multipleDevicesAndHoldersAllowedStatus, 'MULTIPLE_HOLDERS');
});

test('the loyalty class is filled in: modules, links, homepage, place, Smart Tap, callbacks, discovery', () => {
  const { klass, object } = G.buildPass({ kind: 'loyalty', config, office: 'x', brand, subject: { id: 'm1', card_number: '999800001' } });
  assert.match(klass.imageModulesData[0].mainImage.sourceUri.uri, /wallet-banner\.png(\?v=\d+)?$/);
  assert.match(klass.wideProgramLogo.sourceUri.uri, /wallet-wordmark\.png(\?v=\d+)?$/);
  assert.ok(klass.textModulesData.length >= 3);
  assert.equal(klass.messages[0].messageType, 'TEXT');
  assert.deepEqual(klass.linksModuleData.uris.map((u) => u.uri), ['https://loughorrfc.com', 'https://vesopaepos.com', 'tel:01792 894109']);
  assert.equal(klass.homepageUri.uri, 'https://loughorrfc.com');
  assert.deepEqual(klass.locations, [{ latitude: 51.6627, longitude: -4.0655 }]);
  assert.equal(klass.enableSmartTap, true);
  assert.deepEqual(klass.redemptionIssuers, ['3388000000023197382']);
  assert.equal(klass.callbackOptions.url, 'https://backoffice.vesopaepos.com/wallet/google/callback');
  assert.equal(klass.discoverableProgram.state, 'TRUSTED_TESTERS');
  assert.equal(klass.accountIdLabel, 'Card number');
  // The reader gets what the QR code carries.
  assert.equal(object.smartTapRedemptionValue, '999800001');
});

test('a venue without a profile is built exactly as before', () => {
  const { klass, object, classId } = G.buildPass({ kind: 'loyalty', config, office: 'x@y.z', brand: { issuer_name: 'Cafe' }, subject: { id: 'm1' } });
  assert.ok(!classId.includes('com.'));
  for (const f of ['enableSmartTap', 'redemptionIssuers', 'callbackOptions', 'discoverableProgram', 'imageModulesData']) assert.equal(klass[f], undefined, f);
  assert.equal(object.smartTapRedemptionValue, undefined);
});

test('Google refusing Smart Tap (no collector key yet) does not stop the class', async () => {
  const { klass } = G.buildPass({ kind: 'loyalty', config, office: 'x', brand, subject: { id: 'template' } });
  const sent = [];
  const fetchImpl = async (url, opts = {}) => {
    if (url.includes('oauth2')) return { ok: true, status: 200, text: async () => '{"access_token":"t","expires_in":3600}' };
    const body = opts.body ? JSON.parse(opts.body) : {};
    sent.push(body);
    if (body.enableSmartTap) return { ok: false, status: 400, statusText: 'Bad Request', text: async () => '{"error":{"code":400,"message":"Smart Tap is not set up"}}' };
    return { ok: true, status: 200, text: async () => opts.body };
  };
  const saved = await G.makeClient(config, fetchImpl).upsertClass('loyalty', klass);
  assert.ok(saved.droppedFields.includes('enableSmartTap'));
  assert.equal(sent.at(-1).enableSmartTap, undefined);
  assert.equal(sent.at(-1).id, klass.id);
});

// ---- Google's callbacks ----------------------------------------------------

function ecKeys() {
  const { publicKey, privateKey: pk } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  return { pub: publicKey.export({ type: 'spki', format: 'der' }).toString('base64'), pk };
}
const sign = (pk, data) => crypto.sign('sha256', data, { key: pk, dsaEncoding: 'der' }).toString('base64');

function callback({ issuerId = '3388000000023197382', now = Date.now(), rootPk, interExp = now + 3600e3, msgExp = now + 60e3 }) {
  const inter = ecKeys();
  const signedKey = JSON.stringify({ keyValue: inter.pub, keyExpiration: String(interExp) });
  const signedMessage = JSON.stringify({ classId: 'c', objectId: 'o', expTimeMillis: msgExp, eventType: 'save', nonce: 'n1' });
  return JSON.stringify({
    protocolVersion: 'ECv2SigningOnly',
    intermediateSigningKey: { signedKey, signatures: [sign(rootPk, G.lengthPrefixed('GooglePayPasses', 'ECv2SigningOnly', signedKey))] },
    signedMessage,
    signature: sign(inter.pk, G.lengthPrefixed('GooglePayPasses', issuerId, 'ECv2SigningOnly', signedMessage)),
  });
}

test("a callback signed by Google for this issuer is read; anything else is refused", () => {
  const root = ecKeys();
  const rootKeys = [{ keyValue: root.pub, protocolVersion: 'ECv2SigningOnly' }];
  const issuerId = '3388000000023197382';
  const msg = G.verifyCallback(callback({ rootPk: root.pk }), { issuerId, rootKeys });
  assert.equal(msg.eventType, 'save');
  assert.equal(msg.objectId, 'o');

  const other = ecKeys();
  assert.throws(() => G.verifyCallback(callback({ rootPk: other.pk }), { issuerId, rootKeys }), /not signed by Google/);
  assert.throws(() => G.verifyCallback(callback({ rootPk: root.pk, issuerId: '1' }), { issuerId, rootKeys }), /for this issuer/);
  assert.throws(() => G.verifyCallback(callback({ rootPk: root.pk, interExp: Date.now() - 1 }), { issuerId, rootKeys }), /expired/);
  assert.throws(() => G.verifyCallback(callback({ rootPk: root.pk, msgExp: Date.now() - 1 }), { issuerId, rootKeys }), /expired/);
  assert.throws(() => G.verifyCallback('nonsense', { issuerId, rootKeys }), /not JSON/);
});

// ---- Apple Wallet: hold near reader ---------------------------------------

test('Apple NFC: only the NFC edition carries nfc, as a storeCard under the NFC pass type', () => {
  const A = require('../src/wallet_apple');
  const fs = require('fs'); const os = require('os'); const path = require('path');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nfc-'));
  const on = {
    APPLE_WALLET_NFC_KEY: 'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEYlOpshCZJPcMMXj6nItseGEK7YfuR6bGd+yLibo/qNu72gCAQudvXhweQVtY6Fb0RYWv9uKC0PvmLvUGpfGfow==',
    APPLE_WALLET_NFC_TYPE: 'pass.com.vesopa.memberships',
    APPLE_WALLET_CERT_DIR: dir,
  };
  const cfg = (env) => ({ ...A.readConfig(env), teamId: 'T' });
  const pass = (env, kind, nfc) => A.buildPassJson({ kind, config: cfg(env), brand: { look_phase: 'night' }, subject: { id: 'm1', card_number: '999800001' }, serial: nfc ? 's.nfc' : 's', authToken: 'a', nfc });

  // The card members already hold: unchanged, NFC or not.
  const plain = pass(on, 'loyalty', false);
  assert.equal(plain.nfc, undefined);
  assert.equal(plain.passTypeIdentifier, 'pass.com.vesopa.loyalty');
  assert.ok(plain.eventTicket && plain.groupingIdentifier);

  // No certificate file yet: no NFC edition.
  assert.equal(A.nfcEdition(cfg(on), 'loyalty'), false);
  fs.writeFileSync(path.join(dir, 'memberships_pass.cer'), 'x');
  assert.equal(A.nfcEdition(cfg(on), 'loyalty'), false, 'an ordinary certificate');
  fs.writeFileSync(path.join(dir, 'memberships_pass.cer'), Buffer.from('060a2a864886f7636406011a', 'hex'));
  assert.equal(A.nfcEdition(cfg(on), 'loyalty'), true);
  assert.equal(A.nfcEdition(cfg(on), 'customer'), true);
  assert.equal(A.nfcEdition(cfg(on), 'giftcard'), false);
  assert.equal(A.nfcEdition(cfg({ ...on, APPLE_WALLET_NFC_KEY: '' }), 'loyalty'), false);

  const nfc = pass(on, 'loyalty', true);
  assert.equal(nfc.passTypeIdentifier, 'pass.com.vesopa.memberships');
  assert.equal(nfc.serialNumber, 's.nfc');
  assert.deepEqual(nfc.nfc, { message: '999800001', encryptionPublicKey: A.compactReaderKey(on.APPLE_WALLET_NFC_KEY), requiresAuthentication: false });
  assert.ok(nfc.storeCard, 'Apple: nfc is for storeCard passes');
  assert.equal(nfc.eventTicket, undefined);
  assert.equal(nfc.groupingIdentifier, undefined, 'a storeCard does not group');
  assert.equal(nfc.posterGeneric, undefined, 'poster only with APPLE_WALLET_NFC_POSTER=on');
  assert.ok(pass({ ...on, APPLE_WALLET_NFC_POSTER: 'on' }, 'loyalty', true).posterGeneric);
  assert.ok(pass({ ...on, APPLE_WALLET_NFC_STYLE: 'eventTicket' }, 'loyalty', true).eventTicket);

  assert.equal(A.cerFor('loyalty', cfg(on), true), 'memberships_pass.cer');
  assert.equal(A.cerFor('loyalty', cfg(on), false), 'loyalty_pass.cer');
  assert.deepEqual(A.splitSerial('abc.nfc'), { base: 'abc', nfc: true });
  assert.deepEqual(A.splitSerial('abc'), { base: 'abc', nfc: false });
});

test('only the extra Google refuses is dropped; the others stay on the class', async () => {
  const { klass } = G.buildPass({ kind: 'loyalty', config, office: 'x', brand, subject: { id: 'template' } });
  const sent = [];
  const fetchImpl = async (url, opts = {}) => {
    if (url.includes('oauth2')) return { ok: true, status: 200, text: async () => '{"access_token":"t","expires_in":3600}' };
    const body = opts.body ? JSON.parse(opts.body) : {};
    sent.push(body);
    if (body.discoverableProgram) return { ok: false, status: 400, statusText: 'Bad Request', text: async () => '{"error":{"code":400,"message":"Request contains an invalid argument."}}' };
    return { ok: true, status: 200, text: async () => opts.body };
  };
  const saved = await G.makeClient(config, fetchImpl).upsertClass('loyalty', klass);
  assert.deepEqual(saved.droppedFields, ['discoverableProgram']);
  const last = sent.filter((b) => !b.discoverableProgram).at(-1);
  assert.equal(last.enableSmartTap, true);
  assert.ok(last.callbackOptions.url);
});

test("Pontardawe RFC's card always has a programme logo, its art, Smart Tap and the club's links (2026-12-12)", () => {
  // Google refused the class: "LoyaltyClass cannot be created without a program logo".
  const pont = lookFor('pontardawe-rfc');
  assert.ok(pont.google && pont.google.logo && pont.google.hero, 'the look carries a logo and a hero');
  // As wallet.js applyLook fills an empty Wallet screen from the look.
  const b = { issuer_name: 'Pontardawe RFC', program_name: 'Pontardawe RFC Members', homepage_url: pont.website, support_phone: pont.phone,
    hex_background: pont.club, logo_url: pont.google.logo, hero_url: pont.google.hero, google: pont.google };
  // The old loyalty card, still built for the cards members already hold.
  const old = G.buildPass({ kind: 'loyalty', config, office: 'info@vesopa.com', brand: { ...b, google: { ...pont.google, poster: null } }, subject: { id: 'm2', card_number: '00002', name: 'Alex', points: 105 } });
  assert.equal(old.classId, '3388000000023197382.com.pontardawerfc.loyalty');
  assert.match(old.klass.programLogo.sourceUri.uri, /^https:\/\/backoffice\.vesopaepos\.com\/assets\/venues\/pontardawe-rfc\/wallet-logo\.png/);
  assert.match(old.klass.heroImage.sourceUri.uri, /wallet-hero\.png/);
  assert.equal(old.klass.enableSmartTap, true);
  assert.deepEqual(old.klass.redemptionIssuers, ['3388000000023197382']);
  assert.equal(old.object.smartTapRedemptionValue, '00002');
  // Each link once, on the class only (owner, 2026-12-17: "call us showing twice").
  assert.equal(old.object.linksModuleData, undefined);
  const oldUris = old.klass.linksModuleData.uris.map((l) => l.uri);
  assert.deepEqual(oldUris, ['mailto:info@pontardawerfc.com', 'https://vesopasoftware.com']);

  // The new members' card: a Generic pass laid out like the Apple poster card.
  const { klass, object, classId, resource, legacy } = G.buildPass({ kind: 'loyalty', config, office: 'info@vesopa.com',
    brand: { ...b, poster_url: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-poster.png?v=1' },
    subject: { rewards_url: 'https://backoffice.vesopaepos.com/wallet/rewards/t', id: 'm2', card_number: '999800002', member_no: '00002', name: 'Alex', scheme: 'Vice President', tier: 'Member', points: 105, member_since: '2026-06-19' } });
  assert.equal(classId, '3388000000023197382.com.pontardawerfc.members');
  assert.equal(resource, 'customer', 'built as a Generic pass');
  assert.equal(legacy.objectId, '3388000000023197382.com.pontardawerfc.loyalty.m2');
  assert.equal(object.header.defaultValue.value, 'Alex');
  assert.equal(object.subheader.defaultValue.value, 'Vice President');
  assert.match(object.heroImage.sourceUri.uri, /night\/wallet-poster\.png/);
  assert.equal(klass.imageModulesData, undefined, 'one picture only');
  assert.equal(object.linksModuleData, undefined);
  assert.equal(klass.linksModuleData.uris.length, 2);
  // The crest and name across the top, always sent: a PATCHed object kept
  // an old white one on the day card (owner, 2026-12-18).
  assert.match(object.wideLogo.sourceUri.uri, /wallet-wordmark\.png/);
  // Wallet home tile: the club's name, then the points under it.
  const list = klass.classTemplateInfo.listTemplateOverride;
  assert.equal(list.firstRowOption.fieldOption.fields[0].fieldPath, "object.textModulesData['club']");
  assert.equal(list.secondRowOption.fields[0].fieldPath, "object.textModulesData['summary']");
  assert.equal(object.textModulesData.find((m) => m.id === 'club').body, 'Pontardawe RFC');
  assert.equal(object.textModulesData.find((m) => m.id === 'summary').body, '105 points');
  assert.deepEqual(klass.securityAnimation, { animationType: 'FOIL_SHIMMER' });
  // The four option tiles; the rewards one is the member's own page.
  assert.deepEqual(object.valueAddedModuleData.map((t) => t.header.defaultValue.value), ['Offers and rewards', 'Directions', 'Call the club', 'Club website']);
  assert.equal(object.valueAddedModuleData[0].uri, 'https://backoffice.vesopaepos.com/wallet/rewards/t');
  // Owner, 2026-12-17: the ground's location, the retired update address,
  // points history, the latest change as a notification, the how-to banner.
  assert.deepEqual(klass.merchantLocations, [{ latitude: 51.7163325, longitude: -3.8521699 }]);
  assert.equal(klass.callbackOptions.updateRequestUrl, 'https://backoffice.vesopaepos.com/wallet/google/update');
  const withHistory = G.buildPass({ kind: 'loyalty', config, office: 'info@vesopa.com',
    brand: { ...b, howto_url: 'https://backoffice.vesopaepos.com/assets/venues/pontardawe-rfc/night/wallet-howto.png?v=1' },
    subject: { id: 'm2', name: 'Alex', points: 117, card_number: '999800002',
      points_message: { id: 'points-1', header: '+12 points', body: 'Thanks for coming in. You now have 117 points.' },
      history: [{ kind: 'earn', points: 12, balance_after: 117, at: '2026-12-17T20:00:00Z' }, { kind: 'redeem', points: -50, balance_after: 105, at: '2026-12-10T20:00:00Z' }] } });
  const recent = withHistory.object.textModulesData.find((m) => m.id === 'recent');
  assert.equal(recent.header, 'Recent Points');
  assert.deepEqual(recent.body.split('\n'), ['+12  →  117   17 Dec', '−50  →  105   10 Dec']);
  assert.deepEqual(withHistory.object.messages, [{ id: 'points-1', header: '+12 points', body: 'Thanks for coming in. You now have 117 points.', messageType: 'TEXT_AND_NOTIFY' }]);
  assert.match(withHistory.klass.imageModulesData[0].mainImage.sourceUri.uri, /wallet-howto\.png/);
  assert.match(object.valueAddedModuleData[1].uri, /^https:\/\/maps\.google\.com\//);
  assert.equal(klass.enableSmartTap, true);
  assert.equal(object.smartTapRedemptionValue, '999800002');
  const rows = klass.classTemplateInfo.cardTemplateOverride.cardRowTemplateInfos;
  assert.match(JSON.stringify(rows[0].twoItems), /points.*tier/);
  assert.match(JSON.stringify(rows[1].twoItems), /memberno.*since/);
  const t = Object.fromEntries(object.textModulesData.map((m) => [m.id, m.body]));
  assert.deepEqual([t.points, t.tier, t.memberno, t.summary, t.since], ['105', 'Member', '00002', '105 points', 'June 2026']);
  // Everything the details name exists, so nothing is blank or shown twice.
  const ids = new Set([...klass.textModulesData.map((m) => `class.textModulesData['${m.id}']`),
    ...object.textModulesData.map((m) => `object.textModulesData['${m.id}']`),
    ...klass.linksModuleData.uris.map((l) => `class.linksModuleData.uris['${l.id}']`)]);
  for (const d of klass.classTemplateInfo.detailsTemplateOverride.detailsItemInfos) {
    const path = d.item.firstValue.fields[0].fieldPath;
    // Recent Points only exists once a member has points history; Google hides a missing item.
    if (path !== "object.textModulesData['recent']") assert.ok(ids.has(path), path);
  }
});
