/**
 * Vesopa Play (src/play.js, play_spotify.js, play_apple.js) against a fake
 * Spotify, a real ES256 key for Apple's developer token, and a database in
 * memory:
 *   - Spotify connect: PKCE challenge + secret, state stored hashed, the
 *     redirect used at the start is the one used at the exchange, tokens sealed;
 *   - an old or unknown state refused; the access token refreshed near its
 *     end and a rotated refresh token stored; a refused refresh marks expired;
 *   - player commands reach the right Spotify endpoints; transfer sends one
 *     device; favourites sort first; the venue switch turns it all off;
 *   - link codes name the venue for 15 minutes only;
 *   - Apple's developer token is a valid ES256 JWT with kid / iss.
 */
'use strict';

process.env.EXPRESS_SECRET_KEY = 'test-sealing-key';
process.env.SPOTIFY_CLIENT_ID = 'SPCLIENT';
process.env.SPOTIFY_CLIENT_SECRET = 'SPSECRET';
process.env.SPOTIFY_REDIRECT_URI = 'https://play.test/spotify/oauth/callback';
process.env.SPOTIFY_REDIRECT_URI_BACKOFFICE = 'https://bo.test/spotify/oauth/callback';

const assert = require('assert');
const crypto = require('crypto');
const { createPlay } = require('../src/play');
const spotify = require('../src/play_spotify');
const apple = require('../src/play_apple');
const { unseal } = require('../src/express_kiosk');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };
const OFFICE = 'venue@x.test';

function fakePool() {
  const db = { conns: new Map(), pending: new Map(), links: new Map(), settings: new Map() };
  const ck = (o, p) => `${o}|${p}`;
  return {
    db,
    async query(sql, a = []) {
      sql = sql.replace(/\s+/g, ' ').trim();
      if (/^CREATE TABLE/.test(sql)) return [[]];
      if (/^SELECT \* FROM epos_play_connections/.test(sql)) return [[db.conns.get(ck(a[0], a[1]))].filter(Boolean)];
      if (/^SELECT \* FROM epos_play_settings/.test(sql)) return [[db.settings.get(a[0])].filter(Boolean)];
      if (/^INSERT INTO epos_play_settings \(office, enabled/.test(sql)) {
        const prev = db.settings.get(a[0]) || {};
        db.settings.set(a[0], { ...prev, office: a[0], enabled: a[1], default_provider: a[2], favourites: a[3], ...(/soloist_key_enc = VALUES/.test(sql) ? { soloist_key_enc: a[4] } : {}) });
        return [{}];
      }
      if (/^DELETE FROM epos_play_pending WHERE created_at/.test(sql)) return [{}];
      if (/^INSERT INTO epos_play_pending/.test(sql)) { db.pending.set(a[0], { state_hash: a[0], office: a[1], user_email: a[2], verifier_enc: a[3], redirect_uri: a[4], return_to: a[5], at: Date.now() }); return [{}]; }
      if (/^SELECT \* FROM epos_play_pending/.test(sql)) return [[db.pending.get(a[0])].filter(Boolean)];
      if (/^DELETE FROM epos_play_pending WHERE state_hash/.test(sql)) { db.pending.delete(a[0]); return [{}]; }
      if (/^INSERT INTO epos_play_connections .*'spotify'/.test(sql)) {
        const [office, account_id, account_name, product, country, access_enc, refresh_enc, access_until, connected_by, connected_at] = a;
        db.conns.set(ck(office, 'spotify'), { office, provider: 'spotify', account_id, account_name, product, country, access_enc, refresh_enc, access_until, connected_by, connected_at, status: 'connected' });
        return [{}];
      }
      if (/^INSERT INTO epos_play_connections .*'apple'/.test(sql)) {
        const [office, account_name, country, access_enc, connected_by, connected_at] = a;
        db.conns.set(ck(office, 'apple'), { office, provider: 'apple', account_name, country, access_enc, connected_by, connected_at, status: 'connected' });
        return [{}];
      }
      if (/^UPDATE epos_play_connections SET access_enc = \?, refresh_enc = \?/.test(sql)) { Object.assign(db.conns.get(ck(a[3], 'spotify')), { access_enc: a[0], refresh_enc: a[1], access_until: a[2], status: 'connected' }); return [{}]; }
      if (/^UPDATE epos_play_connections SET status = 'expired'/.test(sql)) { Object.assign(db.conns.get(ck(a[1], /'apple'/.test(sql) ? 'apple' : 'spotify')), { status: 'expired', last_error: a[0] }); return [{}]; }
      if (/^UPDATE epos_play_connections SET access_until = NULL/.test(sql)) { db.conns.get(ck(a[0], 'spotify')).access_until = null; return [{}]; }
      if (/^UPDATE epos_play_connections SET status = 'disconnected'/.test(sql)) { const c = db.conns.get(ck(a[0], a[1])); if (c) Object.assign(c, { status: 'disconnected', access_enc: null, refresh_enc: null }); return [{}]; }
      if (/^DELETE FROM epos_play_links/.test(sql)) return [{}];
      if (/^INSERT INTO epos_play_links/.test(sql)) { db.links.set(a[0], { office: a[1], created_by: a[2], expires_at: a[3] }); return [{}]; }
      if (/^SELECT office, created_by FROM epos_play_links/.test(sql)) { const l = db.links.get(a[0]); return [[l && l.expires_at > a[1] ? l : undefined].filter(Boolean)]; }
      if (/^ALTER TABLE/.test(sql)) return [[]];
      if (/^SELECT known_devices FROM epos_play_settings/.test(sql)) { const r = db.settings.get(a[0]); return [[r ? { known_devices: r.known_devices || null } : undefined].filter(Boolean)]; }
      if (/^INSERT INTO epos_play_settings \(office, known_devices\)/.test(sql)) { db.settings.set(a[0], { ...(db.settings.get(a[0]) || {}), office: a[0], known_devices: a[1] }); return [{}]; }
      if (/FROM offices/.test(sql)) return [[{ name: 'The Kitchen' }]];
      throw new Error(`fake pool: unhandled ${sql}`);
    },
  };
}

const sp500 = { on: false };
function fakeSpotify() {
  const calls = [];
  let n = 0;
  const reply = (status, body) => ({ ok: status < 400, status, json: async () => body, text: async () => (body == null ? '' : JSON.stringify(body)) });
  const fetchImpl = async (url, opts = {}) => {
    const u = new URL(url);
    calls.push({ method: opts.method || 'GET', path: u.pathname, query: Object.fromEntries(u.searchParams), body: opts.body, headers: opts.headers || {} });
    if (u.pathname === '/api/token') {
      const p = new URLSearchParams(opts.body);
      if (p.get('grant_type') === 'refresh_token' && p.get('refresh_token') === 'dead') return reply(400, { error: 'invalid_grant' });
      n++;
      return reply(200, { access_token: `AT${n}`, refresh_token: p.get('grant_type') === 'refresh_token' ? `RT${n}` : 'RT0', expires_in: 3600 });
    }
    if (u.pathname === '/v1/me') return reply(200, { id: 'kitchen', display_name: 'Kitchen Music', product: 'premium', country: 'GB' });
    if (u.pathname === '/v1/me/player/devices') return reply(200, { devices: [
      { id: 'd1', name: 'Bar speaker', type: 'Speaker', is_active: false, volume_percent: 40 },
      { id: 'd2', name: 'Till 1', type: 'Computer', is_active: true, volume_percent: 60 },
      { id: 'd3', name: 'Garden', type: 'Speaker', is_active: false, volume_percent: 20 },
    ] });
    // Play with no speaker named and nothing active: Spotify's own 500 "Server error." (2026-12-20).
    if (u.pathname === '/v1/me/player/play' && !u.searchParams.get('device_id') && sp500.on) return reply(500, { error: { status: 500, message: 'Server error.' } });
    if (u.pathname === '/v1/me/player' && (opts.method || 'GET') === 'GET') return reply(200, { is_playing: true, progress_ms: 1000, device: { id: 'd2', name: 'Till 1', type: 'Computer', is_active: true, volume_percent: 60 }, item: { uri: 'spotify:track:1', id: '1', name: 'Song', duration_ms: 200000, artists: [{ name: 'Band' }], album: { name: 'LP', images: [{ url: 'https://i/1' }] }, external_urls: { spotify: 'https://open.spotify.com/track/1' } } });
    return reply(204, null);
  };
  return { calls, fetchImpl };
}

(async () => {
  console.log('Vesopa Play');
  let clock = new Date('2026-12-19T22:00:00Z');
  const now = () => clock;
  const pool = fakePool();
  const sp = fakeSpotify();
  const svc = createPlay({ pool, fetchImpl: sp.fetchImpl, now, log: { warn() {} } });

  // ---- connect ---------------------------------------------------------------
  const url = new URL(await svc.beginSpotify(OFFICE, 'boss@x.test', { via: 'backoffice', returnTo: '/vesopa-play' }));
  assert.strictEqual(url.origin + url.pathname, 'https://accounts.spotify.com/authorize');
  assert.strictEqual(url.searchParams.get('client_id'), 'SPCLIENT');
  assert.strictEqual(url.searchParams.get('redirect_uri'), 'https://bo.test/spotify/oauth/callback');
  assert.strictEqual(url.searchParams.get('code_challenge_method'), 'S256');
  assert.ok(url.searchParams.get('scope').includes('user-modify-playback-state'));
  const state = url.searchParams.get('state');
  assert.ok(!pool.db.pending.has(state), 'state is stored hashed');
  ok('connect URL: PKCE, scopes, back-office redirect, state hashed');

  await assert.rejects(svc.finishSpotify('nope', 'c'), /expired/);
  const done = await svc.finishSpotify(state, 'CODE');
  assert.strictEqual(done.office, OFFICE);
  assert.strictEqual(done.returnTo, '/vesopa-play');
  assert.strictEqual(done.account, 'Kitchen Music');
  const tok = sp.calls.find((c) => c.path === '/api/token');
  const p = new URLSearchParams(tok.body);
  assert.strictEqual(p.get('redirect_uri'), 'https://bo.test/spotify/oauth/callback', 'same redirect at the exchange');
  assert.ok(p.get('code_verifier'));
  assert.strictEqual(tok.headers.Authorization, `Basic ${Buffer.from('SPCLIENT:SPSECRET').toString('base64')}`);
  const conn = pool.db.conns.get(`${OFFICE}|spotify`);
  assert.notStrictEqual(conn.access_enc, 'AT1');
  assert.strictEqual(unseal(conn.access_enc), 'AT1');
  assert.strictEqual(unseal(conn.refresh_enc), 'RT0');
  await assert.rejects(svc.finishSpotify(state, 'OTHER'), /expired/, 'a state is used once');
  assert.strictEqual((await svc.finishSpotify(state, 'CODE')).account, 'Kitchen Music', 'the same page opened again says what the first one did');
  assert.strictEqual(sp.calls.filter((c) => c.path === '/api/token').length, 1, 'and the code is exchanged once');
  ok('callback: code exchanged with the same redirect, tokens sealed, state single-use');

  const st = await svc.status(OFFICE);
  assert.strictEqual(st.spotify.connected, true);
  assert.strictEqual(st.spotify.premium, true);
  assert.strictEqual(st.enabled, true);
  ok('status shows the account and Premium');

  // ---- player ------------------------------------------------------------------
  const player = await svc.spotifyGet.player(OFFICE);
  assert.strictEqual(player.item.name, 'Song');
  assert.strictEqual(player.item.link, 'https://open.spotify.com/track/1');
  ok('player: now playing keeps its Spotify link');

  await svc.saveSettings(OFFICE, { favourites: [{ id: 'd3', name: 'Garden' }] }, 'boss');
  const devs = await svc.spotifyGet.devices(OFFICE);
  assert.deepStrictEqual(devs.devices.map((d) => d.id), ['d3', 'd2', 'd1']);
  ok('devices: favourites first, then the playing one');
  await new Promise((r) => setTimeout(r, 10));
  pool.db.settings.get(OFFICE).known_devices = JSON.stringify([...JSON.parse(pool.db.settings.get(OFFICE).known_devices), { id: 'echo1', name: 'Bedroom Echo Show', type: 'Speaker' }]);
  const devs2 = await svc.spotifyGet.devices(OFFICE);
  const echo = devs2.devices.find((d) => d.id === 'echo1');
  assert.ok(echo && echo.asleep === true, 'a speaker seen before comes back as asleep');
  assert.strictEqual(devs2.devices[devs2.devices.length - 1].id, 'echo1', 'asleep speakers go last');
  ok('devices: speakers seen before stay listed as asleep');

  sp.calls.length = 0;
  await svc.spotifyAction(OFFICE, 'transfer', { device_id: 'd1' });
  await svc.spotifyAction(OFFICE, 'play', { uri: 'spotify:playlist:abc', device_id: 'd1' });
  await svc.spotifyAction(OFFICE, 'volume', { volume: 130 });
  await svc.spotifyAction(OFFICE, 'next', {});
  const [tr, pl, vol, nx] = sp.calls;
  assert.strictEqual(tr.method, 'PUT'); assert.strictEqual(tr.path, '/v1/me/player');
  assert.deepStrictEqual(JSON.parse(tr.body), { device_ids: ['d1'], play: true });
  assert.strictEqual(pl.path, '/v1/me/player/play'); assert.strictEqual(pl.query.device_id, 'd1');
  assert.deepStrictEqual(JSON.parse(pl.body), { context_uri: 'spotify:playlist:abc' });
  assert.strictEqual(vol.query.volume_percent, '100');
  assert.strictEqual(nx.method, 'POST'); assert.strictEqual(nx.path, '/v1/me/player/next');
  await assert.rejects(svc.spotifyAction(OFFICE, 'queue', { uri: 'spotify:playlist:x' }), /Only songs/);
  sp.calls.length = 0;
  await svc.spotifyAction(OFFICE, 'save', { id: '4uLU6hMCjMI75M1A2tKUQC' });
  await svc.spotifyAction(OFFICE, 'unsave', { id: '4uLU6hMCjMI75M1A2tKUQC' });
  assert.strictEqual(sp.calls[0].method, 'PUT'); assert.strictEqual(sp.calls[0].path, '/v1/me/tracks'); assert.strictEqual(sp.calls[0].query.ids, '4uLU6hMCjMI75M1A2tKUQC');
  assert.strictEqual(sp.calls[1].method, 'DELETE');
  await assert.rejects(svc.spotifyAction(OFFICE, 'save', { id: 'bad id!' }), /Choose a song/);
  assert.ok(spotify.SCOPES.includes('user-library-modify'));
  ok('actions: transfer to one device, play a playlist there, volume clamped, next, heart / unheart a song');

  sp500.on = true;
  sp.calls.length = 0;
  await svc.spotifyAction(OFFICE, 'play', {});
  const plays = sp.calls.filter((c) => c.path === '/v1/me/player/play');
  assert.strictEqual(plays.length, 2, 'tried, then again on an awake speaker');
  assert.strictEqual(plays[1].query.device_id, 'd2', 'the active speaker first');
  sp500.on = false;
  const { api } = spotify;
  await assert.rejects(api({ accessToken: 'a', path: '/me/player/play', method: 'PUT',
    fetchImpl: async () => ({ ok: false, status: 502, text: async () => '{"error":{"status":502,"message":"Server error."}}' }) }), /did not answer properly/);
  ok('play with nothing playing goes to an awake speaker; Spotify\'s "Server error." is said in plain words');

  // ---- refresh ---------------------------------------------------------------
  clock = new Date(clock.getTime() + 3600 * 1000);
  sp.calls.length = 0;
  await svc.spotifyGet.player(OFFICE);
  assert.strictEqual(sp.calls[0].path, '/api/token');
  assert.strictEqual(unseal(pool.db.conns.get(`${OFFICE}|spotify`).refresh_enc), 'RT2');
  ok('an hour on: refreshed, rotated refresh token stored');

  // ---- switch off ------------------------------------------------------------
  await svc.saveSettings(OFFICE, { enabled: false }, 'boss');
  await assert.rejects(svc.spotifyGet.player(OFFICE), (e) => e.status === 403);
  await svc.saveSettings(OFFICE, { enabled: true }, 'boss');
  ok('venue switch off refuses every player call');

  // ---- dead refresh --------------------------------------------------------
  pool.db.conns.get(`${OFFICE}|spotify`).refresh_enc = require('../src/express_kiosk').seal('dead');
  pool.db.conns.get(`${OFFICE}|spotify`).access_until = null;
  await assert.rejects(svc.spotifyGet.player(OFFICE), (e) => e.status === 409);
  assert.strictEqual(pool.db.conns.get(`${OFFICE}|spotify`).status, 'expired');
  ok('a refused refresh marks the connection expired');

  // ---- links ---------------------------------------------------------------
  const link = await svc.createLink(OFFICE, 'till 1');
  assert.match(link.code, /^[A-HJ-NP-Z2-9]{8}$/);
  assert.ok(link.url.endsWith(`/connect?code=${link.code}`));
  assert.strictEqual(await svc.officeForLink(link.code.toLowerCase()), OFFICE);
  clock = new Date(clock.getTime() + 16 * 60000);
  await assert.rejects(svc.officeForLink(link.code), /expired/);
  ok('link code: names the venue, case-insensitive, gone after 15 minutes');

  // ---- soloist key ---------------------------------------------------------
  await svc.saveSettings(OFFICE, { soloist_key: 'sk-123' }, 'boss');
  assert.notStrictEqual(pool.db.settings.get(OFFICE).soloist_key_enc, 'sk-123');
  assert.strictEqual((await svc.soloist(OFFICE)).key, 'sk-123');
  assert.strictEqual((await svc.status(OFFICE)).soloist_key_set, true);
  ok('Soloist key sealed, handed to the till only');

  // ---- Apple developer token ----------------------------------------------
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
  process.env.APPLE_MUSIC_PRIVATE_KEY = privateKey.export({ type: 'pkcs8', format: 'pem' }).replace(/\n/g, '\\n');
  process.env.APPLE_MUSIC_TEAM_ID = 'TEAM123';
  process.env.APPLE_MUSIC_KEY_ID = 'KEY123';
  apple._reset();
  const jwt = svc.appleDeveloperToken().token;
  const [h, pl2, sig] = jwt.split('.');
  const dec = (s) => JSON.parse(Buffer.from(s, 'base64url').toString());
  assert.deepStrictEqual(dec(h), { alg: 'ES256', kid: 'KEY123' });
  assert.strictEqual(dec(pl2).iss, 'TEAM123');
  assert.ok(dec(pl2).exp > dec(pl2).iat);
  assert.ok(crypto.verify('sha256', Buffer.from(`${h}.${pl2}`), { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(sig, 'base64url')));
  ok('Apple developer token: ES256, kid, iss, verifies');

  assert.strictEqual(spotify.redirectUri('local'), 'http://127.0.0.1:8888/spotify/callback');
  assert.strictEqual(spotify.redirectUri('app'), 'vesopago://spotify-auth');
  ok('local redirect for a developer PC');

  console.log(`\n${passed} passed`);
})().catch((e) => { console.error(e); process.exit(1); });
