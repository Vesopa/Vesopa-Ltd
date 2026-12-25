/**
 * play.vesopa.com's home page, Connect with Vesopa (src/play_connect.js) and
 * Welsh (src/play_welsh.js), through the real routes with Vesopa Auth and the
 * database stood in for:
 *   - signing in ends at the ordinary connect page, with a real link code for
 *     the venue: straight away for one venue, after choosing for several;
 *   - refused: a role without it, no venue, somebody else's venue, a wrong or
 *     used state, a second browser, a post without the page's own token;
 *   - the Alexa page's sign-in, on the same return address, still works;
 *   - no Welsh page has English left on it, and its links stay in /cy/.
 */
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');

const MISSES = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'play-home-')), 'misses.txt');
process.env.WELSH_MISSES = MISSES;
process.env.EXPRESS_SECRET_KEY = 'test-sealing-key';
process.env.SPOTIFY_CLIENT_ID = 'SPCLIENT';
process.env.SPOTIFY_CLIENT_SECRET = 'SPSECRET';

const assert = require('assert');
const express = require('express');
const { createPlay, playPublicRoutes } = require('../src/play');
const { linkRoutes } = require('../src/alexa_link');
const { homePage } = require('../src/play_home');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

const VENUES = [{ id: 1, name: 'Tom & Co', contact_email: 'one@x.test' }, { id: 2, name: '<b>Two</b>', contact_email: 'two@x.test' }];

/** Only what link codes, their connect page and Spotify's return need. */
function fakePool() {
  const links = new Map();
  return {
    links,
    async query(sql, a = []) {
      if (/INSERT INTO epos_play_links/.test(sql)) { links.set(a[0], { office: a[1], created_by: a[2], expires_at: a[3] }); return [{}]; }
      if (/SELECT office, created_by FROM epos_play_links/.test(sql)) { const l = links.get(a[0]); return [l && l.expires_at > a[1] ? [l] : []]; }
      if (/FROM offices/.test(sql)) return [VENUES.filter((v) => v.contact_email === a[0])];
      return [[]];
    },
  };
}

/** Vesopa Auth: each sign-in has its own state, good once. */
function fakeAuth() {
  const states = new Map();
  let n = 0;
  const auth = {
    enabled: true, asked: [], claims: { sub: 's', email: 'manager@x.test', email_verified: true },
    begin(o = {}) { const state = `state-${++n}`; states.set(state, o.returnTo); auth.asked.push(o); return { state, url: `https://auth.vesopa.com/oauth/authorize?client_id=c&state=${state}` }; },
    async complete(q) {
      if (!states.has(q.state)) throw new Error('unknown state');
      const returnTo = states.get(q.state); states.delete(q.state);
      if (q.error) throw new Error(q.error);
      return { claims: auth.claims, returnTo };
    },
  };
  return auth;
}

/** A browser: its cookies, by path, and no following of redirects. */
function browser(base) {
  const jar = new Map();
  return async function go(at, body, headers = {}) {
    const p = at.split('?')[0];
    const cookie = [...jar].filter(([, c]) => p.startsWith(c.path)).map(([k, c]) => `${k}=${c.value}`).join('; ');
    const r = await fetch(base + at, { method: body ? 'POST' : 'GET', body: body && new URLSearchParams(body), redirect: 'manual', headers: { 'x-forwarded-host': 'play.vesopa.com', ...(cookie ? { cookie } : {}), ...headers } });
    for (const c of r.headers.getSetCookie()) {
      const [, name, value] = /^([^=]+)=([^;]*)/.exec(c);
      if (/Max-Age=0/.test(c)) jar.delete(name); else jar.set(name, { value, path: /Path=([^;]+)/.exec(c)[1], raw: c });
    }
    const text = await r.text();
    return { status: r.status, to: r.headers.get('location'), text, headers: r.headers, jar };
  };
}

(async () => {
  console.log('play.vesopa.com: home, Connect with Vesopa, Welsh');
  const pool = fakePool();
  const svc = createPlay({ pool, log: { warn() {} } });
  const auth = fakeAuth();
  let sites = VENUES;
  let refused = false;
  const user = { id: 7, email: 'manager@x.test', role: 'office' };
  const over = { find: async () => user, sitesOf: async () => ({ sites, refused }) };
  const NAME = (skill, name) => ({ id: 1, skill, name });
  const echo = [
    { id: 1, name: 'Pass', kind: 'Echo Show 5', echo: 'x1', role: 'kitchen', screen: true, last_seen: new Date(), names: [NAME('kitchen', 'Kitchen Display'), NAME('customer', 'Customer Display')] },
    { id: 2, name: 'Pass', kind: 'Echo Show 5', echo: 'x2', role: 'nowplaying', screen: true, last_seen: new Date(), names: [NAME('nowplaying', 'Display Music')] },
  ];
  const alexa = { amazon: { ready: true }, ensure: async () => {}, accounts: { list: async () => [{ id: 1, linked_by: 'manager@x.test', linked_at: new Date() }] }, echoList: async () => ({ devices: echo, echos: echo.map((d) => ({ names: d.names })), older_echos: [{ id: 9, name: 'Pass', kind: 'Echo Show 5', last_seen: new Date() }] }), setEcho: async () => { throw Object.assign(new Error('That is another Echo: its screen is a different size.'), { status: 409 }); }, looks: async () => ({}), rename: async () => {} };
  const app = express();
  app.use(playPublicRoutes({ svc, secret: 'S', pool, signIn: { client: auth, ...over } }));
  app.use(linkRoutes({ pool, svc: alexa, secret: 'CLIENT-SECRET', client: auth, playClient: auth, ...over }));
  const server = app.listen(0);
  await new Promise((go) => server.once('listening', go));
  const base = `http://127.0.0.1:${server.address().port}`;
  const { log, warn } = console;
  const quiet = async (fn) => { console.log = () => {}; console.warn = () => {}; try { return await fn(); } finally { console.log = log; console.warn = warn; } };
  const stateOf = (r) => new URL(r.to).searchParams.get('state');

  try {
    // ---- the home page ---------------------------------------------------------
    let go = browser(base);
    let r = await go('/');
    assert.strictEqual(r.status, 200);
    assert.match(r.text, /<form action="\/connect" method="get"><input name="code"/);
    assert.match(r.text, /href="\/connect\/vesopa">Connect with Vesopa</);
    assert.match(r.text, /hreflang="cy" href="https:\/\/play\.vesopa\.com\/cy\/"/);
    assert.match(r.text, /href="\/cy\/"[^>]*>.*Cymraeg/);
    for (const [, src] of r.text.matchAll(/(?:src|srcset)="(\/play-assets\/[^" ]+)/g)) assert.ok(fs.existsSync(path.join(__dirname, '..', 'public', src.split('?')[0])), src);
    // Its films: off until films.js starts them, no player, and no sound track in any file.
    const films = [...r.text.matchAll(/<video [^>]*>/g)].map((x) => x[0]);
    assert.ok(films.length >= 6);
    for (const f of films) {
      assert.ok(!/autoplay|controls| src=/.test(f) && ['muted', 'loop', 'playsinline', 'preload="none"', 'disablepictureinpicture', 'disableremoteplayback'].every((a) => f.includes(a)), f);
      const file = fs.readFileSync(path.join(__dirname, '..', 'public', /data-src="([^"?]+)/.exec(f)[1]));
      assert.ok(file.includes('vide') && !file.includes('soun'), `${f}: a sound track`);
      assert.ok(file.length < 720 * 1024 && file.indexOf('moov') < file.indexOf('mdat'), f);
    }
    assert.match(r.text, /class="hold" hidden aria-label="Pause the films"/);
    // The Vesopa Reader: said to be a design, and its 3D is a file fetched only on the press.
    assert.match(r.text, /id="reader"[\s\S]*still being developed, so you cannot buy one yet/);
    const turn = /id="turn" hidden data-src="([^"?]+)/.exec(r.text)[1];
    assert.ok(!r.text.includes(`<script src="${turn}`));
    const three = fs.readFileSync(path.join(__dirname, '..', 'public', turn), 'utf8');
    assert.ok(three.includes('vesopaReader3d') && !/WROOM|503450|PN532/.test(three), 'nothing of what is inside the case');
    assert.deepStrictEqual([...r.text.matchAll(/“(Alexa, [^”]+)”/g)].map((x) => x[1]), ['Alexa, open Customer Display', 'Alexa, kitchen display', 'Alexa, display music']);
    assert.ok(!homePage('', { canSignIn: false }).includes('Connect with Vesopa'), 'no button until sign-in is set up');
    assert.match(homePage('/vesopa-play', { canSignIn: true }), /action="\/vesopa-play\/connect"[\s\S]*href="https:\/\/play\.vesopa\.com\/connect\/vesopa"/);
    ok('home: the code box and Connect with Vesopa, both languages named, every picture is there, films with no sound that wait to be seen');

    // ---- the instructions --------------------------------------------------------
    assert.ok([...r.text.matchAll(/href="\/guide(?:#[a-z-]+)?"/g)].length >= 5, 'the header, the first picture, Alexa, How to start and the footer');
    const guide = await go('/guide');
    assert.strictEqual(guide.status, 200);
    for (const [, id] of guide.text.matchAll(/href="#([a-z-]+)"/g)) assert.ok(guide.text.includes(`id="${id}"`), id);
    for (const said of ['Use a phone instead', 'Use another phone instead', 'Connect with Vesopa', 'Link an Echo with a code', 'Stop showing']) assert.ok(guide.text.includes(`<b>${said}</b>`), said);
    assert.match(guide.text, /15 minutes/);
    // Every button named in it is still one of the apps', the back office's or this site's own.
    const repo = path.join(__dirname, '..', '..');
    const words = ['vesopa_epos/lib/ui/play_page.dart', 'vesopa_epos/lib/ui/functions_page.dart', ...['play_page', 'play_player', 'play_covers', 'play_controls', 'play_settings', 'play_speakers', 'play_screens', 'play_screens_panel', 'play_alexa'].map((f) => `vesopa_go/lib/ui/pages/${f}.dart`), 'vesopa_go/lib/counter/ui/settings_page.dart', 'vesopa_go/lib/counter/ui/shell.dart', 'vesopa_server/public/play.js', 'vesopa_server/src/play_home.js', 'vesopa_server/src/play_site.js']
      .map((f) => path.join(repo, f)).filter((f) => fs.existsSync(f)).map((f) => fs.readFileSync(f, 'utf8')).join('\n');
    if (fs.existsSync(path.join(repo, 'vesopa_go'))) for (const [, name] of guide.text.matchAll(/<b>([^<]+)<\/b>/g)) assert.ok(words.includes(name.replace(/ (?:Spotify|Apple Music)$/, '')), `no button "${name}"`);
    assert.ok(!(await go('/connect?code=0')).text.includes('data-web-components'));
    for (const at of ['/', '/guide', '/player?code=1']) { const t = (await go(at)).text; assert.ok(!/Vesopa Screen|autoplay/i.test(t), at); assert.match(t, /href="\/guide[#"]/); }
    ok('the guide: every step, its links lead somewhere, and every button it names exists');

    // ---- one venue ----------------------------------------------------------------
    sites = [VENUES[0]];
    r = await go('/connect/vesopa');
    assert.strictEqual(r.status, 303);
    const cookie = r.jar.get('vesopa_play_connect').raw;
    assert.match(cookie, /HttpOnly; Secure; SameSite=Lax/);
    let state = stateOf(r);
    r = await quiet(() => go(`/connect/callback?code=1&state=${state}`));
    assert.match(r.to, /^\/connect\?code=[A-HJ-NP-Z2-9]{8}$/);
    assert.ok(!r.jar.has('vesopa_play_connect'), 'nothing is left signed in');
    assert.deepStrictEqual([...pool.links.values()].map((l) => [l.office, l.created_by]), [['one@x.test', 'manager@x.test']]);
    r = await go(r.to);
    assert.match(r.text, /Connect music for Tom &#38; Co/);
    ok('one venue: signed in, and the ordinary connect page opens with a code for it');
    r = await quiet(() => go(`/connect/callback?code=1&state=${state}`));
    assert.strictEqual(r.status, 400);
    assert.strictEqual(pool.links.size, 1);
    ok('the same answer from Vesopa Auth cannot be used twice');

    // ---- several venues -------------------------------------------------------------
    sites = VENUES;
    state = stateOf(await go('/connect/vesopa'));
    r = await go(`/connect/callback?code=1&state=${state}`);
    assert.strictEqual(r.to, '/connect/venue');
    r = await go('/connect/venue');
    assert.match(r.text, /Which venue\?/);
    assert.ok(!r.text.includes('<b>Two</b>'));
    assert.strictEqual(r.headers.get('x-frame-options'), 'DENY');
    const csrf = /name="csrf" value="([^"]+)"/.exec(r.text)[1];
    assert.strictEqual((await go('/connect/venue', { site: 2 })).status, 403, 'without the page\'s token');
    assert.strictEqual((await go('/connect/venue', { site: 99, csrf })).status, 403, "somebody else's venue");
    assert.strictEqual((await browser(base)('/connect/venue', { site: 2, csrf })).to, '/connect/vesopa', 'another browser');
    assert.strictEqual(pool.links.size, 1);
    sites = [VENUES[0]];
    assert.strictEqual((await go('/connect/venue', { site: 2, csrf })).status, 403, 'a venue taken away meanwhile');
    sites = VENUES;
    r = await quiet(() => go('/connect/venue', { site: 2, csrf }));
    assert.match(r.to, /^\/connect\?code=/);
    assert.strictEqual([...pool.links.values()].pop().office, 'two@x.test');
    assert.strictEqual((await go('/connect/venue', { site: 1, csrf })).to, '/connect/vesopa', 'one choice for one sign-in');
    ok('several venues: they choose one of theirs, once');

    // ---- refused --------------------------------------------------------------------
    const codes = pool.links.size;
    state = stateOf(await go('/connect/vesopa'));
    r = await browser(base)(`/connect/callback?code=1&state=${state}`);
    assert.strictEqual(r.status, 400);
    assert.match(r.text, /another browser/);
    const other = browser(base);
    await other('/connect/vesopa');
    assert.strictEqual((await other(`/connect/callback?code=1&state=${state}`)).status, 400, "a second browser with a sign-in of its own");
    assert.strictEqual((await quiet(() => go('/connect/callback?code=1&state=made-up'))).status, 400);
    r = await quiet(() => go(`/connect/callback?error=access_denied&state=${state}`));
    assert.match(r.text, /Nothing was connected/);
    ok('a wrong state, a second browser and a cancelled sign-in get nothing');

    const signIn = async () => go(`/connect/callback?code=1&state=${stateOf(await go('/connect/vesopa'))}`);
    refused = true;
    r = await signIn();
    assert.strictEqual(r.status, 403);
    assert.match(r.text, /Your role does not include/);
    assert.match(r.text, /connect\/vesopa\?as=other/);
    refused = false; sites = [];
    assert.match((await signIn()).text, /no active venue/);
    sites = VENUES;
    auth.claims = { ...auth.claims, email_verified: false };
    assert.match((await signIn()).text, /no confirmed email/);
    auth.claims = { ...auth.claims, email_verified: true };
    await go('/connect/vesopa?as=other');
    assert.strictEqual(auth.asked.pop().select, true);
    assert.strictEqual(pool.links.size, codes, 'no code was made for any of them');
    assert.strictEqual((await go('/connect/vesopa', null, { 'x-forwarded-host': 'backoffice.vesopaepos.com' })).status, 404, 'only on play.vesopa.com');
    ok('refused: the role, no venue, an unconfirmed address; another account can be asked for');

    // ---- Alexa's own sign-in is another application's ----------------------------------
    await go('/connect/vesopa');
    r = await go('/alexa/start');
    r = await go(`/alexa/callback?code=1&state=${stateOf(r)}`);
    assert.strictEqual(r.to, '/alexa');
    r = await go('/alexa');
    assert.match(r.text, /Alexa at Tom &#38; Co/);
    ok('/alexa signs in as before');

    // ---- back from Spotify -----------------------------------------------------
    go = browser(base);
    const { finishSpotify } = svc;
    svc.finishSpotify = async () => ({ office: 'v', account: 'Bar', premium: false, returnTo: '/vesopa-play?a=1' });
    r = await go('/spotify/oauth/callback?state=s&code=LONG');
    assert.deepStrictEqual([r.status, r.to], [303, '/spotify/done?free=1&back=%2Fvesopa-play%3Fa%3D1']);
    svc.finishSpotify = finishSpotify;
    r = await go(r.to);
    assert.match(r.text, /Spotify connected[\s\S]*not Premium[\s\S]*href="\/vesopa-play\?a&#61;1"|Spotify connected[\s\S]*not Premium[\s\S]*href="\/vesopa-play\?a=1"/);
    assert.strictEqual(r.headers.get('x-frame-options'), 'SAMEORIGIN');
    svc.finishSpotify = async () => ({ office: 'v', account: 'Other', refused: 'x', kept: 'Bar', returnTo: null });
    r = await go('/spotify/oauth/callback?state=s&code=LONG');
    assert.strictEqual(r.to, '/spotify/done?refused=kept');
    svc.finishSpotify = finishSpotify;
    r = await go(r.to);
    assert.ok(!r.text.includes('Spotify connected') && /can&#39;t be used yet[\s\S]*still plays/.test(r.text), 'a refused account is never called connected');
    r = await go('/spotify/done?back=https://evil.test/');
    assert.ok(!/href="(https:)?\/\/evil/.test(r.text) && !r.text.includes('>Back<'), 'it only goes back to its own site');
    r = await go('/spotify/oauth/callback?error=Call+0800+EVIL+now');
    assert.ok(r.status === 400 && !/<p>[^<]*EVIL/.test(r.text), 'the words in a link are never shown');
    ok('back from Spotify: moved on to a short address, and no words or links of a stranger');

    // ---- Welsh ------------------------------------------------------------------------
    const cy = browser(base);
    r = await cy('/cy/');
    assert.match(r.text, /<html lang="cy">/);
    assert.match(r.text, /<link rel="canonical" href="https:\/\/play\.vesopa\.com\/cy\/">/);
    assert.match(r.text, /hreflang="en-GB" href="https:\/\/play\.vesopa\.com\/"/);
    assert.match(r.text, /og:locale" content="cy_GB"/);
    assert.match(r.text, /<title>Vesopa Play: cerddoriaeth/);
    assert.match(r.text, /“Alexa, open Customer Display”/, 'what is said to Alexa stays English');
    assert.ok(!r.text.includes('Vesopa Screen'));
    assert.strictEqual((await cy('/')).to, '/cy/', 'the choice is remembered');
    assert.strictEqual((await cy('/connect?code=ABCD')).to, '/cy/connect?code=ABCD');
    const pages = [['/cy/', r.text]];
    const see = async (at, body) => { const x = await cy(at, body); if (!x.to) pages.push([at, x.text]); return x; };
    await quiet(async () => {
      r = await see('/cy/guide');
      assert.match(r.text, /“Alexa, open Customer Display”[\s\S]*Cysylltu Echo â chod/);
      await see('/cy/connect?code=ZZZZZZZZ');
      await see('/cy/connect?code=1');
      await see('/cy/player?code=1');
      const link = (await svc.createLink('v', 'test')).code;
      assert.match((await see(`/cy/player?code=${link}`)).text, /Chwaraewr Vesopa Play/);
      await see('/cy/alexa');
      await see('/spotify/oauth/callback?error=access_denied');
      await see('/spotify/oauth/callback?state=x&code=1');
      await see('/spotify/oauth/callback?error=server_error');
      await see('/spotify/done');
      await see('/spotify/done?free=1');
      await see('/spotify/done?refused=1');
      await see('/spotify/done?refused=kept');
      await see('/connect/callback?code=1&state=none');
      r = await cy('/connect/vesopa');
      assert.match(r.to, /&ui_locales=cy$/, 'Vesopa Auth is asked for Welsh');
      r = await cy(`/connect/callback?code=1&state=${stateOf(r)}`);
      r = await see('/connect/venue');
      const token = /name="csrf" value="([^"]+)"/.exec(r.text)[1];
      await see('/connect/venue', { site: 99, csrf: token });
      r = await cy('/connect/venue', { site: 1, csrf: token });
      assert.match(r.to, /^\/cy\/connect\?code=/);
      await see(r.to);
      refused = true;
      await see(`/connect/callback?code=1&state=${stateOf(await cy('/connect/vesopa'))}`);
      refused = false;
      r = await cy(`/alexa/callback?code=1&state=${stateOf(await cy('/alexa/start'))}`);
      assert.strictEqual(r.to, '/cy/alexa');
      for (const done of ['', '?done=name', '?done=role', '?done=connected', '?done=settings', '?done=unlink', '?done=disconnect', '?done=echo']) await see(`/cy/alexa${done}`);
      const csrf = /name="csrf" value="([^"]+)"/.exec((await see('/cy/alexa')).text)[1];
      assert.strictEqual((await see('/alexa/do', { csrf, site: 1, act: 'echo', id: 1, echo: 'x2' })).status, 409);
      echo.length = 0;
      await see('/cy/alexa');
    });
    assert.match(pages.map((p) => p[1]).join(''), /Cysylltu cerddoriaeth ar gyfer Tom &#38; Co|Cysylltu cerddoriaeth ar gyfer Tom &amp; Co/);
    // Names, and words that are the same in both languages.
    const SAME = new Set(['Vesopa', 'Vesopa Play', 'Alexa', 'Alexa · Vesopa Play', 'Apple Music', 'Spotify', 'Echos', 'ABCD2345', 'Allow', 'Pass', 'Tom & Co', 'Two', 'manager@x.test', 'bTwo/b']);
    const left = (fs.existsSync(MISSES) ? fs.readFileSync(MISSES, 'utf8').trim().split('\n').filter(Boolean) : []).map((l) => JSON.parse(l)).filter((m) => !SAME.has(m.key) && !/<b>|\ue000/.test(m.key));
    assert.deepStrictEqual(left, [], 'every sentence has its Welsh');
    for (const [at, html] of pages) {
      assert.match(html, /<html lang="cy">/, at);
      for (const [tag, href] of html.matchAll(/<a\s[^>]*href="(\/[^"]*)"[^>]*>/g)) {
        if (/data-lang-switch/.test(tag) || /^\/connect\/vesopa/.test(href) || href === '/alexa/start') continue;
        assert.match(href, /^\/cy\//, `${at}: ${tag}`);
      }
    }
    assert.strictEqual((await cy('/?lang=en')).to, '/');
    assert.strictEqual((await cy('/')).status, 200, 'and back to English');
    ok(`Welsh: ${pages.length} pages with no English left, links stay in /cy/, and the way back`);

    // Nothing else on the server is touched, and other hosts are not either.
    assert.strictEqual((await cy('/cy/', null, { 'x-forwarded-host': 'backoffice.vesopaepos.com' })).status, 404);
    r = await cy('/connect/status?code=ZZZZZZZZ');
    assert.strictEqual(JSON.parse(r.text).error, 'That code has expired. Make a new one on the till or Vesopa Go.');
    assert.match((await go('/robots.txt')).text, /Sitemap: https:\/\/play\.vesopa\.com\/sitemap\.xml/);
    assert.match((await go('/sitemap.xml')).text, /<loc>https:\/\/play\.vesopa\.com\/cy\/<\/loc>/);
    const canonical = path.join(__dirname, '..', '..', 'shared', 'welsh');
    if (fs.existsSync(canonical)) for (const f of ['welsh.js', 'welsh-client.js']) assert.strictEqual(fs.readFileSync(path.join(__dirname, '..', 'src', 'welsh', f), 'utf8'), fs.readFileSync(path.join(canonical, f), 'utf8'), `${f}: run python tool/sync_welsh.py`);
    ok('JSON, other hosts, robots and the sitemap');

    // Until sign-in is set up the guide leaves it out, and says so in Welsh too.
    const { guidePage } = require('../src/play_guide');
    assert.ok(!guidePage('', { canSignIn: false }).includes('Connect with Vesopa'));

    // ---- Search engines and shared links -------------------------------------------------
    const file = (u) => path.join(__dirname, '..', 'public', new URL(u, 'https://play.vesopa.com').pathname);
    const seen = [];
    for (const [at, lang, pic, other] of [['/', 'en-GB', 'og.jpg', 'cy_GB'], ['/cy/', 'cy', 'og-cy.jpg', 'en_GB'], ['/guide', 'en-GB', 'og.jpg', 'cy_GB'], ['/cy/guide', 'cy', 'og-cy.jpg', 'en_GB'], ['/alexa', 'en-GB', 'og-alexa.jpg', 'cy_GB'], ['/cy/alexa', 'cy', 'og-alexa-cy.jpg', 'en_GB']]) {
      r = await browser(base)(at);
      const one = (re) => { const all = [...r.text.matchAll(re)]; assert.strictEqual(all.length, 1, `${at} ${re}`); return all[0][1]; };
      assert.strictEqual(one(/<link rel="canonical" href="([^"]+)"/g), `https://play.vesopa.com${at}`);
      assert.match(one(/<meta name="robots" content="([^"]+)"/g), /^index/);
      assert.strictEqual(one(/property="og:url" content="([^"]+)"/g), `https://play.vesopa.com${at}`);
      assert.strictEqual(one(/og:locale:alternate" content="([^"]+)"/g), other);
      for (const u of [one(/property="og:image" content="([^"]+)"/g), one(/name="twitter:image" content="([^"]+)"/g)]) { assert.ok(u.includes(`/${pic}?`), u); assert.ok(fs.existsSync(file(u)), u); }
      assert.strictEqual([...r.text.matchAll(/rel="alternate" hreflang/g)].length, 3);
      const facts = JSON.parse(one(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g))['@graph'];
      const page = facts.find((x) => x['@type'] === 'WebPage');
      assert.deepStrictEqual([page.url, page.inLanguage], [`https://play.vesopa.com${at}`, lang]);
      assert.ok(page.primaryImageOfPage.url.includes(pic));
      const words = one(/<meta name="description" content="([^"]+)"/g);
      assert.ok(words.length > 60 && words.length < 200, `${at}: ${words.length}`);
      seen.push(page.name, page.description, facts.find((x) => x['@type'] === 'SoftwareApplication').description);
      for (const [, u] of r.text.matchAll(/<link rel="(?:icon|apple-touch-icon|manifest)" href="([^"]+)"/g)) assert.ok(u.startsWith('/favicon.ico') || fs.existsSync(file(u)), u);
    }
    assert.strictEqual(new Set(seen).size, 12, 'each page and language in its own words');
    const app = JSON.parse(fs.readFileSync(file('/play-assets/brand/play.webmanifest'), 'utf8'));
    for (const i of app.icons) assert.ok(fs.existsSync(file(i.src)), i.src);
    r = await browser(base)('/sitemap.xml');
    assert.deepStrictEqual([...r.text.matchAll(/<url><loc>https:\/\/play\.vesopa\.com([^<]*)</g)].map((x) => x[1]), ['/', '/cy/', '/guide', '/cy/guide', '/alexa', '/cy/alexa']);
    for (const [, u] of r.text.matchAll(/<image:loc>([^<]+)</g)) assert.ok(fs.existsSync(file(u)), u);
    assert.match((await browser(base)('/robots.txt')).text, /Sitemap: https:\/\/play\.vesopa\.com\/sitemap\.xml/);
    assert.match((await browser(base)('/player?code=ABCD2345')).text, /name="robots" content="noindex"/);
    // The player opens with a venue's code only, and says whose page it is.
    assert.strictEqual((await browser(base)('/player')).to, '/');
    const stranger = await browser(base)('/player?code=ABCD2345');
    assert.strictEqual(stranger.status, 400);
    assert.ok(!/musickit/i.test(stranger.text), "Apple's sign-in is not started for a stranger");
    const player = await browser(base)(`/player?code=${(await svc.createLink('v', 'test')).code}`);
    assert.strictEqual(player.status, 200);
    assert.match(player.text, /<h1>Vesopa Play player<\/h1>/);
    for (const at of ['/', '/guide', '/alexa']) { const t = (await browser(base)(at)).text; assert.match(t, /Vesopa Software Ltd, company number 17362206/, at); assert.ok(!/type="?password/.test(t), at); }
    assert.match((await browser(base)('/')).text, /We never ask for those passwords/);
    assert.ok(!(await browser(base)('/player?code=ABCD2345')).text.includes('ld+json'), 'nothing said about a private page');
    ok('search and shared links: own words, picture and facts for each page and language; the files are there');
  } finally {
    server.close();
    server.closeAllConnections();
    fs.rmSync(path.dirname(MISSES), { recursive: true, force: true });
  }
  console.log(`\n${passed} passed`);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
