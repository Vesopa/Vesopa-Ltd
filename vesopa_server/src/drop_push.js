'use strict';
/**
 * Vesopa Drop: live order notifications (owner, 2026-12-24: "also add the live
 * notification system"). The restaurant has accepted, it is ready, the driver is
 * on the way, it has arrived, or it went wrong: said once, on the phone or iPad
 * that is following that order.
 *
 * A DEVICE FOLLOWS AN ORDER, NOT A PERSON
 *
 * So a guest gets the same as somebody signed in, and there is no list of
 * devices to write to: one row per order and device (drop_push_watch), gone a
 * day after the order is finished. No sign-in is needed; the order's random
 * public id and the device's own address are the keys. Nothing here can send
 * anything but the state of an order somebody is waiting for.
 *
 *   POST /api/public/drop/push/watch  { kind: 'apns'|'fcm', token, order }
 *   POST /api/public/drop/push/live   { token, order, live_token: hex | null }
 *   POST /api/public/drop/push/off    { token, order? }
 *
 * IT ONLY LOOKS
 *
 * Orders move in dinein.js and delivery.js, in many places, and neither knows
 * about this. A sweep every five seconds reads the followed orders that are not
 * finished and tells their devices what has changed. It never changes an order.
 *
 * ONCE, AND NOT LOST
 *
 * A change is claimed (UPDATE ... WHERE last_key = what it was) before it is
 * sent, so two processes cannot both send it. The claim runs out after 90
 * seconds, so one that died half way is tried again. A send that fails for a
 * passing reason is tried again with growing gaps, then given up.
 *
 * Nothing here may hold up sign-in, an order or the start of the server: with no
 * table yet or no keys, the routes say so (503) and the sweep waits quietly.
 *
 * Table: schema/schema_drop_push.sql. The sending itself: drop_push_send.js.
 */

const crypto = require('crypto');
const express = require('express');
const { createSender, quietly } = require('./drop_push_send');

const EVERY_MS = 5 * 1000;
const CLEAN_EVERY_MS = 10 * 60 * 1000;
/** With no table yet there is nothing to look at: once a minute is enough to notice it. */
const NO_TABLE_REST_MS = 60 * 1000;
const AT_ONCE = 6; // messages on their way at the same time
const PAGE = 500; // rows looked at in one read
/** Longer than one message can take with every time-out on the way (four of 10 s). */
const CLAIM_SECONDS = 90;
/** Seconds to wait after each failed try; when they are used up it is given up. */
const GAPS = [10, 30, 90, 300];
const MAX_TRIES = GAPS.length + 1;

const MAX_ORDERS_PER_DEVICE = 20;
const MAX_DEVICES_PER_ORDER = 6;
const MAX_CALLS = 60;
const CALLS_WINDOW_MS = 10 * 60 * 1000;
const MAX_CONNECTIONS = 5000; // remembered for that limit
const MAX_BODY = 8 * 1024;

const ORDER_ID = /^[A-Za-z0-9]{16,64}$/;
const APNS_TOKEN = /^[0-9a-f]{16,200}$/i;
const LIVE_TOKEN = /^[0-9a-f]{16,512}$/i;
const FCM_TOKEN = /^[A-Za-z0-9:_-]{20,4096}$/;

// ------------------------------------------------------------- the words

/**
 * What a restaurant is called in Vesopa Drop where its tills say something
 * else: the person ordered from the café, not from the club whose tills it
 * uses. The same as the app's lib/data/pilot.dart, until the server has a list
 * of Drop's restaurants of its own.
 */
const DROP_NAMES = new Map([['pontardawe-rfc', 'Scrum V Café & Bistro']]);

/** Start of a sentence, and the middle of one. */
const The = (o) => o.venue || 'The restaurant';
const the = (o) => o.venue || 'the restaurant';
const why = (o) => o.note || `Please call ${the(o)} if you need help.`;

/**
 * Every stage of an order. The same keys, words and steps as the app
 * (vesopa_drop lib/data/orders.dart TrackedOrder) and its iPhone and Android
 * halves: change them together. `alerts` is whether it makes a sound; `stage`
 * null keeps the step the order had reached.
 */
const STAGES = {
  paying: { headline: 'Waiting for payment', detail: (o) => `${The(o)} gets your order once you have paid.`, stage: 0, state: 'active', alerts: false },
  placed: { headline: 'Sent to the restaurant', detail: (o) => `Waiting for ${the(o)} to accept it.`, stage: 1, state: 'active', alerts: false },
  accepted: { headline: 'Being prepared', detail: (o) => `${The(o)} is making your order.`, stage: 2, state: 'active', alerts: true },
  ready: { headline: 'Ready to collect', detail: (o) => `Order ${o.number} is ready at ${the(o)}.`, stage: 3, state: 'active', alerts: true },
  packed: { headline: 'Ready, waiting for the driver', detail: (o) => `Order ${o.number} is packed at ${the(o)}.`, stage: 3, state: 'active', alerts: false },
  out: { headline: 'On its way to you', detail: (o) => (o.driver ? `${o.driver} is bringing your order.` : 'Your driver is on the way.'), stage: 4, state: 'active', alerts: true },
  delivered: { headline: 'Delivered. Enjoy!', detail: (o) => `Thank you for ordering from ${the(o)}.`, stage: 5, state: 'done', alerts: true },
  served: { headline: 'Collected. Enjoy!', detail: (o) => `Thank you for ordering from ${the(o)}.`, stage: 4, state: 'done', alerts: false },
  // Not finished: the restaurant may send a driver again.
  failed: { headline: 'The driver could not deliver', detail: (o) => `Please call ${the(o)} about order ${o.number}.`, stage: 4, state: 'problem', alerts: true },
  rejected: { headline: 'The restaurant could not take this order', detail: why, stage: null, state: 'stopped', alerts: true },
  cancelled: { headline: 'Order cancelled', detail: why, stage: null, state: 'stopped', alerts: true },
};

const finished = (key) => STAGES[key].state === 'done' || STAGES[key].state === 'stopped';

/** Where an order is, from its dinein_orders row, exactly as the app works it out. */
function keyOf(o) {
  if (o.status === 'awaiting_payment') return 'paying';
  if (o.status === 'rejected' || o.status === 'cancelled') return o.status;
  const delivery = o.fulfilment === 'delivery';
  if (delivery && ['delivered', 'out', 'failed'].includes(o.delivery_state)) return o.delivery_state;
  switch (o.status) {
    case 'accepted': return 'accepted';
    case 'ready': return delivery ? 'packed' : 'ready';
    // A till may ring a delivery up, and so mark it served, before the driver
    // has left with it (delivery.js).
    case 'served': return delivery ? 'packed' : 'served';
    default: return 'placed';
  }
}

const tidy = (v, max) => Array.from(String(v == null ? '' : v).replace(/[\u0000-\u001f\u007f]+/g, ' ').trim()).slice(0, max).join('');

/** What a device is told: `o` is the order's row with its restaurant's name. */
function messageOf(o, key, { stage = STAGES[key].stage, quiet = false } = {}) {
  const s = STAGES[key];
  const delivery = o.fulfilment === 'delivery';
  const about = {
    number: o.id,
    venue: tidy(DROP_NAMES.get(o.venue_slug) || o.venue_name, 120),
    note: tidy(o.status_note, 300),
    // The first name only: who is at the door, not who they are (dinein.js).
    driver: tidy(String(o.driver_name || '').trim().split(/\s+/)[0], 40),
  };
  return {
    order: o.public_id,
    number: o.id,
    restaurant: about.venue,
    delivery,
    key,
    headline: s.headline,
    detail: s.detail(about),
    stage: stage == null ? 0 : stage,
    stages: delivery ? 5 : 4,
    state: s.state,
    alert: s.alerts && !quiet,
    finished: finished(key),
  };
}

// ------------------------------------------------------------- the table

/** The schema has not been applied yet (this table, or delivery's columns). */
const isMissing = (e) => !!e && (e.code === 'ER_NO_SUCH_TABLE' || e.code === 'ER_BAD_FIELD_ERROR');

/** A device's rows are found by this. Apple's addresses are hex, in either case. */
const hashOf = (token) => crypto.createHash('sha256').update(APNS_TOKEN.test(token) ? token.toLowerCase() : token).digest('hex');

// ------------------------------------------------------------- the routes

/** The caller's connection: its address, or for IPv6 the /64 a home or phone is given. */
function connectionOf(req) {
  const ip = String(req.ip || '').replace(/^::ffff:(?=\d+\.)/i, '');
  if (!ip.includes(':')) return ip;
  const [head, tail] = ip.split('::').map((part) => part.split(':').filter(Boolean));
  if (tail) while (head.length + tail.length < 8) head.push('0');
  return head.concat(tail || []).slice(0, 4).join(':');
}

/** At most `limit` calls per connection in each window, and at most `cap` connections remembered. */
function callLimit(limit = MAX_CALLS, windowMs = CALLS_WINDOW_MS, cap = MAX_CONNECTIONS) {
  const seen = new Map(); // oldest window first
  const allow = (who, now = Date.now()) => {
    let c = seen.get(who);
    if (!c || c.until <= now) {
      seen.delete(who);
      for (const [k, v] of seen) {
        if (v.until > now && seen.size < cap) break;
        seen.delete(k);
      }
      c = { n: 0, until: now + windowMs };
      seen.set(who, c);
    }
    c.n++;
    return c.n <= limit;
  };
  allow.size = () => seen.size;
  return allow;
}

/**
 * @param {object} o
 * @param {import('mysql2/promise').Pool} o.pool
 * @param {object} [o.sender] drop_push_send.js createSender()
 */
function dropPushRoutes({ pool, sender = createSender(), allow = callLimit(), warn = quietly() }) {
  const router = express.Router();
  const parse = express.json({ limit: MAX_BODY });

  const NOT_ON = 'Order updates are not available just now.';
  const bad = (res, error) => res.status(400).json({ error });
  const NO_DEVICE = 'We could not recognise this device.';

  function limited(req, res, next) {
    if (allow(connectionOf(req))) return next();
    return res.status(429).json({ error: 'Too many requests from this connection. Please try again in a few minutes.' });
  }

  // server.js has usually read the body already, with a far larger limit than
  // these few fields need, so the size is looked at here as well.
  function body(req, res, next) {
    const size = Math.max(Number(req.headers['content-length']) || 0, req.rawBody ? req.rawBody.length : 0);
    if (size > MAX_BODY) return bad(res, 'That request is too long.');
    return parse(req, res, (e) => {
      if (e) return bad(res, 'That request could not be read.');
      if (!req.body || typeof req.body !== 'object') req.body = {};
      return next();
    });
  }

  /**
   * An error stays here. The server's own error handler prints the whole error,
   * and a database error carries the statement with the device's address in it.
   */
  const route = (path, handler) => router.post(`/api/public/drop/push/${path}`, limited, body, async (req, res) => {
    try {
      await handler(req, res);
    } catch (e) {
      if (isMissing(e)) {
        res.status(503).json({ error: NOT_ON });
      } else {
        warn(`${path}: ${e.code || e.name}`);
        res.status(500).json({ error: 'Something went wrong. Please try again.' });
      }
    }
  });

  /** Follow an order on this device. Where it is now counts as told: the person is looking at it. */
  route('watch', async (req, res) => {
    const { kind } = req.body;
    const token = String(req.body.token || '');
    const pid = String(req.body.order || '');
    if (!((kind === 'apns' && APNS_TOKEN.test(token)) || (kind === 'fcm' && FCM_TOKEN.test(token)))) return bad(res, NO_DEVICE);
    if (!ORDER_ID.test(pid)) return bad(res, 'No such order.');
    if (!sender.ready(kind)) return res.status(503).json({ error: NOT_ON });
    const [[o]] = await pool.query('SELECT id, status, fulfilment, delivery_state FROM dinein_orders WHERE public_id = ?', [pid]);
    if (!o) return res.status(404).json({ error: 'No such order.' });
    const key = keyOf(o);
    const hash = hashOf(token);
    const [[had]] = await pool.query('SELECT id, finished_at FROM drop_push_watch WHERE dinein_order_id = ? AND token_hash = ?', [o.id, hash]);
    // Finished: nothing to follow. A row that is there already is left for the
    // sweep, which may still have the last stage to tell it.
    if (finished(key)) return res.json({ ok: true, key, finished: true });
    if (had && !had.finished_at) return res.json({ ok: true, key, finished: false });
    if (!had) {
      const [[mine]] = await pool.query('SELECT COUNT(*) AS n FROM drop_push_watch WHERE token_hash = ? AND finished_at IS NULL', [hash]);
      if (Number(mine.n) >= MAX_ORDERS_PER_DEVICE) {
        return res.status(429).json({ error: 'This device is already following 20 orders. Try again when one has finished.' });
      }
      const [[on]] = await pool.query('SELECT COUNT(*) AS n FROM drop_push_watch WHERE dinein_order_id = ?', [o.id]);
      if (Number(on.n) >= MAX_DEVICES_PER_ORDER) {
        return res.status(429).json({ error: 'This order is already being followed on 6 devices.' });
      }
    }
    // The app may ask twice at once: the second changes nothing.
    await pool.execute(
      'INSERT INTO drop_push_watch (dinein_order_id, kind, token, token_hash, last_key, last_stage, created_at)'
        + ' VALUES (?, ?, ?, ?, ?, ?, UTC_TIMESTAMP())'
        + ' ON DUPLICATE KEY UPDATE last_key = IF(finished_at IS NULL, last_key, VALUES(last_key)),'
        + ' last_stage = IF(finished_at IS NULL, last_stage, VALUES(last_stage)),'
        + ' next_try_at = IF(finished_at IS NULL, next_try_at, NULL), finished_at = NULL',
      [o.id, kind, token, hash, key, STAGES[key].stage || 0]
    );
    res.json({ ok: true, key, finished: false });
  });

  /**
   * The address of this order's Live Activity, or null: the person closed it.
   *
   * A new one is also told where the order is now, without a sound: many
   * restaurants accept by themselves within a second or two, which is often
   * before Apple has given the card its address, and it would go on saying
   * "Sent to the restaurant" until the food was ready.
   */
  route('live', async (req, res) => {
    const token = String(req.body.token || '');
    const pid = String(req.body.order || '');
    const given = req.body.live_token;
    const live = given == null ? null : String(given).toLowerCase();
    if (!APNS_TOKEN.test(token) || (live !== null && !LIVE_TOKEN.test(live))) return bad(res, NO_DEVICE);
    if (!ORDER_ID.test(pid)) return bad(res, 'No such order.');
    const [[w]] = await pool.query(
      'SELECT w.id, w.live_token FROM drop_push_watch w JOIN dinein_orders o ON o.id = w.dinein_order_id'
        + ' WHERE o.public_id = ? AND w.token_hash = ?', [pid, hashOf(token)]
    );
    if (!w) return res.status(404).json({ error: 'That order is not being followed on this device.' });
    if (live === null) {
      await pool.execute('UPDATE drop_push_watch SET live_token = NULL WHERE id = ?', [w.id]);
    } else if (live !== w.live_token) {
      // With something still to be told, that will do: it goes to the new card.
      await pool.execute(
        'UPDATE drop_push_watch SET live_token = ?, quiet = IF(next_try_at IS NULL, 1, quiet),'
          + ' tries = IF(next_try_at IS NULL, 0, tries), next_try_at = COALESCE(next_try_at, UTC_TIMESTAMP()), finished_at = NULL WHERE id = ?',
        [live, w.id]
      );
    }
    res.json({ ok: true });
  });

  /** The person turned order notifications off: everything kept for this device goes, now. */
  route('off', async (req, res) => {
    const token = String(req.body.token || '');
    if (!APNS_TOKEN.test(token) && !FCM_TOKEN.test(token)) return bad(res, NO_DEVICE);
    const pid = req.body.order == null ? null : String(req.body.order);
    if (pid !== null && !ORDER_ID.test(pid)) return bad(res, 'No such order.');
    if (pid === null) {
      await pool.execute('DELETE FROM drop_push_watch WHERE token_hash = ?', [hashOf(token)]);
    } else {
      // Looked up first, not joined: a DELETE that joins would lock the order.
      const [[o]] = await pool.query('SELECT id FROM dinein_orders WHERE public_id = ?', [pid]);
      if (o) await pool.execute('DELETE FROM drop_push_watch WHERE dinein_order_id = ? AND token_hash = ?', [o.id, hashOf(token)]);
    }
    res.json({ ok: true });
  });

  return router;
}

// ------------------------------------------------------------- the sweep

/** Run `work` over `list`, `n` at a time. */
async function inTurn(list, n, work) {
  const queue = list.values();
  await Promise.all(Array.from({ length: Math.min(n, list.length) }, async () => {
    for (const item of queue) await work(item);
  }));
}

/**
 * One look at every followed order, telling the devices what has changed.
 * `sweep()` never throws and never runs twice at once here; two processes may
 * run their own (see ONCE above).
 */
function createSweep({ pool, sender = createSender(), warn = quietly() }) {
  let running = null;
  let cleaned = 0;

  /** The privacy page's promise: a day after the order finished, and within 3 days whatever happens. */
  async function clean() {
    await pool.execute('DELETE FROM drop_push_watch WHERE finished_at < UTC_TIMESTAMP() - INTERVAL 24 HOUR');
    // An hour early, because this runs only every ten minutes.
    await pool.execute('DELETE FROM drop_push_watch WHERE created_at < UTC_TIMESTAMP() - INTERVAL 71 HOUR');
  }

  /** The rows that have something to be told. No addresses and no names are read for the rest. */
  async function find() {
    const found = [];
    for (let after = 0; ;) {
      const [rows] = await pool.query(
        'SELECT w.id, w.kind, w.last_key, (w.next_try_at <= UTC_TIMESTAMP()) AS due, o.id AS o_id, o.status, o.fulfilment, o.delivery_state'
          + ' FROM drop_push_watch w LEFT JOIN dinein_orders o ON o.id = w.dinein_order_id'
          + ' WHERE w.finished_at IS NULL AND w.id > ? ORDER BY w.id LIMIT ?', [after, PAGE]
      );
      for (const r of rows) {
        if (r.o_id == null || keyOf(r) !== r.last_key || Number(r.due)) found.push({ id: r.id, kind: r.kind, orphan: r.o_id == null });
      }
      if (rows.length < PAGE) return found;
      after = rows[rows.length - 1].id;
    }
  }

  /** Send it the best way there is. 'ok', 'gone' (the device itself), 'later' or 'refused'. */
  async function deliver(roads, w, m, lastTry) {
    if (w.kind === 'fcm') return roads.data(w.token, m);
    if (w.live_token) {
      const r = await roads.activity(w.live_token, m);
      // A card ends without a sound: refused or delivered is said out loud too.
      if (r === 'ok' && !(m.alert && m.finished)) return 'ok';
      if (r === 'gone') await pool.execute('UPDATE drop_push_watch SET live_token = NULL WHERE id = ? AND live_token = ?', [w.id, w.live_token]);
      if (r === 'later' && !lastTry) return 'later';
      // Otherwise the card cannot be reached, and the ordinary notification says it.
    }
    return m.alert ? roads.alert(w.token, m) : 'ok';
  }

  async function tell(roads, id) {
    const [[w]] = await pool.query(
      'SELECT w.id AS watch_id, w.kind, w.token, w.token_hash, w.live_token, w.last_key, w.last_stage, w.tries, w.quiet,'
        + ' (w.next_try_at <= UTC_TIMESTAMP()) AS due,'
        + ' o.id, o.public_id, o.status, o.status_note, o.fulfilment, o.delivery_state, o.driver_name,'
        + ' v.slug AS venue_slug, COALESCE(NULLIF(TRIM(v.display_name), ""), ofc.name) AS venue_name'
        + ' FROM drop_push_watch w JOIN dinein_orders o ON o.id = w.dinein_order_id'
        + ' LEFT JOIN dinein_venue v ON v.office_id = o.office_id LEFT JOIN offices ofc ON ofc.id = o.office_id'
        + ' WHERE w.id = ? AND w.finished_at IS NULL', [id]
    );
    if (!w) return;
    const key = keyOf(w);
    const s = STAGES[key];
    let { tries, last_stage: stage, quiet } = w;
    if (key !== w.last_key) {
      // Back a step without having gone wrong: a delivery that failed waits for
      // its next driver. Shown, but "Being prepared" is not news a second time.
      quiet = s.state === 'active' && s.stage < stage ? 1 : 0;
      if (s.stage != null) stage = s.stage;
      const [mine] = await pool.execute(
        'UPDATE drop_push_watch SET last_key = ?, last_stage = ?, quiet = ?, tries = 1, next_try_at = UTC_TIMESTAMP() + INTERVAL ? SECOND'
          + ' WHERE id = ? AND last_key = ? AND finished_at IS NULL',
        [key, stage, quiet, CLAIM_SECONDS, w.watch_id, w.last_key]
      );
      if (!mine.affectedRows) return;
      tries = 1;
    } else {
      if (!Number(w.due)) return;
      const [mine] = await pool.execute(
        'UPDATE drop_push_watch SET tries = tries + 1, next_try_at = UTC_TIMESTAMP() + INTERVAL ? SECOND'
          + ' WHERE id = ? AND last_key = ? AND tries = ? AND next_try_at <= UTC_TIMESTAMP()',
        [CLAIM_SECONDS, w.watch_id, key, tries]
      );
      if (!mine.affectedRows) return;
      tries++;
    }

    const lastTry = tries >= MAX_TRIES;
    // Tried this often already and never answered for (the server died each
    // time): let it go rather than say it for ever.
    const r = tries > MAX_TRIES ? 'refused' : await deliver(
      roads, { id: w.watch_id, kind: w.kind, token: w.token, live_token: w.live_token }, messageOf(w, key, { stage, quiet: !!quiet }), lastTry
    );
    if (r === 'gone') {
      await pool.execute('DELETE FROM drop_push_watch WHERE token_hash = ?', [w.token_hash]);
    } else if (r === 'later' && !lastTry) {
      await pool.execute(
        'UPDATE drop_push_watch SET next_try_at = UTC_TIMESTAMP() + INTERVAL ? SECOND WHERE id = ? AND last_key = ? AND tries = ?',
        [GAPS[tries - 1], w.watch_id, key, tries]
      );
    } else {
      // Told, or given up. A card that got its address while this was on its way
      // has not been told: once more, to it, without a sound.
      await pool.execute(
        'UPDATE drop_push_watch SET quiet = 1, tries = 0,'
          + ' next_try_at = IF(live_token IS NULL OR live_token <=> ?, NULL, UTC_TIMESTAMP()),'
          + ' finished_at = IF(? AND (live_token IS NULL OR live_token <=> ?), UTC_TIMESTAMP(), NULL)'
          + ' WHERE id = ? AND last_key = ? AND tries = ?',
        [w.live_token, finished(key) ? 1 : 0, w.live_token, w.watch_id, key, tries]
      );
    }
  }

  async function run() {
    let roads = null;
    try {
      if (Date.now() - cleaned >= CLEAN_EVERY_MS) {
        await clean();
        cleaned = Date.now();
      }
      const found = await find();
      if (!found.length) return {};
      const ready = { apns: sender.ready('apns'), fcm: sender.ready('fcm') };
      roads = sender.open();
      await inTurn(found, AT_ONCE, async ({ id, kind, orphan }) => {
        try {
          // The order itself has been deleted.
          if (orphan) await pool.execute('DELETE FROM drop_push_watch WHERE id = ?', [id]);
          else if (!ready[kind]) warn(`no ${kind} keys: those devices are not told`);
          else if (!roads.shut(kind)) await tell(roads, id);
        } catch (e) {
          warn(`one device: ${e.code || e.name}`);
        }
      });
      return {};
    } catch (e) {
      if (isMissing(e)) return { missing: true };
      warn(`sweep: ${e.code || e.name}`);
      return {};
    } finally {
      if (roads) roads.close();
    }
  }

  return {
    clean,
    sweep() {
      if (!running) running = run().finally(() => { running = null; });
      return running;
    },
  };
}

const started = new WeakSet();

/** Start looking, once per pool however often it is asked. Never keeps the process alive. */
function startDropPush({ pool, sender, every = EVERY_MS }) {
  if (started.has(pool)) return null;
  started.add(pool);
  const { sweep } = createSweep({ pool, sender });
  let restUntil = 0;
  let said = false;
  const timer = setInterval(async () => {
    if (Date.now() < restUntil) return;
    const { missing } = await sweep();
    if (!missing) return;
    restUntil = Date.now() + NO_TABLE_REST_MS;
    if (!said) console.warn('[drop push] waiting for schema_drop_push.sql: no order notifications until then');
    said = true;
  }, every);
  timer.unref?.();
  return { stop: () => { clearInterval(timer); started.delete(pool); } };
}

/**
 * Staging is filled with a copy of live: real customers' devices, their open
 * orders, and live's own Apple and Google keys (tool/provision-staging.sh copies
 * its .env). It would tell those phones whatever then happens to the copy. So on
 * a staging database (…_staging, as tool/scrub-staging.sql has it) there are no
 * keys: the routes answer 503, old rows still go, and nobody is told anything.
 * DROP_PUSH_ON_STAGING=1 in its .env turns it on, to try a phone of our own.
 */
const isCopy = (env = process.env) => /_staging$/i.test(String(env.DB_NAME || '').trim()) && env.DROP_PUSH_ON_STAGING !== '1';

/** What drop_accounts.js mounts: the routes, and the sweep started beside them. */
function dropPush({ pool, sweep = true }) {
  const copy = isCopy();
  if (copy) console.warn('[drop push] a staging copy: it sends nothing');
  const sender = createSender(copy ? { env: {}, warn: () => {} } : {});
  const router = dropPushRoutes({ pool, sender });
  if (sweep) startDropPush({ pool, sender });
  return router;
}

module.exports = {
  dropPush, isCopy, dropPushRoutes, startDropPush, createSweep, keyOf, messageOf, callLimit, connectionOf, STAGES, DROP_NAMES, GAPS, MAX_TRIES,
};
