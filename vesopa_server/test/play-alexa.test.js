/**
 * Vesopa Play for Alexa (src/play_alexa.js), against a database in memory, a
 * fake Spotify service and a fake kitchen board:
 *   - an unknown Echo is asked for the code; a six-digit code from Go links
 *     it to the venue and the screen it was made for, once, for 15 minutes;
 *   - an Echo Show gets the APL screen and stays open to refresh; a speaker
 *     without a screen just hears the words;
 *   - music by voice reaches the venue's Spotify (search, play, pause, volume);
 *   - "what's next" reads the oldest open ticket, "order 12 is ready" bumps it;
 *   - the screens Go shows are the same words the Echo shows;
 *   - Amazon's checks: only s3.amazonaws.com/echo.api/ certificates, our skill
 *     id, a fresh timestamp; a self-signed chain is refused.
 */
'use strict';

const assert = require('assert');
const crypto = require('crypto');
const { createAlexa, certUrlOk, verifyAlexa, checkChain } = require('../src/play_alexa');
const { screenDocument, aplVersion } = require('../src/play_alexa_screens');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const OFFICE = 'venue@x.test';
const SKILL = 'amzn1.ask.skill.test';

function fakePool() {
  const db = { devices: [], links: new Map(), nextId: 1 };
  return {
    db,
    async query(sql, a = []) {
      sql = sql.replace(/\s+/g, ' ').trim();
      if (/^CREATE TABLE/.test(sql)) return [[]];
      if (/^DELETE FROM epos_play_alexa_links WHERE expires_at/.test(sql)) { for (const [k, v] of db.links) if (v.expires_at < a[0]) db.links.delete(k); return [{}]; }
      if (/^SELECT code_hash FROM epos_play_alexa_links/.test(sql)) return [[db.links.get(a[0])].filter(Boolean)];
      if (/^SELECT \* FROM epos_play_alexa_links/.test(sql)) return [[db.links.get(a[0])].filter(Boolean)];
      if (/^INSERT INTO epos_play_alexa_links/.test(sql)) { db.links.set(a[0], { code_hash: a[0], office: a[1], role: a[2], created_by: a[3], expires_at: a[4] }); return [{}]; }
      if (/^DELETE FROM epos_play_alexa_links WHERE code_hash/.test(sql)) { db.links.delete(a[0]); return [{}]; }
      if (/^INSERT INTO epos_play_alexa_devices/.test(sql)) {
        const prev = db.devices.find((d) => d.device_hash === a[1]);
        if (prev) Object.assign(prev, { office: a[0], role: a[2], linked_by: a[4] });
        else db.devices.push({ id: db.nextId++, office: a[0], device_hash: a[1], role: a[2], name: a[3], linked_by: a[4], linked_at: a[5], last_seen: a[6] });
        return [{}];
      }
      if (/^SELECT \* FROM epos_play_alexa_devices WHERE device_hash/.test(sql)) return [[db.devices.find((d) => d.device_hash === a[0])].filter(Boolean)];
      if (/^UPDATE epos_play_alexa_devices SET last_seen/.test(sql)) return [{}];
      if (/^SELECT id, role, name, linked_at, last_seen FROM epos_play_alexa_devices/.test(sql)) return [db.devices.filter((d) => d.office === a[0])];
      if (/^DELETE FROM epos_play_alexa_devices/.test(sql)) { db.devices = db.devices.filter((d) => !(d.office === a[0] && d.id === a[1])); return [{}]; }
      if (/^SELECT venue_name FROM epos_branding/.test(sql)) return [[{ venue_name: 'Tom & Co' }]];
      throw new Error(`fake pool: ${sql}`);
    },
  };
}

function fakePlay() {
  const calls = [];
  return {
    calls,
    spotifyGet: {
      async player() { return { playing: true, item: { name: 'Late Service', artists: ['The Night Kitchen'] }, device: { name: 'Basement Echo Pop', volume: 40 } }; },
      async search(o, q) { calls.push(['search', q.q]); return { tracks: [{ uri: 'spotify:track:1', name: 'So What', artists: ['Miles Davis'] }], playlists: [{ uri: 'spotify:playlist:9', name: 'Jazz Classics' }], albums: [] }; },
    },
    async spotifyAction(o, action, b = {}) { calls.push([action, b]); },
  };
}

function fakeKitchen() {
  const bumped = [];
  const placed = new Date(Date.now() - 6 * 60000);
  const board = [
    { id: 'a', ticketNo: 12, tableNumber: 4, placedAt: placed, lines: [{ quantity: 2, name: 'Burger' }, { quantity: 1, name: 'Fries' }], stations: [{ status: 'open' }] },
    { id: 'b', ticketNo: 13, kind: 'takeaway', placedAt: new Date(), lines: [{ quantity: 1, name: 'Toastie' }], stations: [{ status: 'open' }] },
    { id: 'c', ticketNo: 11, placedAt: placed, lines: [{ quantity: 1, name: 'Soup' }], stations: [{ status: 'done', doneAt: new Date() }] },
  ];
  return {
    bumped,
    async loadBoard() { return board.filter((t) => !bumped.includes(t.id) || true).map((t) => (bumped.includes(t.id) ? { ...t, stations: [{ status: 'done', doneAt: new Date() }] } : t)); },
    async bumpTicket(pool, office, id) { bumped.push(id); return true; },
    async recallTicket(pool, office, id) { bumped.splice(bumped.indexOf(id), 1); return true; },
  };
}

const envelope = (request, { device = 'echo-1', screen = true } = {}) => ({
  version: '1.0',
  session: { application: { applicationId: SKILL } },
  context: { System: { application: { applicationId: SKILL }, device: { deviceId: device, supportedInterfaces: screen ? { 'Alexa.Presentation.APL': {} } : {} } } },
  request: { timestamp: new Date().toISOString(), ...request },
});
const intent = (name, slots = {}) => ({ type: 'IntentRequest', intent: { name, slots: Object.fromEntries(Object.entries(slots).map(([k, v]) => [k, { name: k, value: v }])) } });
const words = (r) => r.response.outputSpeech && r.response.outputSpeech.text;

(async () => {
  console.log('Vesopa Play for Alexa');
  const pool = fakePool();
  const play = fakePlay();
  const kitchen = fakeKitchen();
  const svc = createAlexa({ pool, play, kitchen, skillId: SKILL, verify: false, adverts: async () => [], log: { warn() {} } });

  // Not linked: asked for the code, session left open.
  let r = await svc.handle(envelope({ type: 'LaunchRequest' }));
  assert.match(words(r), /six-digit code/);
  assert.strictEqual(r.response.shouldEndSession, false);
  ok('an unknown Echo is asked for the code from Vesopa Go');

  // Each request leaves one line in the server's log, with nothing private.
  const lines = [];
  const noted = createAlexa({ pool, play, kitchen, skillId: SKILL, verify: false, adverts: async () => [], log: { warn() {}, log: (l) => lines.push(l) } });
  await noted.handle(envelope(intent('LinkIntent', { code: '918273' })));
  await noted.handle(envelope({ type: 'SessionEndedRequest', reason: 'ERROR', error: { type: 'INVALID_RESPONSE', message: 'Bad\ndirective' } }));
  await noted.handle(envelope({ type: 'Alexa.Presentation.APL.UserEvent', arguments: ['refresh'] }));
  assert.strictEqual(lines.length, 2);
  assert.match(lines[0], /^\[alexa\] IntentRequest, LinkIntent, .*not linked$/);
  assert.match(lines[1], /ERROR, INVALID_RESPONSE: Bad directive$/);
  assert.ok(!/918273|amzn1\.ask/.test(lines.join()));
  for (const l of ['en-GB', 'en-US']) assert.strictEqual(require(`../alexa/vesopa-play/skill-package/interactionModels/custom/${l}.json`).interactionModel.languageModel.invocationName, 'vesopa screen');
  assert.ok(!/(open|ask|tell) Vesopa Go\b/.test(JSON.stringify(await svc.screens(OFFICE))));
  ok('a request is logged without the code or the Echo, and the spoken name is Vesopa Screen');

  // A wrong code does nothing.
  r = await svc.handle(envelope(intent('LinkIntent', { code: '000001' })));
  assert.match(words(r), /did not work/);
  assert.strictEqual(pool.db.devices.length, 0);
  ok('a wrong code links nothing');

  // A real code links this Echo as the Kitchen Display, once.
  const link = await svc.createLink(OFFICE, 'kitchen', 'manager@x.test');
  assert.match(link.code, /^\d{6}$/);
  assert.ok(!JSON.stringify([...pool.db.links.values()]).includes(link.code), 'kept hashed');
  r = await svc.handle(envelope(intent('LinkIntent', { code: link.code })));
  assert.match(words(r), /Kitchen Display/);
  assert.strictEqual(pool.db.devices.length, 1);
  assert.strictEqual(pool.db.devices[0].role, 'kitchen');
  assert.ok(!pool.db.devices[0].device_hash.includes('echo-1'), 'device id kept hashed');
  const apl = r.response.directives && r.response.directives[0];
  assert.strictEqual(apl.type, 'Alexa.Presentation.APL.RenderDocument');
  assert.strictEqual(apl.datasources.screen.title, 'Orders · 2 live');
  assert.strictEqual(apl.datasources.screen.line1, '#12 Table 4');
  assert.strictEqual(apl.datasources.screen.line2, '2 Burger, Fries');
  assert.ok(!('shouldEndSession' in r.response), 'kept open so the screen stays');
  r = await svc.handle(envelope(intent('LinkIntent', { code: link.code }), { device: 'echo-2' }));
  assert.match(words(r), /did not work/);
  ok('a code from Go links the Echo to its venue and screen, once, kept hashed');

  await assert.rejects(svc.createLink(OFFICE, 'bar', 'x'), /Choose/);
  const old = await svc.createLink(OFFICE, 'customer', 'x');
  const later = createAlexa({ pool, play, kitchen, skillId: SKILL, verify: false, adverts: async () => [], now: () => new Date(Date.now() + 16 * 60000), log: { warn() {} } });
  r = await later.handle(envelope(intent('LinkIntent', { code: old.code }), { device: 'echo-3' }));
  assert.match(words(r), /did not work/);
  ok('codes are for a known screen and last 15 minutes');

  // The screen refreshes itself with no words.
  r = await svc.handle(envelope({ type: 'Alexa.Presentation.APL.UserEvent', arguments: ['refresh'] }));
  assert.strictEqual(r.response.outputSpeech, undefined);
  assert.ok(r.response.directives);
  const doc = r.response.directives[0].document;
  assert.strictEqual(doc.onMount[0].commands[1].type, 'SendEvent');
  assert.strictEqual(doc.settings.idleTimeout, 600000);
  ok('the Echo Show asks for fresh orders every 20 seconds, silently');

  // Kitchen by voice.
  r = await svc.handle(envelope(intent('NextOrderIntent')));
  assert.match(words(r), /number 12, Table 4: 2 Burger, Fries/);
  r = await svc.handle(envelope(intent('OrdersCountIntent')));
  assert.match(words(r), /^2 orders are waiting/);
  r = await svc.handle(envelope(intent('OrderReadyIntent', { number: '12' })));
  assert.match(words(r), /Order 12 is ready/);
  assert.deepStrictEqual(kitchen.bumped, ['a']);
  r = await svc.handle(envelope(intent('OrderReadyIntent', { number: '99' })));
  assert.match(words(r), /can't find an open order number 99/);
  ok('what\'s next, how many, and "order 12 is ready" bumps the ticket');

  r = await svc.handle(envelope(intent('ReadyOrdersIntent')));
  assert.match(words(r), /numbers? .*12/);
  r = await svc.handle(envelope(intent('ReadOrderIntent', { number: '13' })));
  assert.strictEqual(words(r), 'Order 13, Takeaway: Toastie. It is being made.');
  r = await svc.handle(envelope(intent('RecallOrderIntent', { number: '13' })));
  assert.match(words(r), /was not marked ready/);
  r = await svc.handle(envelope(intent('RecallOrderIntent', { number: '12' })));
  assert.match(words(r), /back on the screen/);
  assert.deepStrictEqual(kitchen.bumped, []);
  ok('bring back an order, read one out, and say which are ready');

  // Personal: the venue's name, and a first name only for a voice Alexa knows.
  r = await svc.handle(envelope({ type: 'LaunchRequest' }));
  assert.strictEqual(words(r), 'Tom & Co. 2 orders are waiting. Next is number 12, Table 4: 2 Burger, Fries.');
  assert.strictEqual(r.response.directives[0].datasources.screen.venue, 'Tom & Co');
  const known = envelope({ type: 'LaunchRequest' });
  known.context.System.person = { personId: 'amzn1.ask.person.ABC123' };
  r = await svc.handle(known);
  assert.match(r.response.outputSpeech.ssml, /^<speak>Hello <alexa:name type="first" personId="amzn1\.ask\.person\.ABC123"\/>\. Tom &#38; Co\. 2/);
  known.context.System.person.personId = '"/><audio src="x';
  assert.match(words(await svc.handle(known)), /^Tom & Co/, 'a strange id is not spoken');
  ok('greets a known voice by first name, and everybody else with the venue');

  // Screens: sized by the screen, an older Echo gets a version it can draw.
  assert.strictEqual(aplVersion('2024.2'), '2023.3');
  assert.strictEqual(aplVersion('1.9'), '1.9');
  assert.strictEqual(aplVersion(undefined), '2023.3');
  const older = envelope({ type: 'LaunchRequest' });
  older.context.System.device.supportedInterfaces['Alexa.Presentation.APL'] = { runtime: { maxVersion: '2022.1' } };
  assert.strictEqual((await svc.handle(older)).response.directives[0].document.version, '2022.1');
  for (const role of ['kitchen', 'customer', 'nowplaying', 'steps']) assert.ok(!/"fontSize":"\d+dp"/.test(JSON.stringify(screenDocument({ role, screen: {}, idleMs: 1 }))));
  r = await svc.handle(envelope(intent('AMAZON.HelpIntent')));
  assert.ok(r.response.directives[0].datasources.screen.steps.includes('"order 12 is ready"'));
  assert.strictEqual(r.response.shouldEndSession, false);
  r = await svc.handle(envelope({ type: 'LaunchRequest' }, { device: 'new' }));
  assert.match(r.response.directives[0].datasources.screen.steps[2], /Link an Echo Show/);
  assert.strictEqual(r.response.shouldEndSession, false);
  ok('instructions are on the screen, and every size comes from the screen');

  // Every custom command in the model is answered, not turned away.
  for (const l of ['en-GB', 'en-US']) {
    const model = require(`../alexa/vesopa-play/skill-package/interactionModels/custom/${l}.json`);
    for (const it of model.interactionModel.languageModel.intents) {
      if (['AMAZON.FallbackIntent', 'AMAZON.NavigateHomeIntent'].includes(it.name)) continue;
      assert.doesNotMatch(words(await svc.handle(envelope(intent(it.name)))) || '', /can't do that/, it.name);
    }
  }
  play.calls.length = 0;
  ok('every command in the Alexa model has an answer');

  // Music by voice.
  r = await svc.handle(envelope(intent('PlayMusicIntent', { query: 'jazz playlist' })));
  assert.match(words(r), /Playing Jazz Classics on Spotify/);
  assert.deepStrictEqual(play.calls.slice(-1)[0], ['play', { uri: 'spotify:playlist:9' }]);
  r = await svc.handle(envelope(intent('PlayMusicIntent', { query: 'so what' })));
  assert.match(words(r), /Playing So What by Miles Davis/);
  r = await svc.handle(envelope(intent('AMAZON.PauseIntent')));
  assert.strictEqual(words(r), 'Paused.');
  r = await svc.handle(envelope(intent('VolumeIntent', { direction: 'up' })));
  assert.strictEqual(words(r), 'Volume 55.');
  assert.deepStrictEqual(play.calls.slice(-1)[0], ['volume', { volume: 55 }]);
  r = await svc.handle(envelope(intent('WhatsPlayingIntent')));
  assert.match(words(r), /Playing Late Service by The Night Kitchen on Basement Echo Pop/);
  ok('music by voice reaches the venue\'s Spotify');

  // Adverts: the venue's own list, over https only.
  const list = [
    { kind: 'image', url: '/uploads/display-adverts/a.png', seconds: 8 },
    { kind: 'video', url: '/uploads/display-adverts/b.mp4', seconds: 10 },
    { kind: 'video', url: 'http://192.168.1.20/match.mp4', seconds: 10 },
  ];
  const quiet = { async loadBoard() { return []; } };
  const adSvc = (k, l = list) => createAlexa({ pool, play, kitchen: k, skillId: SKILL, verify: false, adverts: async () => l, log: { warn() {} } });
  const refresh = (device, token) => {
    const e = envelope({ type: 'Alexa.Presentation.APL.UserEvent', arguments: ['refresh'] }, { device });
    e.context['Alexa.Presentation.APL'] = { token };
    return e;
  };
  const cl = await svc.createLink(OFFICE, 'customer', 'x');
  r = await adSvc(kitchen).handle(envelope(intent('LinkIntent', { code: cl.code }), { device: 'counter' }));
  const ad = r.response.directives[0];
  const pager = (d) => d.document.mainTemplate.items[0].items[0].items[0];
  assert.strictEqual(ad.type, 'Alexa.Presentation.APL.RenderDocument');
  assert.deepStrictEqual(pager(ad).items.map((i) => i.type), ['Image', 'Video'], 'the venue network film is left out');
  assert.strictEqual(pager(ad).items[1].source[0].url, 'https://backoffice.vesopaepos.com/uploads/display-adverts/b.mp4');
  assert.strictEqual(pager(ad).items[1].audioTrack, 'foreground');
  assert.strictEqual(pager(ad).items[1].onEnd[0].commands[0].value, 0, 'after the last advert, the first');
  assert.ok(!('shouldEndSession' in r.response));
  r = await adSvc(kitchen).handle(refresh('counter', ad.token));
  assert.strictEqual(r.response.directives[0].type, 'Alexa.Presentation.APL.ExecuteCommands');
  assert.strictEqual(r.response.directives[0].token, ad.token);
  assert.strictEqual(r.response.outputSpeech, undefined);
  r = await adSvc(kitchen, list.slice(0, 1)).handle(refresh('counter', ad.token));
  assert.strictEqual(r.response.directives[0].type, 'Alexa.Presentation.APL.RenderDocument', 'a changed list is drawn again');
  ok('customer display plays the venue\'s adverts with sound; new words do not restart the film');

  const askAds = (name, token) => { const e = envelope(intent(name), { device: 'counter' }); e.context['Alexa.Presentation.APL'] = { token }; return e; };
  r = await adSvc(kitchen).handle(askAds('PauseAdvertsIntent', ad.token));
  assert.deepStrictEqual(r.response.directives[0].commands.map((c) => c.type), ['Idle', 'ControlMedia']);
  assert.strictEqual(r.response.directives[0].commands[0].sequencer, 'adverts');
  assert.ok(!('shouldEndSession' in r.response));
  r = await adSvc(kitchen).handle(askAds('ResumeAdvertsIntent', ad.token));
  assert.strictEqual(r.response.directives[0].type, 'Alexa.Presentation.APL.RenderDocument');
  const held = kitchen.bumped.length;
  r = await adSvc(kitchen).handle(envelope(intent('OrderReadyIntent', { number: '13' }), { device: 'counter' }));
  assert.match(words(r), /on the Kitchen Display/);
  assert.strictEqual(kitchen.bumped.length, held);
  ok('adverts pause and resume by voice; a customer screen cannot change orders');

  r = await adSvc(quiet).handle(refresh('echo-1', 'vesopa-play-kitchen'));
  const kad = r.response.directives[0];
  assert.strictEqual(pager(kad).items[1].audioTrack, 'none');
  assert.strictEqual(kad.datasources.screen.line1, 'No orders waiting');
  r = await adSvc(kitchen).handle(refresh('echo-1', kad.token));
  assert.strictEqual(r.response.directives[0].type, 'Alexa.Presentation.APL.RenderDocument');
  assert.strictEqual(r.response.directives[0].token, 'vesopa-play-kitchen', 'an order takes the screen back');
  const broken = createAlexa({ pool, play, kitchen, skillId: SKILL, verify: false, adverts: async () => { throw new Error('db'); }, log: { warn() {} } });
  r = await broken.handle(envelope({ type: 'LaunchRequest' }, { device: 'counter' }));
  assert.strictEqual(r.response.directives[0].token, 'vesopa-play-customer');
  ok('kitchen display plays them silently while no order waits, and never instead of one');

  r = await svc.handle(envelope(intent('AMAZON.PauseIntent')));
  assert.strictEqual(words(r), 'Paused.');
  assert.ok(r.response.directives && !('shouldEndSession' in r.response));
  ok('a music command leaves the orders on the screen');
  await svc.unlink(OFFICE, pool.db.devices.find((x) => x.role === 'customer').id);

  // A speaker without a screen hears the words, no APL, session ends.
  const l2 = await svc.createLink(OFFICE, 'nowplaying', 'x');
  r = await svc.handle(envelope(intent('LinkIntent', { code: l2.code }), { device: 'dot', screen: false }));
  assert.strictEqual(r.response.directives, undefined);
  assert.strictEqual(r.response.shouldEndSession, true);
  ok('an Echo without a screen just hears the words');

  // What Go shows.
  const v = await svc.view(OFFICE);
  assert.strictEqual(v.configured, true);
  assert.deepStrictEqual(v.devices.map((d) => d.role).sort(), ['kitchen', 'nowplaying']);
  assert.strictEqual(v.screens.nowplaying.line1, 'Late Service');
  assert.match(v.screens.customer.title, /Ready for collection/);
  await svc.unlink(OFFICE, v.devices[0].id);
  assert.strictEqual((await svc.devices(OFFICE)).length, 1);
  ok('Go sees the linked Echos and the same screen words, and can unlink');

  // Amazon's checks.
  assert.ok(certUrlOk('https://s3.amazonaws.com/echo.api/echo-api-cert.pem'));
  assert.ok(certUrlOk('https://s3.amazonaws.com:443/echo.api/../echo.api/echo-api-cert.pem'));
  assert.ok(!certUrlOk('http://s3.amazonaws.com/echo.api/echo-api-cert.pem'));
  assert.ok(!certUrlOk('https://notamazon.com/echo.api/echo-api-cert.pem'));
  assert.ok(!certUrlOk('https://s3.amazonaws.com/EcHo.aPi/echo-api-cert.pem'));
  assert.ok(!certUrlOk('https://s3.amazonaws.com:563/echo.api/echo-api-cert.pem'));
  assert.ok(!certUrlOk('https://s3.amazonaws.com/invalid.path/echo-api-cert.pem'));
  const body = envelope({ type: 'LaunchRequest' });
  await assert.rejects(verifyAlexa({ headers: {}, rawBody: Buffer.from('{}'), body: { ...body, session: { application: { applicationId: 'other' } }, context: {} }, skillId: SKILL }), /Not the Vesopa Play skill/);
  await assert.rejects(verifyAlexa({ headers: {}, rawBody: Buffer.from('{}'), body: { ...body, request: { timestamp: new Date(Date.now() - 200000).toISOString() } }, skillId: SKILL }), /too old/);
  await assert.rejects(verifyAlexa({ headers: {}, rawBody: Buffer.from('{}'), body, skillId: SKILL }), /Unsigned/);
  await assert.rejects(verifyAlexa({ headers: {}, rawBody: Buffer.from('{}'), body, skillId: '' }), /not set up/);
  await assert.rejects(verifyAlexa({ headers: {}, rawBody: Buffer.from('{}'), body, skillId: `amzn1.other, ${SKILL}` }), /Unsigned/, 'either of two skills');
  // A self-signed certificate claiming echo-api.amazon.com is not trusted.
  const { execFileSync } = require('child_process');
  const os = require('os'); const fs = require('fs'); const path = require('path');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'alexa-'));
  try {
    execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', path.join(dir, 'k.pem'), '-out', path.join(dir, 'c.pem'), '-days', '2', '-subj', '/CN=echo-api.amazon.com', '-addext', 'subjectAltName=DNS:echo-api.amazon.com'], { stdio: 'ignore' });
    const pem = fs.readFileSync(path.join(dir, 'c.pem'), 'utf8');
    assert.throws(() => checkChain([pem], new Date()), /trusted root/);
    ok('Amazon\'s checks: echo.api certificate address, skill id, timestamp, signature, trusted chain');
  } catch (e) {
    if (e.code === 'ENOENT') ok('Amazon\'s checks (openssl missing: self-signed case skipped)');
    else throw e;
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
  // Google Cast: a signed token for one venue and screen; the TV page reads it.
  const cast = svc.castToken('S3CRET', OFFICE, 'kitchen');
  const seen = await svc.castScreen('S3CRET', cast.token);
  assert.strictEqual(seen.role, 'kitchen');
  assert.ok(seen.screen && seen.screen.title.startsWith('Orders'));
  await assert.rejects(svc.castScreen('OTHER', cast.token), (e) => e.status === 401, 'another secret refuses it');
  const [b] = cast.token.split('.');
  const forged = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(b, 'base64url')), r: 'nowplaying' })).toString('base64url');
  await assert.rejects(svc.castScreen('S3CRET', `${forged}.${cast.token.split('.')[1]}`), (e) => e.status === 401, 'a changed token is refused');
  assert.throws(() => svc.castToken('S3CRET', OFFICE, 'office'), /Choose Kitchen Display/);
  ok('Google Cast: signed token per venue and screen; forged or other-secret tokens refused');
  void crypto;

  console.log(`\n${passed} passed`);
})().catch((e) => { console.error(e); process.exit(1); });
