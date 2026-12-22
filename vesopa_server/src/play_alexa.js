/**
 * Vesopa Play for Alexa (owner, 2026-12-20): "Vesopa Play should be the name
 * of the Alexa App, able to play music and show the orders and others on a
 * display screen compatible with Alexa."
 *
 * A custom Alexa skill called Vesopa Play. Its endpoint is here
 * (POST /alexa/vesopa-play, root), so nothing runs on AWS Lambda and nothing
 * about a venue leaves this server except the words and screens Alexa shows.
 *
 *   * Linking: an Echo is linked to a venue with a six-digit code made in
 *     Vesopa Go (Play > Kitchen Display / Customer Display > Link an Echo
 *     Show). The person says "Alexa, open Vesopa Screen" and then the code (Amazon
 *     refuses "play" in the spoken name: it is one of its launch words). The
 *     code also says which screen that Echo shows: kitchen, customer or now
 *     playing. Codes last 15 minutes and are kept hashed.
 *     Or the whole Amazon account is connected from the Alexa app, with a
 *     Vesopa sign-in and no code (src/alexa_link.js, 2026-12-22): each Echo
 *     then only asks which screen it is, and disabling the skill in the Alexa
 *     app disconnects them all.
 *   * Music by voice: the venue's Spotify (src/play.js) plays, pauses, skips,
 *     changes the volume and says what is playing. Alexa gives a skill no way
 *     to play Apple Music, so this is Spotify only.
 *   * Screens (Echo Show, APL): Kitchen Display lists the open kitchen tickets
 *     (src/kitchen.js) and "order 12 is ready" bumps one; Customer Display
 *     shows the orders ready for collection; Now playing shows the song. The
 *     screen asks for fresh data every 20 seconds (APL SendEvent) and stays up
 *     for 10 minutes after the last word.
 *   * Adverts: the venue's customer display adverts play on the Customer
 *     Display, and on the Kitchen Display while no order is waiting
 *     (src/play_alexa_adverts.js).
 *   * Personal: the venue's name is on every screen, and a member of staff
 *     Alexa knows by voice is greeted by first name. Alexa says the name
 *     itself; the server never learns it and keeps nothing about the person.
 *   * Every request is checked as Amazon requires for a skill not on Lambda:
 *     the certificate chain from s3.amazonaws.com/echo.api/, the Signature-256
 *     over the exact body, the timestamp within 150 seconds, and our skill id
 *     (ALEXA_SKILL_ID; several with commas between). A request that fails any of them is refused.
 *
 * Routes:
 *   POST /alexa/vesopa-play                   (root) Alexa's requests
 *   GET  /till/play/alexa, /api/play/alexa    linked Echos and their screens
 *   POST .../play/alexa/link                  { role } -> { code, expires_at }
 *   POST .../play/alexa/devices/:id/unlink
 *
 * Set-up (owner's Amazon Developer account): docs/vesopa-play-alexa.md, and
 * the skill package in vesopa_server/alexa/vesopa-play/.
 */
'use strict';

const crypto = require('crypto');
const tls = require('tls');
const express = require('express');
const { playable, advertToken, advertDocument, advertWords, pauseAdverts } = require('./play_alexa_adverts');
const { createAccounts } = require('./alexa_link');
const { screenDocument, AMBER, LIME } = require('./play_alexa_screens');

const ROLES = ['kitchen', 'customer', 'nowplaying'];
const ROLE_NAMES = { kitchen: 'Kitchen Display', customer: 'Customer Display', nowplaying: 'Now playing screen' };
const LINK_MINUTES = 15;
const REFRESH_MS = 20000;
const KITCHEN_ADVERT_REFRESH_MS = 10000; // an order must not wait behind an advert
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

async function verifyAlexa({ headers, rawBody, body, skillId, fetchImpl = fetch, now = () => new Date() }) {
  if (!skillId) throw err('The Vesopa Play skill is not set up on this server (ALEXA_SKILL_ID).', 503);
  const appId = (body && body.session && body.session.application && body.session.application.applicationId) ||
    (body && body.context && body.context.System && body.context.System.application && body.context.System.application.applicationId);
  if (!String(skillId).split(',').map((s) => s.trim()).filter(Boolean).includes(appId)) throw err('Not the Vesopa Play skill.', 400);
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
  return m < 1 ? 'now' : `${m} min`;
};

function ticketWords(t) {
  const where = t.tableNumber ? `Table ${t.tableNumber}` : (t.kind === 'takeaway' ? 'Takeaway' : (t.roomName || ''));
  const lines = (t.lines || []).filter((l) => !l.madeAt);
  const items = (lines.length ? lines : t.lines || []).map((l) => `${l.quantity > 1 ? `${l.quantity} ` : ''}${l.name}`).join(', ');
  return { where, items };
}

/** On the Echo's bottom line: how to ask, in the words Alexa needs. */
const HINTS = {
  kitchen: 'Say "Alexa, tell Vesopa Screen order 12 is ready"',
  customer: 'We will show your number here when your order is ready',
  nowplaying: 'Say "Alexa, ask Vesopa Screen to play some jazz"',
};
const HELP = {
  kitchen: ['"what\'s next"', '"how many orders are waiting"', '"order 12 is ready"', '"bring back order 12"', '"what\'s in order 12"'],
  customer: ['"which orders are ready"', '"pause the adverts"', '"resume the adverts"', '"what\'s playing"'],
  nowplaying: ['"play some jazz"', '"pause", "resume" or "next song"', '"volume up"', '"what\'s playing"'],
};
const HELP_SAID = {
  kitchen: 'You can say: what\'s next, how many orders are waiting, order 12 is ready, bring back order 12, or what\'s in order 12. For music, say play some jazz, pause, or next song.',
  customer: 'You can say: which orders are ready, pause the adverts, or resume the adverts. For music, say play some jazz, or what\'s playing.',
  nowplaying: 'You can say: play some jazz, pause, next song, volume up, or what\'s playing.',
};
const LINK_STEPS = ['1. Open Vesopa Go and choose Vesopa Play', '2. Choose Kitchen Display or Customer Display', '3. Tap "Link an Echo Show"', '4. Say the six numbers it shows'];

// The same, once venues can connect from the Alexa app (src/alexa_link.js).
const CONNECT_STEPS = ['1. In the Alexa app, open More, Skills & Games, Your Skills', '2. Choose Vesopa Play and link your account', '3. Sign in with Vesopa and choose your venue', 'Or say the six-digit code from Vesopa Go'];
const CHOICES = [{ role: 'kitchen', label: 'Kitchen Display' }, { role: 'customer', label: 'Customer Display' }, { role: 'nowplaying', label: 'Now playing' }];
const spokenRole = (s) => (/kitchen|order|chef/i.test(s || '') ? 'kitchen' : /customer|collect/i.test(s || '') ? 'customer' : /now|play|music|song/i.test(s || '') ? 'nowplaying' : null);

const open = (t) => (t.stations || []).some((s) => s.status !== 'done');

// ---- The service ----------------------------------------------------------------

function createAlexa({ pool, play, kitchen = require('./kitchen'), adverts = (office) => require('./display_adverts').advertsFor(pool, office), mediaBase = process.env.BACKOFFICE_URL || 'https://backoffice.vesopaepos.com', skillId = process.env.ALEXA_SKILL_ID, fetchImpl = fetch, now = () => new Date(), verify = true, log = console, tokenKey = process.env.JWT_SECRET, linkFromApp = Boolean(process.env.ALEXA_LINK_CLIENT_SECRET) }) {
  const accounts = createAccounts({ pool, tokenKey, now });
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
    ]).then(() => pool.query('ALTER TABLE epos_play_alexa_devices ADD COLUMN IF NOT EXISTS link_id INT NULL')).catch((e) => { ready = null; throw e; });
    return ready;
  }

  async function devices(office) {
    await ensure();
    const [rows] = await pool.query('SELECT id, role, name, linked_at, last_seen FROM epos_play_alexa_devices WHERE office = ? ORDER BY linked_at', [office]);
    return rows.map((r) => ({ id: r.id, role: r.role, name: r.name || `Echo Show (${ROLE_NAMES[r.role] || r.role})`, linked_at: r.linked_at, last_seen: r.last_seen }));
  }

  async function createLink(office, role, by) {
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
    await pool.query('INSERT INTO epos_play_alexa_links (code_hash, office, role, created_by, expires_at) VALUES (?, ?, ?, ?, ?)', [hash(code), office, role, by || null, expires]);
    return { code, role, expires_at: expires.toISOString() };
  }

  async function unlink(office, id) {
    await ensure();
    await pool.query('DELETE FROM epos_play_alexa_devices WHERE office = ? AND id = ?', [office, Number(id)]);
    return { ok: true };
  }

  async function venueName(office) {
    try {
      const [[row]] = await pool.query('SELECT venue_name FROM epos_branding WHERE office = ?', [office]);
      return String((row && row.venue_name) || '').trim();
    } catch { return ''; }
  }

  /** What each screen shows now: the same words in Vesopa Go and on the Echo. */
  async function screens(office) {
    const at = now();
    const out = {};
    const venue = await venueName(office);
    let board = [];
    try { board = await kitchen.loadBoard(pool, office, 30); } catch (e) { log.warn && log.warn('[alexa] board', e.message); }
    const live = board.filter(open);
    const done = board.filter((t) => !open(t)).sort((a, b) => doneAt(b) - doneAt(a));
    const top = live[0];
    out.kitchen = {
      waiting: live.length,
      title: live.length ? `Orders · ${live.length} live` : 'Orders',
      line1: top ? `#${top.ticketNo || '?'} ${ticketWords(top).where}`.trim() : 'No orders waiting',
      line2: top ? ticketWords(top).items : 'New orders appear here by themselves',
      cards: live.slice(0, 6).map((t) => ({
        badge: `#${t.ticketNo || '?'}`, colour: t.rushed ? AMBER : LIME, where: ticketWords(t).where, items: ticketWords(t).items, when: minutesAgo(t.placedAt, at),
      })),
      rows: live.slice(top ? 1 : 0, 6).map((t) => ({
        badge: `#${t.ticketNo || '?'}`, colour: t.rushed ? AMBER : LIME,
        text: [ticketWords(t).where, ticketWords(t).items].filter(Boolean).join(' · '), when: minutesAgo(t.placedAt, at),
      })),
    };
    out.customer = {
      ready: done.slice(0, 6).map((t) => `#${t.ticketNo || '?'}`),
      making: live.slice(0, 10).map((t) => `#${t.ticketNo || '?'}`),
      title: done.length ? 'Ready for collection' : 'Welcome',
      line1: done.length ? done.slice(0, 4).map((t) => `#${t.ticketNo || '?'}`).join('   ') : 'Your order will show here',
      line2: live.length ? `Being made: ${live.slice(0, 6).map((t) => `#${t.ticketNo || '?'}`).join(', ')}` : 'Thank you for visiting',
      rows: [],
    };
    try {
      const p = await play.spotifyGet.player(office);
      out.nowplaying = p && p.item
        ? { title: p.playing ? 'Now playing' : 'Paused', line1: p.item.name, line2: (p.item.artists || []).join(', '), image: p.item.image || null, on: p.device ? `Playing on ${p.device.name}` : '', rows: p.device ? [{ badge: 'ON', colour: '#C6E24A', text: p.device.name, when: p.device.volume != null ? `${p.device.volume}%` : '' }] : [] }
        : { title: 'Vesopa Play', line1: 'Nothing playing', line2: 'Say "Alexa, ask Vesopa Screen to play some jazz"', rows: [] };
    } catch {
      out.nowplaying = { title: 'Vesopa Play', line1: 'Spotify is not connected', line2: 'Connect it in Vesopa Go: More > Vesopa Play', rows: [] };
    }
    for (const r of ROLES) Object.assign(out[r], { venue, hint: HINTS[r] });
    return out;
  }
  const doneAt = (t) => Math.max(0, ...(t.stations || []).map((s) => (s.doneAt ? new Date(s.doneAt).getTime() : 0)));

  async function view(office) {
    await ensure();
    const [list, s, linked] = await Promise.all([devices(office), screens(office), accounts.list(office)]);
    return { configured: Boolean(skillId), skill_name: 'Vesopa Play', devices: list, screens: s, accounts: linked };
  }

  /** "Disconnect" in Go or the back office: that Amazon account's Echos. */
  async function disconnect(office, id) {
    await ensure();
    await accounts.remove(office, id);
    return { ok: true };
  }

  // ---- Alexa's requests ---------------------------------------------------------

  const xml = (t) => String(t).replace(/[<>&"']/g, (c) => `&#${c.charCodeAt(0)};`);
  const say = (text, { end = false, reprompt = null, screen = null, apl = false, adverts: ads = null, shown = null, role = 'nowplaying', maxVersion = null, listen = false, person = null } = {}) => {
    // A screen refresh (APL UserEvent) answers with no words at all.
    const response = text ? { outputSpeech: { type: 'PlainText', text } } : {};
    if (text && person) {
      response.outputSpeech = { type: 'SSML', ssml: `<speak>Hello <alexa:name type="first" personId="${xml(person)}"/>. ${xml(text)}</speak>` };
    }
    if (reprompt) response.reprompt = { outputSpeech: { type: 'PlainText', text: reprompt } };
    if (screen && apl && ads) {
      const token = advertToken(ads.role, ads.list);
      response.directives = [shown === token
        // Already on this Echo: only the words change, the film plays on.
        ? { type: 'Alexa.Presentation.APL.ExecuteCommands', token, commands: advertWords(screen) }
        : {
          type: 'Alexa.Presentation.APL.RenderDocument',
          token,
          document: advertDocument({ role: ads.role, adverts: ads.list, refreshMs: ads.role === 'kitchen' ? KITCHEN_ADVERT_REFRESH_MS : REFRESH_MS, idleMs: IDLE_MS, maxVersion }),
          datasources: { screen },
        }];
    } else if (screen && apl) {
      response.directives = [{ type: 'Alexa.Presentation.APL.RenderDocument', token: `vesopa-play-${role}`, document: screenDocument({ role, screen, refreshMs: listen === 'link' || listen === 'choose' ? 0 : REFRESH_MS, idleMs: IDLE_MS, maxVersion }), datasources: { screen } }];
      // Left open (no shouldEndSession at all) so the screen stays and refreshes.
      if (listen) response.shouldEndSession = false;
    } else {
      response.shouldEndSession = end;
    }
    return { version: '1.0', response };
  };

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
  const linkMenu = () => (linkFromApp
    ? ['Welcome to Vesopa Play. To connect your venue, open the Alexa app on your phone, find Vesopa Play under your skills, and link your account. Or say the six-digit code from Vesopa Go.', CONNECT_STEPS, 'Say "Alexa, open Vesopa Screen" when you have linked it']
    : ['Welcome to Vesopa Play. To link this Echo to your venue, open Vesopa Go, go to Vesopa Play, choose a screen and tap Link an Echo Show. Then say the six-digit code.', LINK_STEPS, 'The code works for 15 minutes']);
  /** The account is connected, but this Echo has not been told its screen. */
  const choose = (body, said) => say(said, {
    reprompt: 'Say kitchen display, customer display, or now playing.', role: 'choose', apl: hasScreen(body), maxVersion: maxVersion(body), listen: 'choose',
    screen: hasScreen(body) ? { title: 'What should this Echo show?', venue: '', hint: 'Touch one, or say its name', choices: CHOICES } : null,
  });
  const slot = (req, name) => req.intent && req.intent.slots && req.intent.slots[name] && req.intent.slots[name].value;

  async function linkedDevice(key) {
    if (!key) return null;
    await ensure();
    const [[row]] = await pool.query('SELECT * FROM epos_play_alexa_devices WHERE device_hash = ?', [key]);
    if (row) pool.query('UPDATE epos_play_alexa_devices SET last_seen = ? WHERE id = ?', [now(), row.id]).catch(() => {});
    return row || null;
  }

  /** Puts this Echo on a screen, for the Amazon account connected to `acct`. */
  async function setScreen(key, acct, role) {
    await pool.query(
      `INSERT INTO epos_play_alexa_devices (office, device_hash, role, name, linked_by, linked_at, last_seen, link_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE office = VALUES(office), role = VALUES(role), linked_by = VALUES(linked_by), linked_at = VALUES(linked_at), link_id = VALUES(link_id)`,
      [acct.office, key, role, null, acct.linked_by, now(), now(), acct.id]);
    return { office: acct.office, role, link_id: acct.id };
  }

  /**
   * This Echo's venue and screen, and the connected account if there is one.
   * An Echo set up through the Alexa app belongs to that connection: with no
   * good token (the skill was disabled, or a manager disconnected it) it is
   * nobody's. One linked with a code stays as it is.
   */
  async function whose(body, key) {
    await ensure();
    const user = body && body.context && body.context.System && body.context.System.user;
    const acct = await accounts.fromToken(user && user.accessToken);
    let dev = await linkedDevice(key);
    if (dev && dev.link_id && (!acct || acct.id !== dev.link_id)) {
      // Connected again since: the older connection of this Amazon account is
      // over. For the same venue, its Echos keep their screens.
      const old = dev.link_id;
      const kept = acct && acct.office === dev.office;
      if (kept) await pool.query('UPDATE epos_play_alexa_devices SET link_id = ? WHERE link_id = ?', [acct.id, old]);
      if (acct) await accounts.remove(dev.office, old);
      dev = kept ? { ...dev, link_id: acct.id } : null;
    }
    // Nothing to choose on an Echo with no screen: it answers and plays music.
    if (!dev && acct && key && !hasScreen(body)) dev = await setScreen(key, acct, 'nowplaying');
    return { acct, dev };
  }

  async function linkWithCode(key, spoken) {
    const code = String(spoken || '').replace(/\D/g, '').padStart(6, '0').slice(-6);
    await ensure();
    const [[link]] = await pool.query('SELECT * FROM epos_play_alexa_links WHERE code_hash = ?', [hash(code)]);
    if (!link || new Date(link.expires_at).getTime() < now().getTime()) return null;
    await pool.query('DELETE FROM epos_play_alexa_links WHERE code_hash = ?', [hash(code)]);
    await pool.query(
      `INSERT INTO epos_play_alexa_devices (office, device_hash, role, name, linked_by, linked_at, last_seen) VALUES (?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE office = VALUES(office), role = VALUES(role), linked_by = VALUES(linked_by), linked_at = VALUES(linked_at), link_id = NULL`,
      [link.office, key, link.role, null, link.created_by, now(), now()]);
    return link;
  }

  const spokenList = (xs) => (xs.length <= 1 ? xs.join('') : `${xs.slice(0, -1).join(', ')} and ${xs[xs.length - 1]}`);

  /** The adverts this screen plays now; in the kitchen an order comes first. */
  async function advertsOn(office, role, screen) {
    if (role !== 'customer' && !(role === 'kitchen' && !screen.waiting)) return [];
    try {
      return playable(await adverts(office), mediaBase);
    } catch (e) {
      if (log.warn) log.warn('[alexa] adverts', e.message);
      return [];
    }
  }

  async function screenReply(office, role, body, text, { greet = false } = {}) {
    const s = (await screens(office))[role];
    const apl = hasScreen(body);
    const list = apl ? await advertsOn(office, role, s) : [];
    return say(text, {
      end: true, screen: s, apl, role, adverts: list.length ? { role, list } : null, shown: shownOn(body), maxVersion: maxVersion(body),
      person: greet ? personOf(body) : null,
    });
  }

  /** What Alexa says when the skill is opened. */
  async function welcome(office, role) {
    const s = (await screens(office))[role];
    if (role === 'kitchen') {
      const n = s.waiting;
      const top = s.cards[0];
      const at = s.venue ? `${s.venue}. ` : '';
      return n ? `${at}${n} ${n === 1 ? 'order is' : 'orders are'} waiting. Next is ${nextWords(top)}.` : `${at}No orders are waiting.`;
    }
    if (role === 'customer') return `Welcome${s.venue ? ` to ${s.venue}` : ''}. ${readyWords(s.ready)}`.trim();
    return `${s.line1}${s.line2 ? `. ${s.line2}` : ''}.`;
  }
  const nextWords = (c) => `number ${c.badge.slice(1)}${c.where ? `, ${c.where}` : ''}: ${c.items}`;
  const readyWords = (list) => (list.length ? `Ready to collect: ${list.length === 1 ? 'number' : 'numbers'} ${spokenList(list.map((x) => x.slice(1)))}.` : '');

  async function music(office, act) {
    try {
      return await act();
    } catch (e) {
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
  function note(body, dev, intent, acct) {
    const req = (body && body.request) || {};
    if (!log.log || req.type === 'Alexa.Presentation.APL.UserEvent') return;
    const flat = (x) => String(x).replace(/\s+/g, ' ').slice(0, 300);
    const v = body.context && body.context.Viewport;
    const parts = [flat(req.type || 'unknown')];
    if (intent) parts.push(flat(intent));
    parts.push(v ? `${flat(v.pixelWidth)}x${flat(v.pixelHeight)} APL ${flat(maxVersion(body) || '-')}` : 'no screen');
    parts.push(dev ? `linked ${dev.role}` : acct ? 'connected, no screen chosen' : 'not linked');
    if (req.reason) parts.push(flat(req.reason));
    if (req.error) parts.push(`${flat(req.error.type)}: ${flat(req.error.message)}`);
    log.log(`[alexa] ${parts.join(', ')}`);
  }

  async function handle(body) {
    const req = (body && body.request) || {};
    const key = deviceKey(body);
    const { dev, acct } = await whose(body, key);
    const intent = req.type === 'IntentRequest' ? req.intent && req.intent.name : null;

    note(body, dev, intent, acct);

    if (req.type === 'SessionEndedRequest') return { version: '1.0', response: {} };
    if (intent === 'AMAZON.StopIntent' || intent === 'AMAZON.CancelIntent') return say('Goodbye.', { end: true });

    const touched = req.type === 'Alexa.Presentation.APL.UserEvent' && (req.arguments || [])[0] === 'choose' ? String(req.arguments[1]) : null;

    // Connected in the Alexa app: only the screen is left to choose.
    if (!dev && acct && intent !== 'LinkIntent') {
      const role = ROLES.includes(touched) ? touched : intent === 'ChooseScreenIntent' ? spokenRole(slot(req, 'screen')) : null;
      if (!role || !key) {
        const at = await venueName(acct.office);
        return choose(body, intent === 'ChooseScreenIntent' ? 'Sorry, which one? Kitchen display, customer display, or now playing?' : `You're connected${at ? ` to ${at}` : ''}. What should this Echo show: kitchen display, customer display, or now playing?`);
      }
      await setScreen(key, acct, role);
      return screenReply(acct.office, role, body, `Done. This Echo is now the ${ROLE_NAMES[role]}.`);
    }

    // Not linked yet: the only thing to do is connect it, or say the code.
    if (!dev) {
      if (intent === 'LinkIntent') {
        const link = await linkWithCode(key, slot(req, 'code'));
        if (!link) return say('That code did not work. Make a new one in Vesopa Go and say its six numbers.', { reprompt: 'Say the six-digit code from Vesopa Go.' });
        return screenReply(link.office, link.role, body, `Linked. This Echo is now the ${ROLE_NAMES[link.role]}.`);
      }
      const [said, lines, hint] = linkMenu();
      const r = steps(body, said, linkFromApp ? 'Connect your venue' : 'Link this Echo to your venue', lines, hint, 'Say the six-digit code from Vesopa Go.', null);
      // Amazon puts a "Link account" card in the person's Alexa app.
      if (linkFromApp) r.response.card = { type: 'LinkAccount' };
      return r;
    }

    const office = dev.office;
    const role = ROLES.includes(dev.role) ? dev.role : 'nowplaying';
    if (ROLES.includes(touched) && role !== 'customer') {
      await pool.query('UPDATE epos_play_alexa_devices SET role = ? WHERE device_hash = ?', [touched, key]);
      return screenReply(office, touched, body, `Done. This Echo is now the ${ROLE_NAMES[touched]}.`);
    }
    if (req.type === 'LaunchRequest' || (req.type === 'Alexa.Presentation.APL.UserEvent')) {
      if (req.type !== 'LaunchRequest') return screenReply(office, role, body, '');
      // Staff screens greet by name; the customer screen is for everybody.
      return screenReply(office, role, body, await welcome(office, role), { greet: role !== 'customer' });
    }
    switch (intent) {
      case 'LinkIntent': {
        const link = await linkWithCode(key, slot(req, 'code'));
        if (!link) return say('That code did not work. Make a new one in Vesopa Go.', { end: true });
        return screenReply(link.office, link.role, body, `Done. This Echo is now the ${ROLE_NAMES[link.role]}.`);
      }
      case 'ChooseScreenIntent': {
        // Customers can talk to their screen, so it is changed by staff in Go.
        if (role === 'customer') return screenReply(office, role, body, 'This is the customer display. To change it, unlink this Echo in Vesopa Go.');
        const to = spokenRole(slot(req, 'screen'));
        if (!to) return choose(body, 'Which one? Kitchen display, customer display, or now playing?');
        await pool.query('UPDATE epos_play_alexa_devices SET role = ? WHERE device_hash = ?', [to, key]);
        return screenReply(office, to, body, `Done. This Echo is now the ${ROLE_NAMES[to]}.`);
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
        const board = (await kitchen.loadBoard(pool, office, 30)).filter(open);
        if (!board.length) return screenReply(office, 'kitchen', body, 'No orders are waiting.');
        const t = board[0];
        const w = ticketWords(t);
        const text = intent === 'OrdersCountIntent'
          ? `${board.length} ${board.length === 1 ? 'order is' : 'orders are'} waiting. The oldest is number ${t.ticketNo}, ${w.where}.`
          : `Next is number ${t.ticketNo}${w.where ? `, ${w.where}` : ''}: ${w.items}.`;
        return screenReply(office, 'kitchen', body, text);
      }
      case 'ReadyOrdersIntent': {
        const s = (await screens(office)).customer;
        return screenReply(office, role, body, readyWords(s.ready) || 'No orders are ready to collect.');
      }
      case 'ReadOrderIntent': {
        const n = String(slot(req, 'number') || '').replace(/\D/g, '');
        const t = (await kitchen.loadBoard(pool, office, 30)).find((x) => String(x.ticketNo) === n);
        if (!t) return say(n ? `I can't find order number ${n}.` : 'Which order number?', { end: !!n, reprompt: n ? null : 'Say, what\'s in order, and the number.' });
        const w = ticketWords(t);
        return screenReply(office, role, body, `Order ${n}${w.where ? `, ${w.where}` : ''}: ${w.items}. ${open(t) ? 'It is being made' : 'It is ready'}.`);
      }
      case 'RecallOrderIntent': {
        if (role === 'customer') return screenReply(office, role, body, 'Orders are changed on the Kitchen Display.');
        const n = String(slot(req, 'number') || '').replace(/\D/g, '');
        const t = (await kitchen.loadBoard(pool, office, 30)).find((x) => String(x.ticketNo) === n && !open(x));
        if (!t) return say(n ? `Order ${n} was not marked ready in the last 30 minutes.` : 'Which order number should come back?', { end: !!n, reprompt: n ? null : 'Say, bring back order, and the number.' });
        await kitchen.recallTicket(pool, office, t.id);
        return screenReply(office, role, body, `Order ${n} is back on the screen.`);
      }
      case 'PauseAdvertsIntent': {
        const shown = shownOn(body);
        const s = (await screens(office))[role];
        const list = await advertsOn(office, role, s);
        if (!list.length || shown !== advertToken(role, list)) return screenReply(office, role, body, 'No adverts are playing on this screen.');
        const r = say('Adverts paused. Say resume the adverts to carry on.', { end: true });
        delete r.response.shouldEndSession; // the screen stays
        r.response.directives = [{ type: 'Alexa.Presentation.APL.ExecuteCommands', token: shown, commands: pauseAdverts(list) }];
        return r;
      }
      case 'ResumeAdvertsIntent': {
        const s = (await screens(office))[role];
        const list = hasScreen(body) ? await advertsOn(office, role, s) : [];
        if (!list.length) return screenReply(office, role, body, role === 'kitchen' && s.waiting ? 'Adverts play here when no orders are waiting.' : 'There are no adverts for this screen.');
        // Drawn afresh, so they start again from the first.
        return say('Adverts are on.', { screen: s, apl: true, role, adverts: { role, list }, maxVersion: maxVersion(body) });
      }
      case 'OrderReadyIntent': {
        if (role === 'customer') return screenReply(office, role, body, 'Orders are marked ready on the Kitchen Display.');
        const n = String(slot(req, 'number') || '').replace(/\D/g, '');
        const board = (await kitchen.loadBoard(pool, office, 30)).filter(open);
        const t = board.find((x) => String(x.ticketNo) === n);
        if (!t) return say(n ? `I can't find an open order number ${n}.` : 'Which order number is ready?', { end: !!n, reprompt: n ? null : 'Say the order number.' });
        await kitchen.bumpTicket(pool, office, t.id, [], 'Alexa');
        return screenReply(office, role, body, `Order ${n} is ready.`);
      }
      case 'AMAZON.HelpIntent':
        return steps(body, HELP_SAID[role], 'You can say', HELP[role], 'From the home screen, start with "Alexa, ask Vesopa Screen"', 'What would you like?', await venueName(office));
      case 'AMAZON.FallbackIntent':
      default:
        return say('Sorry, Vesopa Play can\'t do that. Say help to hear what it can do.', { reprompt: 'What would you like?' });
    }
  }

  // ---- Google Cast (owner, 2026-12-20: "Chromecast ... find the TV automatically") ----
  // Go casts Vesopa's receiver (Cast app A4D52737, go.vesopa.com/app/cast/google)
  // and hands it a signed token for one venue and one screen. The page reads
  // that screen here, the same words the Echo Show and Go show.
  const CAST_HOURS = 24;
  const castSig = (secret, body) => crypto.createHmac('sha256', `cast:${secret}`).update(body).digest('base64url');
  function castToken(secret, office, role) {
    if (!ROLES.includes(role)) throw err('Choose Kitchen Display, Customer Display or Now playing.', 400);
    const body = Buffer.from(JSON.stringify({ o: office, r: role, e: Math.floor(now().getTime() / 1000) + CAST_HOURS * 3600 })).toString('base64url');
    return { token: `${body}.${castSig(secret, body)}`, role, expires_in: CAST_HOURS * 3600 };
  }
  async function castScreen(secret, token) {
    const [body, sig] = String(token || '').split('.');
    const want = body ? castSig(secret, body) : '';
    if (!body || !sig || sig.length !== want.length || !crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(want))) throw err('This screen is not linked. Cast it again from Vesopa Go.', 401);
    let t;
    try { t = JSON.parse(Buffer.from(body, 'base64url').toString('utf8')); } catch { throw err('This screen is not linked. Cast it again from Vesopa Go.', 401); }
    if (!t || !ROLES.includes(t.r) || !(t.e > now().getTime() / 1000)) throw err('This screen\'s link has run out. Cast it again from Vesopa Go.', 401);
    return { role: t.r, screen: (await screens(t.o))[t.r] };
  }

  return { ensure, accounts, disconnect, devices, createLink, unlink, screens, view, handle, castToken, castScreen, verifyOn: verify, skillId, fetchImpl, now };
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

  const wrap = (officeOf, byOf, fn) => async (req, res) => {
    try { res.json(await fn(req, await officeOf(req), byOf(req))); } catch (e) {
      const status = e && e.status && e.status < 600 ? e.status : 500;
      if (status >= 500) console.error('[alexa]', e);
      res.status(status).json({ error: (e && e.message) || 'Vesopa Play failed.' });
    }
  };
  const mount = (r, officeOf, byOf, view, admin) => {
    r.get('/play/alexa', view, wrap(officeOf, byOf, (req, o) => svc.view(o)));
    r.post('/play/alexa/link', admin, wrap(officeOf, byOf, (req, o, by) => svc.createLink(o, String((req.body && req.body.role) || ''), by)));
    r.post('/play/alexa/devices/:id/unlink', admin, wrap(officeOf, byOf, (req, o) => svc.unlink(o, req.params.id)));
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
  tills.post('/play/cast/token', terminal, wrap(async (req) => req.office, () => '', (req, o) => svc.castToken(secret, o, String((req.body && req.body.role) || ''))));
  mount(tills, async (req) => req.office, (req) => `till ${(req.terminal && (req.terminal.name || req.terminal.terminal)) || ''}`.trim(), terminal, terminal);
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
