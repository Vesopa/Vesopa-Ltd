'use strict';
/**
 * Vesopa Drop: how one order notification leaves this server. What is said, to
 * whom and when is drop_push.js; this is only the two roads out:
 *
 *   iPhone and iPad  Apple (APNs) over HTTP/2, with the .p8 key this server
 *                    already has: an alert, or a Live Activity's next stage;
 *   Android          Google (FCM HTTP v1), with the service account it already
 *                    has (FCM_SA_FILE): a data message the app draws itself.
 *
 * The approach is loyalty_push.js's, written again rather than shared: that file
 * sends for the club apps and is not to change. Two things differ here. A
 * failure says whether trying again could help ('later') or not ('refused'), and
 * one sweep's messages to Apple share one connection, as Apple asks.
 *
 * Nothing here logs a token, a name or an order.
 */

const crypto = require('crypto');
const fs = require('fs');
const http2 = require('http2');
const jwt = require('jsonwebtoken');

const APNS_PRODUCTION = 'https://api.push.apple.com';
const APNS_SANDBOX = 'https://api.sandbox.push.apple.com';
const FCM = 'https://fcm.googleapis.com';
const GOOGLE_SIGN_IN = 'https://oauth2.googleapis.com/token';

const TIMEOUT_MS = 10 * 1000;
const HOUR = 3600; // seconds: everything Apple reads here is in seconds
/** After this many calls that never got an answer, the road is shut for the rest of the sweep. */
const SHUT_AFTER = 3;

// Only these mean the address itself is no good. Anything else is a fault at
// our end, and must not make this server forget a phone.
const TOKEN_GONE = new Set(['BadDeviceToken', 'DeviceTokenNotForTopic', 'Unregistered', 'ExpiredToken']);

/** Say each thing once every ten minutes at most: a sweep runs every five seconds. */
function quietly(say = console.warn) {
  const said = new Map();
  return (text) => {
    const now = Date.now();
    if (said.get(text) > now) return;
    if (said.size > 200) said.clear();
    said.set(text, now + 10 * 60 * 1000);
    say(`[drop push] ${text}`);
  };
}

/**
 * The addresses are arguments for the tests' own servers. They are not settings:
 * an address in .env could send every customer's messages somewhere else.
 */
function createSender({
  env = process.env,
  apnsProduction = APNS_PRODUCTION,
  apnsSandbox = APNS_SANDBOX,
  fcm = FCM,
  googleSignIn = GOOGLE_SIGN_IN,
  timeoutMs = TIMEOUT_MS,
  warn = quietly(),
} = {}) {
  // ------------------------------------------------------------- keys

  let appleKeyFile = null;
  function appleKey() {
    const path = String(env.APNS_KEY_PATH || '').trim();
    // In .env the key is on one line, its line breaks written as \n.
    if (!path) return String(env.APNS_PRIVATE_KEY || '').split('\\n').join('\n');
    if (appleKeyFile && appleKeyFile.path === path) return appleKeyFile.key;
    try {
      appleKeyFile = { path, key: fs.readFileSync(path, 'utf8') };
      return appleKeyFile.key;
    } catch (e) {
      warn(`APNS_KEY_PATH cannot be read: ${e.code}`);
      return '';
    }
  }

  // Apple's own rule: good for an hour, and refused when renewed more often
  // than every twenty minutes. So it is kept for 45, never made per message.
  let appleToken = null;
  function appleAuth() {
    const keyId = String(env.APNS_KEY_ID || '');
    const teamId = String(env.APNS_TEAM_ID || '');
    if (!keyId || !teamId) return null;
    const now = Date.now();
    if (appleToken && appleToken.kid === keyId && now - appleToken.at < 45 * 60 * 1000) return appleToken.token;
    const key = appleKey();
    if (!key) return null;
    try {
      const token = jwt.sign({ iss: teamId, iat: Math.floor(now / 1000) }, key, {
        algorithm: 'ES256', header: { alg: 'ES256', kid: keyId },
      });
      appleToken = { token, kid: keyId, at: now };
      return token;
    } catch {
      warn('the APNs key cannot be used');
      return null;
    }
  }

  let googleFile = null;
  function googleAccount() {
    const path = String(env.FCM_SA_FILE || '').trim();
    if (!path) return null;
    if (googleFile && googleFile.path === path) return googleFile.account;
    let account = null;
    try {
      const j = JSON.parse(fs.readFileSync(path, 'utf8'));
      if (j.project_id && j.client_email && j.private_key) {
        account = { project: j.project_id, email: j.client_email, key: j.private_key };
      }
    } catch (e) {
      warn(`FCM_SA_FILE cannot be read: ${e.code || 'not JSON'}`);
      return null;
    }
    googleFile = { path, account };
    return account;
  }

  // The promise is kept, not only the answer, so six messages at once sign in
  // to Google once.
  let google = null;
  function googleAuth(account, { fresh = false } = {}) {
    if (!fresh && google && google.until > Date.now()) return google.token;
    const mine = { until: Date.now() + 60 * 1000, token: null };
    mine.token = (async () => {
      const now = Math.floor(Date.now() / 1000);
      const assertion = jwt.sign({
        iss: account.email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: GOOGLE_SIGN_IN, iat: now, exp: now + HOUR,
      }, account.key, { algorithm: 'RS256' });
      const res = await fetch(googleSignIn, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }),
        signal: AbortSignal.timeout(timeoutMs),
      });
      if (!res.ok) throw new Error(`sign-in refused (${res.status})`);
      const body = await res.json();
      mine.until = Date.now() + Math.max(60, (Number(body.expires_in) || HOUR) - 60) * 1000;
      return body.access_token;
    })();
    google = mine;
    mine.token.catch(() => { if (google === mine) google = null; });
    return mine.token;
  }

  /** Whether this server has what it needs to reach that kind of device. */
  function ready(kind) {
    if (kind === 'apns') return appleAuth() !== null;
    if (kind === 'fcm') return googleAccount() !== null;
    return false;
  }

  // ------------------------------------------------------------- one sweep's connections

  /**
   * The roads out, for one sweep: always close() it. Every send answers
   *   'ok'       taken by Apple or Google;
   *   'gone'     that address no longer exists: forget it;
   *   'later'    not taken, but it may be if asked again;
   *   'refused'  not taken, and asking again would say the same.
   */
  function open() {
    const live = new Map(); // host -> the connection new messages go on
    const all = new Set(); // every connection made, so none is left open
    const silent = { apns: 0, fcm: 0 };

    function sessionTo(host) {
      const had = live.get(host);
      if (had && !had.closed && !had.destroyed) return had;
      const session = http2.connect(host);
      const drop = () => { if (live.get(host) === session) live.delete(host); };
      session.on('error', drop);
      session.on('goaway', drop);
      session.on('close', () => { drop(); all.delete(session); });
      // Apple says first how many messages it takes at once, on a new connection
      // only one. Sent before that is known, the others would be turned away;
      // after it, Node holds them back until there is room.
      session.told = new Promise((resolve) => {
        session.once('remoteSettings', resolve);
        session.once('close', resolve);
      });
      live.set(host, session);
      all.add(session);
      return session;
    }

    /** One POST to Apple. {status, reason}; status 0 when it never got an answer. */
    function post(host, token, headers, body) {
      return new Promise((resolve) => {
        let timer = null;
        let settled = false;
        const done = (status, reason = '') => {
          if (settled) return;
          settled = true;
          clearTimeout(timer);
          if (!status) silent.apns++;
          resolve({ status, reason });
        };
        const session = sessionTo(host);
        let req = null;
        timer = setTimeout(() => {
          done(0, 'timeout');
          // Whatever this connection is stuck on, the next message starts afresh.
          if (live.get(host) === session) live.delete(host);
          if (req) req.close(http2.constants.NGHTTP2_CANCEL);
        }, timeoutMs);
        session.told.then(() => {
          if (settled) return;
          req = session.request({
            ':method': 'POST',
            ':path': `/3/device/${token}`,
            'content-type': 'application/json',
            'content-length': Buffer.byteLength(body),
            ...headers,
          });
          let status = 0;
          let text = '';
          req.setEncoding('utf8');
          req.on('response', (h) => {
            status = Number(h[':status']);
            // Taken. A yes has no more to say, and waiting for the end of it could
            // turn into a time-out and a second copy.
            if (status === 200) done(200);
          });
          req.on('data', (chunk) => { if (text.length < 4096) text += chunk; });
          req.on('error', () => done(0, 'connection'));
          const ended = () => {
            let reason = '';
            try { reason = String(JSON.parse(text).reason || ''); } catch { /* no reason given */ }
            done(status, reason || (status ? '' : 'connection'));
          };
          req.on('end', ended);
          req.on('close', ended);
          req.end(body);
        }).catch(() => done(0, 'connection')); // closed before it was of any use
      });
    }

    async function apple(token, headers, payload) {
      const auth = appleAuth();
      if (!auth) return 'later';
      const body = JSON.stringify(payload);
      const h = { authorization: `bearer ${auth}`, ...headers };
      const sandboxOnly = env.APNS_ENV === 'sandbox';
      let r = await post(sandboxOnly ? apnsSandbox : apnsProduction, token, h, body);
      // An app run from Xcode has a sandbox address, which production does not
      // know. A key that may not use the sandbox (403) settles it: no such phone.
      if (!sandboxOnly && r.reason === 'BadDeviceToken') {
        const s = await post(apnsSandbox, token, h, body);
        if (s.status !== 403) r = s;
      }
      if (r.status === 200) return 'ok';
      if (r.status === 410 || TOKEN_GONE.has(r.reason)) return 'gone';
      warn(`APNs ${r.status || 'gave no answer:'} ${r.reason}`);
      // Our signature is too old for Apple. Not renewed when it is young: then a
      // clock is wrong, and Apple would refuse the renewing as well.
      if (r.reason === 'ExpiredProviderToken' && appleToken && Date.now() - appleToken.at > 20 * 60 * 1000) appleToken = null;
      return !r.status || r.status === 403 || r.status === 429 || r.status >= 500 ? 'later' : 'refused';
    }

    const topic = () => String(env.DROP_APNS_TOPIC || '').trim() || 'com.vesopa.drop';

    /** The ordinary notification on an iPhone or iPad. */
    function alert(token, m) {
      return apple(token, {
        'apns-topic': topic(),
        'apns-push-type': 'alert',
        'apns-priority': '10',
        'apns-collapse-id': `drop-${m.number}`,
        'apns-expiration': String(Math.floor(Date.now() / 1000) + HOUR),
      }, {
        aps: { alert: { title: m.headline, body: m.detail }, sound: 'default', 'thread-id': m.order },
        order: m.order,
        key: m.key,
      });
    }

    /**
     * The next stage of a Live Activity, on that activity's own address. Apple
     * gives a moving card a sound but says nothing of one that ends, and people
     * report that it ends in silence. So the end carries no alert, and `alert`
     * says it as well (drop_push.js, deliver).
     */
    function activity(token, m) {
      const now = Math.floor(Date.now() / 1000);
      const stale = now + 2 * HOUR;
      return apple(token, {
        'apns-topic': `${topic()}.push-type.liveactivity`,
        'apns-push-type': 'liveactivity',
        'apns-priority': m.alert ? '10' : '5',
        // No use to a phone that has been off for longer: the card says itself
        // that it is out of date from then on.
        'apns-expiration': String(stale),
      }, {
        aps: {
          timestamp: now,
          event: m.finished ? 'end' : 'update',
          'content-state': { headline: m.headline, detail: m.detail, stage: m.stage, stages: m.stages, state: m.state },
          'stale-date': stale,
          ...(m.finished ? { 'dismissal-date': now + 15 * 60 } : {}),
          ...(m.alert && !m.finished ? { alert: { title: m.headline, body: m.detail, sound: 'default' } } : {}),
        },
      });
    }

    /** Android: only the facts, every one a string (FCM takes nothing else). The app draws it. */
    async function data(token, m) {
      const account = googleAccount();
      if (!account) return 'later';
      const body = JSON.stringify({
        message: {
          token,
          data: {
            type: 'order',
            order: m.order,
            number: String(m.number),
            restaurant: m.restaurant,
            delivery: m.delivery ? '1' : '0',
            key: m.key,
            headline: m.headline,
            detail: m.detail,
            stage: String(m.stage),
            stages: String(m.stages),
            state: m.state,
            alert: m.alert ? '1' : '0',
            at: String(Math.floor(Date.now() / 1000)),
          },
          android: { priority: 'HIGH', ttl: '3600s', collapse_key: `drop-${m.number}` },
        },
      });
      const send = async (access) => fetch(`${fcm}/v1/projects/${account.project}/messages:send`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${access}` },
        body,
        signal: AbortSignal.timeout(timeoutMs),
      });
      try {
        let res = await send(await googleAuth(account));
        if (res.status === 401) res = await send(await googleAuth(account, { fresh: true }));
        const answer = await res.text().catch(() => '');
        if (res.ok) return 'ok';
        // A 400 is as often about the message as about the phone: only one that
        // names the address means the app has gone (loyalty_push.js fcmTokenGone).
        if (res.status === 404 || (res.status === 400 && /UNREGISTERED|registration token/i.test(answer))) return 'gone';
        warn(`FCM ${res.status}`);
        return res.status === 401 || res.status === 429 || res.status >= 500 ? 'later' : 'refused';
      } catch (e) {
        silent.fcm++;
        warn(`FCM gave no answer: ${e.name === 'TimeoutError' ? 'timeout' : /^sign-in refused/.test(e.message) ? e.message : 'connection'}`);
        return 'later';
      }
    }

    return {
      alert,
      activity,
      data,
      /** Nobody is answering on that road: leave the rest for the next sweep. */
      shut: (kind) => silent[kind] >= SHUT_AFTER,
      close() {
        for (const session of all) session.destroy();
        all.clear();
        live.clear();
      },
    };
  }

  return { ready, open };
}

/**
 * Whether Apple and Google take this server's keys. Asked with addresses made up
 * on the spot, so no phone can get anything: "we know no such phone" is the yes.
 * `ready` only means that a key is there and can be read.
 *
 * Which phones the keys may send to is known for certain only once a real one
 * has had a message. For backoffice-patch.yml, after a deploy; what it answers
 * goes into a public log, so it names neither key nor account.
 */
async function tryKeys(settings = {}) {
  const said = [];
  const sender = createSender({ ...settings, warn: (text) => said.push(text) });
  const nobody = {
    order: '0'.repeat(32), number: 0, restaurant: '', delivery: false, key: 'placed', headline: 'Test', detail: 'Test',
    stage: 1, stages: 4, state: 'active', alert: true, finished: false,
  };
  const hex = (bytes) => crypto.randomBytes(bytes).toString('hex');
  const ask = async (kind, send) => {
    if (!sender.ready(kind)) return `no key${said.length ? ` (${said.splice(0).join('; ')})` : ' in .env'}`;
    const roads = sender.open();
    try {
      const r = await send(roads);
      const why = said.splice(0).join('; ');
      return r === 'gone' ? 'taken' : `not taken: ${why || r}`;
    } finally {
      roads.close();
    }
  };
  return {
    'iPhone alert': await ask('apns', (roads) => roads.alert(hex(32), nobody)),
    'iPhone live card': await ask('apns', (roads) => roads.activity(hex(80), nobody)),
    Android: await ask('fcm', (roads) => roads.data(`${hex(11)}:APA91b${hex(67)}`, nobody)),
  };
}

module.exports = { createSender, quietly, tryKeys };
