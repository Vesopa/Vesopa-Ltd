/**
 * Sending a notification to one phone or PC: Web Push, or Windows (WNS).
 *
 * WHY THE HOSTS ARE CHECKED
 *
 * A push subscription is an address the *customer's device* gave us, and this
 * server then makes an HTTPS request to it. Taken on trust, that is a way to
 * make the server call anything -- including addresses on its own network. So
 * both channels only ever post to the push services that exist: the browsers'
 * (Google, Mozilla, Apple, Microsoft) for Web Push, and Microsoft's for WNS.
 *
 * WEB PUSH
 *
 * Standard VAPID Web Push (RFC 8030/8291/8292) via the `web-push` package: no
 * Firebase, no per-app account. The keys are the server's own
 * (VAPID_PUBLIC_KEY / VAPID_PRIVATE_KEY / VAPID_SUBJECT in .env). Reaches Chrome,
 * Edge and Firefox on Android and desktop, and Safari on an iPhone where the app
 * has been added to the home screen (iOS 16.4+).
 *
 * WINDOWS (WNS)
 *
 * The venue's own Windows app from the Microsoft Store registers a channel URI;
 * the server authenticates as that app (its Package SID and secret from Partner
 * Center, per venue) and posts a toast. Microsoft shows it; the app need not be
 * running.
 */
const http2 = require('http2');

const jwt = require('jsonwebtoken');
const webpush = require('web-push');

const WEB_PUSH_HOSTS = [
  /(^|\.)fcm\.googleapis\.com$/i,
  /(^|\.)android\.googleapis\.com$/i,
  /(^|\.)push\.services\.mozilla\.com$/i,
  /(^|\.)push\.apple\.com$/i,
  /(^|\.)notify\.windows\.com$/i,
];
const WNS_HOSTS = [/(^|\.)notify\.windows\.com$/i];

function hostAllowed(url, patterns) {
  try {
    const u = new URL(String(url));
    return u.protocol === 'https:' && patterns.some((p) => p.test(u.hostname));
  } catch {
    return false;
  }
}

const allowedWebPush = (url) => hostAllowed(url, WEB_PUSH_HOSTS);
const allowedWns = (url) => hostAllowed(url, WNS_HOSTS);

// ---- Web Push --------------------------------------------------------------

function vapid() {
  const publicKey = process.env.VAPID_PUBLIC_KEY || '';
  const privateKey = process.env.VAPID_PRIVATE_KEY || '';
  if (!publicKey || !privateKey) return null;
  return {
    publicKey,
    privateKey,
    subject: process.env.VAPID_SUBJECT || 'mailto:info@vesopa.com',
  };
}

const webPushReady = () => vapid() !== null;

/**
 * A refusal that is about us or the push service (our key, our internet, too
 * many at once, the service down) and not about the device it was for: 'later'.
 * Nobody's device is to be counted out for it (bo_push.js).
 */
const ours = (status) => !status || status === 401 || status === 429 || status >= 500;

/**
 * Send one Web Push. Resolves to 'ok', 'gone' (the subscription is dead and
 * should be forgotten), 'later' (never got there) or 'failed'.
 */
async function sendWebPush(channel, payload) {
  const keys = vapid();
  if (!keys) return 'failed';
  if (!allowedWebPush(channel.endpoint)) return 'gone';
  try {
    await webpush.sendNotification(
      {
        endpoint: channel.endpoint,
        keys: { p256dh: channel.p256dh, auth: channel.auth_secret },
      },
      JSON.stringify(payload),
      {
        TTL: 24 * 3600,
        urgency: 'normal',
        vapidDetails: { subject: keys.subject, publicKey: keys.publicKey, privateKey: keys.privateKey },
        timeout: 10_000,
      }
    );
    return 'ok';
  } catch (e) {
    // 404 and 410 are the push service saying this subscription no longer
    // exists -- the app was uninstalled or notifications were turned off.
    if (e && (e.statusCode === 404 || e.statusCode === 410)) return 'gone';
    return ours(e && e.statusCode) ? 'later' : 'failed';
  }
}

// ---- Windows (WNS) -----------------------------------------------------------

const wnsTokens = new Map(); // packageSid -> { token, until }

async function wnsToken(packageSid, secret, { fresh = false } = {}) {
  const hit = wnsTokens.get(packageSid);
  if (!fresh && hit && hit.until > Date.now()) return hit.token;
  const res = await fetch('https://login.live.com/accesstoken.srf', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'client_credentials',
      client_id: packageSid,
      client_secret: secret,
      scope: 'notify.windows.com',
    }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) throw new Error(`WNS sign-in refused (${res.status})`);
  const body = await res.json();
  const token = body.access_token;
  const lifetime = Math.max(60, Number(body.expires_in) || 3600) * 1000;
  wnsTokens.set(packageSid, { token, until: Date.now() + lifetime - 60_000 });
  return token;
}

const xml = (s) => String(s ?? '')
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
  .replace(/"/g, '&quot;').replace(/'/g, '&apos;');

/** The toast Windows draws: the venue's words, and where a tap opens the app. */
function toastXml(payload) {
  const launch = xml(JSON.stringify({ message: payload.id || null, link: payload.link || null }));
  const image = payload.image
    ? `<image placement="hero" src="${xml(payload.image)}"/>`
    : '';
  return `<toast launch="${launch}" activationType="foreground"><visual><binding template="ToastGeneric">`
    + `<text>${xml(payload.title)}</text><text>${xml(payload.body)}</text>${image}`
    + '</binding></visual></toast>';
}

/** Send one WNS toast. Resolves to 'ok', 'gone' or 'failed'. */
async function sendWns(channel, payload, creds) {
  if (!creds || !creds.packageSid || !creds.secret) return 'failed';
  if (!allowedWns(channel.endpoint)) return 'gone';
  const post = async (token) => fetch(channel.endpoint, {
    method: 'POST',
    headers: {
      'Content-Type': 'text/xml',
      'X-WNS-Type': 'wns/toast',
      Authorization: `Bearer ${token}`,
    },
    body: toastXml(payload),
    signal: AbortSignal.timeout(10_000),
  });
  try {
    let res = await post(await wnsToken(creds.packageSid, creds.secret));
    if (res.status === 401) {
      res = await post(await wnsToken(creds.packageSid, creds.secret, { fresh: true }));
    }
    if (res.ok) return 'ok';
    if (res.status === 404 || res.status === 410) return 'gone';
    return 'failed';
  } catch {
    return 'failed';
  }
}


// ---- Android (FCM) ---------------------------------------------------------
//
// The Play Store build. FCM HTTP v1, authenticated as a Google service account
// -- not the old server key, which Google has retired.
//
// This is the one place Firebase enters the product, and only as a delivery
// pipe: Android has no other way to wake an app that is not running. Nothing
// about a customer is stored there, and the web and Windows builds still use
// Web Push and WNS exactly as they did.
//
// Configured with FCM_PROJECT_ID, FCM_CLIENT_EMAIL and FCM_PRIVATE_KEY in .env.
// Absent, Android channels are skipped and the back office says so -- the same
// shape as WNS without its Partner Center credentials.

const FCM_TOKEN_URL = 'https://oauth2.googleapis.com/token';
let fcmToken = null;

// Or a service-account file beside the app (FCM_SA_FILE), as the "fcm"
// setting of the Back office - patch workflow writes it from the GitHub
// secret (2026-12-11): the key never sits in .env, escaped onto one line.
let fcmFile = { path: null, creds: null };
function fcmFromFile() {
  const path = process.env.FCM_SA_FILE || '';
  if (!path) return null;
  if (fcmFile.path === path) return fcmFile.creds;
  let creds = null;
  try {
    const j = JSON.parse(require('fs').readFileSync(path, 'utf8'));
    if (j.project_id && j.client_email && j.private_key) creds = { projectId: j.project_id, clientEmail: j.client_email, privateKey: j.private_key };
  } catch (e) {
    console.warn('[loyalty push] FCM_SA_FILE unreadable:', e.code || e.message);
  }
  fcmFile = { path, creds };
  return creds;
}
// `which`: 'go' for Vesopa Go, whose tokens belong to the "vesopa" Firebase
// project, so only the file's account will do; anything else (the club apps)
// keeps the FCM_* settings it always had, with the file as a fallback.
function fcmCreds(which = '') {
  const fromFile = fcmFromFile();
  if (which === 'go') return fromFile;
  if (fromFile && !process.env.FCM_PRIVATE_KEY) return fromFile;
  const projectId = process.env.FCM_PROJECT_ID || '';
  const clientEmail = process.env.FCM_CLIENT_EMAIL || '';
  // Kept in .env on one line with escaped newlines, which is how Google hands
  // the key over; turned back into real ones here.
  const privateKey = (process.env.FCM_PRIVATE_KEY || '').split('\\n').join('\n');
  if (!projectId || !clientEmail || !privateKey) return null;
  return { projectId, clientEmail, privateKey };
}

const fcmReady = (which = '') => fcmCreds(which) !== null;

const fcmTokens = new Map();
async function fcmAccessToken(creds, { fresh = false } = {}) {
  // One access token per service account: Go's and a club's may differ.
  fcmToken = fcmTokens.get(creds.clientEmail) || null;
  if (!fresh && fcmToken && fcmToken.until > Date.now()) return fcmToken.token;
  const now = Math.floor(Date.now() / 1000);
  const assertion = jwt.sign(
    {
      iss: creds.clientEmail,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: FCM_TOKEN_URL,
      iat: now,
      exp: now + 3600,
    },
    creds.privateKey,
    { algorithm: 'RS256' }
  );
  const res = await fetch(FCM_TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) throw new Error(`FCM sign-in refused (${res.status})`);
  const body = await res.json();
  const lifetime = Math.max(60, Number(body.expires_in) || 3600) * 1000;
  fcmToken = { token: body.access_token, until: Date.now() + lifetime - 60_000 };
  fcmTokens.set(creds.clientEmail, fcmToken);
  return fcmToken.token;
}

// Vesopa Go on Android has a channel for each kind of notification, each with
// its own colour behind the V (owner, 2026-12-24; packages/go_notice
// GoChannels.kt has the same names). A Go from before that has no such channel:
// Firebase then uses the app's default one, so it shows its notifications as it
// always did (Firebase, AndroidNotification.channel_id).
const GO_COLOURS = { orders: '#536D08', sales: '#1E7F4B', refunds: '#BE3136', offline: '#A85F00', daily: '#2463BE' };
const goLook = (payload) => (GO_COLOURS[payload.kind] ? {
  channel_id: `vesopa_${payload.kind}`,
  color: GO_COLOURS[payload.kind],
  // The same thing told twice is one notification, not two.
  tag: payload.id ? String(payload.id) : undefined,
} : {});

/** Send one notification through Firebase. Resolves to what sendFcmMessage does. */
async function sendFcm(channel, payload, { which = '' } = {}) {
  return sendFcmMessage({
    token: channel.endpoint,
    notification: {
      title: String(payload.title || ''),
      body: String(payload.body || ''),
    },
    // Strings only: FCM refuses a data payload holding any other type, and a
    // refusal looks exactly like a dead device unless you read the body.
    data: {
      id: String(payload.id || ''),
      link: String(payload.link || ''),
      url: String(payload.url || ''),
      // "card" for a points or membership notification: where a tap goes.
      open: String(payload.open || ''),
      // The back office's kinds (sales, refunds, offline, orders, daily), for Vesopa Go.
      kind: String(payload.kind || ''),
    },
    android: { notification: { image: payload.image || undefined, ...(which === 'go' ? goLook(payload) : {}) } },
    // Android's channel makes the sound; an iPhone or iPad is silent unless told.
    ...(which === 'go' ? { apns: { payload: { aps: { sound: 'default' } } } } : {}),
  }, { which });
}

/**
 * Send one message exactly as it is given (FCM HTTP v1's Message): a data
 * message for Go on Android, a Live Activity for the iPhone (go_live.js).
 * Resolves to 'ok', 'gone', 'failed', 'later' or 'unsure'; 'gone' is the token it
 * was sent to, which for a Live Activity is that activity's own, not the phone's;
 * 'later' never got there, and not for anything wrong with it (`ours`); 'unsure' is
 * a message Firebase was given and did not answer in time: it may have gone out.
 */
async function sendFcmMessage(message, { which = '' } = {}) {
  const creds = fcmCreds(which);
  if (!creds) return 'later';
  let given = false;
  const post = async (token) => {
    given = true;
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${creds.projectId}/messages:send`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({ message }),
      signal: AbortSignal.timeout(10_000),
    });
    given = false; // answered
    return res;
  };
  try {
    let res = await post(await fcmAccessToken(creds));
    if (res.status === 401) res = await post(await fcmAccessToken(creds, { fresh: true }));
    if (res.ok) return 'ok';
    // The app was uninstalled, or the token was replaced. Forgotten rather than
    // retried for the next ten sends at a device that no longer exists.
    if (await fcmTokenGone(res)) return 'gone';
    console.warn(`[loyalty push] FCM ${res.status}`);
    return ours(res.status) ? 'later' : 'failed';
  } catch (e) {
    return given && e.name === 'TimeoutError' ? 'unsure' : 'later';
  }
}

/**
 * Whether FCM's refusal is about the token rather than about us.
 *
 * Every 400 used to count as a dead phone. But FCM answers 400 for a bad
 * message too -- an image URL it dislikes, a field over its limit -- and
 * treating that as "gone" switched off every Android member's notifications
 * at once, for good. Only UNREGISTERED (404), and a 400 that names the
 * registration token, mean the device has gone.
 */
async function fcmTokenGone(res) {
  if (res.status === 404) return true;
  if (res.status !== 400) return false;
  let text = '';
  try { text = await res.text(); } catch { return false; }
  if (/UNREGISTERED/.test(text)) return true;
  return /registration token/i.test(text);
}

// ---- iPhone (APNs) ---------------------------------------------------------
//
// The App Store build. APNs over HTTP/2 with a token-based (.p8) key, which is
// one key for every app under the Apple developer account rather than a
// certificate per app that expires every year.
//
// Configured with APNS_KEY_ID, APNS_TEAM_ID, APNS_TOPIC (the bundle id) and the
// key itself: APNS_KEY_PATH, a .p8 file on the server, or APNS_PRIVATE_KEY with
// its line breaks written as \n. APNS_ENV=sandbox points at Apple's test
// gateway only.
//
// A VENUE WITH ITS OWN IPHONE APP has its own bundle id, and Apple refuses a
// token sent under any other topic (DeviceTokenNotForTopic). APNS_TOPICS maps
// venue slugs to their apps' bundle ids, comma separated:
//   APNS_TOPICS=pontardawe-rfc=com.vesopaepos.pontardawerfc
// A venue's notification tries its own app first and APNS_TOPIC after it,
// because one of its members may be using the shared app instead; only a token
// that NEITHER app recognises is given up on.
//
// PRODUCTION FIRST, THEN THE SANDBOX. An App Store or TestFlight install has a
// production token; an app run from Xcode has a sandbox one, and Apple answers
// BadDeviceToken when a token is sent to the other gateway. Trying the sandbox
// on that one answer means a developer's phone and a customer's phone both get
// the message without anybody changing the .env between them.

const APNS_PRODUCTION = 'https://api.push.apple.com';
const APNS_SANDBOX = 'https://api.sandbox.push.apple.com';

let apnsToken = null;
let apnsKeyFile = null;

function apnsKey() {
  const file = String(process.env.APNS_KEY_PATH || '').trim();
  if (file) {
    if (apnsKeyFile && apnsKeyFile.path === file) return apnsKeyFile.key;
    try {
      const key = require('fs').readFileSync(file, 'utf8');
      apnsKeyFile = { path: file, key };
      return key;
    } catch {
      return '';
    }
  }
  // Written in .env on one line with its line breaks as \n, the same as
  // FCM_PRIVATE_KEY. This used to split on a real newline, which a one-line
  // value never has, so the key reached jwt.sign() unreadable and every
  // iPhone notification failed with nothing logged.
  return (process.env.APNS_PRIVATE_KEY || '').split('\\n').join('\n');
}

function apnsCreds() {
  const keyId = process.env.APNS_KEY_ID || '';
  const teamId = process.env.APNS_TEAM_ID || '';
  const privateKey = apnsKey();
  const topic = process.env.APNS_TOPIC || '';
  // A server that only ever talks to venue apps (APNS_TOPICS) needs no shared
  // app's bundle id; one of the two is enough.
  if (!keyId || !teamId || !privateKey || (!topic && !String(process.env.APNS_TOPICS || '').trim())) return null;
  return { keyId, teamId, privateKey, topic };
}

const apnsReady = () => apnsCreds() !== null;

/** The bundle ids to try for a venue's iPhone notification, its own app's first. */
function apnsTopics(slug, fallback) {
  const topics = [];
  for (const pair of String(process.env.APNS_TOPICS || '').split(',')) {
    const [venue, topic] = pair.split('=').map((x) => (x || '').trim());
    if (venue && topic && venue === slug) topics.push(topic);
  }
  if (fallback && !topics.includes(fallback)) topics.push(fallback);
  return topics;
}

/**
 * Apple's provider token. Good for an hour, and Apple REFUSES one refreshed
 * more than about every twenty minutes -- so it is cached rather than minted
 * per send. Getting this wrong has every notification rejected with 429, which
 * reads like a broken key rather than too many tokens.
 */
function apnsAuthToken(creds) {
  if (apnsToken && apnsToken.until > Date.now() && apnsToken.kid === creds.keyId) return apnsToken.token;
  const token = jwt.sign(
    { iss: creds.teamId, iat: Math.floor(Date.now() / 1000) },
    creds.privateKey,
    { algorithm: 'ES256', header: { alg: 'ES256', kid: creds.keyId } }
  );
  apnsToken = { token, kid: creds.keyId, until: Date.now() + 45 * 60_000 };
  return token;
}

/** One POST to one gateway. Resolves to {status, reason}; status 0 when it never got an answer. */
function apnsPost(host, creds, deviceToken, body, topic = creds.topic) {
  return new Promise((resolve) => {
    let settled = false;
    const session = http2.connect(host);
    const done = (value) => {
      if (settled) return;
      settled = true;
      try { session.close(); } catch { /* already gone */ }
      resolve(value);
    };

    session.on('error', () => done({ status: 0, reason: 'connection' }));
    session.setTimeout(10_000, () => done({ status: 0, reason: 'timeout' }));

    const req = session.request({
      ':method': 'POST',
      ':path': `/3/device/${deviceToken}`,
      authorization: `bearer ${apnsAuthToken(creds)}`,
      'apns-topic': topic,
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'content-type': 'application/json',
      'content-length': Buffer.byteLength(body),
    });
    let status = 0;
    let text = '';
    req.setEncoding('utf8');
    req.on('error', () => done({ status: 0, reason: 'request' }));
    req.on('response', (headers) => { status = Number(headers[':status']); });
    req.on('data', (chunk) => { text += chunk; });
    req.on('end', () => {
      let reason = '';
      try { reason = JSON.parse(text).reason || ''; } catch { /* 200 has no body */ }
      done({ status, reason });
    });
    req.end(body);
  });
}

// Only these mean the token itself is no good. Every other 400 or 403 is a
// fault at our end -- a wrong topic, a key without push enabled -- and deleting
// customers' channels over one of those would lose them for good.
const TOKEN_GONE = new Set(['BadDeviceToken', 'DeviceTokenNotForTopic', 'Unregistered', 'ExpiredToken']);

/**
 * Send one iPhone notification. Resolves to 'ok', 'gone' or 'failed'.
 * `slug` is the venue's, for its own app's bundle id (APNS_TOPICS).
 */
async function sendApns(channel, payload, { slug = '' } = {}) {
  const creds = apnsCreds();
  if (!creds) return 'failed';
  // A device token is hex and nothing else, and it goes straight into a URL
  // path -- so it is checked here rather than trusted from the device.
  if (!/^[0-9a-f]{16,200}$/i.test(String(channel.endpoint || ''))) return 'gone';

  const body = JSON.stringify({
    aps: {
      alert: { title: String(payload.title || ''), body: String(payload.body || '') },
      sound: 'default',
      'mutable-content': payload.image ? 1 : 0,
    },
    id: payload.id || null,
    link: payload.link || null,
    url: payload.url || null,
    image: payload.image || null,
    // "card": AppDelegate.swift opens the card rather than the news.
    open: payload.open || null,
  });

  const sandboxOnly = process.env.APNS_ENV === 'sandbox';
  const topics = apnsTopics(slug, creds.topic);
  // Only venue apps are configured, and this is not one of their venues.
  if (!topics.length) return 'failed';
  let r = { status: 0, reason: '' };
  for (const topic of topics) {
    r = await apnsPost(sandboxOnly ? APNS_SANDBOX : APNS_PRODUCTION, creds, channel.endpoint, body, topic);
    if (!sandboxOnly && r.reason === 'BadDeviceToken') {
      r = await apnsPost(APNS_SANDBOX, creds, channel.endpoint, body, topic);
    }
    // Another app's token: try the next app before calling it gone.
    if (r.reason !== 'DeviceTokenNotForTopic') break;
  }
  if (r.status === 200) return 'ok';
  // 410 is Apple saying the app has gone from that phone.
  if (r.status === 410 || TOKEN_GONE.has(r.reason)) return 'gone';
  if (r.status) console.warn(`[loyalty push] APNs ${r.status} ${r.reason}`);
  return 'failed';
}

// ---- One member, about their own card -----------------------------------------
//
// News goes through epos_push_messages and the inbox (loyalty_app.js
// deliver()). Points and membership changes are different: they are about one
// member, they are already on the Activity page, and an inbox full of "+12
// points" would bury the club's news. So they go straight to that member's
// devices, and a tap opens the card (`open: "card"`).
//
// An iPhone that has the card in Apple Wallet is skipped for points: Wallet
// already says "+12 points" on the lock screen when the pass updates
// (wallet_apple.js changeMessage), and two notifications for one pint is how
// people come to switch both off.

/**
 * Notify one member's registered devices. Never throws: the callers are a sale
 * and a membership desk, which must not fail because a phone did.
 * Resolves to {sent, failed}.
 */
async function notifyMember({ pool, office, customerId, title, body, walletCovers = false }) {
  const out = { sent: 0, failed: 0 };
  try {
    const [[app]] = await pool.query(
      'SELECT slug, wns_package_sid, wns_secret_enc FROM epos_loyalty_app WHERE office = ?',
      [office]
    );
    // No app, no devices: a venue that has not set the app up has nobody to tell.
    if (!app) return out;
    const [channels] = await pool.query(
      `SELECT * FROM epos_push_channels
        WHERE office = ? AND customer_id = ? AND disabled_at IS NULL`,
      [office, String(customerId)]
    );
    if (!channels.length) return out;

    let walletPhones = false;
    if (walletCovers) {
      try {
        const [[w]] = await pool.query(
          `SELECT 1 AS yes FROM epos_wallet_passes p
             JOIN epos_wallet_devices d ON d.serial_number IN (p.apple_serial, CONCAT(p.apple_serial, '.nfc'))
            WHERE p.office = ? AND p.kind = 'loyalty' AND p.subject_id = ? LIMIT 1`,
          [office, String(customerId)]
        );
        walletPhones = !!w;
      } catch {
        walletPhones = false;
      }
    }

    let creds = null;
    if (app.wns_package_sid && app.wns_secret_enc) {
      try {
        creds = { packageSid: app.wns_package_sid, secret: require('./express_kiosk').unseal(app.wns_secret_enc) };
      } catch {
        creds = null;
      }
    }
    let url = null;
    try {
      url = app.slug ? `${require('./loyalty_host').appUrl(app.slug)}#/card` : null;
    } catch {
      url = null;
    }
    const payload = { id: '', title: String(title || ''), body: String(body || ''), open: 'card', url };
    const slug = app.slug || '';

    for (const ch of channels) {
      if (walletPhones && ch.kind === 'apns') continue;
      let result;
      if (ch.kind === 'apns') result = await sendApns(ch, payload, { slug });
      else if (ch.kind === 'fcm') result = await sendFcm(ch, payload);
      else if (ch.kind === 'wns') result = await sendWns(ch, payload, creds);
      else result = await sendWebPush(ch, payload);
      if (result === 'ok') {
        out.sent++;
        await pool.execute('UPDATE epos_push_channels SET last_ok_at = NOW(), fail_count = 0 WHERE id = ?', [ch.id]);
      } else if (result === 'gone') {
        out.failed++;
        await pool.execute('UPDATE epos_push_channels SET disabled_at = NOW() WHERE id = ?', [ch.id]);
      } else {
        out.failed++;
      }
    }
  } catch (e) {
    if (e && e.code !== 'ER_NO_SUCH_TABLE') console.warn('[loyalty push] member notification:', e.message);
  }
  return out;
}

/** The words for a points movement, or null when there is nothing worth saying. */
function pointsMessage({ kind, points, balance }) {
  const n = Math.abs(Number(points) || 0);
  if (!n) return null;
  const pts = (x) => `${x} ${x === 1 ? 'point' : 'points'}`;
  if (kind === 'earn') return { title: `+${pts(n)}`, body: `Thanks for coming in. You now have ${pts(Number(balance) || 0)}.` };
  if (kind === 'redeem') return { title: `${pts(n)} spent`, body: `Enjoy. You have ${pts(Number(balance) || 0)} left.` };
  return null;
}

/** The words for a membership change (memberships.js logEvent), or null. */
function membershipMessage({ kind, plan, after }) {
  const until = after ? ` It runs to ${longDate(after)}.` : '';
  const name = plan ? `${plan} membership` : 'membership';
  switch (kind) {
    case 'join': return { title: 'Welcome to the club', body: `Your ${name} has started.${until}` };
    case 'renew': return { title: 'Membership renewed', body: `Thanks for renewing your ${name}.${until}` };
    case 'freeze': return { title: 'Membership frozen', body: `Your ${name} is on hold.` };
    case 'unfreeze': return { title: 'Welcome back', body: `Your ${name} is active again.` };
    case 'cancel': return { title: 'Membership cancelled', body: `Your ${name} has been cancelled.` };
    case 'approve': return { title: 'Welcome to the club', body: `Your ${name} has been approved.${until}` };
    case 'reinstate': return { title: 'Membership back on', body: `Your ${name} is active again.${until}` };
    case 'plan': return { title: 'Membership changed', body: `You are now on the ${name}.` };
    default: return null;
  }
}

/** 2027-10-12 as "12 October 2027". */
function longDate(value) {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(value instanceof Date ? value.toISOString() : value || ''));
  if (!m) return String(value || '');
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December'];
  return `${Number(m[3])} ${months[Number(m[2]) - 1]} ${m[1]}`;
}

module.exports = {
  notifyMember,
  pointsMessage,
  membershipMessage,
  longDate,
  apnsCreds,
  fcmTokenGone,
  webPushReady,
  vapid,
  sendWebPush,
  sendWns,
  sendFcm,
  sendFcmMessage,
  sendApns,
  fcmReady,
  apnsReady,
  apnsTopics,
  allowedWebPush,
  allowedWns,
  toastXml,
};
