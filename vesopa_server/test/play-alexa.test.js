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
const { createAlexa: make, certUrlOk, verifyAlexa, checkChain } = require('../src/play_alexa');
const { screenDocument, aplVersion } = require('../src/play_alexa_screens');

// Music by voice is off (2026-12-23) and may come back, so its tests still run,
// with it on; musicByVoiceOff() below is how it is now.
const createAlexa = (o) => make({ spotifyVoice: true, ...o });

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const OFFICE = 'venue@x.test';
const SKILL = 'amzn1.ask.skill.test';

function fakePool() {
  const db = { devices: [], links: new Map(), accounts: [], settings: new Map(), nextId: 1 };
  return {
    db,
    async query(sql, a = []) {
      sql = sql.replace(/\s+/g, ' ').trim();
      if (/^(CREATE|ALTER) TABLE/.test(sql)) return [[]];
      if (/^DELETE FROM epos_play_alexa_accounts WHERE refresh_hash IS NULL/.test(sql)) { db.accounts = db.accounts.filter((x) => x.refresh_hash || x.code_expires >= a[0]); return [{}]; }
      if (/^INSERT INTO epos_play_alexa_accounts/.test(sql)) { db.accounts.push({ id: db.nextId++, office: a[0], linked_by: a[1], linked_at: a[2], code_hash: a[3], code_expires: a[4], redirect_uri: a[5], code_challenge: a[6], refresh_hash: null }); return [{}]; }
      if (/^SELECT \* FROM epos_play_alexa_accounts WHERE/.test(sql)) { const col = /WHERE (\w+) =/.exec(sql)[1]; return [db.accounts.filter((x) => x[col] === a[0])]; }
      if (/^SELECT id FROM epos_play_alexa_accounts WHERE refresh_hash IS NOT NULL/.test(sql)) return [db.accounts.filter((x) => x.refresh_hash).slice(0, 1)];
      if (/^UPDATE epos_play_alexa_accounts SET code_hash = NULL/.test(sql)) { const x = db.accounts.find((y) => y.id === a[1] && y.code_hash === a[2]); if (x) Object.assign(x, { code_hash: null, code_expires: null, refresh_hash: a[0] }); return [{ affectedRows: x ? 1 : 0 }]; }
      if (/^SELECT id, linked_by, linked_at FROM epos_play_alexa_accounts/.test(sql)) return [db.accounts.filter((x) => x.office === a[0] && x.refresh_hash)];
      if (/^DELETE FROM epos_play_alexa_accounts WHERE office/.test(sql)) { const n = db.accounts.length; db.accounts = db.accounts.filter((x) => !(x.office === a[0] && x.id === a[1])); return [{ affectedRows: n - db.accounts.length }]; }
      if (/^DELETE FROM epos_play_alexa_devices WHERE office = \? AND link_id/.test(sql)) { db.devices = db.devices.filter((d) => !(d.office === a[0] && d.link_id === a[1])); return [{}]; }
      if (/^UPDATE epos_play_alexa_devices SET link_id/.test(sql)) { for (const d of db.devices) if (d.link_id === a[1]) d.link_id = a[0]; return [{}]; }
      if (/^UPDATE epos_play_alexa_devices SET (name|till|echo|user_hash) = \? WHERE id = \?$/.test(sql)) { for (const d of db.devices) if (d.id === a[1]) d[/SET (\w+)/.exec(sql)[1]] = a[0]; return [{}]; }
      if (/^SELECT \* FROM epos_play_alexa_devices WHERE office = \? ORDER BY linked_at, id$/.test(sql)) return [db.devices.filter((d) => d.office === a[0]).map((d) => ({ ...d }))];
      if (/^DELETE FROM epos_play_alexa_devices WHERE id = \?$/.test(sql)) { db.devices = db.devices.filter((d) => d.id !== a[0]); return [{}]; }
      if (/^UPDATE epos_play_alexa_devices SET role = \? WHERE office/.test(sql)) { for (const d of db.devices) if (d.office === a[1] && d.id === a[2]) d.role = a[0]; return [{}]; }
      if (/^UPDATE epos_play_alexa_devices SET role = \?, skill = \? WHERE device_hash/.test(sql)) { for (const d of db.devices) if (d.device_hash === a[2]) Object.assign(d, { role: a[0], skill: a[1] }); return [{}]; }
      if (/^UPDATE epos_play_alexa_devices SET role/.test(sql)) { for (const d of db.devices) if (d.device_hash === a[1]) d.role = a[0]; return [{}]; }
      if (/^DELETE FROM epos_play_alexa_links WHERE expires_at/.test(sql)) { for (const [k, v] of db.links) if (v.expires_at < a[0]) db.links.delete(k); return [{}]; }
      if (/^SELECT code_hash FROM epos_play_alexa_links/.test(sql)) return [[db.links.get(a[0])].filter(Boolean)];
      if (/^SELECT \* FROM epos_play_alexa_links/.test(sql)) return [[db.links.get(a[0])].filter(Boolean)];
      if (/^INSERT INTO epos_play_alexa_links/.test(sql)) { db.links.set(a[0], { code_hash: a[0], office: a[1], role: a[2], created_by: a[3], expires_at: a[4], echo: a[5] }); return [{}]; }
      if (/^DELETE FROM epos_play_alexa_links WHERE code_hash/.test(sql)) { db.links.delete(a[0]); return [{}]; }
      if (/^INSERT INTO epos_play_alexa_devices/.test(sql)) {
        const prev = db.devices.find((d) => d.device_hash === a[1]);
        const own = /link_id, shape/.test(sql);
        const more = { link_id: own ? a[7] : null, shape: (own ? a[8] : a[7]) || null, skill: (own ? a[9] : a[8]) || null };
        if (prev) Object.assign(prev, { office: a[0], role: a[2], linked_by: a[4], ...more });
        else db.devices.push({ id: db.nextId++, office: a[0], device_hash: a[1], role: a[2], name: a[3], linked_by: a[4], linked_at: a[5], last_seen: a[6], till: null, echo: null, user_hash: null, ...more });
        return [{}];
      }
      if (/^SELECT \* FROM epos_play_alexa_devices WHERE device_hash/.test(sql)) return [[db.devices.find((d) => d.device_hash === a[0])].filter(Boolean)];
      if (/^UPDATE epos_play_alexa_devices SET last_seen/.test(sql)) { for (const d of db.devices) if (d.id === a[2]) Object.assign(d, { last_seen: a[0], shape: a[1] }); return [{}]; }
      if (/^SELECT id FROM epos_play_alexa_devices WHERE office = \? AND role = 'customer'/.test(sql)) return [db.devices.filter((d) => d.office === a[0] && d.role === 'customer' && d.last_seen > a[1])];
      if (/^SELECT id, office, role FROM epos_play_alexa_devices WHERE id/.test(sql)) return [db.devices.filter((d) => d.id === a[0])];
      if (/^SELECT look, motion, adverts, sounds, locked FROM epos_play_alexa_settings/.test(sql)) return [[db.settings.get(a[0])].filter(Boolean)];
      if (/^INSERT INTO epos_play_alexa_settings/.test(sql)) { db.settings.set(a[0], { look: a[1], motion: a[2], adverts: a[3], sounds: a[4], locked: a[5] }); return [{}]; }
      if (/bo_venue_region/.test(sql)) return [[]];
      if (/^SELECT \* FROM epos_loyalty_app/.test(sql)) return [[]];
      if (/^SELECT logo_url FROM epos_branding/.test(sql)) return [[{ logo_url: '/uploads/logo.png' }]];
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

/**
 * The bar over the adverts comes up for news or a touch and goes by itself, with
 * the film playing on; its buttons, and the voice, reach every screen from the
 * one skill (owner, 2026-12-23).
 */
async function oneSkillEveryScreen() {
  const pool = fakePool();
  const orders = [];
  let at = Date.now();
  const film = [{ kind: 'image', url: '/a.png', seconds: 8 }, { kind: 'video', url: '/b.mp4', seconds: 10 }];
  const svc = make({ pool, play: fakePlay(), kitchen: { async loadBoard() { return orders; } }, skillId: `${SKILL}=customer`, verify: false, adverts: async () => film, log: { warn() {} }, now: () => new Date(at) });
  const say = (request, shown) => { const e = envelope(request); e.context.Viewport = { pixelWidth: 960, pixelHeight: 480 }; if (shown) e.context['Alexa.Presentation.APL'] = { token: shown }; return svc.handle(e); };
  const press = (...args) => ({ type: 'Alexa.Presentation.APL.UserEvent', arguments: args });
  const screen = (value, id) => ({ type: 'IntentRequest', intent: { name: 'ChooseScreenIntent', slots: { screen: { name: 'screen', value, ...(id ? { resolutions: { resolutionsPerAuthority: [{ values: [{ value: { id } }] }] } } : {}) } } } });
  const role = () => pool.db.devices[0].role;
  // No skill of its own for the kitchen: the code says which screen, and the
  // one skill is what to open.
  const kitchen = await svc.createLink(OFFICE, 'kitchen', 'x');
  assert.strictEqual(kitchen.say, 'Customer Display');
  await say(intent('LinkIntent', { code: kitchen.code }));
  assert.strictEqual(role(), 'kitchen');
  const { code } = await svc.createLink(OFFICE, 'customer', 'x');

  let r = await say(intent('LinkIntent', { code }));
  let page = r.response.directives[0];
  const stage = page.document.mainTemplate.items[0].items[0];
  const bar = stage.items[1];
  assert.strictEqual(stage.items[0].height, '100vh', 'the adverts have the whole screen');
  assert.strictEqual(bar.id, 'bar');
  const buttons = (b) => b.items[0].items[1].items;
  assert.deepStrictEqual(buttons(bar).map((b) => (b.onPress[0].arguments || [b.accessibilityLabel]).join(' ')), ["${paused ? 'Play the adverts' : 'Pause the adverts'}", 'Next advert', 'choose kitchen', 'choose nowplaying']);
  // Every command that hides it, or shows it, is on the bar's own sequencer.
  const shows = page.document.onMount[0].commands.find((c) => c.sequencer === 'bar');
  assert.deepStrictEqual(shows.commands.map((c) => c.type), ['SetValue', 'AnimateItem', 'Idle', 'AnimateItem', 'SetValue']);
  assert.deepStrictEqual([shows.commands[3].value[0].to, shows.commands[4].value], [0, 'invisible']);
  assert.ok(stage.items[0].items.every((p) => p.type === 'TouchWrapper' && p.onPress[0].sequencer === 'bar'), 'a touch brings it back');

  const refresh = async () => (await say(press('refresh'), page.token)).response.directives[0];
  const what = (d) => d.commands.map((c) => (c.sequencer === 'bar' ? `bar ${c.commands[2].delay}` : c.type)).join(' ');
  let d = await refresh();
  assert.deepStrictEqual([d.type, d.token, what(d)], ['Alexa.Presentation.APL.ExecuteCommands', page.token, 'Idle'], 'nothing new: the bar stays away');
  orders.push({ id: 'a', ticketNo: 12, placedAt: new Date(at), lines: [{ quantity: 1, name: 'Soup' }], stations: [{ status: 'open' }] });
  assert.strictEqual(what(await refresh()), 'SetValue SetValue SetValue bar 8000', 'an order being made is news');
  assert.strictEqual(what(await refresh()), 'Idle', 'once');
  orders[0].stations = [{ status: 'done', doneAt: new Date(at) }];
  d = await refresh();
  assert.strictEqual(what(d), 'SetValue SetValue SetValue bar 15000');
  assert.strictEqual(d.commands[1].value, '#12');
  at += 30000;
  assert.strictEqual(what(await refresh()), 'Idle');
  at += 31000;
  assert.strictEqual(what(await refresh()), 'SetValue SetValue SetValue bar 15000', 'still not collected: told again');
  orders.length = 0;
  assert.strictEqual(what(await refresh()), 'SetValue SetValue SetValue', 'collected: the words go back, quietly');
  ok('the bar over the adverts comes up for news or a touch, goes by itself, and never stops the film');

  // From the one skill, by touch and by voice, there and back.
  r = await say(press('choose', 'kitchen'), page.token);
  assert.strictEqual(role(), 'kitchen');
  assert.match(r.response.directives[0].token, /^vesopa-play-adverts-kitchen-/);
  r = await say(screen('music', 'nowplaying'));
  assert.deepStrictEqual([role(), words(r)], ['nowplaying', 'Here is the Now playing screen.']);
  await say(screen('customer orders', 'customer'));
  assert.strictEqual(role(), 'customer', 'by Amazon\'s match');
  await say(screen('kitchen'));
  await say(screen('customer orders'));
  assert.strictEqual(role(), 'customer', '... and by the words');
  r = await say(screen(undefined), page.token); // "open Vesopa Play"
  assert.match(words(r), /^Which one\?/);
  assert.deepStrictEqual(r.response.directives[0].datasources.screen.choices.map((c) => c.role), ['kitchen', 'customer', 'nowplaying']);
  assert.ok(JSON.stringify(r.response.directives[0].document.onMount).includes('45000'), 'time to choose');
  r = await say(intent('AMAZON.FallbackIntent'), page.token);
  assert.match(words(r), /kitchen display, customer display, or display music/);
  assert.ok(!r.response.directives, 'the adverts play on');

  r = await say(intent('NextAdvertIntent'), page.token);
  assert.deepStrictEqual(r.response.directives[0].commands, [{ type: 'SetPage', componentId: 'adverts', position: 'relative', value: 1 }]);
  assert.strictEqual(r.response.outputSpeech, undefined);
  film.pop();
  page = (await say(press('refresh'), page.token)).response.directives[0];
  assert.strictEqual(page.type, 'Alexa.Presentation.APL.RenderDocument');
  assert.deepStrictEqual(buttons(page.document.mainTemplate.items[0].items[0].items[1]).map((b) => b.accessibilityLabel), ['Kitchen Display', 'Display Music'], 'one picture: nothing to pause');
  r = await say(intent('NextAdvertIntent'), page.token);
  assert.strictEqual(words(r), 'There is only one advert.');

  // With no adverts the customer's screen has the same bar, on a touch.
  film.pop();
  page = (await say(press('refresh'), page.token)).response.directives[0];
  assert.match(page.token, /^vesopa-play-customer\./);
  const [touch, over] = page.document.mainTemplate.items[0].items;
  assert.deepStrictEqual([touch.type, touch.onPress[0].sequencer, over.id, over.opacity, over.display], ['TouchWrapper', 'bar', 'bar', 0, 'invisible']);

  // Locked: nobody changes it here, and it does not offer to.
  await svc.saveSettings(OFFICE, { locked: true });
  page = (await say(press('refresh'), page.token)).response.directives[0];
  assert.strictEqual(page.document.mainTemplate.items[0].items.length, 1, 'no bar');
  await say(press('choose', 'kitchen'), page.token);
  assert.strictEqual(role(), 'customer');
  assert.match(words(await say(screen('kitchen display', 'kitchen'))), /locked/);
  assert.doesNotMatch(words(await say(intent('AMAZON.FallbackIntent'))), /kitchen/);
  ok('one skill reaches every screen, by touch and by voice, unless the venue has locked it');
}

/** "Alexa, open Customer Display", "... Kitchen Display", "... Display Music": three skills, one address. */
async function threeNames() {
  const { parseSkills } = require('../src/alexa_skills');
  const [CUSTOMER, KITCHEN, MUSIC, BETA] = ['c', 'k', 'm', 'b'].map((x) => `amzn1.ask.skill.${x}`);
  const IDS = `${CUSTOMER}=customer, ${KITCHEN}=kitchen,${MUSIC}=nowplaying,${BETA}`;

  // The setting. A placeholder, or a screen there is not, is never one of ours.
  assert.deepStrictEqual(parseSkills(`${IDS},MUSIC_SKILL_ID=nowplaying,${CUSTOMER}2=garden,,x`).map((x) => [x.id, x.role, x.first, x.link]),
    [[CUSTOMER, 'customer', true, true], [KITCHEN, 'kitchen', false, false], [MUSIC, 'nowplaying', false, false], [BETA, null, false, false]]);
  assert.strictEqual(parseSkills(`${CUSTOMER},${KITCHEN}=kitchen:link`)[1].link, true);
  for (const none of ['', undefined, 'KITCHEN_SKILL_ID=kitchen']) assert.deepStrictEqual(parseSkills(none), []);
  const signed = (id, skillId = IDS) => verifyAlexa({ headers: {}, rawBody: Buffer.from('{}'), body: { ...envelope({}), session: { application: { applicationId: id } } }, skillId });
  for (const id of [CUSTOMER, KITCHEN, MUSIC, BETA]) await assert.rejects(signed(id), /Unsigned/, 'ours: on to the signature');
  for (const id of [`${CUSTOMER}2`, 'MUSIC_SKILL_ID', `${KITCHEN}=kitchen`]) await assert.rejects(signed(id, `${IDS},MUSIC_SKILL_ID=nowplaying`), /Not the Vesopa Play skill/);
  const { createAmazon } = require('../src/alexa_amazon');
  const asked = [];
  const am = createAmazon({ accounts: { grant: async () => 'C' }, skillId: IDS, id: 'A', linking: true, fetchImpl: async (url) => { asked.push(url); return { ok: true, json: async () => ({ access_token: 'T' }) }; } });
  assert.ok(am.ready);
  await am.enable({ code: '1', verifier: 'v', redirect: 'r', office: OFFICE });
  assert.ok(asked[1].endsWith(`/skills/${CUSTOMER}/enablement`), 'Connect Alexa enables the first, without its screen');

  const pool = fakePool();
  let later = 0; // a few seconds between one thing said and the next
  const svc = make({ pool, play: fakePlay(), kitchen: fakeKitchen(), skillId: IDS, verify: false, adverts: async () => [], log: { warn() {} }, tokenKey: 'K', linkFromApp: true, now: () => new Date(Date.now() + later) });
  const { s256 } = require('../src/alexa_link');
  const token = async () => (await svc.accounts.redeem(await svc.accounts.grant(OFFICE, 'm@x.test', 'r', s256('v')), 'r', 'v')).access_token;
  // Amazon gives one Echo another id in each skill, as here.
  const to = (id, request, { echo = 'echo', screen = true, accessToken = null, ring = true } = {}) => {
    const e = envelope(request, { device: `${echo}@${id}`, screen });
    e.session.application.applicationId = e.context.System.application.applicationId = id;
    if (screen) e.context.Viewport = { pixelWidth: 960, pixelHeight: 480 };
    else if (ring) e.context.System.device.supportedInterfaces.AudioPlayer = {};
    if (accessToken) e.context.System.user = { accessToken };
    later += 6000;
    return svc.handle(e);
  };
  const LAUNCH = { type: 'LaunchRequest' };
  const row = (id, echo = 'echo') => pool.db.devices.find((d) => d.device_hash === crypto.createHash('sha256').update(`${echo}@${id}`).digest('hex'));
  const drawnAs = (r) => /vesopa-play-(\w+)/.exec(r.response.directives[0].token)[1];

  // Connected, never opened before: its screen at once, never the question.
  const customers = await token();
  for (const id of [CUSTOMER, KITCHEN, MUSIC]) {
    const r = await to(id, LAUNCH, { echo: 'first', accessToken: customers });
    const want = { [CUSTOMER]: 'customer', [KITCHEN]: 'kitchen', [MUSIC]: 'nowplaying' }[id];
    assert.strictEqual(drawnAs(r), want);
    assert.doesNotMatch(words(r), /What should/);
    assert.deepStrictEqual([row(id, 'first').role, row(id, 'first').skill], [want, want]);
  }
  assert.match(words(await to(BETA, LAUNCH, { echo: 'first', accessToken: customers })), /What should this Echo show/, 'the test skill has no screen of its own');
  pool.db.devices.length = 0;
  ok('each name opens its own screen, the first time too');

  // Not linked: the code's steps, and no Link Account card where there is no account linking.
  let r = await to(KITCHEN, LAUNCH);
  assert.ok(!r.response.card);
  assert.match(words(r), /^Welcome to Kitchen Display\. .*six-digit code/);
  assert.doesNotMatch(JSON.stringify(r), /Alexa app|link your account/);
  assert.ok(r.response.directives[0].datasources.screen.steps.includes('3. Choose Kitchen Display'));
  r = await to(CUSTOMER, LAUNCH);
  assert.strictEqual(r.response.card.type, 'LinkAccount');
  assert.match(JSON.stringify(r), /open Customer Display/);
  // The name beats the screen the code was made for.
  const code = async (role) => intent('LinkIntent', { code: (await svc.createLink(OFFICE, role, 'm@x.test')).code });
  r = await to(KITCHEN, await code('customer'));
  assert.match(words(r), /^Linked\. This Echo is now the Kitchen Display/);
  assert.strictEqual(drawnAs(r), 'kitchen');
  await to(BETA, await code('customer'));
  assert.strictEqual(row(BETA).role, 'customer', 'a skill with no screen of its own goes by the code');
  await svc.unlink(OFFICE, row(BETA).id, true);
  ok('a skill without account linking asks for the code, and shows what its name says');

  // One Echo, three rows: linking another leaves the first alone, and people see one Echo.
  await to(CUSTOMER, LAUNCH, { accessToken: customers });
  await to(MUSIC, await code('nowplaying'));
  const listed = async () => (await svc.echoList(OFFICE)).echos.map((e) => `${e.name}: ${e.names.map((n) => n.skill).sort().join(' ')}`);
  assert.deepStrictEqual(await listed(), ['Echo Show 5: customer kitchen nowplaying']);
  await to(KITCHEN, await code('kitchen'), { echo: 'second' });
  assert.deepStrictEqual(await listed(), ['Echo Show 5: customer kitchen nowplaying', 'Echo Show 5 (2): kitchen'], 'the same name twice is two Echos');
  await svc.rename(OFFICE, row(KITCHEN, 'second').id, 'Pass');
  assert.ok((await svc.devices(OFFICE)).some((d) => d.name === 'Pass'));

  // Changed in Go, by voice or by touch it stays; a refresh does not turn it back; opening does.
  const REFRESH = { type: 'Alexa.Presentation.APL.UserEvent', arguments: ['refresh'] };
  assert.match(words(await to(KITCHEN, intent('ChooseScreenIntent', { screen: 'music screen' }))), /Here is the Now playing/);
  for (let i = 0; i < 2; i++) assert.strictEqual(drawnAs(await to(KITCHEN, REFRESH)), 'nowplaying');
  assert.strictEqual(row(KITCHEN).role, 'nowplaying');
  await to(KITCHEN, intent('OrdersCountIntent'));
  assert.strictEqual(row(KITCHEN).role, 'nowplaying');
  assert.strictEqual(drawnAs(await to(KITCHEN, LAUNCH)), 'kitchen');
  assert.strictEqual(row(KITCHEN).role, 'kitchen');
  // From before there were three: the customer display's, whatever it shows now.
  Object.assign(row(CUSTOMER), { role: 'kitchen', skill: null });
  assert.strictEqual(drawnAs(await to(CUSTOMER, REFRESH, { accessToken: customers })), 'kitchen');
  assert.strictEqual(drawnAs(await to(CUSTOMER, LAUNCH, { accessToken: customers })), 'customer');
  assert.strictEqual(row(CUSTOMER).skill, 'customer');
  ok('opening always shows the name\'s screen; a change in between is not turned back by a refresh');

  // Asked in one breath, with no screen chosen yet (a row from before).
  row(CUSTOMER).role = '';
  assert.match(words(await to(CUSTOMER, intent('ReadyOrdersIntent'), { accessToken: customers })), /Ready to collect: number 11/);
  assert.strictEqual(row(CUSTOMER).role, 'customer');

  // A locked customer display is not changed by speaking, not by another name either.
  await svc.saveSettings(OFFICE, { locked: true });
  await svc.setRole(OFFICE, row(KITCHEN).id, 'customer');
  r = await to(KITCHEN, LAUNCH);
  assert.match(words(r), /it is locked/);
  assert.strictEqual(drawnAs(r), 'customer');
  assert.strictEqual(row(KITCHEN).role, 'customer');
  await svc.saveSettings(OFFICE, { locked: false });
  assert.strictEqual(drawnAs(await to(KITCHEN, LAUNCH)), 'kitchen');
  ok('a locked customer display stays one');

  // Disabling Customer Display in the Alexa app (no token any more), or
  // disconnecting its account, ends its Echos and nobody else's.
  assert.strictEqual((await to(CUSTOMER, LAUNCH)).response.card.type, 'LinkAccount');
  assert.strictEqual(drawnAs(await to(KITCHEN, REFRESH)), 'kitchen');
  await svc.disconnect(OFFICE, (await svc.view(OFFICE)).accounts[0].id);
  assert.ok(!row(CUSTOMER));
  for (const id of [KITCHEN, MUSIC]) assert.ok(row(id));
  // With account linking on the kitchen too, each skill's connection is its own.
  const [a, b] = [await token(), await token()];
  await to(CUSTOMER, LAUNCH, { echo: 'both', accessToken: a });
  await to(KITCHEN, LAUNCH, { echo: 'both', accessToken: b });
  await to(CUSTOMER, LAUNCH, { echo: 'both', accessToken: await token() });
  assert.strictEqual((await svc.view(OFFICE)).accounts.length, 2, 'connected again: only its own older connection is over');
  assert.strictEqual(drawnAs(await to(KITCHEN, LAUNCH, { echo: 'both', accessToken: b })), 'kitchen');
  await svc.unlink(OFFICE, row(CUSTOMER, 'both').id, true);
  assert.ok(row(KITCHEN, 'both'));
  ok('ending one name leaves the Echo\'s others');

  // An Echo with no screen.
  const pop = { echo: 'pop', screen: false };
  r = await to(KITCHEN, await code('customer'), pop);
  assert.match(words(r), /^Linked\. Order sounds are on/);
  assert.strictEqual(r.response.directives[0].type, 'AudioPlayer.Play');
  assert.strictEqual(row(KITCHEN, 'pop').role, 'sounds');
  assert.ok((await svc.devices(OFFICE)).some((d) => d.name === 'Echo speaker' && d.role === 'sounds'));
  await svc.setRole(OFFICE, row(KITCHEN, 'pop').id, 'nowplaying');
  r = await to(KITCHEN, LAUNCH, pop);
  assert.strictEqual(r.response.directives[0].type, 'AudioPlayer.Play');
  assert.strictEqual(row(KITCHEN, 'pop').role, 'sounds');
  assert.match(words(await to(KITCHEN, intent('AMAZON.StopIntent'), pop)), /Order sounds are off/);
  assert.match(words(await to(KITCHEN, intent('NextOrderIntent'), pop)), /number 12/);
  assert.match(words(await to(KITCHEN, LAUNCH, { ...pop, ring: false })), /not switched on for this skill/);
  assert.match(words(await to(CUSTOMER, await code('customer'), pop)), /^Linked\. The Customer Display needs an Echo with a screen/);
  r = await to(CUSTOMER, LAUNCH, pop);
  assert.match(words(r), /needs an Echo with a screen/);
  assert.strictEqual(r.response.shouldEndSession, true);
  await svc.setRole(OFFICE, row(CUSTOMER, 'pop').id, 'sounds');
  assert.strictEqual((await to(CUSTOMER, LAUNCH, pop)).response.directives[0].type, 'AudioPlayer.Play', 'given order sounds in Go: it rings');
  assert.match(words(await to(MUSIC, await code('nowplaying'), pop)), /choose the music in Vesopa Go/);
  await svc.setRole(OFFICE, row(MUSIC, 'pop').id, 'sounds');
  r = await to(MUSIC, LAUNCH, pop);
  assert.match(words(r), /^Display Music shows the song on an Echo with a screen/);
  assert.strictEqual(r.response.directives[0].type, 'AudioPlayer.Stop');
  assert.strictEqual(row(MUSIC, 'pop').role, 'nowplaying');
  ok('with no screen: the kitchen rings for orders, the others say what they need');

  // Nothing said or shown tells people the old name.
  for (const f of ['play_alexa.js', 'alexa_pages.js', 'welsh/cy.json', '../public/play.js']) assert.doesNotMatch(require('fs').readFileSync(require('path').join(__dirname, '../src', f), 'utf8'), /Vesopa Screen"/);
  assert.match(JSON.stringify(await to(MUSIC, intent('AMAZON.HelpIntent'))), /ask Display Music/);
}

/** One Echo is one line on the list, whatever Amazon calls it (src/alexa_echos.js). */
async function oneEcho() {
  const [CUSTOMER, KITCHEN, MUSIC] = ['c', 'k', 'm'].map((x) => `amzn1.ask.skill.${x}`);
  const LAUNCH = { type: 'LaunchRequest' };
  const REFRESH = { type: 'Alexa.Presentation.APL.UserEvent', arguments: ['refresh'] };
  const SHOW5 = [960, 480]; const SHOW8 = [1280, 800];
  let clock = new Date('2026-12-24T09:00:00Z');
  const wait = (minutes) => { clock = new Date(clock.getTime() + minutes * 60000); };
  const world = () => {
    const pool = fakePool();
    const svc = make({ pool, play: fakePlay(), kitchen: fakeKitchen(), skillId: `${CUSTOMER}=customer,${KITCHEN}=kitchen,${MUSIC}=nowplaying`, verify: false, adverts: async () => [], log: { warn(...x) { throw new Error(x.join(' ')); } }, tokenKey: 'K', brandFor: async () => ({ colours: { primary: '#7A1F2B' }, logo: null }), linkFromApp: true, now: () => clock });
    const to = async (id, request, device, { size = SHOW5, accessToken = null, user = null } = {}) => {
      const e = envelope(request, { device, screen: Boolean(size) });
      e.session.application.applicationId = e.context.System.application.applicationId = id;
      if (size) e.context.Viewport = { pixelWidth: size[0], pixelHeight: size[1] };
      if (accessToken || user) e.context.System.user = { ...(accessToken ? { accessToken } : {}), ...(user ? { userId: user } : {}) };
      return svc.handle(e);
    };
    const link = async (id, role, device, o = {}) => { const { code } = await svc.createLink(OFFICE, role, 'm@x.test', o.key); return to(id, intent('LinkIntent', { code }), device, o); };
    const { s256 } = require('../src/alexa_link');
    const token = async () => (await svc.accounts.redeem(await svc.accounts.grant(OFFICE, 'm@x.test', 'r', s256('v')), 'r', 'v')).access_token;
    const list = async () => (await svc.echoList(OFFICE)).echos.map((e) => [e.names.map((n) => n.skill).sort().join(' '), e.now.role]);
    const older = async () => (await svc.echoList(OFFICE)).older_echos.length;
    return { pool, svc, to, link, token, list, older, db: pool.db };
  };

  // The owner's own list: three rows from before all this, one Echo Show 5 and Amazon's simulator.
  let w = world();
  let t = await w.token();
  const linkId = w.db.accounts[0].id;
  const row = (id, device, o) => w.db.devices.push({ id, office: OFFICE, device_hash: crypto.createHash('sha256').update(device).digest('hex'), role: 'customer', name: null, linked_by: 'm@x.test', link_id: linkId, till: null, skill: null, echo: null, user_hash: null, shape: null, ...o });
  w.db.nextId = 100;
  row(1, 'old', { linked_at: new Date('2026-12-22T22:10:00Z'), last_seen: new Date('2026-12-22T22:16:39Z') });
  row(2, 'real', { linked_at: new Date('2026-12-22T22:20:00Z'), last_seen: new Date('2026-12-22T23:46:00Z') });
  row(3, 'simulator', { linked_at: new Date('2026-12-23T01:00:00Z'), last_seen: new Date('2026-12-23T20:00:00Z'), shape: '1280x800' });
  assert.deepStrictEqual([(await w.list()).length, await w.older()], [2, 1], 'the one never seen again is left out');
  await w.to(CUSTOMER, LAUNCH, 'real', { accessToken: t, user: 'U1' });
  assert.deepStrictEqual((await w.svc.echoList(OFFICE)).echos.map((e) => e.kind).sort(), ['Echo Show 5', 'Echo Show 8']);
  assert.strictEqual(w.db.devices.length, 3, 'nothing that cannot be proven dead is removed');
  // One that speaks again is back.
  await w.to(CUSTOMER, LAUNCH, 'old', { accessToken: t, user: 'U1' });
  assert.deepStrictEqual([(await w.list()).length, await w.older()], [3, 0]);
  ok('rows an Echo left behind are kept apart, and come back if it speaks');

  // The skill switched off and on again: a new Echo and a new user, for Amazon.
  w = world(); t = await w.token();
  await w.to(CUSTOMER, LAUNCH, 'a1', { accessToken: t, user: 'U1' });
  await w.to(CUSTOMER, LAUNCH, 'b1', { accessToken: t, user: 'U1' });
  await w.svc.rename(OFFICE, w.db.devices[0].id, 'Bar');
  assert.strictEqual((await w.list()).length, 2, 'two Echos of one account are two');
  wait(60 * 24 * 3);
  assert.strictEqual((await w.list()).length, 2, 'and stay two while they are asleep');
  await w.to(CUSTOMER, LAUNCH, 'a2', { accessToken: t, user: 'U2' });
  assert.strictEqual(w.db.devices.length, 1, 'the account has a new user: both rows are from before');
  assert.ok(!JSON.stringify(w.db.devices).includes('U2'), 'kept hashed');
  await w.to(CUSTOMER, LAUNCH, 'b2', { accessToken: t, user: 'U2' });
  assert.strictEqual(w.db.devices.length, 2);
  // One only, with a name: it keeps it.
  w = world(); t = await w.token();
  await w.to(CUSTOMER, LAUNCH, 'a1', { accessToken: t, user: 'U1' });
  await w.svc.rename(OFFICE, w.db.devices[0].id, 'Bar');
  await w.link(KITCHEN, 'kitchen', 'ak', { user: 'K1' });
  await w.to(CUSTOMER, LAUNCH, 'a2', { accessToken: t, user: 'U2' });
  assert.deepStrictEqual((await w.svc.echoList(OFFICE)).echos.map((e) => [e.name, e.names.length]), [['Bar', 2]], 'the same Echo, with its name and its other skill');
  // Another connection, or another skill, proves nothing.
  const other = await w.token();
  await w.to(CUSTOMER, LAUNCH, 'z', { accessToken: other, user: 'U9', size: SHOW8 });
  wait(1);
  await w.link(MUSIC, 'nowplaying', 'zm', { user: 'M9', size: SHOW8 });
  assert.strictEqual(w.db.devices.length, 4);
  // Connected again from the Alexa app is a new connection by the same person: older after a night, not removed.
  wait(60 * 13);
  await w.to(CUSTOMER, LAUNCH, 'a3', { accessToken: await w.token(), user: 'U3' });
  assert.deepStrictEqual([(await w.list()).length, await w.older(), w.db.devices.length], [2, 1, 5]);
  assert.deepStrictEqual((await w.svc.echoList(OFFICE)).echos.map((e) => e.names.length), [2, 2]);
  ok('a skill switched off and on again leaves one Echo, and never touches one that is only asleep');

  // What a name is taken to be on: the Echo of its size used last, without that name.
  w = world();
  await w.link(CUSTOMER, 'customer', 'c1');
  await w.link(CUSTOMER, 'customer', 'c8', { size: SHOW8 });
  wait(1);
  await w.link(KITCHEN, 'kitchen', 'k1');
  assert.deepStrictEqual(await w.list(), [['customer kitchen', 'kitchen'], ['customer', 'customer']]);
  let [e1, e8] = (await w.svc.echoList(OFFICE)).echos;
  assert.strictEqual(e1.kind, 'Echo Show 5');
  // The apps from before read `devices`: one line each, the row in use; its actions are the Echo's.
  const [d1] = await w.svc.devices(OFFICE);
  assert.deepStrictEqual([d1.id, d1.role, d1.echo, d1.name], [e1.now.id, 'kitchen', e1.key, 'Echo Show 5']);
  await w.svc.setTill(OFFICE, d1.id, 't1');
  assert.deepStrictEqual(w.db.devices.map((d) => d.till), ['t1', null, 't1']);
  await w.svc.setTill(OFFICE, d1.id, null);
  await w.svc.setRole(OFFICE, d1.id, 'nowplaying');
  assert.deepStrictEqual((await w.svc.devices(OFFICE)).map((d) => d.role), ['nowplaying', 'customer']);
  wait(1);
  await w.to(CUSTOMER, LAUNCH, 'c1');
  assert.strictEqual((await w.svc.echoList(OFFICE)).echos[0].now.role, 'customer', 'what it shows now is the name used last');
  // A second Echo Show 5 that shows its page while the other name is on: two, not one.
  wait(1);
  await w.link(MUSIC, 'nowplaying', 'm1');
  assert.strictEqual((await w.list())[0][0], 'customer kitchen nowplaying');
  wait(1);
  await w.to(CUSTOMER, REFRESH, 'c1');
  assert.deepStrictEqual((await w.list()).map((x) => x[0]), ['customer kitchen', 'customer', 'nowplaying']);
  // The owner's word: together again, and apart.
  [e1, e8] = (await w.svc.echoList(OFFICE)).echos;
  const music = w.db.devices.find((d) => d.skill === 'nowplaying');
  await w.svc.setEcho(OFFICE, music.id, e1.key);
  assert.strictEqual((await w.list())[0][0], 'customer kitchen nowplaying');
  wait(1);
  await w.to(CUSTOMER, REFRESH, 'c1');
  assert.strictEqual((await w.list()).length, 2, 'the owner said so');
  await assert.rejects(w.svc.setEcho(OFFICE, w.db.devices[0].id, e8.key), (e) => e.status === 409 && /same name/.test(e.message));
  await assert.rejects(w.svc.setEcho(OFFICE, music.id, e8.key), (e) => e.status === 409 && /different size/.test(e.message));
  await assert.rejects(w.svc.setEcho(OFFICE, music.id, 'x-nobody'), (e) => e.status === 404);
  await assert.rejects(w.svc.setEcho('else@x.test', music.id, 'own'), (e) => e.status === 404);
  await w.svc.setEcho(OFFICE, music.id, 'own');
  await w.to(MUSIC, LAUNCH, 'm1');
  assert.strictEqual((await w.list()).length, 3, 'and opening it does not put them together again');
  await w.svc.setEcho(OFFICE, music.id, (await w.svc.echoList(OFFICE)).echos[0].key);
  // One name off it, then all of it.
  await w.svc.unlink(OFFICE, music.id, true);
  assert.strictEqual((await w.list())[0][0], 'customer kitchen');
  await w.svc.unlink(OFFICE, (await w.svc.devices(OFFICE))[0].id);
  assert.deepStrictEqual(await w.list(), [['customer', 'customer']]);
  assert.strictEqual(w.db.devices.length, 1);
  ok('one Echo with several names is one line: guessed once, put right by the owner, unlinked whole');

  // A code made for a particular Echo settles it, however recently others were used.
  w = world();
  await w.link(CUSTOMER, 'customer', 'c1');
  await w.link(CUSTOMER, 'customer', 'c2');
  wait(5);
  const [first, second] = (await w.svc.echoList(OFFICE)).echos;
  await w.to(CUSTOMER, LAUNCH, 'c2');
  await w.link(KITCHEN, 'kitchen', 'k1', { key: first.key });
  assert.deepStrictEqual((await w.list()).map((x) => x[0]), ['customer kitchen', 'customer']);
  // Made for it again, with a name it has: that row's place is taken, but it is kept.
  wait(5);
  const [again] = (await w.svc.echoList(OFFICE)).echos;
  await w.link(KITCHEN, 'kitchen', 'k1-new', { key: again.key });
  assert.deepStrictEqual([(await w.list()).map((x) => x[0]), await w.older(), w.db.devices.length], [['customer kitchen', 'customer'], 1, 4]);
  // Said to an Echo of another size: not the one it was made for.
  await w.link(MUSIC, 'nowplaying', 'm8', { key: (await w.svc.echoList(OFFICE)).echos[0].key, size: SHOW8 });
  assert.deepStrictEqual((await w.list()).map((x) => x[0]), ['customer kitchen', 'customer', 'nowplaying']);
  await assert.rejects(w.svc.createLink(OFFICE, 'kitchen', 'x', 'nope'), (e) => e.status === 404);
  assert.strictEqual((await w.svc.createLink(OFFICE, 'nowplaying', 'x', second.key)).say, 'Display Music');
  ok('a code made for one Echo is that Echo\'s');

  // What Go reads.
  const v = await w.svc.view(OFFICE);
  assert.deepStrictEqual(Object.keys(v.echos[0]).sort(), ['key', 'kind', 'linked_at', 'name', 'named', 'names', 'now', 'roles', 'screen', 'till']);
  assert.deepStrictEqual(Object.keys(v.echos[0].now).sort(), ['id', 'last_seen', 'ringing', 'role', 'skill']);
  assert.deepStrictEqual(v.echos[0].names.map((n) => n.name).sort(), ['Customer Display', 'Kitchen Display']);
  assert.deepStrictEqual(Object.keys(v.older_echos[0]).sort(), ['id', 'kind', 'last_seen', 'name']);
  assert.deepStrictEqual(v.devices.map((d) => d.echo), v.echos.map((e) => e.key));
  await w.svc.unlink(OFFICE, v.older_echos[0].id);
  assert.deepStrictEqual([(await w.list()).length, await w.older()], [3, 0], 'removing an older one takes only that');
}

/** Connecting from the Alexa app: the whole trip, through the real routes. */
async function fromTheAlexaApp() {
  const express = require('express');
  const { linkRoutes, authorizeInGo, s256, REDIRECTS } = require('../src/alexa_link');
  const pool = fakePool();
  const user = { id: 7, email: 'manager@x.test', name: 'M', role: 'office' };
  // Alexa's own application at auth.vesopa.com, stood in for.
  let returnTo;
  let claims = { sub: 'sub', email: 'manager@x.test', email_verified: true };
  const client = {
    enabled: true,
    begin: (o) => { returnTo = o.returnTo; return { url: 'https://auth.vesopa.com/oauth/authorize?x=1' }; },
    complete: async (q) => { if (q.error) throw new Error(q.error); return { claims, returnTo }; },
  };
  const mk = (over = {}) => createAlexa({ pool, play: fakePlay(), kitchen: fakeKitchen(), skillId: SKILL, verify: false, adverts: async () => [], log: { warn() {} }, tokenKey: 'K', linkFromApp: true, fetchImpl: (...a) => fetchImpl(...a), amazon: { id: 'AMZ-ID', secret: '', stage: 'development' }, ...over });
  const svc = mk();
  let sites = [{ id: 1, name: 'Tom & Co', contact_email: OFFICE, status: 'active', home: true }, { id: 2, name: '<b>Two</b>', contact_email: 'two@x.test', status: 'active' }];
  let refused = false;
  const app = express();
  const amazon = [];
  let regions = {};
  const fetchImpl = async (url, o) => {
    amazon.push({ url, body: o.body, headers: o.headers });
    if (url === 'https://api.amazon.com/auth/o2/token') return { ok: true, status: 200, json: async () => ({ access_token: 'LWA' }) };
    const status = regions[new URL(url).host] || 403;
    return { ok: status < 300, status, json: async () => ({ message: 'wrong region' }) };
  };
  app.use(linkRoutes({
    pool, svc, secret: 'CLIENT-SECRET', client, playClient: client, find: async () => user, sitesOf: async () => ({ sites, refused }),
  }));
  const server = app.listen(0);
  await new Promise((go) => server.once('listening', go));
  const base = `http://127.0.0.1:${server.address().port}`;
  const get = (p, headers = {}) => fetch(base + p, { headers, redirect: 'manual' });
  const post = (p, body, headers = {}) => fetch(base + p, { method: 'POST', body: new URLSearchParams(body), headers, redirect: 'manual' });
  const redirect = [...REDIRECTS][0];
  const VERIFIER = 'v'.repeat(43);
  const start = (o = {}) => get(`/alexa/link?${new URLSearchParams({ client_id: 'vesopa-play-alexa', response_type: 'code', state: 'AMZ', redirect_uri: redirect, code_challenge: s256(VERIFIER), code_challenge_method: 'S256', ...o })}`);
  // Which venues, by role and site list, from the back office's own rules.
  const { sitesToConnect } = require('../src/alexa_link');
  const db = (perms, email = 'a@x.test') => ({
    async query(sql) {
      if (/bo_user_roles/.test(sql)) return [perms ? [{ permissions: JSON.stringify(perms) }] : []];
      if (/SELECT office_id/.test(sql)) return [[{ office_id: 1 }]];
      if (/bo_user_sites/.test(sql)) return [[{ id: 3, name: 'Paused', contact_email: 'p@x.test', status: 'paused' }]];
      if (/WHERE id = \?/.test(sql) && /FROM offices/.test(sql)) return [[{ id: 1, name: 'Tom & Co', contact_email: OFFICE, status: 'active' }]];
      if (/demo_of IN/.test(sql)) return [[]];
      if (/SELECT email, role FROM backoffice_users/.test(sql)) return [[{ email, role: 'office' }]];
      if (/COUNT/.test(sql)) return [[{ n: 1 }]];
      if (/FROM bo_support_staff WHERE/.test(sql)) return [email === 'help@x.test' ? [{ email }] : []];
      if (/FROM offices/.test(sql)) return [[{ id: 1, name: 'Tom & Co', contact_email: OFFICE, status: 'active' }, { id: 9, name: 'Nine', contact_email: 'n@x.test', status: 'active' }]];
      return [[]];
    },
  });
  const ids = async (...a) => (await sitesToConnect(db(...a), { id: 7, role: 'office' })).sites.map((s) => s.id);
  assert.deepStrictEqual(await ids(null), [1]);
  assert.deepStrictEqual(await ids(['play.music.connect']), [1]);
  assert.deepStrictEqual(await ids(['play.music']), []);
  assert.deepStrictEqual(await ids(null, 'help@x.test'), [1, 9]);

  const log = console.log; const warn = console.warn;
  console.warn = () => {};
  try {
    // Only Amazon's own return addresses, and only from the browser that began.
    for (const bad of [{ redirect_uri: 'https://evil.test/' }, { redirect_uri: `${redirect}x` }, { client_id: 'other' }]) {
      const r = await start(bad);
      assert.strictEqual(r.status, 400);
      assert.strictEqual(r.headers.get('location'), null);
    }
    const begin = async () => {
      const r = await start();
      assert.strictEqual(r.status, 303);
      const set = r.headers.get('set-cookie');
      assert.match(set, /HttpOnly; Secure; SameSite=Lax/);
      return { cookie: set.split(';')[0], trip: returnTo };
    };
    let t = await begin();
    assert.strictEqual((await get('/alexa/callback?code=1&state=2')).status, 400);
    let r = await get('/alexa/callback?code=1&state=2', { cookie: t.cookie });
    let html = await r.text();
    assert.strictEqual(r.status, 200);
    assert.ok(!/vesopa_bo/.test(r.headers.get('set-cookie') || ''));
    assert.match(html, /Connect Alexa to your venue/);
    // Amazon must send PKCE; without it, it is told so at its own address.
    for (const bad of [{ code_challenge: '' }, { code_challenge_method: 'plain' }]) assert.match((await start(bad)).headers.get('location'), /^https:\/\/pitangui\.amazon\.com\/.*error=invalid_request/);
    // An address Vesopa has not confirmed matches nobody; saying no connects nothing.
    claims = { ...claims, email_verified: false };
    assert.strictEqual((await get('/alexa/callback?code=1&state=2', { cookie: t.cookie })).status, 403);
    claims = { ...claims, email_verified: true };
    assert.match(await (await get('/alexa/callback?error=access_denied&state=2')).text(), /Nothing was connected/);
    assert.ok(!html.includes('<b>Two</b>'));
    ok('the Alexa app\'s sign-in: Amazon\'s addresses only, one browser, no back-office session');

    // Not a site of theirs; another browser; Cancel; a role without it.
    assert.strictEqual((await post('/alexa/link/allow', { trip: t.trip, office: 99, answer: 'allow' }, { cookie: t.cookie })).status, 400);
    assert.strictEqual((await post('/alexa/link/allow', { trip: t.trip, office: 1, answer: 'allow' })).status, 400);
    r = await post('/alexa/link/allow', { trip: t.trip, office: 1, answer: 'cancel' }, { cookie: t.cookie });
    assert.match(r.headers.get('location'), /error=access_denied&state=AMZ/);
    refused = true; t = await begin();
    assert.strictEqual((await get('/alexa/callback?code=1&state=2', { cookie: t.cookie })).status, 403);
    assert.strictEqual((await post('/alexa/link/allow', { trip: t.trip, office: 1, answer: 'allow' }, { cookie: t.cookie })).status, 400);
    refused = false;
    assert.strictEqual(pool.db.accounts.length, 0);
    ok('only a venue they manage, with the right role; Cancel goes back to Amazon');

    const connect = async (office) => {
      const s = await begin();
      await get('/alexa/callback?code=1&state=2', { cookie: s.cookie });
      console.log = () => {};
      const a = await post('/alexa/link/allow', { trip: s.trip, office, answer: 'allow' }, { cookie: s.cookie });
      console.log = log;
      const u = new URL(a.headers.get('location'));
      assert.strictEqual(u.searchParams.get('state'), 'AMZ');
      assert.ok(u.href.startsWith(redirect));
      // One answer per trip.
      assert.strictEqual((await post('/alexa/link/allow', { trip: s.trip, office, answer: 'allow' }, { cookie: s.cookie })).status, 400);
      return u.searchParams.get('code');
    };
    const basic = (s) => ({ authorization: `Basic ${Buffer.from(`vesopa-play-alexa:${s}`).toString('base64')}` });
    const swap = (code, h = basic('CLIENT-SECRET'), uri = redirect, v = VERIFIER) => post('/alexa/token', { grant_type: 'authorization_code', code, redirect_uri: uri, code_verifier: v }, h);
    const code = await connect(1);
    assert.ok(!JSON.stringify(pool.db.accounts).includes(code));
    assert.strictEqual((await swap(code, basic('wrong'))).status, 401);
    assert.strictEqual((await swap(code, {})).status, 401);
    assert.strictEqual((await swap(code, basic('CLIENT-SECRET'), 'https://layla.amazon.com/other')).status, 400);
    assert.strictEqual((await swap(code, basic('CLIENT-SECRET'), redirect, 'w'.repeat(43))).status, 400, 'PKCE: the wrong verifier');
    r = await swap(code);
    assert.strictEqual(r.status, 200);
    const tok = await r.json();
    assert.strictEqual((await swap(code)).status, 400);
    assert.ok(!JSON.stringify(pool.db.accounts).includes(tok.refresh_token));
    const again = await (await post('/alexa/token', { grant_type: 'refresh_token', refresh_token: tok.refresh_token, client_id: 'vesopa-play-alexa', client_secret: 'CLIENT-SECRET' })).json();
    assert.strictEqual(again.refresh_token, tok.refresh_token);
    assert.strictEqual((await post('/alexa/token', { grant_type: 'refresh_token', refresh_token: 'x' }, basic('CLIENT-SECRET'))).status, 400);
    ok('Amazon\'s tokens: client secret needed, a code works once, renewing keeps the connection');

    // The token opens nothing else on this server.
    for (const guard of ['requireAuth', 'requireTerminal']) {
      let status = 0;
      await require('../src/auth')[guard]('K')({ headers: { authorization: `Bearer ${tok.access_token}` }, url: '/' }, { status(s) { status = s; return this; }, json() {} }, () => { status = 200; });
      assert.strictEqual(status, 401, guard);
    }

    const say = (token, request, o) => { const e = envelope(request, o); if (token) e.context.System.user = { accessToken: token }; return svc.handle(e); };
    // Before anybody has linked, Amazon may refuse its card: the code alone.
    const fresh = await mk({ pool: fakePool() }).handle(envelope({ type: 'LaunchRequest' }));
    assert.ok(!fresh.response.card);
    assert.match(words(fresh), /six-digit code/);
    // Not connected: told how, with Amazon's own card in the Alexa app.
    r = await say(null, { type: 'LaunchRequest' });
    assert.strictEqual(r.response.card.type, 'LinkAccount');
    assert.match(words(r), /Alexa app/);
    // Connected: each Echo is asked for its screen, by touch or by voice.
    r = await say(tok.access_token, { type: 'LaunchRequest' });
    assert.match(words(r), /connected to Tom & Co/);
    assert.deepStrictEqual(r.response.directives[0].datasources.screen.choices.map((c) => c.role), ['kitchen', 'customer', 'nowplaying']);
    assert.match(words(await say(tok.access_token, intent('ChooseScreenIntent', { screen: 'garden' }))), /which one/i);
    r = await say(tok.access_token, { type: 'Alexa.Presentation.APL.UserEvent', arguments: ['choose', 'kitchen'] });
    assert.match(words(r), /now the kitchen/i);
    r = await say(tok.access_token, intent('ChooseScreenIntent', { screen: 'customer display' }), { device: 'echo-2' });
    assert.match(words(r), /now the customer/i);
    // Another screen by voice (owner, 2026-12-23), unless the venue locks the customer's.
    assert.match(words(await say(tok.access_token, intent('ChooseScreenIntent', { screen: 'kitchen screen' }), { device: 'echo-2' })), /Here is the Kitchen Display/);
    assert.match(words(await say(tok.access_token, intent('ChooseScreenIntent', { screen: 'customer display' }), { device: 'echo-2' })), /Here is the Customer Display/);
    await svc.saveSettings(OFFICE, { locked: true });
    assert.match(words(await say(tok.access_token, intent('ChooseScreenIntent', { screen: 'kitchen' }), { device: 'echo-2' })), /locked/);
    await svc.saveSettings(OFFICE, { locked: false });
    assert.match(words(await say(tok.access_token, { type: 'LaunchRequest' }, { device: 'dot', screen: false })), /Late Service/);
    ok('each Echo chooses its screen by touch or voice; a venue may lock the customer\'s');

    // Connected again to the same venue: the Echos keep their screens.
    const tok2 = await (await swap(await connect(1))).json();
    r = await say(tok2.access_token, { type: 'LaunchRequest' });
    assert.match(words(r), /waiting/);
    assert.strictEqual((await svc.view(OFFICE)).accounts.length, 1);
    r = await say(tok2.access_token, { type: 'LaunchRequest' }, { device: 'echo-2' });
    assert.match(words(r), /Welcome to Tom/);
    // Another venue: the old one shows nothing more.
    const tok3 = await (await swap(await connect(2))).json();
    r = await say(tok3.access_token, { type: 'LaunchRequest' });
    assert.match(words(r), /What should this Echo show/);
    assert.strictEqual((await svc.view(OFFICE)).accounts.length, 0);
    await say(tok3.access_token, intent('ChooseScreenIntent', { screen: 'kitchen' }));
    ok('connecting again keeps the screens; another venue starts afresh');

    // Disabled in the Alexa app (no token), then disconnected in Go.
    r = await say(null, intent('NextOrderIntent'));
    assert.strictEqual(r.response.card.type, 'LinkAccount');
    const [a] = (await svc.view('two@x.test')).accounts;
    assert.strictEqual(a.linked_by, 'manager@x.test');
    assert.ok(!('refresh_hash' in a) || a.refresh_hash === undefined);
    await svc.disconnect(OFFICE, a.id);
    assert.strictEqual((await svc.view('two@x.test')).accounts.length, 1, 'another venue cannot disconnect it');
    await svc.disconnect('two@x.test', a.id);
    assert.strictEqual((await say(tok3.access_token, { type: 'LaunchRequest' })).response.card.type, 'LinkAccount');
    ok('disabling in the Alexa app, or Disconnect in Go, ends it at once');

    // Allow in Vesopa Go, which the Alexa app opened.
    const wanted = { client_id: 'vesopa-play-alexa', response_type: 'code', state: 'A B', redirect_uri: redirect, code_challenge: s256(VERIFIER), code_challenge_method: 'S256' };
    await assert.rejects(authorizeInGo(svc, OFFICE, 'till 1', { ...wanted, allow: true, redirect_uri: 'https://evil.test/' }), (e) => e.status === 400);
    assert.match((await authorizeInGo(svc, OFFICE, 'till 1', wanted)).url, /error=access_denied&state=A\+B/);
    const go = new URL((await authorizeInGo(svc, OFFICE, 'till 1', { ...wanted, allow: true })).url);
    assert.strictEqual((await swap(go.searchParams.get('code'))).status, 200);
    assert.deepStrictEqual((await svc.view(OFFICE)).accounts.map((x) => x.linked_by), ['till 1']);
    ok('Allow in Vesopa Go: the same code, to Amazon only');

    // play.vesopa.com/alexa. (fetch will not set Host, so x-forwarded-host.)
    const on = { 'x-forwarded-host': 'play.vesopa.com' };
    const cookieOf = (x) => x.headers.get('set-cookie').split(';')[0];
    assert.strictEqual((await get('/alexa')).headers.get('location'), 'https://play.vesopa.com/alexa');
    assert.match(await (await get('/alexa', on)).text(), /Sign in with Vesopa/);
    r = await get('/alexa/start', on);
    const before = cookieOf(r);
    assert.strictEqual((await get('/alexa/callback?code=1&state=2', on)).status, 400, 'another browser');
    r = await get('/alexa/callback?code=1&state=2', { ...on, cookie: before });
    const me = { ...on, cookie: cookieOf(r) };
    assert.notStrictEqual(me.cookie, before);
    const open = async (q = '') => (await get(`/alexa${q}`, me)).text();
    const go1 = await say((await (await swap(await connect(1))).json()).access_token, intent('ChooseScreenIntent', { screen: 'kitchen' }), { device: 'echo-9' });
    assert.match(words(go1), /now the kitchen/i);
    html = await open();
    assert.match(html, /Alexa at Tom &#38; Co/);
    assert.ok(!html.includes('<b>Two</b>'));
    const csrf = /name="csrf" value="([^"]+)"/.exec(html)[1];
    const act = (o, h = me) => post('/alexa/do', { csrf, site: 1, ...o }, h);
    const echo9 = pool.db.devices.find((d) => d.office === OFFICE);
    assert.strictEqual((await act({ act: 'role', id: echo9.id, role: 'customer', csrf: 'x' })).status, 403);
    assert.strictEqual((await act({ act: 'role', id: echo9.id, role: 'customer', site: 99 })).status, 403);
    await act({ act: 'role', id: echo9.id, role: 'customer', site: 2 });
    assert.strictEqual(echo9.role, 'kitchen', 'another venue cannot change it');
    assert.strictEqual((await act({ act: 'role', id: echo9.id, role: 'customer' })).headers.get('location'), '/alexa?site=1&done=role');
    await act({ act: 'name', id: echo9.id, name: '  <i>Bar</i> ' });
    assert.strictEqual(echo9.role, 'customer');
    html = await open('?done=name');
    assert.match(html, /&#60;i&#62;Bar/);
    assert.match(html, /Name saved/);
    assert.ok(!(await open('?done=constructor')).includes('role="status"'));
    ok('play.vesopa.com/alexa: signed in, their venues only, change and name an Echo');

    await act({ act: 'settings', look: 'venue', adverts: '1', locked: '1' });
    assert.deepStrictEqual((await svc.looks(OFFICE)).settings, { look: 'venue', motion: false, adverts: true, sounds: false, locked: true });
    html = await open('?done=settings');
    assert.match(html, /value="venue" checked/);
    assert.ok(!/name="motion" value="1" checked/.test(html) && /name="adverts" value="1" checked/.test(html));
    const app = await get('/alexa/app?client_id=vesopa-play-alexa&state=a%26b', on);
    assert.strictEqual(app.headers.get('location'), 'https://backoffice.vesopaepos.com/alexa/link?client_id=vesopa-play-alexa&state=a%26b');
    ok("play.vesopa.com/alexa: the screens' look; a phone without Go is sent to the web page");

    // Connect from there: Amazon agrees, and the skill is enabled in the right region.
    r = await act({ act: 'connect' });
    const ap = new URL(r.headers.get('location'));
    assert.strictEqual(ap.origin + ap.pathname, 'https://www.amazon.com/ap/oa');
    assert.strictEqual((await get('/alexa/return?code=C&state=wrong', me)).status, 400);
    regions = { 'api.amazonalexa.com': 201 };
    r = await get(`/alexa/return?code=C&state=${ap.searchParams.get('state')}`, me);
    assert.strictEqual(r.headers.get('location'), '/alexa?site=1&done=connected');
    assert.deepStrictEqual(amazon.map((x) => new URL(x.url).host), ['api.amazon.com', 'api.eu.amazonalexa.com', 'api.amazonalexa.com']);
    // PKCE to Amazon as well: no client secret needed.
    assert.strictEqual(s256(new URLSearchParams(amazon[0].body).get('code_verifier')), ap.searchParams.get('code_challenge'));
    assert.ok(!new URLSearchParams(amazon[0].body).has('client_secret'));
    const sent = JSON.parse(amazon[2].body);
    assert.strictEqual(sent.stage, 'development');
    const { authCode, authCodeVerifier, redirectUri } = sent.accountLinkRequest;
    assert.strictEqual((await swap(authCode, basic('CLIENT-SECRET'), redirectUri, authCodeVerifier)).status, 200);
    // Amazon says no everywhere: said plainly, nothing connected.
    regions = {};
    const n = (await svc.view(OFFICE)).accounts.length;
    r = await act({ act: 'connect' });
    r = await get(`/alexa/return?code=C&state=${new URL(r.headers.get('location')).searchParams.get('state')}`, me);
    assert.strictEqual(r.status, 502);
    assert.strictEqual((await svc.view(OFFICE)).accounts.length, n);
    // Connect Alexa in Vesopa Go: Amazon's Alexa app asks, no Vesopa sign-in.
    const begun = svc.amazon.startInGo(OFFICE, 'till 1');
    const inApp = new URL(begun.app);
    assert.strictEqual(inApp.origin + inApp.pathname, 'https://alexa.amazon.com/spa/skill-account-linking-consent');
    assert.deepStrictEqual(['fragment', 'client_id', 'scope', 'skill_stage', 'response_type', 'redirect_uri', 'state'].map((k) => inApp.searchParams.get(k)),
      ['skill-account-linking-consent', 'AMZ-ID', 'alexa::skills:account_linking', 'development', 'code', 'https://play.vesopa.com/alexa/app', begun.state]);
    assert.strictEqual(new URL(begun.web).host, 'www.amazon.com');
    await assert.rejects(svc.amazon.finishInGo('two@x.test', { state: begun.state, code: 'C' }), (e) => e.status === 400, 'another venue');
    await assert.rejects(svc.amazon.finishInGo(OFFICE, { state: 'x', code: 'C' }), (e) => e.status === 400);
    regions = { 'api.eu.amazonalexa.com': 201 };
    amazon.length = 0;
    assert.deepStrictEqual(await svc.amazon.finishInGo(OFFICE, { state: begun.state, code: 'C' }), { connected: true });
    const goLink = JSON.parse(amazon[1].body).accountLinkRequest;
    assert.strictEqual((await swap(goLink.authCode, basic('CLIENT-SECRET'), goLink.redirectUri, goLink.authCodeVerifier)).status, 200);
    await assert.rejects(svc.amazon.finishInGo(OFFICE, { state: begun.state, code: 'C' }), (e) => e.status === 400, 'once');
    assert.deepStrictEqual(await svc.amazon.finishInGo(OFFICE, { state: svc.amazon.startInGo(OFFICE, 't').state }), { connected: false }, 'Cancel at Amazon');
    regions = {};
    await assert.rejects(svc.amazon.finishInGo(OFFICE, { state: svc.amazon.startInGo(OFFICE, 't').state, code: 'C' }), (e) => e.status === 502);
    assert.throws(() => mk({ linkFromApp: false }).amazon.startInGo(OFFICE, 't'), (e) => e.status === 503);
    assert.strictEqual((await svc.view(OFFICE)).can_connect, true);
    // A browser that opened Amazon's answer hands it to Go.
    assert.strictEqual((await get('/alexa/app?code=C&state=a%26b', on)).headers.get('location'), 'vesopago://alexa?code=C&state=a%26b');
    ok('Connect Alexa in Vesopa Go: agreed in the Alexa app, finished by the venue that asked');

    // A role taken away counts at once; signing out ends it.
    refused = true;
    assert.strictEqual((await get('/alexa', me)).status, 403);
    assert.strictEqual((await act({ act: 'unlink', id: echo9.id })).status, 403);
    refused = false;
    await act({ act: 'unlink', id: echo9.id });
    assert.ok(!pool.db.devices.includes(echo9));
    await act({ act: 'signout' });
    assert.match(await open(), /Sign in with Vesopa/);
    ok('play.vesopa.com/alexa: connect through Amazon, unlink, sign out');
  } finally {
    console.log = log; console.warn = warn;
    server.close();
  }
}

/** Every word a document shows is in what was sent with it, and nothing is left undefined. */
function drawn({ document, datasources }) {
  const text = JSON.stringify(document);
  for (const [, at] of text.matchAll(/\$\{payload\.([\w.[\]]+)\}/g)) {
    const value = at.split(/[.[\]]+/).filter(Boolean).reduce((o, k) => (o == null ? o : o[k]), datasources);
    assert.ok(value !== undefined && value !== null, `${at} is sent`);
  }
  assert.ok(!/undefined|NaN|\[object/.test(text), 'nothing undefined in the document');
  JSON.stringify(document, (k, v) => {
    if (/^on(Down|Move|Up|Cancel)$/.test(k)) for (const c of v) assert.ok(c.type !== 'SendEvent' || c.sequencer, `${k} is in fast mode: SendEvent needs a sequencer`);
    return v;
  });
  assert.ok(!/"margin/.test(text), 'APL has no margins: spacing or padding');
  return text;
}

/** Touch, on the staff screens: what each gesture sends, and what it does. */
async function touches() {
  const pool = fakePool();
  const calls = [];
  const spotify = { playing: true, volume: 40, device: 'Bar', connected: true };
  const need = () => { if (!spotify.connected) throw Object.assign(new Error('Connect Spotify in Vesopa Go first.'), { status: 409 }); };
  const track = { id: 't1', uri: 'spotify:track:1', name: 'Late Service', artists: ['The Night Kitchen'], duration_ms: 200000, image: 'https://i.scdn.co/image/1' };
  const play = {
    spotifyGet: {
      async player() { need(); return { playing: spotify.playing, progress_ms: 50000, item: track, device: { name: spotify.device, volume: spotify.volume, supports_volume: true } }; },
      async devices() { need(); return { devices: [{ id: 'd1', name: 'Bar', type: 'Speaker', active: true }, { id: 'd2', name: 'Whole venue', type: 'CastAudio' }, { id: 'd3', name: 'Office', type: 'Computer', restricted: true }, { id: 'd4', name: 'Terrace Echo', type: 'Speaker', asleep: true }] }; },
      async playlists() { need(); return { items: [{ uri: 'spotify:playlist:1', name: 'Friday', tracks: 40, image: 'https://i.scdn.co/image/2' }, { uri: 'spotify:playlist:2', name: 'Sunday', tracks: 0, image: null }] }; },
      async queue() { need(); return { queue: [{ uri: 'spotify:track:2', name: 'Second Sitting', artists: ['A', 'B'], image: null }] }; },
    },
    async spotifyAction(o, action, value = {}) { need(); calls.push([action, value]); if (action === 'transfer') spotify.device = 'Whole venue'; },
  };
  const kitchen = fakeKitchen();
  const svc = createAlexa({ pool, play, kitchen, skillId: SKILL, verify: false, adverts: async () => [], log: { warn() {} }, settleMs: 0, mediaBase: 'https://office.test', brandFor: async () => ({ logo: null, colours: { primary: '#000000', accent: '#7A1F2B' } }) });
  const link = await svc.createLink(OFFICE, 'kitchen', 'm@x.test');
  await svc.handle(envelope(intent('LinkIntent', { code: link.code })));
  const [dev] = pool.db.devices;
  const token = { now: null };
  const send = async (...args) => {
    const e = envelope({ type: 'Alexa.Presentation.APL.UserEvent', arguments: args });
    if (token.now) e.context['Alexa.Presentation.APL'] = { token: token.now };
    const { response } = await svc.handle(e);
    const d = response.directives[0];
    if (d.type === 'Alexa.Presentation.APL.ExecuteCommands') return { ...token.was, said: response.outputSpeech && response.outputSpeech.text, same: true };
    token.now = d.token;
    return token.was = { said: response.outputSpeech && response.outputSpeech.text, screen: d.datasources.screen, text: drawn(d), token: d.token, end: response.shouldEndSession };
  };

  // Orders.
  let s = await send('refresh');
  for (const g of ['"SwipeAway"', '"LongPress"', '["ready","a"]', '["order","a"]', '["read","a"]']) assert.ok(s.text.includes(g), g);
  s = await send('order', 'a');
  assert.deepStrictEqual(s.screen.lines, ['2 x Burger', 'Fries']);
  assert.match(s.screen.title, /#12 {2}Table 4/);
  assert.ok(!s.text.includes('"delay":20000'), 'an opened page stays longer than the refresh');
  s = await send('read', 'a');
  assert.strictEqual(s.said, 'Order 12, Table 4: 2 Burger, Fries.');
  s = await send('ready', 'a');
  assert.deepStrictEqual(kitchen.bumped, ['a']);
  assert.strictEqual(s.said, undefined, 'a touch is answered by the screen, not by talking');
  assert.ok(s.text.includes('Undo #12'));
  s = await send('ready', 'a');
  assert.deepStrictEqual(kitchen.bumped, ['a'], 'touched twice, made ready once');
  s = await send('recall', 'a');
  assert.deepStrictEqual(kitchen.bumped, []);
  assert.ok(!s.text.includes('Undo'));
  s = await send('order', 'nobody');
  assert.match(s.screen.title, /^Orders/);
  ok('orders: open, hold to hear, swipe away when ready, undo');

  // More orders than one page holds.
  const board = kitchen.loadBoard;
  kitchen.loadBoard = async () => Array.from({ length: 9 }, (_, i) => ({ id: `n${i}`, ticketNo: 50 + i, tableNumber: i + 1, placedAt: new Date(), lines: [{ quantity: 1, name: 'Soup' }], stations: [{ status: 'open' }] }));
  s = await send('refresh');
  assert.ok(s.text.includes('3 more') && !s.text.includes('"n6"'));
  s = await send('orders', 6);
  assert.ok(s.text.includes('["ready","n8"]') && !s.text.includes('"n0"') && s.text.includes('First orders'));
  kitchen.loadBoard = board;
  ok('orders: the ones past the first six are a touch away');

  // Music, from the kitchen's Echo: looked at, and the Echo stays the kitchen's.
  s = await send('show', 'nowplaying');
  assert.strictEqual(dev.role, 'kitchen');
  for (const g of ['"DoublePress"', '["media","next"]', '["media","like"]', '"handleTick"', '"sequencer":"slider","arguments":["media","seek",', '["media","speakers"]', '["show","home"]']) assert.ok(s.text.includes(g), g);
  // Pictures, not words: a button's word is only what a screen reader says.
  const { GRAPHICS } = require('../src/play_alexa_screens');
  assert.ok(s.screen.nav.length >= 3 && s.screen.nav.every((n) => GRAPHICS[n.icon] && n.label));
  for (const w of ['Playlists', 'Up next', 'Back']) assert.ok(s.text.includes(`"accessibilityLabel":"${w}"`) && !s.text.includes(`"text":"${w}"`), w);
  for (const [, name] of s.text.matchAll(/"source":"([a-z]+)"/g)) assert.ok(GRAPHICS[name], `no picture called ${name}`);
  s = await send('media', 'pause');
  assert.deepStrictEqual(calls.pop(), ['pause', {}]);
  assert.ok(s.text.includes('["media","play"]'), 'the button turns at once');
  await send('media', 'seek', 0.5);
  assert.deepStrictEqual(calls.pop(), ['seek', { position_ms: 100000 }]);
  await send('media', 'seek', 'nonsense');
  assert.deepStrictEqual(calls.pop(), ['seek', { position_ms: 0 }]);
  await send('media', 'louder');
  assert.deepStrictEqual(calls.pop(), ['volume', { volume: 50 }]);
  s = await send('media', 'like');
  assert.deepStrictEqual(calls.pop(), ['save', { id: 't1' }]);
  await send('media', 'next');
  assert.deepStrictEqual(calls.pop(), ['next', {}]);
  ok('music: play, pause, move through the song, volume, like, next');

  s = await send('media', 'speakers');
  assert.deepStrictEqual(s.screen.tiles.map((t) => [t.name, t.about]), [['Bar', 'Speaker, playing'], ['Whole venue', 'Google speaker or group'], ['Terrace Echo', 'Speaker, asleep']]);
  assert.ok(!s.text.includes('["media","speaker","d1"]'), 'the one playing needs no touch');
  assert.deepStrictEqual(s.screen.tiles.map((t) => t.icon), ['speaker', 'speakers', 'speaker'], 'a group has its own picture');
  s = await send('media', 'volume', 0.35);
  assert.deepStrictEqual(calls.pop(), ['volume', { volume: 35 }]);
  assert.strictEqual(s.screen.title, 'Speakers');
  s = await send('media', 'speaker', 'd2');
  assert.deepStrictEqual(calls.pop(), ['transfer', { device_id: 'd2' }]);
  assert.strictEqual(s.screen.output, 'Whole venue');
  s = await send('media', 'playlists');
  assert.deepStrictEqual(s.screen.tiles.map((t) => t.about), ['40 songs', 'Spotify']);
  await send('media', 'start', 'spotify:playlist:1');
  assert.deepStrictEqual(calls.pop(), ['play', { uri: 'spotify:playlist:1' }]);
  s = await send('media', 'queue');
  assert.strictEqual(s.screen.tiles[0].about, 'A, B');
  let r = await svc.handle(envelope(intent('ChooseSpeakerIntent', { speaker: 'the whole venue speakers' })));
  assert.strictEqual(words(r), 'Playing on Whole venue.');
  r = await svc.handle(envelope(intent('ChooseSpeakerIntent', { speaker: 'the moon' })));
  assert.match(words(r), /can't see a speaker called the moon/);
  assert.strictEqual(r.response.directives[0].datasources.screen.title, 'Speakers');
  r = await svc.handle(envelope(intent('ShowSpeakersIntent'), { screen: false }));
  assert.match(words(r), /Bar, Whole venue and Terrace Echo/);
  ok('speakers and Google groups, playlists and what is next, by touch and by voice');

  spotify.connected = false;
  s = await send('media', 'play');
  assert.ok(s.said, 'when Spotify cannot, it says so');
  s = await send('show', 'nowplaying');
  assert.ok(!s.text.includes('["media","play"]'));
  spotify.connected = true;

  s = await send('show', 'screens');
  assert.ok(s.text.includes('["show","home"]') && s.text.includes('"refresh"'), 'never stuck there');
  s = await send('something', 'else');
  assert.match(s.screen.title, /^Orders/);
  ok('Spotify away, choosing a screen, and an unknown touch all end somewhere');

  // A customer's Echo: orders and music cannot be changed from it. Its buttons
  // are the other screens (owner, 2026-12-23), and locked, it has none.
  await send('refresh'); // it has a screen again
  await svc.setRole(OFFICE, dev.id, 'customer');
  calls.length = 0;
  const sends = (t) => [...t.matchAll(/"SendEvent","arguments":\[([^\]]*)\]/g)].map((m) => m[1]).sort();
  for (const locked of [false, true]) {
    await svc.saveSettings(OFFICE, { locked });
    for (const args of [['ready', 'a'], ['media', 'pause'], ['media', 'speakers'], ['show', 'kitchen'], ...(locked ? [['choose', 'kitchen']] : [])]) {
      s = await send(...args);
      assert.strictEqual(s.screen.title, 'Ready for collection');
      assert.ok(!/"gestures"/.test(s.text));
      assert.deepStrictEqual(sends(s.text), locked ? ['"refresh"'] : ['"choose","kitchen"', '"choose","nowplaying"', '"refresh"']);
      assert.strictEqual(/"onPress"/.test(s.text), !locked);
    }
  }
  assert.ok(!calls.length && !kitchen.bumped.length && dev.role === 'customer');
  r = await svc.handle(envelope(intent('ChooseSpeakerIntent', { speaker: 'bar' })));
  assert.ok(!calls.length);
  await svc.saveSettings(OFFICE, { locked: false });
  ok('customers can touch their screen and change no order and no music; locked, nothing at all');

  // The venue's look, and motion.
  await svc.setRole(OFFICE, dev.id, 'kitchen');
  s = await send('refresh');
  assert.ok(/"AnimateItem"/.test(s.text) && s.screen.look.accent === '#C6E24A' && !s.screen.look.logo);
  const before = s.token;
  s = await send('refresh');
  assert.strictEqual(s.token, before);
  assert.ok(s.same, 'nothing new: not drawn again');
  await svc.saveSettings(OFFICE, { look: 'venue', motion: false, nonsense: 1 });
  assert.deepStrictEqual((await svc.looks(OFFICE)).settings, { look: 'venue', motion: false, adverts: true, sounds: true, locked: false });
  s = await send('refresh');
  assert.strictEqual(s.screen.look.logo, 'https://office.test/uploads/logo.png');
  assert.match(s.screen.look.accent, /^#[0-9A-F]{6}$/);
  assert.notStrictEqual(s.screen.look.accent, '#C6E24A');
  assert.ok(!/"AnimateItem"/.test(s.text), 'motion off is off');
  assert.deepStrictEqual((await svc.view(OFFICE)).settings, { look: 'venue', motion: false, adverts: true, sounds: true, locked: false });
  ok("the venue's own colour and logo, and motion on or off");
}

/**
 * Live (owner, 2026-12-23: "why websockets in live not updating our options"):
 * a till, a TV and an Echo on the real relay, over real sockets.
 */
async function live() {
  const http = require('http');
  const express = require('express');
  const jwt = require('jsonwebtoken');
  const { WebSocketServer, WebSocket } = require('ws');
  const { attachDisplayRelay } = require('../src/display_link');
  const { alexaRoutes } = require('../src/play_alexa');
  const pool = fakePool();
  const base = pool.query.bind(pool);
  pool.query = async (sql, a) => (/epos_display_pairs/.test(sql) ? [[]] : base(sql, a));
  const kitchen = fakeKitchen();
  const pushes = [];
  const svc = createAlexa({ pool, play: fakePlay(), kitchen, skillId: SKILL, verify: false, adverts: async () => [{ kind: 'image', url: '/a.png', seconds: 8 }], log: { warn() {} }, tokenKey: 'S', mediaBase: 'https://office.test', cacheMs: 3000, broadcast: (m, o) => pushes.push([m.type, m.what || m.id, o.office]) });
  const acct = await svc.accounts.grant(OFFICE, 'm@x.test', 'r', require('../src/alexa_link').s256('v')).then((c) => svc.accounts.redeem(c, 'r', 'v'));
  const say = (request, o) => { const e = envelope(request, o); e.context.System.user = { accessToken: acct.access_token }; e.context.Viewport = o && o.screen === false ? undefined : { pixelWidth: 960, pixelHeight: 480 }; if (o && o.audio) e.context.System.device.supportedInterfaces.AudioPlayer = {}; if (o && o.shown) e.context['Alexa.Presentation.APL'] = { token: o.shown }; return svc.handle(e); };
  const ask = (shown, o = {}) => say({ type: 'Alexa.Presentation.APL.UserEvent', arguments: ['refresh'] }, { ...o, shown });
  const until = async (what, fn) => { for (let i = 0; i < 100; i++) { const v = await fn(); if (v) return v; await new Promise((go) => { setTimeout(go, 20); }); } throw new Error(`never: ${what}`); };

  // An Echo is on Go's list from its first word, and its screen is chosen there.
  let r = await say({ type: 'LaunchRequest' });
  const page = r.response.directives[0];
  let [echo] = (await svc.view(OFFICE)).devices;
  assert.deepStrictEqual([echo.name, echo.role, echo.screen, echo.roles], ['Echo Show 5', '', true, ['kitchen', 'customer', 'nowplaying']]);
  assert.ok(pushes.some(([t, w, o]) => t === 'play:changed' && w === 'screens' && o === OFFICE), 'Go is told at once');
  assert.ok(JSON.stringify(page.document).includes('"refresh"'), 'it waits for the choice');
  r = await ask(page.token);
  assert.strictEqual(r.response.outputSpeech, undefined);
  assert.ok(!('shouldEndSession' in r.response), 'the microphone is not opened again');
  await svc.setRole(OFFICE, echo.id, 'customer');
  r = await ask(page.token);
  const first = r.response.directives[0];
  assert.match(first.token, /^vesopa-play-adverts-customer/);
  ok('an Echo is listed the first time it opens, and takes the screen chosen in Vesopa Go');

  const app = express();
  app.use(express.json());
  app.use(alexaRoutes({ svc, secret: 'S', pool }));
  const server = http.createServer(app);
  const wss = new WebSocketServer({ server });
  let relay = null;
  relay = attachDisplayRelay(wss, { pool, secret: 'S', wanted: (o) => svc.wantsBills(o), onBill: (o) => svc.touched(o, 'bill') });
  svc.useRelay(relay);
  svc.attachCast(wss, 'S');
  await new Promise((go) => { server.listen(0, go); });
  const { port } = server.address();
  const socket = async (hello) => {
    const ws = new WebSocket(`ws://127.0.0.1:${port}`);
    ws.got = [];
    ws.on('message', (m) => ws.got.push(JSON.parse(m)));
    await new Promise((go) => { ws.on('open', go); });
    ws.send(JSON.stringify(hello));
    return ws;
  };
  const has = (ws, type, test = () => true) => until(type, () => ws.got.find((m) => m.type === type && test(m)));
  try {
    // A till sends its bill only when it has a display to send it to.
    const till = await socket({ type: 'display.hello', role: 'till', device: 't1', name: 'Bar till', token: jwt.sign({ scope: 'terminal', office: OFFICE }, 'S') });
    await has(till, 'display.paired_list', (m) => m.list.some((d) => d.name === 'Alexa and TV screens'));
    assert.deepStrictEqual((await svc.view(OFFICE)).tills, [{ device: 't1', name: 'Bar till' }]);

    // A TV with the same screen.
    const cast = svc.castToken('S', OFFICE, 'customer').token;
    const tv = await socket({ type: 'cast.hello', token: cast });
    await has(tv, 'cast.ready');
    const stranger = await socket({ type: 'cast.hello', token: svc.castToken('OTHER', OFFICE, 'customer').token });
    await has(stranger, 'cast.refused');
    tv.got.length = 0;

    const sale = { state: 'sale', lines: [{ name: 'Flat white', quantity: 2, total_minor: 640 }, { name: 'Oat milk', quantity: 2, total_minor: 0, modifier: true }, { name: 'Toastie', quantity: 1, total_minor: 550 }], total_minor: 1090, discount_minor: 100, paid_minor: 0, customer_name: 'Ann Jones' };
    till.send(JSON.stringify({ type: 'display.basket', data: sale }));
    await has(tv, 'cast.changed');
    assert.ok(!stranger.got.some((m) => m.type === 'cast.changed'));
    const shown = await svc.castScreen('S', cast);
    assert.strictEqual(shown.screen.line1, 'Total £10.90');
    assert.deepStrictEqual(shown.screen.bill.lines[0], { name: '2 x Flat white', more: false, price: '£6.40' });
    assert.deepStrictEqual(shown.adverts, [], 'the bill has the whole screen');
    assert.ok(!JSON.stringify(shown).includes('Ann'), 'no name on a public screen');
    r = await ask(first.token);
    assert.strictEqual(r.response.directives[0].datasources.screen.title, 'Your order');
    const text = drawn(r.response.directives[0]);
    assert.ok(text.includes('payload.screen.bill.lines[2].name'));
    const billed = r.response.directives[0].token;
    r = await ask(billed);
    assert.strictEqual(r.response.directives[0].type, 'Alexa.Presentation.APL.ExecuteCommands', 'the same bill is not drawn again');
    till.send(JSON.stringify({ type: 'display.basket', data: { ...sale, state: 'paid', change_minor: 910 } }));
    await until('paid', async () => (await svc.castScreen('S', cast)).screen.title === 'Thank you');
    r = await ask(billed);
    assert.strictEqual(r.response.directives[0].datasources.screen.line2, 'Your change is £9.10');
    drawn(r.response.directives[0]);
    till.send(JSON.stringify({ type: 'display.basket', data: { state: 'idle', lines: [] } }));
    await until('adverts again', async () => (await svc.castScreen('S', cast)).adverts.length === 1);
    ok("the customer's bill reaches the Echo and the TV as it is rung up, then the adverts come back");

    // One till's bill only, when that is what was chosen.
    till.send(JSON.stringify({ type: 'display.basket', data: sale }));
    await until('bill', () => relay.bill(OFFICE));
    await svc.setTill(OFFICE, echo.id, 'another till');
    assert.strictEqual((await ask(billed)).response.directives[0].datasources.screen.bill, undefined);
    await svc.setTill(OFFICE, echo.id, 't1');
    assert.strictEqual((await ask(billed)).response.directives[0].token, billed);
    // Vesopa Go's picture of it is that till's too, and hears of a new bill.
    const pictured = (await svc.view(OFFICE)).devices.find((d) => d.id === echo.id).shows;
    assert.strictEqual(pictured.line1, 'Total £10.90');
    await svc.setTill(OFFICE, echo.id, 'another till');
    assert.strictEqual((await svc.view(OFFICE)).devices.find((d) => d.id === echo.id).shows.bill, undefined);
    await svc.setTill(OFFICE, echo.id, 't1');
    pushes.length = 0;
    for (let i = 1; i < 6; i++) till.send(JSON.stringify({ type: 'display.basket', data: { ...sale, total_minor: 1000 + i } }));
    await until('Go is told', () => pushes.some(([t, w]) => t === 'play:changed' && w === 'bill'));
    assert.strictEqual(pushes.filter(([, w]) => w === 'bill').length, 1, 'once, not for every line');
    ok('with several tills, a screen can follow one of them');

    // An order: the TV is told, the kitchen Echo rings once, an Echo Pop too.
    await svc.setRole(OFFICE, echo.id, 'kitchen');
    r = await ask(billed);
    const before = r.response.directives[0].token;
    assert.strictEqual(r.response.outputSpeech, undefined, 'no bell for orders already there');
    r = await say({ type: 'LaunchRequest' }, { device: 'pop', screen: false, audio: true });
    const pop = (await svc.view(OFFICE)).devices.find((d) => !d.screen);
    assert.deepStrictEqual([pop.name, pop.role, pop.roles], ['Echo speaker', 'nowplaying', ['nowplaying', 'sounds']]);
    await assert.rejects(svc.setRole(OFFICE, pop.id, 'kitchen'), /no screen/);
    assert.match(words(await say(intent('ChooseScreenIntent', { screen: 'customer display' }), { device: 'pop', screen: false, audio: true })), /no screen/);
    assert.match(words(await say(intent('ChooseScreenIntent', { screen: 'kitchen screen' }), { device: 'pop', screen: false, audio: true })), /^Order sounds are on/);
    r = await say(intent('ChooseScreenIntent', { screen: 'order sounds' }), { device: 'pop', screen: false, audio: true });
    const [d] = r.response.directives;
    assert.strictEqual(d.type, 'AudioPlayer.Play');
    const { url, token } = d.audioItem.stream;
    assert.match(url, /^https:\/\/office\.test\/play\/alexa\/sounds\/\d+\.[\w-]+\/live\.mp3$/);
    const at = (u) => `http://127.0.0.1:${port}${new URL(u).pathname}`;
    assert.strictEqual((await fetch(at(url).replace(/sounds\/\d+/, 'sounds/999'))).status, 401);
    const heard = [];
    const radio = http.get(at(url), (res) => { assert.strictEqual(res.headers['content-type'], 'audio/mpeg'); res.on('data', (b) => heard.push(b)); });
    await until('the stream', () => heard.length);
    assert.strictEqual((await svc.view(OFFICE)).devices.find((x) => x.id === pop.id).ringing, true);
    const bell = require('fs').readFileSync(require('path').join(__dirname, '../public/play-assets/sounds/order.mp3')).subarray(144 * 10, 144 * 12);
    const rung = () => Buffer.concat(heard).includes(bell);
    assert.ok(!rung());
    tv.got.length = 0;
    const board = kitchen.loadBoard;
    kitchen.loadBoard = async () => [...await board(), { id: 'new', ticketNo: 14, tableNumber: 9, placedAt: new Date(), lines: [{ quantity: 1, name: 'Soup' }], stations: [{ status: 'open' }] }];
    svc.touched(OFFICE);
    await until('the bell', rung);
    await has(tv, 'cast.changed');
    const all = Buffer.concat(heard);
    for (let i = 0; i < all.length - 1; i += 144) assert.ok(all[i] === 0xff && (all[i + 1] & 0xe0) === 0xe0, 'whole frames only');
    r = await ask(before);
    assert.match(r.response.outputSpeech.ssml, /<audio src="https:\/\/office\.test\/play-assets\/sounds\/order\.mp3"\/>/);
    r = await ask(r.response.directives[0].token);
    assert.strictEqual(r.response.outputSpeech, undefined, 'once');
    kitchen.loadBoard = board;
    // Alexa's own player: another stream lined up, "stop" stops, and unlinking ends it.
    r = await say({ type: 'AudioPlayer.PlaybackNearlyFinished', token }, { device: 'pop', screen: false, audio: true });
    assert.deepStrictEqual([r.response.directives[0].playBehavior, r.response.directives[0].audioItem.stream.expectedPreviousToken], ['ENQUEUE', token]);
    assert.deepStrictEqual((await say({ type: 'AudioPlayer.PlaybackStarted' }, { device: 'pop', screen: false, audio: true })).response, {});
    assert.strictEqual((await say(intent('AMAZON.PauseIntent'), { device: 'pop', screen: false, audio: true })).response.directives[0].type, 'AudioPlayer.Stop');
    await svc.setRole(OFFICE, pop.id, 'nowplaying');
    assert.strictEqual((await svc.view(OFFICE)).devices.find((x) => x.id === pop.id).ringing, false);
    assert.strictEqual((await fetch(at(url))).status, 404);
    radio.destroy();
    ok('a new order rings once, on the kitchen Echo and as a live stream on an Echo with no screen');

    // Ready on the Echo: the kitchen's other screens are told.
    pushes.length = 0;
    await say(intent('OrderReadyIntent', { number: '12' }));
    assert.ok(pushes.some(([t, id]) => t === 'kitchen.ticket' && id === 'a'));
    // A TV is on for days: a new token comes before the old one ends.
    const tomorrow = createAlexa({ pool, play: fakePlay(), kitchen, skillId: SKILL, verify: false, adverts: async () => [], log: { warn() {} }, now: () => new Date(Date.now() + 13 * 3600000) });
    assert.ok((await tomorrow.castScreen('S', cast)).token);
    assert.ok(!(await svc.castScreen('S', cast)).token);
    ok("an order marked ready on an Echo reaches the kitchen's screens, and a TV's link renews itself");
    for (const ws of [till, tv, stranger]) ws.terminate();
  } finally {
    wss.close(); server.close(); if (server.closeAllConnections) server.closeAllConnections();
  }
}

/** A till that does not number its orders (Vesopa Go): never "#?", and customers are not shown one. */
async function noNumber() {
  const at = (hours) => new Date(Date.now() - hours * 3600000);
  const board = [
    { id: '1111aaaa-x', ticketNo: null, tableNumber: 7, placedAt: at(33.4), lines: [{ quantity: 1, name: 'IPA Pint' }], stations: [{ status: 'open' }] },
    { id: '2222bbbb-x', ticketNo: null, kind: 'takeaway', placedAt: at(0), lines: [{ quantity: 1, name: 'Toastie' }], stations: [{ status: 'open' }] },
  ];
  const pool = fakePool();
  const svc = make({ pool, play: fakePlay(), kitchen: { async loadBoard() { return board; } }, skillId: SKILL, verify: false, adverts: async () => [], log: { warn() {} } });
  const s = await svc.screens(OFFICE);
  assert.deepStrictEqual(s.kitchen.cards.map((c) => [c.badge, c.where, c.when]), [['T7', 'Table 7', '33 h'], ['Order', 'Takeaway', 'now']]);
  assert.strictEqual(s.kitchen.line1, 'Table 7');
  assert.deepStrictEqual([s.customer.making, s.customer.line2], [[], 'Thank you for visiting']);
  assert.ok(!/#\?|(number|order) null|undefined/i.test(JSON.stringify(s)));
  const { code } = await svc.createLink(OFFICE, 'kitchen', 'x');
  await svc.handle(envelope(intent('LinkIntent', { code })));
  assert.strictEqual(words(await svc.handle(envelope(intent('NextOrderIntent')))), 'Next is Table 7: 1 IPA Pint.'.replace('1 ', ''));
  assert.strictEqual(words(await svc.handle(envelope(intent('OrdersCountIntent')))), '2 orders are waiting. The oldest is Table 7.');
  // A second order for the same table is still a new one.
  const first = (await svc.handle(envelope({ type: 'LaunchRequest' }))).response.directives[0].token;
  board.push({ ...board[0], id: '3333cccc-x', placedAt: at(0) });
  const e = envelope({ type: 'Alexa.Presentation.APL.UserEvent', arguments: ['refresh'] });
  e.context['Alexa.Presentation.APL'] = { token: first };
  assert.match((await svc.handle(e)).response.outputSpeech.ssml, /order\.mp3/);
  ok('orders without a number go by their table, and stay off the customer\'s screen');
}

/** Spotify's policy bars voice control: by voice nothing reaches Spotify; by touch everything does. */
async function musicByVoiceOff() {
  const pool = fakePool();
  const play = fakePlay();
  const film = [{ kind: 'video', url: 'https://x.test/a.mp4', seconds: 8 }];
  const svc = make({ pool, play, kitchen: fakeKitchen(), skillId: SKILL, verify: false, adverts: async () => film, log: { warn() {} }, settleMs: 0 });
  for (const [role, device, screen] of [['kitchen', 'k', true], ['customer', 'c', true], ['nowplaying', 'n', true], ['nowplaying', 'pop', false]]) {
    const { code } = await svc.createLink(OFFICE, role, 'x');
    await svc.handle(envelope(intent('LinkIntent', { code }), { device, screen }));
    for (const [name, slots] of [['PlayMusicIntent', { query: 'jazz' }], ['VolumeIntent', { direction: 'up' }], ['WhatsPlayingIntent'], ['ShowSpeakersIntent'], ['ChooseSpeakerIntent', { speaker: 'bar' }], ['AMAZON.PauseIntent'], ['AMAZON.ResumeIntent'], ['AMAZON.NextIntent'], ['AMAZON.PreviousIntent']]) {
      const r = await svc.handle(envelope(intent(name, slots), { device, screen }));
      assert.match(words(r), /Vesopa Go/, `${name} on ${device}`);
    }
    assert.doesNotMatch(JSON.stringify(await svc.handle(envelope(intent('AMAZON.HelpIntent'), { device, screen }))), /jazz|next song|volume up/i);
  }
  assert.deepStrictEqual(play.calls, []);
  assert.strictEqual(pool.db.devices.find((d) => d.role === 'kitchen').role, 'kitchen', 'still the kitchen\'s');
  // By touch, as before.
  await svc.handle(envelope({ type: 'Alexa.Presentation.APL.UserEvent', arguments: ['media', 'next'] }, { device: 'n' }));
  assert.deepStrictEqual(play.calls.pop(), ['next', {}]);
  // "Alexa, pause" while an advert plays pauses the advert.
  let r = await svc.handle(envelope({ type: 'LaunchRequest' }, { device: 'c' }));
  const paused = envelope(intent('AMAZON.PauseIntent'), { device: 'c' });
  paused.context['Alexa.Presentation.APL'] = { token: r.response.directives[0].token };
  r = await svc.handle(paused);
  assert.match(words(r), /Adverts paused/);
  ok('music by voice is off: Spotify hears nothing from a voice, everything from a touch');
}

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
  assert.deepStrictEqual(Object.values(require('../alexa/make-skills').NAMES), ['customer display', 'kitchen display', 'display music']);
  for (const [f, json] of Object.entries(require('../alexa/make-skills').files())) {
    assert.deepStrictEqual(require(`../alexa/${f}`), json, `${f}: run node vesopa_server/alexa/make-skills.js`);
  }
  assert.ok(!/(open|ask|tell) Vesopa Go\b/.test(JSON.stringify(await svc.screens(OFFICE))));
  ok('a request is logged without the code or the Echo, and the three skills\' files are the ones made from one model');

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
  // Spotify's guidelines (owner, 2026-12-25): its logo with every song and
  // playlist, and a cover that never moves; nothing of Spotify's on the orders.
  const brand = 'https://office.test/play-assets/spotify-logo-white.png';
  const drawn = (role, screen) => JSON.stringify(screenDocument({ role, screen: { look: { motion: true }, ...screen }, idleMs: 1 }).mainTemplate);
  const logos = (t) => (t.match(/payload\.screen\.brand/g) || []).length;
  const song = drawn('nowplaying', { controls: true, playing: true, track: 't1', duration: 9, image: 'https://i.scdn.co/image/1', brand });
  assert.strictEqual(logos(song), 2, 'the wide screen and the round one');
  assert.ok(!/onMount/.test(song.slice(song.indexOf('56vh'), song.indexOf('payload.screen.image'))), 'the cover does not slide in');
  assert.strictEqual(logos(drawn('tiles', { tiles: [{ name: 'Friday', image: 'https://i.scdn.co/image/2', send: ['x'] }], nav: [], brand })), 2);
  assert.strictEqual(logos(drawn('nowplaying', { controls: true, line1: 'Nothing playing' })), 0);
  assert.strictEqual(logos(drawn('kitchen', { cards: [] })), 0);
  for (const role of ['kitchen', 'customer', 'nowplaying', 'steps']) assert.ok(!/"fontSize":"\d+dp"/.test(JSON.stringify(screenDocument({ role, screen: {}, idleMs: 1 }))));
  r = await svc.handle(envelope(intent('AMAZON.HelpIntent')));
  assert.ok(r.response.directives[0].datasources.screen.steps.includes('"order 12 is ready"'));
  assert.strictEqual(r.response.shouldEndSession, false);
  r = await svc.handle(envelope({ type: 'LaunchRequest' }, { device: 'new' }));
  assert.match(r.response.directives[0].datasources.screen.steps[1], /Link an Echo with a code/);
  assert.strictEqual(r.response.shouldEndSession, false);
  ok('instructions are on the screen, and every size comes from the screen');

  // Every custom command in the model is answered, not turned away.
  for (const l of ['kitchen-display/skill-package/interactionModels/custom/en-GB', 'display-music/with-spotify-voice/en-GB']) {
    const model = require(`../alexa/${l}.json`);
    for (const it of model.interactionModel.languageModel.intents) {
      if (['AMAZON.FallbackIntent', 'AMAZON.NavigateHomeIntent'].includes(it.name)) continue;
      for (const x of [svc, make({ pool, play, kitchen, skillId: SKILL, verify: false, adverts: async () => [], log: { warn() {} } })]) assert.doesNotMatch(words(await x.handle(envelope(intent(it.name)))) || '', /can't do that/, it.name);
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
  const film = (d, i) => pager(d).items[i].items[0]; // inside what is touched
  assert.deepStrictEqual(pager(ad).items.map((i, k) => film(ad, k).type), ['Image', 'Video'], 'the venue network film is left out');
  assert.strictEqual(film(ad, 1).source[0].url, 'https://backoffice.vesopaepos.com/uploads/display-adverts/b.mp4');
  assert.strictEqual(film(ad, 1).audioTrack, 'foreground');
  assert.strictEqual(film(ad, 1).onEnd[0].commands[0].value, 0, 'after the last advert, the first');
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
  assert.deepStrictEqual(r.response.directives[0].commands.map((c) => c.type), ['Sequential', 'ControlMedia', 'SetValue']);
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
  assert.strictEqual(film(kad, 1).audioTrack, 'none');
  assert.strictEqual(kad.datasources.screen.line1, 'No orders waiting');
  r = await adSvc(kitchen).handle(refresh('echo-1', kad.token));
  assert.strictEqual(r.response.directives[0].type, 'Alexa.Presentation.APL.RenderDocument');
  assert.match(r.response.directives[0].token, /^vesopa-play-kitchen\./, 'an order takes the screen back');
  const broken = createAlexa({ pool, play, kitchen, skillId: SKILL, verify: false, adverts: async () => { throw new Error('db'); }, log: { warn() {} } });
  r = await broken.handle(envelope({ type: 'LaunchRequest' }, { device: 'counter' }));
  assert.match(r.response.directives[0].token, /^vesopa-play-customer\./);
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
  await touches();
  await fromTheAlexaApp();
  await live();
  await musicByVoiceOff();
  await oneSkillEveryScreen();
  await threeNames();
  await oneEcho();
  await noNumber();
  void crypto;

  console.log(`\n${passed} passed`);
})().catch((e) => { console.error(e); process.exit(1); });
