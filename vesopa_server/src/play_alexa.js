/**
 * Vesopa Play for Alexa (owner, 2026-12-20): "Vesopa Play should be the name
 * of the Alexa App, able to play music and show the orders and others on a
 * display screen compatible with Alexa."
 *
 * Three custom Alexa skills, one for each name people say (owner, 2026-12-23;
 * Amazon gives a skill one spoken name): "Alexa, open Customer Display" (the
 * skill called Vesopa Play), "Alexa, open Kitchen Display" and "Alexa, open
 * Display Music". Their endpoint is here
 * (POST /alexa/vesopa-play, root), so nothing runs on AWS Lambda and nothing
 * about a venue leaves this server except the words and screens Alexa shows.
 *
 *   * Opening a skill shows its screen, whatever that Echo showed before (the
 *     role in ALEXA_SKILL_ID, alexa_skills.js). Only opening does: a screen
 *     changed by touch, by voice or in Vesopa Go stays until the next "Alexa,
 *     open ...". A Customer Display that is locked stays one.
 *   * Amazon gives one Echo a different id in each skill, so an Echo used with
 *     two names is two rows in epos_play_alexa_devices, each linked once.
 *     `skill` says whose row it is: the screen that skill opens. NULL is a row
 *     from before there were three. alexa_echos.js says which rows are one Echo,
 *     and people are shown one.
 *   * Linking: an Echo is linked to a venue with a six-digit code made in
 *     Vesopa Go (Play > Kitchen Display / Customer Display > Link an Echo
 *     Show). The person says "Alexa, open Kitchen Display" and then the code (Amazon
 *     refuses "play" in the spoken name: it is one of its launch words). The
 *     code also names a screen, for a skill that has none of its own. Codes
 *     last 15 minutes and are kept hashed.
 *     Or the whole Amazon account is connected from the Alexa app, with a
 *     Vesopa sign-in and no code (src/alexa_link.js, 2026-12-22): each Echo
 *     then only asks which screen it is, and disabling the skill in the Alexa
 *     app disconnects them all. play.vesopa.com/alexa does the same from a
 *     browser (src/alexa_site.js).
 *   * Music by voice is OFF since 2026-12-23, the owner's decision: Spotify's
 *     Developer Policy bars apps that let people control Spotify by voice. Every
 *     button and touch control stays. To put it back: ALEXA_SPOTIFY_VOICE=1 in
 *     .env, and the voice model in alexa/display-music/with-spotify-voice.
 *     When it is on, the venue's Spotify (src/play.js) plays, pauses, skips,
 *     changes the volume and says what is playing. Alexa gives a skill no way
 *     to play Apple Music, so this is Spotify only.
 *   * Screens (Echo Show, APL): Kitchen Display lists the open kitchen tickets
 *     (src/kitchen.js) and "order 12 is ready" bumps one; Customer Display
 *     shows the orders ready for collection; Now playing shows the song. The
 *     screen asks for fresh data every few seconds (APL SendEvent, REFRESH_MS;
 *     Alexa has no way to push to a screen) and is only drawn again when
 *     something on it has changed. It stays up until somebody closes it.
 *   * The Customer Display also shows the bill being rung up, from the till
 *     (src/display_link.js), above everything else it does.
 *   * An Echo belongs to the venue from the first time it opens the skill, with
 *     no screen (role '') until one is chosen on it or in Vesopa Go.
 *   * An Echo with no screen (Pop, Dot) has the music and the kitchen by voice,
 *     or Order sounds: a bell for each new order (src/play_alexa_sounds.js).
 *   * Live: every kitchen, till and settings change reaches Go and the TVs over
 *     the back office's WebSocket (touched() and attachCast below).
 *   * Touch, on staff screens (touch() below; play_alexa_screens.js lists the
 *     gestures): open an order, swipe it away when it is ready, undo; play,
 *     move through and like songs; choose playlists and speakers. Speakers are
 *     every one the venue's Spotify can see, which includes Google Cast ones
 *     and the groups people make in Google Home or the Alexa app. Spotify has
 *     no way to make a group, and an Echo none to start a Cast itself.
 *   * The venue's choice of look, motion and adverts:
 *     src/play_alexa_settings.js.
 *   * Adverts: the venue's customer display adverts play on the Customer
 *     Display, and on the Kitchen Display while no order is waiting
 *     (src/play_alexa_adverts.js). The words over them come up when there is
 *     news and go by themselves (tell() below).
 *   * One skill does every screen (owner, 2026-12-23): what is said while a
 *     skill is open goes to that skill, whichever name it uses, so all three
 *     know every screen, and the buttons on the Customer Display change it too
 *     unless the venue has locked it.
 *   * Personal: the venue's name is on every screen, and a member of staff
 *     Alexa knows by voice is greeted by first name. Alexa says the name
 *     itself; the server never learns it and keeps nothing about the person.
 *   * Every request is checked as Amazon requires for a skill not on Lambda:
 *     the certificate chain from s3.amazonaws.com/echo.api/, the Signature-256
 *     over the exact body, the timestamp within 150 seconds, and our skill id
 *     (ALEXA_SKILL_ID, read by alexa_skills.js). A request that fails any of
 *     them is refused.
 *
 * Routes:
 *   POST /alexa/vesopa-play                   (root) Alexa's requests
 *   GET  /till/play/alexa, /api/play/alexa    linked Echos and their screens
 *   POST .../play/alexa/link                  { role, echo? } -> { code, expires_at, say }
 *   POST .../play/alexa/devices/:id           { role?, name?, till?, echo? }: the
 *        name and the till are the whole Echo's; echo is 'own', or another's key
 *   POST .../play/alexa/devices/:id/unlink    the whole Echo; { only: true } one name
 *   POST .../play/alexa/accounts/:id/disconnect
 *   POST .../play/alexa/settings              { look?, motion?, adverts?, sounds?, locked? }
 *   GET  /play/alexa/sounds/:token/live.mp3   Order sounds, for the Echo itself
 *   POST /till/play/alexa/authorize           Allow, in Vesopa Go (alexa_link.js)
 *   POST /till/play/alexa/connect, /finish    Connect Alexa, in Go (alexa_amazon.js)
 *
 * Set-up (owner's Amazon Developer account): docs/vesopa-play-alexa.md, and
 * the skill packages in vesopa_server/alexa/ (make-skills.js writes them).
 */
'use strict';

const crypto = require('crypto');
const tls = require('tls');
const express = require('express');
const { playable, advertToken, advertDocument, advertWords, pauseAdverts, nextAdvert } = require('./play_alexa_adverts');
const { createAccounts } = require('./alexa_link');
const { createAmazon } = require('./alexa_amazon');
const { echosOf, likelyEcho, skillOf: nameOf, shapeOf: sizeOf, seen: seenAt, starts, newKey } = require('./alexa_echos');
const { parseSkills, spokenName, NAMES: SPOKEN } = require('./alexa_skills');
const { createSettings } = require('./play_alexa_settings');
const { createSounds } = require('./play_alexa_sounds');
const { formatMoney, regionStore } = require('./region');
const { screenDocument, screenToken, showBar, PER_PAGE, AMBER } = require('./play_alexa_screens');

const ROLES = ['kitchen', 'customer', 'nowplaying'];
const SPEAKER_ROLES = ['nowplaying', 'sounds']; // what an Echo with no screen can do
const ROLE_NAMES = { kitchen: 'Kitchen Display', customer: 'Customer Display', nowplaying: 'Now playing screen', sounds: 'order sounds' };
const LINK_MINUTES = 15;
// How soon a change shows. An answer with nothing new in it draws nothing.
const REFRESH_MS = { customer: 3000, kitchen: 4000, choose: 5000, nowplaying: 10000 };
const AGAIN_MS = 60000; // a number nobody has collected is shown over the adverts again
const PAGE_MS = 45000; // a page opened by touch goes back to the Echo's own screen by itself
const IDLE_MS = 600000;
const SKEW_MS = 150000;

const err = (message, status) => Object.assign(new Error(message), { status });
const hash = (s) => crypto.createHash('sha256').update(String(s || '')).digest('hex');

// ---- Amazon's request check ---------------------------------------------------

/** The certificate address must be Amazon's echo.api bucket over https:443. */
function certUrlOk(raw) {
  let u;
  try { u = new URL(String(raw || '')); } catch { return false; }
  if (u.protocol.toLowerCase() !== 'https:') return false;
  if (u.hostname.toLowerCase() !== 's3.amazonaws.com') return false;
  if (u.port && u.port !== '443') return false;
  const path = require('path').posix.normalize(u.pathname);
  return path.startsWith('/echo.api/');
}

const certCache = new Map(); // url -> { leaf, until }

function splitPem(pem) {
  return String(pem).match(/-----BEGIN CERTIFICATE-----[\s\S]+?-----END CERTIFICATE-----/g) || [];
}

/** Leaf for echo-api.amazon.com, in date, chained up to a trusted root. */
function checkChain(pems, at) {
  const chain = pems.map((p) => new crypto.X509Certificate(p));
  if (!chain.length) throw err('No certificate.', 400);
  const leaf = chain[0];
  const t = at.getTime();
  for (const c of chain) {
    if (t < new Date(c.validFrom).getTime() || t > new Date(c.validTo).getTime()) throw err('Certificate out of date.', 400);
  }
  if (!String(leaf.subjectAltName || '').split(/,\s*/).includes('DNS:echo-api.amazon.com')) throw err('Certificate not for echo-api.amazon.com.', 400);
  for (let i = 0; i < chain.length - 1; i++) {
    if (!chain[i].checkIssued(chain[i + 1]) || !chain[i].verify(chain[i + 1].publicKey)) throw err('Certificate chain broken.', 400);
  }
  const top = chain[chain.length - 1];
  const trusted = tls.rootCertificates.some((r) => {
    const root = new crypto.X509Certificate(r);
    return root.fingerprint256 === top.fingerprint256 || (top.checkIssued(root) && top.verify(root.publicKey));
  });
  if (!trusted) throw err('Certificate not from a trusted root.', 400);
  return leaf;
}

/** Which skill a request came through. */
const appIdOf = (body) => (body && body.session && body.session.application && body.session.application.applicationId) ||
  (body && body.context && body.context.System && body.context.System.application && body.context.System.application.applicationId) || null;

async function verifyAlexa({ headers, rawBody, body, skillId, fetchImpl = fetch, now = () => new Date() }) {
  if (!skillId) throw err('The Vesopa Play skill is not set up on this server (ALEXA_SKILL_ID).', 503);
  if (!parseSkills(skillId).some((s) => s.id === appIdOf(body))) throw err('Not the Vesopa Play skill.', 400);
  const ts = body && body.request && Date.parse(body.request.timestamp);
  if (!ts || Math.abs(now().getTime() - ts) > SKEW_MS) throw err('Request too old.', 400);
  const url = headers['signaturecertchainurl'];
  const sig = headers['signature-256'];
  if (!certUrlOk(url) || !sig || !rawBody) throw err('Unsigned request.', 400);
  let leaf = certCache.get(url);
  if (!leaf || leaf.until < now().getTime()) {
    const r = await fetchImpl(url);
    if (!r.ok) throw err('Certificate unavailable.', 400);
    const cert = checkChain(splitPem(await r.text()), now());
    leaf = { cert, until: Math.min(new Date(cert.validTo).getTime(), now().getTime() + 3600000) };
    certCache.set(url, leaf);
  }
  const good = crypto.verify('sha256', rawBody, leaf.cert.publicKey, Buffer.from(String(sig), 'base64'));
  if (!good) throw err('Bad signature.', 400);
}

// ---- Screens (APL) ------------------------------------------------------------

const minutesAgo = (at, now) => {
  const m = Math.max(0, Math.round((now.getTime() - new Date(at).getTime()) / 60000));
  return m < 1 ? 'now' : m < 120 ? `${m} min` : `${Math.floor(m / 60)} h`;
};

/** What an order is known by. Not every till numbers them: then its table, or just "Order". */
const badgeOf = (t) => (t.ticketNo ? `#${t.ticketNo}` : t.tableNumber ? `T${t.tableNumber}` : 'Order');
/** ... and said aloud, with where it goes: "number 12, Table 4", "Table 4". */
const saidOf = (t) => [t.ticketNo ? `number ${t.ticketNo}` : '', ticketWords(t).where].filter(Boolean).join(', ') || 'an order';

/** Where it goes and what is in it. With each item's note: "no nuts", or "VOID", must not be missed. */
function ticketWords(t) {
  const where = t.tableNumber ? `Table ${t.tableNumber}` : (t.kind === 'takeaway' ? 'Takeaway' : (t.roomName || ''));
  const lines = (t.lines || []).filter((l) => !l.madeAt);
  const items = (lines.length ? lines : t.lines || []).map((l) => `${l.quantity > 1 ? `${l.quantity} ` : ''}${l.name}${l.note ? ` (${l.note})` : ''}`).join(', ');
  return { where, items };
}

/** On the Echo's bottom line: how to ask, in the words Alexa needs. */
const HINTS = {
  kitchen: 'Swipe an order right when it\'s ready, or say "order 12 is ready"',
  customer: 'We will show your number here when your order is ready',
  nowplaying: '', // its buttons are pictures, and the help page has the words
};
const HELP = {
  kitchen: ['"what\'s next"', '"how many orders are waiting"', '"order 12 is ready"', '"bring back order 12"', '"what\'s in order 12"'],
  customer: ['"kitchen display" or "display music"', '"which orders are ready"', '"pause the adverts" or "next advert"', '"resume the adverts"', '"what\'s playing"'],
  nowplaying: ['"play some jazz"', '"pause", "resume" or "next song"', '"volume up"', '"move the music to the bar"', '"show the speakers"'],
};
const HELP_SAID = {
  kitchen: 'You can say: what\'s next, how many orders are waiting, order 12 is ready, bring back order 12, or what\'s in order 12. For music, say play some jazz, pause, or next song.',
  customer: 'You can say: kitchen display, display music, which orders are ready, pause the adverts, next advert, or resume the adverts. For music, say play some jazz, or what\'s playing.',
  nowplaying: 'You can say: play some jazz, pause, next song, volume up, show the speakers, or move the music to, and a speaker\'s name.',
};
// Said instead while music by voice is off (spotifyVoice below).
const HELP_TOUCH = { ...HELP, customer: HELP.customer.slice(0, 4), nowplaying: ['"show the kitchen display"', '"show the customer display"', '"how many orders are waiting"', 'Music: use the buttons on the screen, or Vesopa Go'] };
const HELP_SAID_TOUCH = {
  kitchen: HELP_SAID.kitchen.split(' For music')[0],
  customer: HELP_SAID.customer.split(' For music')[0],
  nowplaying: 'You can say: show the kitchen display, show the customer display, or how many orders are waiting. For the music, use the buttons on the screen, or Vesopa Go.',
};
const MUSIC_INTENTS = ['PlayMusicIntent', 'VolumeIntent', 'WhatsPlayingIntent', 'ShowSpeakersIntent', 'ChooseSpeakerIntent', 'AMAZON.PauseIntent', 'AMAZON.ResumeIntent', 'AMAZON.NextIntent', 'AMAZON.PreviousIntent'];
const GO_CHOICE = { kitchen: 'Kitchen Display', customer: 'Customer Display', nowplaying: 'Music (or Now playing screen)' }; // as Vesopa Go lists them, now and up to 1.3.12
const linkSteps = (role) => ['1. Open Vesopa Go and choose Vesopa Play', '2. Beside Screens, tap + (Add), then "Link an Echo with a code"', `3. Choose ${GO_CHOICE[role] || 'Kitchen Display or Customer Display'}`, '4. Say the six numbers it shows'];

// The same, once venues can connect from the Alexa app (src/alexa_link.js).
const CONNECT_STEPS = ['1. In the Alexa app, open More, Skills & Games, Your Skills', '2. Choose Vesopa Play and link your account', '3. Sign in with Vesopa and choose your venue', 'Or say the six-digit code from Vesopa Go'];
const CHOICES = [{ role: 'kitchen', label: 'Kitchen Display', icon: 'orders' }, { role: 'customer', label: 'Customer Display', icon: 'customers' }, { role: 'nowplaying', label: 'Now playing', icon: 'music' }];
/** A screen by any of its names: Amazon's own match first, then the words ("customer orders" is not the kitchen). */
const heardScreen = (req) => {
  const s = req.intent && req.intent.slots && req.intent.slots.screen;
  const found = ((s && s.resolutions && s.resolutions.resolutionsPerAuthority) || []).flatMap((a) => a.values || []).map((v) => v.value && v.value.id);
  return found.find((id) => ROLES.includes(id) || id === 'sounds') || spokenRole(s && s.value);
};
const spokenRole = (s) => (/sound|bell|chime/i.test(s || '') ? 'sounds' : /customer|collect/i.test(s || '') ? 'customer' : /kitchen|order|chef/i.test(s || '') ? 'kitchen' : /now|play|music|song/i.test(s || '') ? 'nowplaying' : null);

/** What kind of Echo: its screen's size, 'none' with no screen, 'screen' when it does not say. Never which one. */
function shapeOf(body) {
  const v = body.context && body.context.Viewport;
  const d = body.context && body.context.System && body.context.System.device;
  if (!d || !d.supportedInterfaces || !d.supportedInterfaces['Alexa.Presentation.APL']) return 'none';
  return v && v.pixelWidth ? `${Number(v.pixelWidth)}x${Number(v.pixelHeight)}${v.shape === 'ROUND' ? ' round' : ''}` : 'screen';
}
/** The model, as near as its screen says. */
const SHAPES = { none: 'Echo speaker', '960x480': 'Echo Show 5', '1024x600': 'Echo Show', '1280x800': 'Echo Show 8', '1920x1080': 'Echo Show 15' };
const kindName = (shape) => (/round/.test(shape || '') ? 'Echo Spot' : SHAPES[shape] || 'Echo Show');

const open = (t) => (t.stations || []).some((s) => s.status !== 'done');

// ---- The service ----------------------------------------------------------------

function createAlexa({ pool, play, kitchen = require('./kitchen'), adverts = (office) => require('./display_adverts').advertsFor(pool, office), mediaBase = process.env.BACKOFFICE_URL || 'https://backoffice.vesopaepos.com', skillId = process.env.ALEXA_SKILL_ID, fetchImpl = fetch, now = () => new Date(), verify = true, log = console, tokenKey = process.env.JWT_SECRET, linkFromApp = Boolean(process.env.ALEXA_LINK_CLIENT_SECRET), brandFor, settleMs = 500, amazon: amazonKeys = {},
  broadcast = null, cacheMs = 0, moneyOf = null, spotifyVoice = process.env.ALEXA_SPOTIFY_VOICE === '1' }) {
  const accounts = createAccounts({ pool, tokenKey, now });
  const skills = parseSkills(skillId);
  /** The skill a request came through. One nobody named has no screen of its own. */
  const skillOf = (body) => skills.find((s) => s.id === appIdOf(body)) || { id: null, role: null, first: false, link: false };
  /** The skill whose own screen that is; none, when one skill does them all. */
  const servedBy = (role) => skills.find((s) => s.role === (role === 'sounds' ? 'kitchen' : role));
  /** What to open for a screen: its own skill's name, or the one there is. */
  const opening = (role) => spokenName((servedBy(role) || skills.find((s) => s.role) || { role }).role);
  const amazon = createAmazon({ accounts, skillId, fetchImpl, now: () => now().getTime(), log, linking: linkFromApp, ...amazonKeys });
  // A song or a playlist of Spotify's is always shown with Spotify's logo.
  const SPOTIFY_LOGO = `${mediaBase.replace(/\/$/, '')}/play-assets/spotify-logo-white.png`;
  const settings = createSettings({ pool, mediaBase, log, ...(brandFor ? { brandFor } : {}) });
  let relay = null; // the tills' bills (display_link.js), once the server is up
  let live = null; // the phones' live notifications of a TV (go_live.js)
  const regions = regionStore(pool);
  const money = moneyOf || (async (office) => { const { currency } = await regions.regionFor(office); return (minor) => formatMoney(minor, currency); });

  // ---- What is live -------------------------------------------------------------
  const watchers = new Set(); // (office) => void: the TVs
  const boards = new Map(); // office -> { at, tickets }: many screens, one read
  async function board(office) {
    const kept = boards.get(office);
    if (kept && now().getTime() - kept.at < cacheMs) return kept.tickets;
    const tickets = Promise.resolve(kitchen.loadBoard(pool, office, 30));
    if (cacheMs) {
      boards.set(office, { at: now().getTime(), tickets });
      tickets.catch(() => boards.delete(office));
    }
    return tickets;
  }
  const sounds = createSounds({ waiting: async (office) => (await board(office)).filter(open).map((t) => t.id), log });

  /** Something a screen of [office] shows has moved: an order, a bill, a song. */
  function touched(office, what = '') {
    if (!office) return;
    if (what !== 'bill') { boards.delete(office); sounds.look(office); }
    for (const w of watchers) w(office);
    if (what === 'bill') billNews(office);
  }
  /** Vesopa Go's small pictures of the screens follow the bill too: once a second at most, however fast it is rung up. */
  const billSoon = new Set();
  function billNews(office) {
    if (!broadcast || billSoon.has(office)) return;
    billSoon.add(office);
    const t = setTimeout(() => {
      billSoon.delete(office);
      try { broadcast({ type: 'play:changed', what: 'bill' }, { office }); } catch { /* live update only */ }
    }, 1000);
    if (t.unref) t.unref();
  }
  /** An Echo, or what one shows, changed: Vesopa Go lists it again, and the tills know whether to send their bills. */
  function changed(office) {
    if (broadcast) { try { broadcast({ type: 'play:changed', what: 'screens' }, { office }); } catch { /* live update only */ } }
    if (relay) relay.refresh(office);
    touched(office, 'screens');
  }
  /** Marked ready or brought back from an Echo: the kitchen's own screens hear it too. */
  function moved(office, id) {
    if (broadcast) { try { broadcast({ type: 'kitchen.ticket', id, office }, { office }); } catch { /* live update only */ } }
    touched(office);
  }

  let ready = null;
  function ensure() {
    ready ||= Promise.all([
      pool.query(`CREATE TABLE IF NOT EXISTS epos_play_alexa_devices (
          id INT AUTO_INCREMENT PRIMARY KEY,
          office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
          device_hash CHAR(64) NOT NULL,
          role VARCHAR(16) NOT NULL,
          name VARCHAR(120) NULL,
          linked_by VARCHAR(255) NULL,
          linked_at DATETIME NOT NULL,
          last_seen DATETIME NULL,
          UNIQUE KEY uq_device (device_hash),
          KEY k_office (office)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`),
      pool.query(`CREATE TABLE IF NOT EXISTS epos_play_alexa_links (
          code_hash CHAR(64) NOT NULL PRIMARY KEY,
          office VARCHAR(190) NOT NULL,
          role VARCHAR(16) NOT NULL,
          created_by VARCHAR(255) NULL,
          expires_at DATETIME NOT NULL
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`),
      pool.query(accounts.TABLE),
      pool.query(settings.TABLE),
    ]).then(() => pool.query(accounts.UPGRADE)).then(() => pool.query('ALTER TABLE epos_play_alexa_devices ADD COLUMN IF NOT EXISTS link_id INT NULL, ADD COLUMN IF NOT EXISTS shape VARCHAR(24) NULL, ADD COLUMN IF NOT EXISTS till VARCHAR(64) NULL, ADD COLUMN IF NOT EXISTS skill VARCHAR(16) NULL, ADD COLUMN IF NOT EXISTS user_hash CHAR(64) NULL, ADD COLUMN IF NOT EXISTS echo VARCHAR(40) NULL'))
      .then(() => pool.query('ALTER TABLE epos_play_alexa_links ADD COLUMN IF NOT EXISTS echo VARCHAR(40) NULL')).then(() => pool.query(settings.UPGRADE)).catch((e) => { ready = null; throw e; });
    return ready;
  }

  const rowsOf = async (office) => {
    await ensure();
    const [rows] = await pool.query('SELECT * FROM epos_play_alexa_devices WHERE office = ? ORDER BY linked_at, id', [office]);
    // One playing the order sounds says nothing for hours, and is in use.
    return rows.map((r) => (ringing(r) ? { ...r, last_seen: now() } : r));
  };
  const setOn = async (rows, column, value) => {
    for (const r of rows) await pool.query(`UPDATE epos_play_alexa_devices SET ${column} = ? WHERE id = ?`, [value, r.id]);
  };
  const forget = async (rows) => {
    for (const r of rows) { await pool.query('DELETE FROM epos_play_alexa_devices WHERE id = ?', [r.id]); sounds.stop(r.id); }
  };
  const ringing = (r) => r.role === 'sounds' && sounds.playing(r.id);

  /**
   * The venue's Echos: `echos`, with every name each is linked under;
   * `devices`, the same Echos as an app from before that reads them, by the row
   * in use; and `older_echos`, which are probably those same ones from before.
   */
  async function echoList(office) {
    const { echos: found, older } = echosOf(await rowsOf(office), now().getTime());
    const alike = {};
    const devs = [];
    const echos = found.map(({ key, rows }) => {
      const shape = sizeOf({ rows });
      const kind = kindName(shape);
      alike[kind] = (alike[kind] || 0) + 1;
      const own = rows.find((r) => r.name);
      const screen = shape !== 'none';
      const [top] = rows;
      const about = { name: own ? own.name : `${kind}${alike[kind] > 1 ? ` (${alike[kind]})` : ''}`, named: Boolean(own), kind, screen, roles: screen ? ROLES : SPEAKER_ROLES, till: (rows.find((r) => r.till) || {}).till || null, linked_at: rows.map((r) => r.linked_at).sort((a, b) => new Date(a) - new Date(b))[0] };
      devs.push({ id: top.id, role: top.role, skill: top.skill || null, echo: key, ...about, ringing: ringing(top), last_seen: top.last_seen });
      return {
        key, ...about,
        now: { id: top.id, role: top.role, skill: nameOf(top), last_seen: top.last_seen, ringing: ringing(top) },
        names: rows.map((r) => ({ id: r.id, skill: nameOf(r), name: SPOKEN[nameOf(r)], role: r.role, last_seen: r.last_seen })),
      };
    });
    return { echos, devices: devs, older_echos: older.map((r) => ({ id: r.id, name: r.name || kindName(r.shape), kind: kindName(r.shape), last_seen: r.last_seen })) };
  }
  const devices = async (office) => (await echoList(office)).devices;

  /** One row and the Echo it is on, or null. An older one is by itself. */
  async function echoWith(office, id) {
    const rows = await rowsOf(office);
    const row = rows.find((x) => x.id === Number(id));
    if (!row) return null;
    const { echos } = echosOf(rows, now().getTime());
    return { row, echos, echo: echos.find((e) => e.rows.includes(row)) || { key: null, rows: [row] } };
  }

  /** A screen a customer sees is in use, so the tills send their bills here. */
  async function wantsBills(office) {
    if ([...tvs].some((t) => t.office === office && t.role === 'customer')) return true;
    await ensure();
    const [rows] = await pool.query("SELECT id FROM epos_play_alexa_devices WHERE office = ? AND role = 'customer' AND last_seen > ? LIMIT 1", [office, new Date(now().getTime() - 24 * 3600000)]);
    return rows.length > 0;
  }
  const tvs = new Set(); // { office, role } for each TV connected now (attachCast)

  /** `echo`: the Echo on the list it is for, which then gets this name too. */
  async function createLink(office, role, by, echo = null) {
    if (!ROLES.includes(role)) throw err('Choose Kitchen Display, Customer Display or Now playing.', 400);
    await ensure();
    await pool.query('DELETE FROM epos_play_alexa_links WHERE expires_at < ?', [now()]);
    let code;
    for (let i = 0; i < 6; i++) {
      code = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
      const [[taken]] = await pool.query('SELECT code_hash FROM epos_play_alexa_links WHERE code_hash = ?', [hash(code)]);
      if (!taken) break;
    }
    const expires = new Date(now().getTime() + LINK_MINUTES * 60000);
    let key = null;
    if (echo) {
      const e = echosOf(await rowsOf(office), now().getTime()).echos.find((x) => x.key === String(echo));
      if (!e) throw err('That Echo is not on the list any more.', 404);
      key = e.key;
      // Not settled yet: a key that stays the same until the code is used.
      if (e.rows.some((r) => r.echo !== key)) { key = newKey('x'); await setOn(e.rows, 'echo', key); }
    }
    await pool.query('INSERT INTO epos_play_alexa_links (code_hash, office, role, created_by, expires_at, echo) VALUES (?, ?, ?, ?, ?, ?)', [hash(code), office, role, by || null, expires, key]);
    return { code, role, expires_at: expires.toISOString(), say: opening(role), echo: key };
  }

  /** The whole Echo, or `only` the one name. */
  async function unlink(office, id, only = false) {
    const it = await echoWith(office, id);
    if (it) await forget(only ? [it.row] : it.echo.rows);
    changed(office);
    return { ok: true };
  }

  /** "Bar", "Pass": told apart when a venue has several. Empty clears it. */
  async function rename(office, id, name) {
    const clean = String(name || '').replace(/\s+/g, ' ').trim().slice(0, 60);
    const it = await echoWith(office, id);
    if (it) await setOn(it.echo.rows, 'name', clean || null);
    changed(office);
    return { ok: true };
  }

  /** The owner knows which names are on one Echo: 'own' for one that is by itself, or the key of the Echo it is on. */
  async function setEcho(office, id, to) {
    const it = await echoWith(office, id);
    if (!it) throw err('That Echo is not on the list any more.', 404);
    if (to === 'own') await setOn([it.row], 'echo', newKey('own-'));
    else {
      const other = it.echos.find((e) => e.key === String(to || ''));
      if (!other) throw err('That Echo is not on the list any more.', 404);
      if (other.rows.includes(it.row)) return { ok: true };
      if (other.rows.some((r) => nameOf(r) === nameOf(it.row))) throw err('That is another Echo: it is already linked with the same name.', 409);
      if (it.row.shape && sizeOf(other) && it.row.shape !== sizeOf(other)) throw err('That is another Echo: its screen is a different size.', 409);
      await tie(it.row, other.rows, newKey('t'));
    }
    changed(office);
    return { ok: true };
  }
  /** `row` is on the Echo that has `rows`, and is called what it is called. */
  async function tie(row, rows, key) {
    await setOn([row, ...rows].filter((r) => r.echo !== key), 'echo', key);
    row.echo = key;
    await calledAs(row, rows);
  }
  async function calledAs(row, rows) {
    for (const column of ['name', 'till']) {
      const value = (rows.find((r) => r[column]) || {})[column];
      if (value && row[column] !== value) { await setOn([row], column, value); row[column] = value; }
    }
  }

  /** What this Echo does, chosen in Go or the back office. A screen changes at its next request, in seconds. */
  async function setRole(office, id, role) {
    const found = await echoWith(office, id);
    const screen = !found || found.row.shape !== 'none';
    if (found && !(screen ? ROLES : SPEAKER_ROLES).includes(role)) throw err(screen ? 'Choose Kitchen Display, Customer Display or Now playing.' : 'This Echo has no screen. Choose Music or Order sounds.', 400);
    if (!found && !ROLES.includes(role)) throw err('Choose Kitchen Display, Customer Display or Now playing.', 400);
    await pool.query('UPDATE epos_play_alexa_devices SET role = ? WHERE office = ? AND id = ?', [role, office, Number(id)]);
    if (role !== 'sounds') sounds.stop(Number(id));
    changed(office);
    return { ok: true };
  }

  /** Whose bill a Customer Display shows: one till's, or (null) the last one touched. */
  async function setTill(office, id, till) {
    const it = await echoWith(office, id);
    if (it) await setOn(it.echo.rows, 'till', String(till || '').slice(0, 64) || null);
    changed(office);
    return { ok: true };
  }

  /** For the settings page: what is chosen, and what the venue's look would be. */
  async function looks(office) {
    await ensure();
    const [chosen, venueLook] = await Promise.all([settings.get(office), settings.venueBrand(office)]);
    return { settings: chosen, venueLook };
  }

  async function saveSettings(office, patch) {
    await ensure();
    const saved = await settings.save(office, patch);
    changed(office);
    return saved;
  }

  async function venueName(office) {
    try {
      const [[row]] = await pool.query('SELECT venue_name FROM epos_branding WHERE office = ?', [office]);
      return String((row && row.venue_name) || '').trim();
    } catch { return ''; }
  }

  /** The bill in front of the customer, in words, or null between sales. */
  async function billOf(office, till) {
    const b = relay && relay.bill(office, till);
    if (!b) return null;
    const said = await money(office);
    const lines = (Array.isArray(b.lines) ? b.lines : []).map((l) => ({
      name: `${!l.modifier && Number(l.quantity) !== 1 ? `${Number(l.quantity) || 1} x ` : ''}${String(l.name || '').slice(0, 80)}`, more: Boolean(l.modifier), price: l.modifier && !l.total_minor ? '' : said(l.total_minor),
    }));
    const paid = b.state === 'paid';
    const due = Math.max(0, (Number(b.total_minor) || 0) - (paid ? 0 : Number(b.paid_minor) || 0));
    return { paid, lines, total: said(due), label: paid ? 'Paid' : Number(b.paid_minor) > 0 ? 'Left to pay' : 'Total', change: paid && Number(b.change_minor) > 0 ? said(b.change_minor) : '', saved: Number(b.discount_minor) > 0 ? said(b.discount_minor) : '' };
  }

  /**
   * What each screen shows now: the same words in Vesopa Go, on the Echo and on
   * the TV. `only` is the one screen wanted: Spotify is not asked for the rest.
   */
  async function screens(office, { only = null, till = null } = {}) {
    const at = now();
    const out = {};
    const [venue, look, bill] = await Promise.all([venueName(office), settings.lookOf(office), !only || only === 'customer' ? billOf(office, till) : null]);
    let tickets = [];
    try { if (only !== 'nowplaying') tickets = await board(office); } catch (e) { log.warn && log.warn('[alexa] board', e.message); }
    const live = tickets.filter(open);
    const done = tickets.filter((t) => !open(t)).sort((a, b) => doneAt(b) - doneAt(a));
    const top = live[0];
    out.kitchen = {
      waiting: live.length,
      title: live.length ? `Orders · ${live.length} live` : 'Orders',
      line1: top ? [...new Set([top.ticketNo || !top.tableNumber ? badgeOf(top) : '', ticketWords(top).where])].join(' ').trim() : 'No orders waiting',
      line2: top ? ticketWords(top).items : 'New orders appear here by themselves',
      cards: live.slice(0, 24).map((t) => ({
        id: t.id, badge: badgeOf(t), mark: t.ticketNo ? undefined : `${badgeOf(t)}${String(t.id).slice(0, 8)}`, colour: t.rushed ? AMBER : look.accent, where: ticketWords(t).where, items: ticketWords(t).items, when: minutesAgo(t.placedAt, at),
      })),
      rows: live.slice(top ? 1 : 0, 6).map((t) => ({
        badge: badgeOf(t), colour: t.rushed ? AMBER : look.accent,
        text: [ticketWords(t).where, ticketWords(t).items].filter(Boolean).join(' · '), when: minutesAgo(t.placedAt, at),
      })),
    };
    // Customers collect by number: an order without one is not theirs to look for.
    const toCollect = done.filter((t) => t.ticketNo);
    const beingMade = live.filter((t) => t.ticketNo);
    out.customer = {
      ready: toCollect.slice(0, 6).map(badgeOf),
      making: beingMade.slice(0, 10).map(badgeOf),
      title: toCollect.length ? 'Ready for collection' : 'Welcome',
      line1: toCollect.length ? toCollect.slice(0, 4).map(badgeOf).join('   ') : 'Your order will show here',
      line2: beingMade.length ? `Being made: ${beingMade.slice(0, 6).map(badgeOf).join(', ')}` : 'Thank you for visiting',
      rows: [],
    };
    if (bill) {
      const items = bill.lines.filter((l) => !l.more).map((l) => l.name);
      Object.assign(out.customer, {
        bill,
        title: bill.paid ? 'Thank you' : 'Your order',
        line1: `${bill.label} ${bill.total}`,
        line2: bill.paid ? (bill.change ? `Your change is ${bill.change}` : 'Thank you for visiting') : items.slice(-6).join(', '),
      });
    }
    if (!only || only === 'nowplaying') try {
      const p = await play.spotifyGet.player(office);
      const player = {
        controls: true, playing: Boolean(p && p.playing && p.item), output: p && p.device ? p.device.name : 'Choose a speaker',
        volume: p && p.device && p.device.volume != null ? p.device.volume : null,
      };
      out.nowplaying = p && p.item
        ? { ...player, track: p.item.id || p.item.uri || p.item.name, liked: p.item.id || null, duration: p.item.duration_ms || 0, progress: p.progress_ms || 0, title: p.playing ? 'Now playing' : 'Paused', line1: p.item.name, line2: (p.item.artists || []).join(', '), image: p.item.image || null, brand: SPOTIFY_LOGO, on: p.device ? `Playing on ${p.device.name}` : '', rows: p.device ? [{ badge: 'ON', colour: look.accent, text: p.device.name, when: p.device.volume != null ? `${p.device.volume}%` : '' }] : [] }
        : { ...player, title: 'Vesopa Play', line1: 'Nothing playing', line2: spotifyVoice ? 'Say "Alexa, ask Display Music to play some jazz"' : 'Choose a playlist or a song', rows: [] };
    } catch {
      out.nowplaying = { title: 'Vesopa Play', line1: 'Spotify is not connected', line2: 'Connect it in Vesopa Go: Settings > Vesopa Play', rows: [] };
    }
    for (const r of ROLES) if (out[r]) Object.assign(out[r], { venue, look, hint: HINTS[r] });
    if (bill) out.customer.hint = toCollect.length ? `Ready to collect: ${out.customer.ready.join('  ')}` : '';
    return out;
  }
  const doneAt = (t) => Math.max(0, ...(t.stations || []).map((s) => (s.doneAt ? new Date(s.doneAt).getTime() : 0)));

  async function view(office) {
    await ensure();
    const [{ devices: list, echos, older_echos }, s, linked, chosen, venue] = await Promise.all([echoList(office), screens(office), accounts.list(office), settings.get(office), settings.venueBrand(office)]);
    const tills = relay ? relay.tills(office) : [];
    // A Customer Display that follows one till shows that till's bill, not the last one touched.
    const own = new Map();
    for (const till of new Set(list.filter((d) => d.role === 'customer' && d.till).map((d) => d.till))) own.set(till, (await screens(office, { only: 'customer', till })).customer);
    list.forEach((d, i) => { if (d.role === 'customer' && own.has(d.till)) { d.shows = own.get(d.till); echos[i].now.shows = d.shows; } });
    return { tills, configured: skills.length > 0, skill_name: 'Vesopa Play', devices: list, echos, older_echos, screens: s, accounts: linked, settings: chosen, venue_look: venue, can_connect: amazon.ready };
  }

  /** "Disconnect" in Go or the back office: that Amazon account's Echos. */
  async function disconnect(office, id) {
    const had = await rowsOf(office);
    await accounts.remove(office, id);
    const left = new Set((await rowsOf(office)).map((d) => d.id));
    for (const d of had) if (!left.has(d.id)) sounds.stop(d.id);
    changed(office);
    return { ok: true };
  }

  // ---- Alexa's requests ---------------------------------------------------------

  const xml = (t) => String(t).replace(/[<>&"']/g, (c) => `&#${c.charCodeAt(0)};`);
  const say = (text, { end = false, reprompt = null, screen = null, apl = false, adverts: ads = null, shown = null, role = 'nowplaying', maxVersion = null, listen = false, person = null, opened = false, refreshMs = null, quietly = false, ring = false } = {}) => {
    // A screen refresh (APL UserEvent) answers with no words at all.
    const response = text ? { outputSpeech: { type: 'PlainText', text } } : {};
    if (text && person) {
      response.outputSpeech = { type: 'SSML', ssml: `<speak>Hello <alexa:name type="first" personId="${xml(person)}"/>. ${xml(text)}</speak>` };
    }
    if (!text && ring) response.outputSpeech = { type: 'SSML', ssml: `<speak><audio src="${ORDER_SOUND}"/></speak>` };
    if (reprompt) response.reprompt = { outputSpeech: { type: 'PlainText', text: reprompt } };
    if (screen && apl && ads) {
      const token = advertToken(ads.role, ads.list, screen.look, ads.nav);
      response.directives = [shown === token
        // Already on this Echo: only the words change, the film plays on. A
        // command that does nothing when they have not, so Alexa keeps the screen.
        ? { type: 'Alexa.Presentation.APL.ExecuteCommands', token, commands: ads.news ? [...advertWords(screen), ...(ads.news.show ? [showBar(ads.news.ms)] : [])] : [{ type: 'Idle', delay: 0 }] }
        : {
          type: 'Alexa.Presentation.APL.RenderDocument',
          token,
          document: advertDocument({ role: ads.role, adverts: ads.list, look: screen.look, nav: ads.nav, refreshMs: REFRESH_MS[ads.role], idleMs: IDLE_MS, maxVersion }),
          datasources: { screen },
        }];
    } else if (screen && apl && quietly && shown === screenToken(role, screen)) {
      // It asked, and nothing has changed: the page is left alone. A command that
      // does nothing, rather than no answer, so Alexa keeps the screen.
      response.directives = [{ type: 'Alexa.Presentation.APL.ExecuteCommands', token: shown, commands: [{ type: 'Idle', delay: 0 }] }];
    } else if (screen && apl) {
      response.directives = [{ type: 'Alexa.Presentation.APL.RenderDocument', token: screenToken(role, screen), document: screenDocument({ role, screen, refreshMs: refreshMs ?? (listen === 'link' ? 0 : REFRESH_MS[role] || PAGE_MS), idleMs: IDLE_MS, maxVersion, shown, opened }), datasources: { screen } }];
      // Left open (no shouldEndSession at all) so the screen stays and refreshes.
      if (listen) response.shouldEndSession = false;
    } else {
      response.shouldEndSession = end;
    }
    return { version: '1.0', response };
  };

  const ORDER_SOUND = `${mediaBase.replace(/\/$/, '')}/play-assets/sounds/order.mp3`;

  // ---- Order sounds, on an Echo with no screen -----------------------------------
  const soundSig = (id) => crypto.createHmac('sha256', `alexa-sounds:${tokenKey}`).update(String(id)).digest('base64url');
  const canRing = (body) => Boolean(body.context.System.device.supportedInterfaces && body.context.System.device.supportedInterfaces.AudioPlayer);
  /** Alexa's order to play the stream; `after` is the one it is playing now. */
  function ringOn(id, text = '', after = null) {
    const token = `vesopa-order-sounds-${now().getTime()}`;
    return {
      version: '1.0',
      response: {
        ...(text ? { outputSpeech: { type: 'PlainText', text } } : {}),
        directives: [{
          type: 'AudioPlayer.Play', playBehavior: after ? 'ENQUEUE' : 'REPLACE_ALL',
          audioItem: { stream: { url: `${mediaBase.replace(/\/$/, '')}/play/alexa/sounds/${id}.${soundSig(id)}/live.mp3`, token, ...(after ? { expectedPreviousToken: after } : {}), offsetInMilliseconds: 0 }, metadata: { title: 'Order sounds', subtitle: 'Vesopa Play' } },
        }],
        ...(after ? {} : { shouldEndSession: true }),
      },
    };
  }
  const ringOff = (text = '') => ({ version: '1.0', response: { ...(text ? { outputSpeech: { type: 'PlainText', text } } : {}), directives: [{ type: 'AudioPlayer.Stop' }], shouldEndSession: true } });

  /** The Echo opens the stream it was given. */
  async function openSounds(token, res) {
    const [id, sig] = String(token || '').split('.');
    const want = soundSig(id);
    if (!tokenKey || !sig || sig.length !== want.length || !crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(want))) throw err('Not an Echo of this venue.', 401);
    await ensure();
    const [[row]] = await pool.query('SELECT id, office, role FROM epos_play_alexa_devices WHERE id = ?', [Number(id)]);
    if (!row || row.role !== 'sounds') throw err('This Echo does not play order sounds.', 404);
    await sounds.open(row.office, row.id, res);
  }

  function deviceKey(body) {
    const d = body && body.context && body.context.System && body.context.System.device;
    return d && d.deviceId ? hash(d.deviceId) : null;
  }
  const hasScreen = (body) => Boolean(body && body.context && body.context.System && body.context.System.device &&
    body.context.System.device.supportedInterfaces && body.context.System.device.supportedInterfaces['Alexa.Presentation.APL']);
  /** The newest APL this Echo can draw; an older one is sent an older page. */
  const maxVersion = (body) => {
    const a = hasScreen(body) && body.context.System.device.supportedInterfaces['Alexa.Presentation.APL'];
    return (a && a.runtime && a.runtime.maxVersion) || null;
  };
  /** Someone Alexa knows by voice, who allows skills to be personal. Never stored. */
  const personOf = (body) => {
    const p = body && body.context && body.context.System && body.context.System.person;
    return p && /^amzn1\.ask\.person\.[\w.-]+$/.test(p.personId || '') ? p.personId : null;
  };
  const shownOn = (body) => (body.context && body.context['Alexa.Presentation.APL'] && body.context['Alexa.Presentation.APL'].token) || null;
  /** A page of instructions; Alexa listens for the answer. */
  const steps = (body, said, title, lines, hint, reprompt, venue = '') => say(said, {
    reprompt, role: 'steps', apl: hasScreen(body), maxVersion: maxVersion(body), listen: venue === null ? 'link' : 'help',
    screen: hasScreen(body) ? { title, venue: venue || '', hint, steps: lines } : null,
  });
  const linkMenu = (card, role) => (card
    ? ['Welcome to Vesopa Play. To connect your venue, open the Alexa app on your phone, find Vesopa Play under your skills, and link your account. Or say the six-digit code from Vesopa Go.', CONNECT_STEPS, `Say "Alexa, open ${spokenName(role)}" when you have linked it`]
    : [`Welcome to ${role ? spokenName(role) : 'Vesopa Play'}. To link this Echo to your venue, open Vesopa Go, go to Vesopa Play, tap the plus sign beside Screens, then Link an Echo with a code. Then say the six-digit code.`, linkSteps(role), 'The code works for 15 minutes']);
  /** The account is connected, but this Echo has not been told its screen. */
  const choose = (body, said) => say(said, {
    // Asks again by itself, so a screen chosen in Vesopa Go comes up here too.
    reprompt: said ? 'Say kitchen display, customer display, or now playing.' : null, role: 'choose', apl: hasScreen(body), maxVersion: maxVersion(body), listen: said ? 'choose' : false, quietly: !said, shown: shownOn(body),
    screen: hasScreen(body) ? { title: 'What should this Echo show?', venue: '', hint: 'Touch one, or say its name', choices: CHOICES } : null,
  });
  const slot = (req, name) => req.intent && req.intent.slots && req.intent.slots[name] && req.intent.slots[name].value;

  async function linkedDevice(key, shape = null) {
    if (!key) return null;
    await ensure();
    const [[row]] = await pool.query('SELECT * FROM epos_play_alexa_devices WHERE device_hash = ?', [key]);
    if (row) {
      const away = !row.last_seen || now() - new Date(row.last_seen) > 60000;
      const kind = shape || row.shape || null;
      if (starts(row, 'old-')) { await setOn([row], 'echo', null); row.echo = null; } // it is in use after all
      pool.query('UPDATE epos_play_alexa_devices SET last_seen = ?, shape = ? WHERE id = ?', [now(), kind, row.id])
        .then(() => { if (away || kind !== (row.shape || null)) changed(row.office); }).catch(() => {});
    }
    return row || null;
  }

  /** Puts this Echo on a screen ('' while none is chosen), for the Amazon account connected to `acct`. */
  async function setScreen(key, acct, role, shape = null, skill = null) {
    await pool.query(
      `INSERT INTO epos_play_alexa_devices (office, device_hash, role, name, linked_by, linked_at, last_seen, link_id, shape, skill) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE echo = IF(office = VALUES(office), echo, NULL), office = VALUES(office), role = VALUES(role), linked_by = VALUES(linked_by), linked_at = VALUES(linked_at), link_id = VALUES(link_id), shape = VALUES(shape), skill = VALUES(skill)`,
      [acct.office, key, role, null, acct.linked_by, now(), now(), acct.id, shape, skill]);
    const [[row]] = await pool.query('SELECT * FROM epos_play_alexa_devices WHERE device_hash = ?', [key]);
    changed(acct.office);
    return row;
  }

  /** What an Echo does when this skill is opened on it. With no screen, the kitchen is its order sounds. */
  const opensAs = (skill, body) => (!skill.role || hasScreen(body) ? skill.role : skill.role === 'kitchen' ? 'sounds' : 'nowplaying');

  /**
   * This Echo's venue and screen, and the connected account if there is one.
   * An Echo set up through the Alexa app belongs to that connection: with no
   * good token (the skill was disabled, or a manager disconnected it) it is
   * nobody's. One linked with a code stays as it is.
   */
  async function whose(body, key, skill) {
    await ensure();
    const user = body && body.context && body.context.System && body.context.System.user;
    const acct = await accounts.fromToken(user && user.accessToken);
    const shape = shapeOf(body);
    let dev = await linkedDevice(key, shape);
    if (dev && dev.link_id && (!acct || acct.id !== dev.link_id)) {
      // Connected again since: the older connection of this Amazon account is
      // over. For the same venue, its Echos keep their screens.
      const old = dev.link_id;
      const kept = acct && acct.office === dev.office;
      if (kept) await pool.query('UPDATE epos_play_alexa_devices SET link_id = ? WHERE link_id = ?', [acct.id, old]);
      if (acct) await accounts.remove(dev.office, old);
      dev = kept ? { ...dev, link_id: acct.id } : null;
    }
    // On the list from its first word, as what the skill's name says. A skill
    // with no screen of its own asks; with no screen there is nothing to
    // choose: it answers and plays music until it is given the order sounds.
    if (!dev && acct && key) dev = { ...(await setScreen(key, acct, opensAs(skill, body) || (hasScreen(body) ? '' : 'nowplaying'), shape, skill.role)), arrived: true };
    return { acct, dev };
  }

  // ---- Which Echo it is (alexa_echos.js) ------------------------------------------
  const userOf = (body) => { const u = body.context && body.context.System && body.context.System.user; return u && u.userId ? hash(u.userId) : null; };
  const opened = new Map(); // echo -> { id, at }: the name it was last opened with

  /** An Echo opens a skill, or is back after a while: rows it has left behind go, and it takes its place on the list. */
  async function arrived(dev, body, skill, { quietFor = 0 } = {}) {
    const at = now().getTime();
    const user = userOf(body);
    if (user && dev.user_hash !== user) await setOn([dev], 'user_hash', user);
    Object.assign(dev, { user_hash: user || dev.user_hash || null, shape: shapeOf(body) || dev.shape });
    let rows = (await rowsOf(dev.office)).filter((r) => r.id !== dev.id);
    if (dev.link_id && skill.role && user) {
      const dead = rows.filter((r) => r.link_id === dev.link_id && nameOf(r) === nameOf(dev) && r.user_hash && r.user_hash !== user);
      if (dead.length) {
        // The one Echo of this size there was: this is it, with its name.
        const was = dead.filter((r) => r.shape === dev.shape);
        await forget(dead);
        rows = rows.filter((r) => !dead.includes(r));
        if (was.length === 1 && !dev.echo) {
          await calledAs(dev, was);
          if (was[0].echo && !starts(was[0], 'old-')) { dev.echo = was[0].echo; await setOn([dev], 'echo', dev.echo); }
        }
        changed(dev.office);
      }
    }
    if (!dev.echo) {
      const e = likelyEcho(dev, [...rows, dev], at, quietFor);
      if (e) { await tie(dev, e.rows, starts({ echo: e.key }, 'e') ? newKey('x') : e.key); changed(dev.office); }
    }
    return dev;
  }
  /** Still showing its page while the other name has been open for a while: two Echos, not one. */
  async function twoAtOnce(dev) {
    const o = opened.get(dev.echo);
    if (!o || o.id === dev.id || !starts(dev, 'x') || now().getTime() - o.at < 20000) return;
    opened.delete(dev.echo);
    await setOn([{ id: o.id }], 'echo', newKey('own-'));
    changed(dev.office);
  }

  /**
   * The code is for the venue. What the Echo then does is the skill's name, not
   * the screen the code was made for: somebody who said "open Kitchen Display"
   * wants the kitchen. The code says it for a skill with no screen of its own,
   * and for a screen that has no skill: then one skill does them all.
   */
  async function linkWithCode(key, spoken, body, skill) {
    const shape = shapeOf(body);
    const code = String(spoken || '').replace(/\D/g, '').padStart(6, '0').slice(-6);
    await ensure();
    const [[link]] = await pool.query('SELECT * FROM epos_play_alexa_links WHERE code_hash = ?', [hash(code)]);
    if (!link || new Date(link.expires_at).getTime() < now().getTime()) return null;
    await pool.query('DELETE FROM epos_play_alexa_links WHERE code_hash = ?', [hash(code)]);
    const role = (!servedBy(link.role) && opensAs({ role: link.role }, body)) || opensAs(skill, body) || link.role;
    await pool.query(
      `INSERT INTO epos_play_alexa_devices (office, device_hash, role, name, linked_by, linked_at, last_seen, shape, skill) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE echo = IF(office = VALUES(office), echo, NULL), office = VALUES(office), role = VALUES(role), linked_by = VALUES(linked_by), linked_at = VALUES(linked_at), link_id = NULL, shape = VALUES(shape), skill = VALUES(skill)`,
      [link.office, key, role, null, link.created_by, now(), now(), shape, skill.role]);
    const [[row]] = await pool.query('SELECT * FROM epos_play_alexa_devices WHERE device_hash = ?', [key]);
    if (role !== 'sounds') sounds.stop(row.id);
    const at = now().getTime();
    const on = link.echo ? (await rowsOf(link.office)).filter((r) => r.echo === link.echo && r.id !== row.id) : [];
    // Its row with this name from before, unless that one is in use now: then
    // the code was said to another Echo than the one it was made for.
    const before = on.filter((r) => nameOf(r) === nameOf(row));
    if (on.length && !before.some((r) => at - seenAt(r) < 60000) && (!shape || !sizeOf({ rows: on }) || sizeOf({ rows: on }) === shape)) {
      await tie(row, on, newKey('t'));
      await setOn(before, 'echo', newKey('old-'));
    }
    // Somebody has been saying numbers to this Echo: one that has just asked for news is another.
    await arrived(row, body, skill, { quietFor: 5000 });
    if (row.echo) opened.set(row.echo, { id: row.id, at });
    changed(link.office);
    return row;
  }
  /** Just linked with a code: what this Echo now is, on its screen or aloud. */
  function linkedReply(dev, body, skill, word) {
    if (skill.role && !hasScreen(body)) return openSpeaker(dev, body, skill, `${word}. `);
    return screenReply(dev.office, dev.role, body, `${word}. This Echo is now the ${ROLE_NAMES[dev.role]}.`);
  }

  /** A skill opened on an Echo with no screen. Its row already says what it does. */
  function openSpeaker(dev, body, skill, before = '') {
    if (dev.role === 'sounds') {
      return canRing(body) ? ringOn(dev.id, `${before}Order sounds are on. A bell rings for each new order. Say, Alexa, stop, to end them.`) : say(`${before}Order sounds are not switched on for this skill yet.`, { end: true });
    }
    const text = before + (skill.role === 'customer'
      ? 'The Customer Display needs an Echo with a screen, such as an Echo Show. For a bell at each new order, say, Alexa, ask Customer Display for order sounds.'
      : `Display Music shows the song on an Echo with a screen. For this Echo, ${spotifyVoice ? 'say, Alexa, ask Display Music to play some jazz' : 'choose the music in Vesopa Go'}.`);
    return canRing(body) ? ringOff(text) : say(text, { end: true }); // the bells end, if it had them
  }

  /**
   * "Alexa, open Kitchen Display": this Echo is that screen from now on. Two
   * things stay as they were: a customer display the venue has locked, because
   * customers can talk to it, and an Echo with no screen that was given the
   * order sounds, opened as Customer Display, which has nothing to show on it.
   */
  async function openAs(dev, body, key, skill) {
    let role = opensAs(skill, body);
    if (hasScreen(body)) {
      if (dev.role === 'customer' && role !== 'customer' && (await settings.get(dev.office)).locked) role = 'customer';
    } else if (dev.role === 'sounds' && skill.role === 'customer') role = 'sounds';
    if (role === dev.role && dev.skill === skill.role) return dev;
    await pool.query('UPDATE epos_play_alexa_devices SET role = ?, skill = ? WHERE device_hash = ?', [role, skill.role, key]);
    if (role !== 'sounds') sounds.stop(dev.id);
    changed(dev.office);
    return { ...dev, role, skill: skill.role };
  }

  const plain = (s) => String(s || '').toLowerCase().normalize('NFKD').replace(/[^a-z0-9 ]/g, '').replace(/^(the|my) | speakers?$/g, '').trim();
  const spokenList = (xs) => (xs.length <= 1 ? xs.join('') : `${xs.slice(0, -1).join(', ')} and ${xs[xs.length - 1]}`);

  /** The adverts this screen plays now; in the kitchen an order comes first. */
  async function advertsOn(office, role, screen) {
    // An order in the kitchen, or a customer's bill, has the whole screen.
    if (role === 'customer' ? screen.bill : !(role === 'kitchen' && !screen.waiting)) return [];
    try {
      if (!(await settings.get(office)).adverts) return [];
      return playable(await adverts(office), mediaBase);
    } catch (e) {
      if (log.warn) log.warn('[alexa] adverts', e.message);
      return [];
    }
  }

  // What a staff screen offers along its foot.
  const NAV = {
    kitchen: [{ label: 'Music', icon: 'music', send: ['show', 'nowplaying'] }, { label: 'Screens', icon: 'screens', send: ['show', 'screens'] }],
    nowplaying: [{ label: 'Playlists', icon: 'playlists', send: ['media', 'playlists'] }, { label: 'Up next', icon: 'queue', send: ['media', 'queue'] }, { label: 'Orders', icon: 'orders', send: ['show', 'kitchen'] }, { label: 'Screens', icon: 'screens', send: ['show', 'screens'] }],
  };
  const BACK = { label: 'Back', icon: 'back', send: ['show', 'home'] };

  // On the Customer Display's bar, unless the venue has locked it: this Echo is
  // that screen from then on, as it is by voice.
  const SCREEN_KEYS = [{ label: 'Kitchen Display', icon: 'orders', send: ['choose', 'kitchen'] }, { label: 'Display Music', icon: 'music', send: ['choose', 'nowplaying'] }];

  const told = new Map(); // echo -> { words, at }: what its bar last said
  /**
   * What the bar over the adverts should do on this Echo now: null for nothing.
   * It comes up when its words change and there is an order in them, and again
   * each minute while a number waits to be collected. After a restart of this
   * server every Echo is told once more.
   */
  function tell(body, s, fresh) {
    const key = deviceKey(body);
    const at = now().getTime();
    const words = JSON.stringify([s.title, s.line1, s.line2]);
    const before = told.get(key);
    const same = before && before.words === words;
    const collect = (s.ready || []).length > 0;
    if (!fresh && same && !(collect && at - before.at >= AGAIN_MS)) return null;
    told.set(key, { words, at });
    return { show: collect || (s.making || []).length > 0, ms: collect ? 15000 : 8000 };
  }

  /**
   * `home` is the screen this Echo is; `role` may be another, looked at for a
   * moment. `patch` is laid over the screen's words: what was just done, which
   * Spotify takes a second to say itself.
   */
  async function screenReply(office, role, body, text, { greet = false, opened = false, home = role, patch = {}, quietly = false, till = null, afresh = false } = {}) {
    const s = { ...(await screens(office, { only: role, till }))[role], ...patch };
    const apl = hasScreen(body);
    if (home === 'customer') {
      s.controls = false;
      if (role === 'customer' && !(await settings.get(office)).locked) s.bar = SCREEN_KEYS;
    } else {
      s.nav = [...(NAV[role] || [])];
      if (home !== role) s.nav = [...s.nav.filter((n) => n.send[1] !== home && n.send[1] !== 'screens'), BACK];
      if (role === 'kitchen' && s.cards.length > PER_PAGE) {
        const from = (s.from || 0) + PER_PAGE;
        s.nav.unshift({ label: from < s.cards.length ? `${s.cards.length - from} more` : 'First orders', send: ['orders', from < s.cards.length ? from : 0] });
      }
      if (s.undo) s.nav.unshift({ label: `Undo ${s.undo.badge}`, icon: 'undo', text: s.undo.badge, send: ['recall', s.undo.id], main: true });
    }
    const list = apl && !s.undo ? await advertsOn(office, role, s) : [];
    const nav = s.bar || s.nav || [];
    return say(text, {
      end: true, screen: s, apl, role, opened, quietly, ring: quietly && role === 'kitchen' && isNewOrder(shownOn(body), s) && (await settings.get(office)).sounds, refreshMs: home === role && !s.from ? null : PAGE_MS, adverts: list.length ? { role, list, nav, news: tell(body, s, shownOn(body) !== advertToken(role, list, s.look, nav)) } : null, shown: afresh ? null : shownOn(body), maxVersion: maxVersion(body),
      person: greet ? personOf(body) : null,
    });
  }

  /** An order on this kitchen screen that was not there when it was last drawn. */
  function isNewOrder(shown, s) {
    if (/^vesopa-play-adverts-kitchen/.test(shown || '')) return s.waiting > 0;
    const [page, ...before] = String(shown || '').split('.');
    return page === 'vesopa-play-kitchen' && (s.cards || []).some((c) => !before.includes(String(c.mark || c.badge).replace(/\W/g, '')));
  }

  const SPEAKERS = { castaudio: 'Google speaker or group', castvideo: 'TV with Google Cast', tv: 'TV', computer: 'Computer', smartphone: 'Phone', tablet: 'Tablet', avr: 'Amplifier' };
  const SPEAKER_ICONS = { castaudio: 'speakers', castvideo: 'screens', tv: 'screens', computer: 'computer', smartphone: 'phone', tablet: 'phone' };
  /** Every speaker the venue's Spotify can play on, awake ones first. */
  async function speakers(office) {
    const { devices: all } = await play.spotifyGet.devices(office);
    return all.filter((d) => d.id && !d.restricted).slice(0, 24).map((d) => ({
      id: d.id, name: d.name, active: Boolean(d.active), asleep: Boolean(d.asleep), icon: SPEAKER_ICONS[String(d.type).toLowerCase()] || 'speaker', send: ['media', 'speaker', d.id],
      about: [SPEAKERS[String(d.type).toLowerCase()] || 'Speaker', d.active ? 'playing' : d.asleep ? 'asleep' : ''].filter(Boolean).join(', '),
    }));
  }
  /** A page of things to touch, with the way back. */
  async function tilesReply(office, body, text, title, hint, tiles, extra = {}) {
    const [venue, look] = await Promise.all([venueName(office), settings.lookOf(office)]);
    return say(text, {
      end: true, role: 'tiles', apl: hasScreen(body), maxVersion: maxVersion(body), shown: shownOn(body), refreshMs: PAGE_MS,
      screen: { title, venue, look, hint, tiles, nav: [BACK], ...extra },
    });
  }
  async function speakersReply(office, body, text = '') {
    const [list, p] = await Promise.all([speakers(office), play.spotifyGet.player(office).catch(() => null)]);
    if (!list.length) return screenReply(office, 'nowplaying', body, 'I can\'t see any speakers. Open Spotify on one, or say, Alexa, Spotify Connect.');
    const d = p && p.device;
    return tilesReply(office, body, text, 'Speakers', '', list, { volume: d && d.supports_volume !== false && d.volume != null ? d.volume : null });
  }

  /** The page of screens to choose from, on an Echo that has one already. */
  async function screensPage(office, body, text = '') {
    const look = await settings.lookOf(office);
    return say(text, { role: 'choose', apl: hasScreen(body), maxVersion: maxVersion(body), refreshMs: PAGE_MS, end: !text, reprompt: text ? 'Say kitchen display, customer display, or display music.' : null, listen: text ? 'choose' : false, screen: { title: 'What should this Echo show?', venue: '', look, hint: '', choices: CHOICES, nav: [BACK] } });
  }

  /** What was touched on a staff screen. `home` is the screen this Echo is. */
  async function touch(office, home, body, [what, a, b]) {
    const to = (role, text = '', o = {}) => screenReply(office, role, body, text, { home, ...o });
    const share = Math.max(0, Math.min(1, Number(b) || 0));
    if (what === 'show') {
      if (a === 'screens') return screensPage(office, body);
      return to(a === 'kitchen' || a === 'nowplaying' ? a : home);
    }
    if (what === 'orders') return to('kitchen', '', { patch: { from: Math.max(0, Math.floor(Number(a)) || 0) } });
    if (what === 'order' || what === 'read' || what === 'ready' || what === 'recall') {
      const t = (await board(office)).find((x) => String(x.id) === String(a));
      if (!t) return to('kitchen'); // somebody else has done it
      const w = ticketWords(t);
      const badge = badgeOf(t);
      if (what === 'read') return to('kitchen', `${t.ticketNo ? `Order ${t.ticketNo}${w.where ? `, ${w.where}` : ''}` : w.where || 'Order'}: ${w.items}.`);
      if (what === 'ready') {
        if (open(t)) { await kitchen.bumpTicket(pool, office, t.id, [], 'Alexa'); moved(office, t.id); }
        return to('kitchen', '', { patch: { undo: { id: t.id, badge } } });
      }
      if (what === 'recall') {
        if (!open(t)) { await kitchen.recallTicket(pool, office, t.id); moved(office, t.id); }
        return to('kitchen');
      }
      const look = await settings.lookOf(office);
      return say('', {
        role: 'order', apl: hasScreen(body), maxVersion: maxVersion(body), refreshMs: PAGE_MS, end: true,
        screen: {
          title: [badge, w.where].filter(Boolean).join('  '), venue: minutesAgo(t.placedAt, now()), look: { ...look, logo: null }, hint: '', id: t.id, nav: [BACK],
          lines: (t.lines || []).filter((l) => !l.madeAt).map((l) => `${l.quantity > 1 ? `${l.quantity} x ` : ''}${l.name}${l.note ? ` (${l.note})` : ''}`),
        },
      });
    }
    if (what !== 'media') return to(home);
    // Music. A word is only said when Spotify could not do it.
    let page = null;
    let patch = {};
    const done = async (action, value = {}) => { await play.spotifyAction(office, action, value); return ''; };
    const settle = () => new Promise((ok) => { setTimeout(ok, settleMs); });
    const text = await music(office, async () => {
      switch (a) {
        case 'play': case 'pause': patch = { playing: a === 'play', title: a === 'play' ? 'Now playing' : 'Paused' }; return done(a);
        case 'next': case 'previous': await done(a); await settle(); return '';
        case 'quieter': case 'louder': {
          const p = await play.spotifyGet.player(office);
          const v = Math.max(0, Math.min(100, (p && p.device && p.device.volume != null ? p.device.volume : 50) + (a === 'louder' ? 10 : -10)));
          return done('volume', { volume: v });
        }
        case 'volume': await done('volume', { volume: Math.round(share * 100) }); page = 'speakers'; return '';
        case 'seek': {
          const p = await play.spotifyGet.player(office);
          if (!p || !p.item || !p.item.duration_ms) return '';
          patch = { progress: Math.round(share * p.item.duration_ms) };
          return done('seek', { position_ms: patch.progress });
        }
        case 'like': {
          const p = await play.spotifyGet.player(office);
          if (!p || !p.item || !p.item.id) return '';
          await done('save', { id: p.item.id });
          patch = { title: 'Added to Liked Songs' };
          return '';
        }
        case 'speaker': await done('transfer', { device_id: String(b) }); await settle(); return '';
        case 'start': await done('play', { uri: String(b) }); await settle(); return '';
        default: page = a; return '';
      }
    });
    if (text) return to('nowplaying', text);
    try {
      if (page === 'speakers') return await speakersReply(office, body);
      if (page === 'playlists') {
        const { items } = await play.spotifyGet.playlists(office, { limit: 24 });
        const list = items.map((x) => ({ name: x.name, about: x.tracks ? `${x.tracks} songs` : x.owner || 'Spotify', image: /^https:/.test(x.image || '') ? x.image : null, send: ['media', 'start', x.uri] }));
        return list.length ? await tilesReply(office, body, '', 'Playlists', 'From the venue\'s Spotify', list, { brand: SPOTIFY_LOGO }) : await to('nowplaying', 'This Spotify account has no playlists yet.');
      }
      if (page === 'queue') {
        const { queue } = await play.spotifyGet.queue(office);
        const list = queue.filter(Boolean).slice(0, 20).map((x) => ({ name: x.name, about: (x.artists || []).join(', '), image: /^https:/.test(x.image || '') ? x.image : null, send: ['media', 'start', x.uri] }));
        return list.length ? await tilesReply(office, body, '', 'Up next', 'From Spotify. Touch a song to play it now', list, { brand: SPOTIFY_LOGO }) : await to('nowplaying', 'Nothing is lined up.');
      }
    } catch (e) {
      return to('nowplaying', await music(office, async () => { throw e; }));
    }
    return to('nowplaying', '', { patch });
  }

  /** What Alexa says when the skill is opened. */
  async function welcome(office, role) {
    const s = (await screens(office, { only: role }))[role];
    if (role === 'kitchen') {
      const n = s.waiting;
      const top = s.cards[0];
      const at = s.venue ? `${s.venue}. ` : '';
      return n ? `${at}${n} ${n === 1 ? 'order is' : 'orders are'} waiting. Next is ${nextWords(top)}.` : `${at}No orders are waiting.`;
    }
    if (role === 'customer') return `Welcome${s.venue ? ` to ${s.venue}` : ''}. ${readyWords(s.ready)}`.trim();
    return `${s.line1}${s.line2 ? `. ${s.line2}` : ''}.`;
  }
  const nextWords = (c) => `${[c.badge[0] === '#' ? `number ${c.badge.slice(1)}` : '', c.where].filter(Boolean).join(', ') || 'an order'}: ${c.items}`;
  const readyWords = (list) => (list.length ? `Ready to collect: ${list.length === 1 ? 'number' : 'numbers'} ${spokenList(list.map((x) => x.slice(1)))}.` : '');

  async function music(office, act) {
    try {
      return await act();
    } catch (e) {
      if (e.code === 'spotify_refused') return 'Spotify does not allow this account in Vesopa Play yet. Use another account in Vesopa Go.';
      if (e.status === 404) return 'No Spotify speaker is playing. Choose a speaker in Vesopa Go first, or say "Alexa, Spotify Connect" to wake this Echo.';
      if (e.status === 409) return 'Spotify is not connected for this venue. Connect it in Vesopa Go under Vesopa Play.';
      if (e.status === 403) return 'Vesopa Play is switched off for this venue.';
      return 'Spotify did not answer. Try again in a moment.';
    }
  }

  /**
   * One line per request, so a fault on an Echo can be found: the kind of
   * request, the screen's size and, when Amazon ended it, Amazon's own reason.
   * Never which Echo, who spoke, or the code. The screens' own refreshes
   * (every 20 seconds) are left out.
   */
  function note(body, dev, intent, acct, skill) {
    const req = (body && body.request) || {};
    if (!log.log || (req.type === 'Alexa.Presentation.APL.UserEvent' && (req.arguments || [])[0] === 'refresh')) return;
    const flat = (x) => String(x).replace(/\s+/g, ' ').slice(0, 300);
    const v = body.context && body.context.Viewport;
    const parts = [flat(req.type || 'unknown')];
    if (intent) parts.push(flat(intent));
    if (intent === 'ChooseScreenIntent') parts.push(flat(slot(req, 'screen') || 'no screen heard'));
    if (req.type === 'Alexa.Presentation.APL.UserEvent') parts.push(flat((req.arguments || [])[0]));
    parts.push(v ? `${flat(v.pixelWidth)}x${flat(v.pixelHeight)} APL ${flat(maxVersion(body) || '-')}` : 'no screen');
    if (skill.role) parts.push(`through ${spokenName(skill.role)}`);
    parts.push(dev && dev.role ? `linked ${dev.role}` : acct ? 'connected, no screen chosen' : 'not linked');
    if (req.reason) parts.push(flat(req.reason));
    if (req.error) parts.push(`${flat(req.error.type)}: ${flat(req.error.message)}`);
    log.log(`[alexa] ${parts.join(', ')}`);
  }

  async function handle(body) {
    const req = (body && body.request) || {};
    const key = deviceKey(body);
    const skill = skillOf(body);
    const { dev: found, acct } = await whose(body, key, skill);
    let dev = found;
    let intent = req.type === 'IntentRequest' ? req.intent && req.intent.name : null;

    note(body, dev, intent, acct, skill);
    if (dev) {
      const launch = req.type === 'LaunchRequest';
      const user = userOf(body);
      if (launch || dev.arrived || !dev.last_seen || now() - new Date(dev.last_seen) > 60000 || (user && dev.user_hash !== user)) {
        try { dev = await arrived(dev, body, skill); } catch (e) { if (log.warn) log.warn('[alexa] which Echo', e.message); }
        if (dev.echo && (launch || dev.arrived)) opened.set(dev.echo, { id: dev.id, at: now().getTime() });
      }
      if (req.type === 'Alexa.Presentation.APL.UserEvent') await twoAtOnce(dev);
    }

    const nothing = { version: '1.0', response: {} };
    if (req.type === 'SessionEndedRequest' || req.type === 'System.ExceptionEncountered') return nothing;
    // Opened by its name. An Echo with no screen chosen yet takes the name's
    // when it is asked something in one breath, too ("ask Customer Display
    // which orders are ready").
    const asked = intent && !['ChooseScreenIntent', 'LinkIntent', 'AMAZON.StopIntent', 'AMAZON.CancelIntent'].includes(intent);
    if (dev && skill.role && (req.type === 'LaunchRequest' || (!dev.role && asked))) dev = await openAs(dev, body, key, skill);
    const rings = Boolean(dev && dev.role === 'sounds');
    if (/^(AudioPlayer|PlaybackController)\./.test(req.type || '')) {
      // The stream is endless: another is lined up in case this one breaks.
      if (rings && req.type === 'AudioPlayer.PlaybackNearlyFinished') return ringOn(dev.id, '', req.token);
      return nothing;
    }
    if (rings && ['AMAZON.StopIntent', 'AMAZON.CancelIntent', 'AMAZON.PauseIntent'].includes(intent)) return ringOff(intent === 'AMAZON.PauseIntent' ? '' : 'Order sounds are off.');
    if (intent === 'AMAZON.StopIntent' || intent === 'AMAZON.CancelIntent') return say('Goodbye.', { end: true });

    const touched = req.type === 'Alexa.Presentation.APL.UserEvent' && (req.arguments || [])[0] === 'choose' ? String(req.arguments[1]) : null;

    // Connected in the Alexa app: only the screen is left to choose, here or in Go.
    if (acct && !(dev && dev.role) && intent !== 'LinkIntent') {
      const role = [touched, intent === 'ChooseScreenIntent' ? heardScreen(req) : null].find((x) => ROLES.includes(x));
      if (!role || !key) {
        if (req.type === 'Alexa.Presentation.APL.UserEvent') return choose(body, '');
        const at = await venueName(acct.office);
        return choose(body, intent === 'ChooseScreenIntent' ? 'Sorry, which one? Kitchen display, customer display, or now playing?' : `You're connected${at ? ` to ${at}` : ''}. What should this Echo show: kitchen display, customer display, or now playing?`);
      }
      await setScreen(key, acct, role, shapeOf(body), skill.role);
      return screenReply(acct.office, role, body, `Done. This Echo is now the ${ROLE_NAMES[role]}.`);
    }

    // Not linked yet: the only thing to do is connect it, or say the code.
    if (!dev) {
      if (intent === 'LinkIntent') {
        const linked = await linkWithCode(key, slot(req, 'code'), body, skill);
        if (!linked) return say('That code did not work. Make a new one in Vesopa Go and say its six numbers.', { reprompt: 'Say the six-digit code from Vesopa Go.' });
        return linkedReply(linked, body, skill, 'Linked');
      }
      // Until account linking is saved in Amazon's console, Amazon refuses a
      // whole answer that has its card, and the Echo shows only "Account
      // Linking Not Enabled". So: the code, until a first account has linked.
      // A skill without account linking (alexa_skills.js) only has the code.
      const card = linkFromApp && skill.link && (!skill.first || await accounts.everLinked());
      const [said, lines, hint] = linkMenu(card, skill.role);
      const r = steps(body, said, card ? 'Connect your venue' : 'Link this Echo to your venue', lines, hint, 'Say the six-digit code from Vesopa Go.', null);
      // Amazon puts a "Link account" card in the person's Alexa app.
      if (card) r.response.card = { type: 'LinkAccount' };
      return r;
    }

    const office = dev.office;
    const role = ROLES.includes(dev.role) ? dev.role : 'nowplaying';
    const become = async (to, text) => {
      await pool.query('UPDATE epos_play_alexa_devices SET role = ? WHERE device_hash = ?', [to, key]);
      changed(office);
      return screenReply(office, to, body, text, { till: dev.till });
    };
    if (ROLES.includes(touched) && (role !== 'customer' || !(await settings.get(office)).locked)) return become(touched, `Done. This Echo is now the ${ROLE_NAMES[touched]}.`);
    if (skill.role && req.type === 'LaunchRequest' && !hasScreen(body) && !(spotifyVoice && skill.role === 'nowplaying')) return openSpeaker(dev, body, skill);
    if (rings && (req.type === 'LaunchRequest' || intent === 'AMAZON.ResumeIntent')) {
      return canRing(body) ? ringOn(dev.id, 'Order sounds are on. A bell rings for each new order. Say, Alexa, stop, to end them.') : say('Order sounds are not switched on for this skill yet.', { end: true });
    }
    if (req.type === 'LaunchRequest' || (req.type === 'Alexa.Presentation.APL.UserEvent')) {
      if (req.type !== 'LaunchRequest') {
        const args = req.arguments || [];
        // Customers can reach their screen: its buttons were answered above.
        return role === 'customer' || args[0] === 'refresh' ? screenReply(office, role, body, '', { quietly: args[0] === 'refresh', till: dev.till }) : touch(office, role, body, args);
      }
      // Opened as another screen, but the venue has locked this one.
      if (skill.role && role !== skill.role) return screenReply(office, role, body, 'This is the customer display, and it is locked. Change it in Vesopa Go.', { till: dev.till });
      // Staff screens greet by name; the customer screen is for everybody.
      return screenReply(office, role, body, await welcome(office, role), { greet: role !== 'customer', opened: true, till: dev.till });
    }
    if (!spotifyVoice && MUSIC_INTENTS.includes(intent)) {
      // "Alexa, pause" while a film plays means the film.
      const ad = /^vesopa-play-adverts-/.test(shownOn(body) || '');
      if (intent === 'AMAZON.PauseIntent' && ad) intent = 'PauseAdvertsIntent';
      else if (intent === 'AMAZON.ResumeIntent' && ad) intent = 'ResumeAdvertsIntent';
      else if (role === 'customer') return screenReply(office, role, body, 'The team choose the music in Vesopa Go.', { till: dev.till });
      else return screenReply(office, 'nowplaying', body, hasScreen(body) ? 'Use the buttons here to change the music, or Vesopa Go.' : 'Change the music in Vesopa Go.', { home: role });
    }
    switch (intent) {
      case 'LinkIntent': {
        const linked = await linkWithCode(key, slot(req, 'code'), body, skill);
        if (!linked) return say('That code did not work. Make a new one in Vesopa Go.', { end: true });
        return linkedReply(linked, body, skill, 'Done');
      }
      case 'ChooseScreenIntent': {
        const heard = heardScreen(req);
        // With no screen, the kitchen is its order sounds.
        const to = heard === 'kitchen' && !hasScreen(body) ? 'sounds' : heard;
        if (!hasScreen(body)) {
          if (!SPEAKER_ROLES.includes(to)) return say('This Echo has no screen. It can play the music, or ring a bell for each new order. Say, order sounds, or, now playing.', { reprompt: 'Say, order sounds, or, now playing.' });
          await pool.query('UPDATE epos_play_alexa_devices SET role = ? WHERE device_hash = ?', [to, key]);
          if (to !== 'sounds') sounds.stop(dev.id);
          changed(office);
          if (to !== 'sounds') return rings ? ringOff('Done. This Echo is for the music now.') : say(spotifyVoice ? 'This Echo is for the music. Say, play some jazz.' : 'This Echo is for the music. Choose it in Vesopa Go.', { end: true });
          return canRing(body) ? ringOn(dev.id, 'Order sounds are on. A bell rings for each new order.') : say('Order sounds are not switched on for this skill yet.', { end: true });
        }
        // Customers can talk to their screen, so a venue may lock it.
        if (role === 'customer' && to !== 'customer' && (await settings.get(office)).locked) return screenReply(office, role, body, 'This is the customer display, and it is locked. Change it in Vesopa Go.', { till: dev.till });
        if (!ROLES.includes(to)) return screensPage(office, body, 'Which one? Kitchen display, customer display, or display music?');
        return become(to, `Here is the ${ROLE_NAMES[to]}.`);
      }
      case 'PlayMusicIntent': {
        const q = slot(req, 'query');
        const text = await music(office, async () => {
          if (!q) { await play.spotifyAction(office, 'play', {}); return 'Playing.'; }
          const r = await play.spotifyGet.search(office, { q });
          const pick = r.playlists[0] && /playlist|mix|music|songs|radio/i.test(q) ? r.playlists[0] : (r.tracks[0] || r.playlists[0] || r.albums[0]);
          if (!pick) return `I could not find ${q} on Spotify.`;
          await play.spotifyAction(office, 'play', { uri: pick.uri });
          return `Playing ${pick.name}${pick.artists && pick.artists.length ? ` by ${pick.artists[0]}` : ''} on Spotify.`;
        });
        return screenReply(office, role, body, text);
      }
      case 'AMAZON.PauseIntent': return screenReply(office, role, body, await music(office, async () => { await play.spotifyAction(office, 'pause'); return 'Paused.'; }));
      case 'AMAZON.ResumeIntent': return screenReply(office, role, body, await music(office, async () => { await play.spotifyAction(office, 'play'); return 'Playing.'; }));
      case 'AMAZON.NextIntent': return screenReply(office, role, body, await music(office, async () => { await play.spotifyAction(office, 'next'); return 'Next song.'; }));
      case 'AMAZON.PreviousIntent': return screenReply(office, role, body, await music(office, async () => { await play.spotifyAction(office, 'previous'); return 'Back one song.'; }));
      case 'VolumeIntent': {
        const dir = String(slot(req, 'direction') || '').toLowerCase();
        const level = Number(slot(req, 'level'));
        const text = await music(office, async () => {
          const p = await play.spotifyGet.player(office);
          const cur = p && p.device && p.device.volume != null ? p.device.volume : 50;
          const v = Number.isFinite(level) && level >= 0 ? level : (/down|quiet|low/.test(dir) ? cur - 15 : cur + 15);
          await play.spotifyAction(office, 'volume', { volume: v });
          return `Volume ${Math.max(0, Math.min(100, Math.round(v)))}.`;
        });
        return screenReply(office, role, body, text);
      }
      case 'ShowSpeakersIntent':
      case 'ChooseSpeakerIntent': {
        // Customers can talk to their screen: the staff move the music.
        if (role === 'customer') return screenReply(office, role, body, 'The team choose the speaker in Vesopa Go.');
        const wanted = plain(slot(req, 'speaker'));
        let found = null;
        const text = await music(office, async () => {
          const list = await speakers(office);
          if (!wanted) return hasScreen(body) ? '' : list.length ? `I can see ${spokenList(list.slice(0, 6).map((d) => d.name))}. Say, move the music to, and the speaker.` : 'I can\'t see any speakers.';
          found = list.find((d) => plain(d.name) === wanted) || list.find((d) => plain(d.name).includes(wanted) || wanted.includes(plain(d.name)));
          if (!found) return `I can't see a speaker called ${slot(req, 'speaker')}.`;
          await play.spotifyAction(office, 'transfer', { device_id: found.id });
          return `Playing on ${found.name}.`;
        });
        if (!found && hasScreen(body)) {
          try { return await speakersReply(office, body, text || 'Which speaker?'); } catch { /* the words above say why */ }
        }
        return screenReply(office, role, body, text);
      }
      case 'WhatsPlayingIntent': {
        const text = await music(office, async () => {
          const p = await play.spotifyGet.player(office);
          if (!p || !p.item) return 'Nothing is playing.';
          return `${p.playing ? 'Playing' : 'Paused on'} ${p.item.name} by ${spokenList(p.item.artists || [])}${p.device ? ` on ${p.device.name}` : ''}.`;
        });
        return screenReply(office, role, body, text);
      }
      case 'AMAZON.RepeatIntent': return screenReply(office, role, body, await welcome(office, role));
      case 'NextOrderIntent':
      case 'OrdersCountIntent': {
        const waiting = (await board(office)).filter(open);
        if (!waiting.length) return screenReply(office, 'kitchen', body, 'No orders are waiting.', { home: role });
        const t = waiting[0];
        const w = ticketWords(t);
        const text = intent === 'OrdersCountIntent'
          ? `${waiting.length} ${waiting.length === 1 ? 'order is' : 'orders are'} waiting. The oldest is ${saidOf(t)}.`
          : `Next is ${saidOf(t)}: ${w.items}.`;
        return screenReply(office, 'kitchen', body, text, { home: role });
      }
      case 'ReadyOrdersIntent': {
        const s = (await screens(office, { only: 'customer' })).customer;
        return screenReply(office, role, body, readyWords(s.ready) || 'No orders are ready to collect.');
      }
      case 'ReadOrderIntent': {
        const n = String(slot(req, 'number') || '').replace(/\D/g, '');
        const t = (await board(office)).find((x) => String(x.ticketNo) === n);
        if (!t) return say(n ? `I can't find order number ${n}.` : 'Which order number?', { end: !!n, reprompt: n ? null : 'Say, what\'s in order, and the number.' });
        const w = ticketWords(t);
        return screenReply(office, role, body, `Order ${n}${w.where ? `, ${w.where}` : ''}: ${w.items}. ${open(t) ? 'It is being made' : 'It is ready'}.`);
      }
      case 'RecallOrderIntent': {
        if (role === 'customer') return screenReply(office, role, body, 'Orders are changed on the Kitchen Display.');
        const n = String(slot(req, 'number') || '').replace(/\D/g, '');
        const t = (await board(office)).find((x) => String(x.ticketNo) === n && !open(x));
        if (!t) return say(n ? `Order ${n} was not marked ready in the last 30 minutes.` : 'Which order number should come back?', { end: !!n, reprompt: n ? null : 'Say, bring back order, and the number.' });
        await kitchen.recallTicket(pool, office, t.id);
        moved(office, t.id);
        return screenReply(office, role, body, `Order ${n} is back on the screen.`);
      }
      case 'PauseAdvertsIntent':
      case 'NextAdvertIntent': {
        const token = shownOn(body);
        const list = await advertsOn(office, role, (await screens(office, { only: role }))[role]);
        if (!list.length || !String(token || '').startsWith(`vesopa-play-adverts-${role}-`)) return screenReply(office, role, body, 'No adverts are playing on this screen.', { till: dev.till });
        const skip = intent === 'NextAdvertIntent';
        const r = say(!skip ? 'Adverts paused. Say resume the adverts to carry on.' : list.length > 1 ? '' : 'There is only one advert.', { end: true });
        delete r.response.shouldEndSession; // the screen stays
        r.response.directives = [{ type: 'Alexa.Presentation.APL.ExecuteCommands', token, commands: skip ? [nextAdvert] : pauseAdverts(list) }];
        return r;
      }
      case 'ResumeAdvertsIntent': {
        const s = (await screens(office, { only: role }))[role];
        const list = hasScreen(body) ? await advertsOn(office, role, s) : [];
        // Drawn afresh, so they start again from the first.
        return screenReply(office, role, body, list.length ? 'Adverts are on.' : role === 'kitchen' && s.waiting ? 'Adverts play here when no orders are waiting.' : 'There are no adverts for this screen.', { till: dev.till, afresh: true });
      }
      case 'OrderReadyIntent': {
        if (role === 'customer') return screenReply(office, role, body, 'Orders are marked ready on the Kitchen Display.');
        const n = String(slot(req, 'number') || '').replace(/\D/g, '');
        const t = (await board(office)).filter(open).find((x) => String(x.ticketNo) === n);
        if (!t) return say(n ? `I can't find an open order number ${n}.` : 'Which order number is ready?', { end: !!n, reprompt: n ? null : 'Say the order number.' });
        await kitchen.bumpTicket(pool, office, t.id, [], 'Alexa');
        moved(office, t.id);
        return screenReply(office, role, body, `Order ${n} is ready.`);
      }
      case 'AMAZON.HelpIntent':
        return steps(body, (spotifyVoice ? HELP_SAID : HELP_SAID_TOUCH)[role], 'You can say', (spotifyVoice ? HELP : HELP_TOUCH)[role], `From the home screen, start with "Alexa, ask ${spokenName(skill.role)}"`, 'What would you like?', await venueName(office));
      case 'AMAZON.FallbackIntent':
      default:
        // Whatever it was, the way to every screen is the most useful thing to say.
        if (hasScreen(body) && !(role === 'customer' && (await settings.get(office)).locked)) return say('Sorry, I did not catch that. Say kitchen display, customer display, or display music. Or touch the screen for the buttons.', { reprompt: 'Which screen would you like?' });
        return say('Sorry, Vesopa Play can\'t do that. Say help to hear what it can do.', { reprompt: 'What would you like?' });
    }
  }

  // ---- Google Cast (owner, 2026-12-20: "Chromecast ... find the TV automatically") ----
  // Go casts Vesopa's receiver (Cast app A4D52737, go.vesopa.com/app/cast/google)
  // and hands it a signed token for one venue and one screen. The page reads
  // that screen here, the same words the Echo Show and Go show.
  const CAST_HOURS = 24;
  const castSig = (secret, body) => crypto.createHmac('sha256', `cast:${secret}`).update(body).digest('base64url');
  /** `id`: which cast it is, for the live notification of the phone that began it (go_live.js). */
  function castToken(secret, office, role, till = null, id = null) {
    if (!ROLES.includes(role)) throw err('Choose Kitchen Display, Customer Display or Now playing.', 400);
    const body = Buffer.from(JSON.stringify({ o: office, r: role, ...(till ? { t: String(till).slice(0, 64) } : {}), ...(id ? { c: id } : {}), e: Math.floor(now().getTime() / 1000) + CAST_HOURS * 3600 })).toString('base64url');
    return { token: `${body}.${castSig(secret, body)}`, role, expires_in: CAST_HOURS * 3600 };
  }
  function castClaims(secret, token) {
    const [body, sig] = String(token || '').split('.');
    const want = body ? castSig(secret, body) : '';
    if (!body || !sig || sig.length !== want.length || !crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(want))) throw err('This screen is not linked. Cast it again from Vesopa Go.', 401);
    let t;
    try { t = JSON.parse(Buffer.from(body, 'base64url').toString('utf8')); } catch { throw err('This screen is not linked. Cast it again from Vesopa Go.', 401); }
    if (!t || !ROLES.includes(t.r) || !(t.e > now().getTime() / 1000)) throw err('This screen\'s link has run out. Cast it again from Vesopa Go.', 401);
    return t;
  }
  /** What a TV shows, with a new token before its old one runs out: it is on for days. */
  async function castScreen(secret, token) {
    const t = castClaims(secret, token);
    // A button of that notification may have chosen another screen since.
    const { role, till } = live && t.c ? await live.tvSeen(t) : { role: t.r, till: t.t || null };
    const screen = (await screens(t.o, { only: role, till }))[role];
    const old = t.e - now().getTime() / 1000 < (CAST_HOURS / 2) * 3600;
    return { role, screen, adverts: await advertsOn(t.o, role, screen), ...(old || role !== t.r ? { token: castToken(secret, t.o, role, till, t.c).token } : {}) };
  }
  /** Says something to the TVs of one cast; how many heard. */
  function toTv(id, message) {
    const to = [...tvs].filter((t) => t.cast === id && t.ws.readyState === t.ws.OPEN);
    for (const t of to) t.ws.send(JSON.stringify(message));
    return to.length;
  }
  const tvOn = (id) => [...tvs].some((t) => t.cast === id && t.ws.readyState === t.ws.OPEN);

  /**
   * The TVs' live link, on the back office's /ws. A TV says
   * {type:'cast.hello', token} and is told {type:'cast.changed'} when its screen
   * should be read again; nothing about the venue is in either. go_live.js says
   * {type:'cast.role', token} (show that screen) and {type:'cast.stop'} to it.
   */
  function attachCast(wss, secret) {
    const soon = new Map(); // office -> timer: a busy minute is one message
    watchers.add((office) => {
      if (soon.has(office) || ![...tvs].some((t) => t.office === office)) return;
      soon.set(office, setTimeout(() => {
        soon.delete(office);
        for (const t of tvs) if (t.office === office && t.ws.readyState === t.ws.OPEN) t.ws.send('{"type":"cast.changed"}');
      }, 150));
    });
    wss.on('connection', (ws) => {
      let tv = null;
      const gone = () => { if (!tv) return; const { office } = tv; tvs.delete(tv); tv = null; if (relay) relay.refresh(office); };
      ws.on('message', (raw) => {
        if (raw.length > 4096) return;
        let msg;
        try { msg = JSON.parse(raw.toString()); } catch { return; }
        if (!msg || msg.type !== 'cast.hello') return;
        const before = tv && tv.cast;
        gone();
        let t;
        try { t = castClaims(secret, msg.token); } catch { ws.send('{"type":"cast.refused"}'); return; }
        tv = { office: t.o, role: t.r, ws, cast: t.c || null };
        tvs.add(tv);
        ws.send('{"type":"cast.ready"}');
        if (live && before && before !== t.c && !tvOn(before)) live.tvLeft(before);
        if (live && t.c) live.tvSeen(t, { hello: true }).catch(() => {});
        if (relay) relay.refresh(t.o);
      });
      ws.on('close', gone);
    });
  }

  return { echoList, setEcho, touched, changed, wantsBills, useRelay: (r) => { relay = r; }, useLive: (l) => { live = l; }, live: () => live, board, venueName, money, toTv, tvOn, attachCast, openSounds, setTill, ensure, accounts, amazon, disconnect, devices, createLink, unlink, setRole, rename, saveSettings, looks, screens, view, handle, castToken, castScreen, verifyOn: verify, skillId, fetchImpl, now };
}

/** Routes: the skill endpoint (root) plus the till and back-office views. */
function alexaRoutes({ svc, secret, pool }) {
  const { requireAuth, requireTerminal } = require('./auth');
  const { attachAccess, requirePermission } = require('./permissions');
  const router = express.Router();

  router.post('/alexa/vesopa-play', async (req, res) => {
    try {
      if (svc.verifyOn) {
        await verifyAlexa({ headers: req.headers, rawBody: req.rawBody, body: req.body, skillId: svc.skillId, fetchImpl: svc.fetchImpl, now: svc.now });
      }
      res.json(await svc.handle(req.body));
    } catch (e) {
      const status = e && e.status && e.status < 600 ? e.status : 500;
      if (status >= 500) console.error('[alexa]', e);
      else console.warn('[alexa] refused', status, e.message);
      res.status(status).json({ error: (e && e.message) || 'Vesopa Play failed.' });
    }
  });

  // Connecting from the Alexa app: sign-in, consent and Amazon's tokens.
  router.use(require('./alexa_link').linkRoutes({ pool, svc }));

  // An Echo with no screen, playing its order sounds.
  router.get('/play/alexa/sounds/:token/live.mp3', async (req, res) => {
    try { await svc.openSounds(req.params.token, res); } catch (e) {
      if (!e.status) console.error('[alexa] order sounds', e);
      if (!res.headersSent) res.status(e.status || 500).json({ error: e.status ? e.message : 'Vesopa Play failed.' });
    }
  });

  const wrap = (officeOf, byOf, fn) => async (req, res) => {
    try { res.json(await fn(req, await officeOf(req), byOf(req))); } catch (e) {
      const status = e && e.status && e.status < 600 ? e.status : 500;
      if (status >= 500) console.error('[alexa]', e);
      res.status(status).json({ error: (e && e.message) || 'Vesopa Play failed.' });
    }
  };
  const mount = (r, officeOf, byOf, view, admin) => {
    r.get('/play/alexa', view, wrap(officeOf, byOf, (req, o) => svc.view(o)));
    r.post('/play/alexa/link', admin, wrap(officeOf, byOf, (req, o, by) => svc.createLink(o, String((req.body && req.body.role) || ''), by, req.body && req.body.echo)));
    r.post('/play/alexa/devices/:id', admin, wrap(officeOf, byOf, async (req, o) => {
      const b = req.body || {};
      if (b.role != null) await svc.setRole(o, req.params.id, String(b.role));
      if (b.name != null) await svc.rename(o, req.params.id, b.name);
      if (b.till !== undefined) await svc.setTill(o, req.params.id, b.till);
      if (b.echo) await svc.setEcho(o, req.params.id, String(b.echo));
      return { ok: true };
    }));
    r.post('/play/alexa/settings', admin, wrap(officeOf, byOf, (req, o) => svc.saveSettings(o, req.body || {})));
    r.post('/play/alexa/devices/:id/unlink', admin, wrap(officeOf, byOf, (req, o) => svc.unlink(o, req.params.id, Boolean(req.body && req.body.only === true))));
    r.post('/play/alexa/accounts/:id/disconnect', admin, wrap(officeOf, byOf, (req, o) => svc.disconnect(o, req.params.id)));
  };

  // Google Cast: the receiver page on go.vesopa.com reads its screen with the
  // token Go gave it (no other sign-in; the token names one venue and screen).
  router.get('/play/cast/screen', async (req, res) => {
    const origin = String(req.headers.origin || '');
    if (/^https:\/\/([a-z0-9-]+\.)*vesopa\.com$/.test(origin)) {
      res.set('Access-Control-Allow-Origin', origin);
      res.set('Vary', 'Origin');
    }
    res.set('Cache-Control', 'no-store');
    try { res.json(await svc.castScreen(secret, req.query.t)); } catch (e) {
      const status = e && e.status && e.status < 600 ? e.status : 500;
      if (status >= 500) console.error('[cast]', e);
      res.status(status).json({ error: (e && e.message) || 'Vesopa Play failed.' });
    }
  });

  // Tills and Go (terminal token).
  const tills = express.Router();
  const terminal = requireTerminal(secret);
  const tillName = (req) => `till ${(req.terminal && (req.terminal.name || req.terminal.terminal)) || ''}`.trim();
  tills.post('/play/cast/token', terminal, wrap(async (req) => req.office, () => '', (req, o) => {
    const b = req.body || {};
    const role = String(b.role || '');
    if (b.fcm) req.body = { ...b, fcm: '[a phone]' }; // not in the activity log
    const plain = svc.castToken(secret, o, role, b.till); // refuses a screen that does not exist
    // Vesopa Go from before 2026-12-24 names no TV and no phone: its answer is the one it always had.
    if (!svc.live() || !(b.tv || b.fcm || b.platform)) return plain;
    const { id, act } = svc.live().begin(o, { role, till: b.till ? String(b.till).slice(0, 64) : null, tv: b.tv, fcm: b.fcm, platform: b.platform });
    return { ...svc.castToken(secret, o, role, b.till, id), id, act };
  }));
  // The Alexa app opened Go to link an account, and Allow was pressed there.
  tills.post('/play/alexa/authorize', terminal, wrap(async (req) => req.office, (req) => tillName(req), (req, o, by) => require('./alexa_link').authorizeInGo(svc, o, by, req.body)));
  // Connect Alexa, pressed in Go: Amazon asks, and Go brings back the answer.
  tills.post('/play/alexa/connect', terminal, wrap(async (req) => req.office, tillName, (req, o, by) => svc.amazon.startInGo(o, by)));
  tills.post('/play/alexa/finish', terminal, wrap(async (req) => req.office, tillName, async (req, o) => { await svc.ensure(); const r = await svc.amazon.finishInGo(o, req.body); if (r.connected) svc.changed(o); return r; }));
  mount(tills, async (req) => req.office, tillName, terminal, terminal);
  router.use('/till', tills);

  // Back office.
  const bo = express.Router();
  const auth = requireAuth(secret);
  const attach = attachAccess({ pool });
  bo.use('/play/alexa', auth, attach);
  mount(bo, async (req) => {
    if (req.user.officeId) {
      const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]);
      if (o) return o.contact_email;
    }
    return req.user.email;
  }, (req) => req.user.email, requirePermission('play.music'), requirePermission('play.music.connect'));
  router.use('/api', bo);
  return router;
}

module.exports = { createAlexa, alexaRoutes, verifyAlexa, certUrlOk, checkChain, ROLES };
