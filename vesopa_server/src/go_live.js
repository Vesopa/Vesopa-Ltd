/**
 * Live notifications (owner, 2026-12-24): while a TV is cast to, a notification
 * on the phone that did it, with the orders and three buttons; on iPhone and
 * iPad a live box ("proper and big") for the order that moved last, and one for
 * the TV.
 *
 * The phone is asleep, or Vesopa Go is closed, when these are looked at. So this
 * server keeps them right, and their buttons come straight back here:
 *
 *   POST /api/push/live           <- { token, platform, start?: { orders?, cast? }, boxes?: { orders?, cast? } }
 *   POST /api/push/live/activity  <- { token, kind: 'orders'|'cast', update: hex | null, was?: hex }
 *   POST /live/act                <- { t }   a button: signed, one venue, one action
 *   POST /till/play/cast/token    (play_alexa.js) a TV cast to by a named phone
 *
 * Everything goes through Firebase (loyalty_push.js, the "vesopa" project):
 *   Android  a data message, { kind: 'live.cast', ... }, which Go draws itself
 *            (packages/go_notice);
 *   iPhone   Apple's Live Activities: FCM HTTP v1 with apns.live_activity_token
 *            (firebase.google.com/docs/cloud-messaging/customize-messages/live-activity).
 *
 * THE TV. Its token carries the cast's id, kept when it renews itself; the page
 * names it over /ws, so this knows the TV is on. Gone for 90 seconds is over.
 *
 * THE ORDERS are the kitchen's tickets (kitchen.js), whoever sent them. Ready is
 * the kitchen's own tick (bumpTicket), so its screens change as if touched. The
 * kitchen has no "started" and no "served": those two are kept here, for the box
 * only. An order is live until it is served, paid once it was ready, or has left
 * the board; one nobody ever ticks (a kitchen that works from paper) is let go.
 *
 * WHO GETS WHAT (go_notices.js, 2026-12-25): the orders are for a device that runs
 * as a kitchen screen, the TV's box for the one that put it there, and each has its
 * switch. A device that stops being one of them has its box taken away at once.
 *
 * ONE BOX (2026-12-25: three of them for one order). A box can be changed or ended
 * only with its own token, and an iPhone whose Go was swiped away never sends that.
 * So no second box is started while one without a token may still stand; Go is asked
 * for the token, and meanwhile a new order is an ordinary notification, as it is on
 * Android and on an iPhone with no boxes:
 *   { kind: 'kitchen', id }      a new order, or one that is ready
 *   { kind: 'live.tokens' }      silent: Go reports the boxes that stand there
 *
 * Nothing here may hold up or break what caused it: every call from another
 * module returns at once, and a missing table or Firebase is no box, no error.
 */
'use strict';

const crypto = require('crypto');
const express = require('express');
const push = require('./loyalty_push');
const bo = require('./bo_push');
const notices = require('./go_notices');
const { limiter } = require('./public_limits');

const MIN = 60 * 1000;
const HOUR = 60 * MIN;
const ROLES = ['kitchen', 'customer', 'nowplaying'];
/** What may be pressed, and for how long: a TV's buttons a day's work, an order's its own life. */
const ACTS = { tv: [...ROLES, 'stop'], order: ['start', 'ready', 'served'] };
const LIFE = { tv: 12 * HOUR, order: 2 * HOUR };
/** No phone is told of one TV for longer than this. */
const LONGEST = 12 * HOUR;
/** A Live Activity is out of date after 30 minutes: said again before then. */
const STALE = 30 * MIN;
const FRESH = 25 * MIN;
/** Apple ends a Live Activity after eight hours: a new one takes over before. */
const RENEW = 7.5 * HOUR;
/** And leaves an ended one on the Lock Screen for up to four more: no box is older. */
const ENDS = 8 * HOUR;
const STANDS = 12 * HOUR;
/** A box whose token has not come: when Go is asked for it, and from when new orders are told in the ordinary way. */
const NUDGES = [1 * MIN, 5 * MIN, 15 * MIN];
const STUCK = 2 * MIN;
/** A box swiped away stays away until there have been no orders for this long. */
const QUIET = 10 * MIN;
/** The box goes this long after the last order. */
const LINGER = 4 * MIN;
/** An order nobody has touched: on a screen, and in a kitchen that prints. */
const LEFT_ON_SCREEN = 4 * HOUR;
const LEFT_ON_PAPER = 1 * HOUR;

// ---- A button's signature ---------------------------------------------------------

const sigOf = (secret, body) => crypto.createHmac('sha256', `live:${secret}`).update(body).digest('base64url');

/** `by`: which phone it was given to, so that one is not rung for its own press. */
function signAct(secret, { office, kind, id, act, by }, at = Date.now()) {
  const body = Buffer.from(JSON.stringify({
    o: office, k: kind, i: String(id), a: act, ...(by ? { d: by } : {}), e: Math.floor((at + LIFE[kind]) / 1000),
  })).toString('base64url');
  return `${body}.${sigOf(secret, body)}`;
}

/** What `t` allows, or null: changed, another server's, run out, or not one of ours. */
function readAct(secret, t, at = Date.now()) {
  if (typeof t !== 'string' || t.length > 1024) return null;
  const parts = t.split('.');
  if (parts.length !== 2 || !parts[0] || !parts[1]) return null;
  const got = Buffer.from(parts[1]);
  const want = Buffer.from(sigOf(secret, parts[0]));
  if (got.length !== want.length || !crypto.timingSafeEqual(got, want)) return null;
  let c;
  try { c = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8')); } catch { return null; }
  if (!c || !c.o || !c.i || !Array.isArray(ACTS[c.k]) || !ACTS[c.k].includes(c.a) || !(c.e > at / 1000)) return null;
  return c;
}

// ---- The messages, exactly as Firebase wants them ---------------------------------

/** Android: strings only, and no `notification`, or Android would draw its own. */
function castMessage(token, { id, on, tv, role, since, ready, making, act }, { high = false } = {}) {
  return {
    token,
    data: {
      kind: 'live.cast', id, on: on ? '1' : '0', tv, role, since: String(since),
      ready: String(ready), making: String(making), act: JSON.stringify(act),
    },
    // Only the newest is kept for a phone that is off. High wakes a sleeping
    // phone, and Google asks that it is kept for what somebody should see now.
    android: { priority: high ? 'HIGH' : 'NORMAL', ttl: '43200s', collapse_key: `live.cast.${id}` },
  };
}

/** iPhone: `live` is the push-to-start token for a start, else the running box's own. */
function activityMessage(token, live, { event, state, type, attributes, alert, loud = false, at, stale, dismiss }) {
  const aps = {
    timestamp: Math.floor(at / 1000),
    event,
    'content-state': state,
    // input-push-token: from iOS 18, a box started by a push gives a token for its
    // updates only when asked to. Before that it always did.
    ...(event === 'start' ? { 'input-push-token': 1, 'attributes-type': type, attributes } : {}),
    ...(event === 'end' ? { 'dismissal-date': Math.floor(dismiss / 1000) } : { 'stale-date': Math.floor(stale / 1000) }),
    ...(alert ? { alert } : {}),
  };
  return { token, apns: { live_activity_token: live, headers: { 'apns-priority': loud ? '10' : '5' }, payload: { aps } } };
}

/** An order as an ordinary notification, where there is no box to say it in. */
function kitchenMessage(token, { id, title, body }) {
  return {
    token,
    notification: { title, body },
    data: { kind: 'kitchen', id: String(id) },
    // One for each order: Ready takes the place of New order.
    android: { priority: 'HIGH', notification: { channel_id: 'vesopa_kitchen', color: '#536D08', tag: `kitchen-${id}` } },
    apns: { payload: { aps: { sound: 'default' } } },
  };
}

/** Wakes Go on an iPhone, unseen, to say which boxes stand there. */
const tokensMessage = (token) => ({
  token,
  data: { kind: 'live.tokens' },
  apns: { headers: { 'apns-push-type': 'background', 'apns-priority': '5' }, payload: { aps: { 'content-available': 1 } } },
});

// ---- The words this server writes ---------------------------------------------------

const SAY = {
  en: { table: 'Table', takeaway: 'Takeaway', counter: 'Counter', order: 'Order', stages: ['New order', 'Being made', 'Ready to go out', 'Paid'], roles: { kitchen: 'Kitchen Display', customer: 'Customer Display', nowplaying: 'Music' }, on: 'On' },
  cy: { table: 'Bwrdd', takeaway: 'Tecawê', counter: 'Cownter', order: 'Archeb', stages: ['Archeb newydd', 'Yn cael ei pharatoi', 'Yn barod i fynd allan', 'Wedi\'i thalu'], roles: { kitchen: 'Sgrin y Gegin', customer: 'Sgrin Cwsmer', nowplaying: 'Cerddoriaeth' }, on: 'Ar' },
};
// eslint-disable-next-line no-control-regex
const clean = (s, max) => String(s ?? '').replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max);
const ms = (d) => { const n = d ? new Date(d).getTime() : 0; return Number.isFinite(n) ? n : 0; };

/** "Table 7", "Takeaway · Rhys", "Counter": where an order goes, and whose it is. */
function placeOf(t, say) {
  if (t.tableNumber != null && String(t.tableNumber) !== '') return `${say.table} ${t.tableNumber}`;
  const room = clean(t.roomName, 40);
  const at = t.kind === 'takeaway' || /^take\s?-?away$/i.test(room) ? say.takeaway : room;
  // The kiosk writes "For Rhys"; Go, whose tickets have no number, the bill's
  // name. A till's note is about the food, and is not somebody's name.
  const note = clean(t.note, 40);
  const who = /^For /.test(note) ? note.slice(4) : t.ticketNo ? '' : note;
  return [at, who].filter(Boolean).join(' · ') || say.counter;
}

const isReady = (t) => (t.stations || []).length > 0 && t.stations.every((s) => s.status === 'done');
const readyAt = (t) => (isReady(t) ? Math.max(0, ...t.stations.map((s) => ms(s.doneAt))) : 0);
/** Nothing of it is on a screen: nobody in the kitchen will ever tick it. */
const onPaper = (t, modes) => (t.stations || []).every((s) => (modes[s.station] || 'printer') === 'printer');

// ---- The service ----------------------------------------------------------------------

/**
 * `tv`: play_alexa.js, for the board every screen shares and the TVs connected:
 * board(office), venueName(office), money(office), castToken(...), toTv(id, message),
 * tvOn(id).
 */
function createGoLive({
  pool, secret, tv, broadcast = null, kitchen = require('./kitchen'),
  send = push.sendFcmMessage, firebase = () => push.fcmReady('go'),
  languageOf = require('./venue_language').languageOf,
  now = Date.now, log = console,
  everyMs = 3000, settleMs = 150, goneMs = 90 * 1000, paidMs = 20 * 1000,
}) {
  let ready = null;
  function ensure() {
    ready ||= (async () => {
      await bo.ensureTables(pool);
      await pool.query(`CREATE TABLE IF NOT EXISTS bo_push_live (
        token_hash   CHAR(64)     NOT NULL PRIMARY KEY,
        office       VARCHAR(190) NOT NULL,
        platform     VARCHAR(16)  NOT NULL,
        token        TEXT         NOT NULL,
        start_orders VARCHAR(512) NULL,
        start_cast   VARCHAR(512) NULL,
        updated_at   TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        KEY by_office (office)
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
      await pool.query(`CREATE TABLE IF NOT EXISTS bo_push_live_boxes (
        token_hash   CHAR(64)     NOT NULL,
        kind         VARCHAR(8)   NOT NULL,
        office       VARCHAR(190) NOT NULL,
        ref          VARCHAR(32)  NOT NULL DEFAULT '',
        state        VARCHAR(10)  NOT NULL,
        update_token VARCHAR(512) NULL,
        started_ms   BIGINT       NOT NULL,
        until_ms     BIGINT       NULL,
        PRIMARY KEY (token_hash, kind),
        KEY by_office (office)
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
      await pool.query(`CREATE TABLE IF NOT EXISTS bo_live_casts (
        id       VARCHAR(32)  NOT NULL PRIMARY KEY,
        office   VARCHAR(190) NOT NULL,
        role     VARCHAR(16)  NOT NULL,
        till     VARCHAR(64)  NULL,
        tv       VARCHAR(80)  NOT NULL,
        token    TEXT         NULL,
        platform VARCHAR(16)  NULL,
        since    BIGINT       NOT NULL,
        over_ms  BIGINT       NULL,
        stopped  TINYINT(1)   NOT NULL DEFAULT 0,
        KEY by_since (since)
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
      await pool.query(`CREATE TABLE IF NOT EXISTS bo_live_orders (
        ticket_id  CHAR(36)     NOT NULL PRIMARY KEY,
        office     VARCHAR(190) NOT NULL,
        started_ms BIGINT       NULL,
        ended_for  BIGINT       NULL,
        paid_minor INT          NULL,
        made_ms    BIGINT       NOT NULL,
        KEY by_made (made_ms)
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
    })().catch((e) => { ready = null; throw e; });
    return ready;
  }
  /** A read or a write that must never be anybody's problem. */
  let told = 0;
  async function quiet(sql, args = []) {
    try {
      await ensure();
      const [rows] = await pool.query(sql, args);
      return rows || [];
    } catch (e) {
      if (now() - told > MIN) { told = now(); log.warn && log.warn('[live]', e.message); }
      return [];
    }
  }

  // ---- When to look -------------------------------------------------------------------
  // One look for each venue at a time, at most one every three seconds, however
  // much happens: a busy minute in the kitchen is one message, with the last of it.

  const venues = new Map();
  const venueOf = (office) => {
    if (!venues.has(office)) venues.set(office, { timer: null, running: false, again: false, last: 0, known: null, rang: new Map(), shown: null, flash: null, final: null, by: new Map(), say: null });
    return venues.get(office);
  };
  function touched(office) {
    if (!office || !firebase()) return;
    const v = venueOf(office);
    if (v.running) { v.again = true; return; }
    if (v.timer) return;
    v.timer = setTimeout(async () => {
      v.timer = null;
      v.running = true;
      v.last = now();
      try { await look(office, v); } catch (e) { log.warn && log.warn('[live] look', e.message); }
      v.running = false;
      if (v.again) { v.again = false; touched(office); }
    }, Math.max(settleMs, v.last + everyMs - now()));
    if (v.timer.unref) v.timer.unref();
  }

  async function look(office, v) {
    const mine = [...casts.values()].filter((c) => c.office === office && (c.on || c.over));
    const phones = await phonesOf(office);
    const kitchens = phones.filter((p) => p.kitchen && (p.box || p.said));
    await Promise.all(phones.filter((p) => p.box && !p.kitchen).map((p) => takeAway(p, v)));
    if (!kitchens.length) v.known = false; // whoever is next is not told of what came meanwhile
    if (!mine.length && !kitchens.length) return;
    if (!v.say || now() - v.say.at > MIN) v.say = { at: now(), words: SAY[await languageOf(pool, office)] || SAY.en };
    const say = v.say.words;
    const orders = await ordersOf(office, say);
    const count = { ready: orders.filter((o) => o.live && o.stage === 2).length, making: orders.filter((o) => o.live && o.stage < 2).length };
    await Promise.all([
      ...mine.filter((c) => c.platform !== 'ios').map((c) => tellAndroid(c, phones, count)),
      tellIphoneTvs(mine.filter((c) => c.platform === 'ios'), phones, count, say),
      kitchens.length ? tellOrders(office, v, kitchens, orders, say) : null,
    ]);
  }

  // ---- The orders --------------------------------------------------------------------------

  async function ordersOf(office, say) {
    // A void goes to the kitchen on paper: it is nothing to make or carry.
    const tickets = (await tv.board(office)).filter((t) => t.kind !== 'void');
    if (!tickets.length) return [];
    const at = now();
    const [marks, modes] = await Promise.all([
      quiet(`SELECT * FROM bo_live_orders WHERE office = ? AND ticket_id IN (${tickets.map(() => '?').join(', ')})`, [office, ...tickets.map((t) => t.id)]),
      Promise.resolve(kitchen.readModes(pool, office)).catch(() => ({})),
    ]);
    const by = new Map(marks.map((m) => [m.ticket_id, m]));
    return tickets.map((t) => orderOf(t, by.get(t.id), modes, say, at));
  }

  function orderOf(t, mark, modes, say, at) {
    const done = readyAt(t);
    const placed = ms(t.placedAt) || at;
    const began = Number(mark && mark.started_ms) || Math.max(0, ...(t.lines || []).map((l) => ms(l.madeAt)), ...(t.stations || []).map((s) => (s.status === 'done' ? ms(s.doneAt) : 0)));
    const stage = isReady(t) ? 2 : began ? 1 : 0;
    // `ended_for` is the time it was ready when it was served or paid, so one
    // called back to the kitchen and made again is live again.
    const ended = mark && mark.ended_for != null && Number(mark.ended_for) === done;
    const left = stage < 2 && at - placed > (onPaper(t, modes) ? LEFT_ON_PAPER : LEFT_ON_SCREEN);
    return {
      id: t.id,
      stage,
      number: clean(t.ticketNo, 12),
      place: placeOf(t, say).slice(0, 60),
      items: Math.max(1, Math.round((t.lines || []).filter((l) => !l.isModifier).reduce((n, l) => n + (Number(l.quantity) || 1), 0))),
      since: Math.floor(placed / 1000),
      changed: Math.max(placed, began, done),
      live: !ended && !left,
    };
  }

  const markOrder = (id, office, column, value) => quiet(
    `INSERT INTO bo_live_orders (ticket_id, office, ${column}, made_ms) VALUES (?, ?, ?, ?) ON DUPLICATE KEY UPDATE ${column} = VALUES(${column})`,
    [id, office, value, now()]);
  const ticketOf = async (office, id) => {
    const rows = await quiet('SELECT id FROM epos_kitchen_tickets WHERE id = ? AND office = ?', [id, office]);
    return rows.length ? (await kitchen.loadTickets(pool, [id]))[0] || null : null;
  };

  /**
   * A sale was taken (POST /till/orders). When it is the bill of an order that is
   * ready, that order is finished, and the box says Paid for a moment. One paid
   * for before it was made goes on as it is: the food is still to come.
   */
  async function paid(order) {
    try {
      const office = order && order.email;
      if (!office || !order.id || !firebase()) return;
      const v = venueOf(office);
      const hasCast = [...casts.values()].some((c) => c.office === office);
      if (!hasCast && !(await phonesOf(office)).some((p) => p.box && p.kitchen)) return;
      const rows = await quiet('SELECT id FROM epos_kitchen_tickets WHERE order_id = ? AND office = ?', [String(order.id), office]);
      if (!rows.length) return;
      const [tickets, modes, say] = await Promise.all([
        kitchen.loadTickets(pool, rows.map((r) => r.id)),
        Promise.resolve(kitchen.readModes(pool, office)).catch(() => ({})),
        languageOf(pool, office),
      ]);
      const total = Number(order.total_minor) || 0;
      // Paper tickets are never ticked: a table that has paid has had its food.
      const over = tickets.filter((t) => isReady(t) || (t.kind === 'table' && onPaper(t, modes)));
      if (!over.length) return;
      for (const t of over) {
        await markOrder(t.id, office, 'ended_for', readyAt(t));
        await markOrder(t.id, office, 'paid_minor', total);
      }
      const [last] = over.sort((a, b) => ms(b.placedAt) - ms(a.placedAt));
      const amount = total ? (await tv.money(office))(total) : '';
      v.flash = { order: { ...orderOf(last, null, modes, SAY[say] || SAY.en, now()), stage: 3 }, amount, until: now() + paidMs };
      touched(office);
    } catch (e) { log.warn && log.warn('[live] paid', e.message); }
  }

  // ---- The kitchen's orders: a box on the iPhone and iPad, ordinary notifications elsewhere ----------------------------------------------------------

  async function tellOrders(office, v, phones, orders, say) {
    const at = now();
    const live = orders.filter((o) => o.live);
    // The first look since the server started: only what has just happened is news.
    // The first since there was no kitchen screen: nothing is, it is on its board.
    const isNew = (o) => (v.known ? !v.known.has(o.id) : v.known === null && at - o.changed < MIN);
    const moved = live.filter((o) => (v.known && v.known.has(o.id) ? v.known.get(o.id) !== o.stage : isNew(o)));
    const rings = (o) => o.stage === 2 || (o.stage === 0 && isNew(o));
    moved.sort((a, b) => Number(rings(b)) - Number(rings(a)) || b.changed - a.changed);
    const [news] = moved;
    const loud = Boolean(news && rings(news));
    v.rang = new Map(live.map((o) => [o.id, moved.includes(o) ? (rings(o) ? at : 0) : v.rang.get(o.id) || 0]));
    v.known = new Map(live.map((o) => [o.id, o.stage]));
    if (news) v.shown = news.id;
    if (loud) v.flash = null;
    if (!live.some((o) => o.id === v.shown)) v.shown = live.length ? [...live].sort((a, b) => b.changed - a.changed)[0].id : v.shown;
    const flash = v.flash && v.flash.until > at ? v.flash : (v.flash = null);
    if (flash && live.length) later(office, flash.until - at);

    const content = (o, amount = '') => ({ stage: o.stage, number: o.number, place: o.place, items: o.items, since: o.since, live: live.length, amount });
    const by = v.by;
    v.by = new Map();
    if (!live.length) {
      const last = orders.find((o) => o.id === v.shown);
      const state = flash ? content(flash.order, flash.amount) : last ? content(last) : v.final || { stage: 2, number: '', place: say.counter, items: 1, since: Math.floor(at / 1000), live: 0, amount: '' };
      v.flash = null;
      await Promise.all(phones.filter((p) => p.box).map((p) => endBox(p, 'orders', { ...state, live: 0, act: '' }, at + LINGER)));
      return;
    }
    const shown = flash ? flash.order : live.find((o) => o.id === v.shown);
    const state = content(shown, flash ? flash.amount : '');
    v.final = state;
    const wordsOf = (o) => ({ title: say.stages[o.stage], body: [o.number ? `${say.order} ${o.number}` : '', o.place].filter(Boolean).join(' · ') });
    const venue = clean(await tv.venueName(office), 60);
    await Promise.all(phones.map(async (p) => {
      const mineToo = by.get(shown.id) === p.id;
      const box = p.box ? await tellBox(p, 'orders', {
        office, state, words: wordsOf(shown), ring: loud && !flash && !mineToo, type: 'OrdersAttributes', attributes: { venue },
        act: ACTS.order[shown.stage] ? signAct(secret, { office, kind: 'order', id: shown.id, act: ACTS.order[shown.stage], by: p.id }, at) : '',
      }) : 'none';
      // Only what rings: in this look, or since the box that cannot say it was started.
      const stuck = box === 'stuck' && await rowOf(p.hash, 'orders');
      const since = stuck ? stuck.started_ms : box === 'none' && p.said ? at - 1 : Infinity;
      if (since < Infinity) await tellPlain(p, office, live, { rang: v.rang, since, by, wordsOf });
    }));
  }

  const heard = new Set(); // `${hash}|${order}|${stage}`: said there in the ordinary way
  const owed = new Set(); // the same: Firebase could not be reached with it
  async function tellPlain(phone, office, orders, { rang, since, by, wordsOf }) {
    for (const o of orders) {
      const key = `${phone.hash}|${o.id}|${o.stage}`;
      if (heard.has(key) || !(rang.get(o.id) > since || owed.has(key))) continue;
      heard.add(key);
      if (heard.size > 5000) heard.delete(heard.values().next().value);
      if (by.get(o.id) === phone.id) continue; // its own press
      const result = await send(kitchenMessage(phone.token, { id: o.id, ...wordsOf(o) }), { which: 'go' });
      owed.delete(key);
      if (['failed', 'later'].includes(result)) heard.delete(key);
      if (result === 'later') {
        owed.add(key);
        if (now() - rang.get(o.id) < 5 * MIN) later(office, everyMs);
      }
      if (result === 'gone') { // Vesopa Go is not on that phone any more
        await quiet('UPDATE bo_push_devices SET disabled_at = NOW() WHERE token_hash = ?', [phone.hash]);
        phones.delete(office);
        return;
      }
    }
  }
  const later = (office, wait) => { const t = setTimeout(() => touched(office), wait); if (t.unref) t.unref(); };

  // ---- One box on one iPhone ------------------------------------------------------------------

  const rows = new Map(); // `${hash}|${kind}` -> the row, or null: none
  const ended = new Map(); // the same -> when this server last ended one
  const keyOf = (hash, kind) => `${hash}|${kind}`;
  async function rowOf(hash, kind) {
    const k = keyOf(hash, kind);
    if (!rows.has(k)) {
      const [row] = await quiet('SELECT * FROM bo_push_live_boxes WHERE token_hash = ? AND kind = ?', [hash, kind]);
      // Somebody else may have read it, and changed it, meanwhile.
      if (!rows.has(k)) rows.set(k, row ? { ...row, started_ms: Number(row.started_ms), until_ms: row.until_ms == null ? null : Number(row.until_ms), told: null, sent: 0 } : null);
    }
    return rows.get(k);
  }
  function keep(row) {
    rows.set(keyOf(row.token_hash, row.kind), row);
    return quiet(
      `INSERT INTO bo_push_live_boxes (token_hash, kind, office, ref, state, update_token, started_ms, until_ms) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE office = VALUES(office), ref = VALUES(ref), state = VALUES(state), update_token = VALUES(update_token), started_ms = VALUES(started_ms), until_ms = VALUES(until_ms)`,
      [row.token_hash, row.kind, row.office, row.ref, row.state, row.update_token, row.started_ms, row.until_ms]);
  }
  function drop(row) {
    rows.set(keyOf(row.token_hash, row.kind), null);
    ended.set(keyOf(row.token_hash, row.kind), now());
    return quiet('DELETE FROM bo_push_live_boxes WHERE token_hash = ? AND kind = ?', [row.token_hash, row.kind]);
  }

  /** Still what is kept. Its token may have come, or another one, while Firebase was asked. */
  const current = (row) => rows.get(keyOf(row.token_hash, row.kind)) === row;

  /** Its box started and no token came: Go, when it only sleeps, is asked for it again. */
  async function nudge(phone, row, at) {
    const due = NUDGES.filter((wait) => at - row.started_ms >= wait).length;
    if (due <= (row.nudged || 0)) return;
    row.nudged = due;
    await send(tokensMessage(phone.token), { which: 'go' });
  }

  /**
   * Starts the box, or puts `state` in it. `ref`: which TV it is about; '' for the orders.
   * Answers 'box' when the phone has the news in one, 'away' when the person took it
   * away, 'stuck' when one stands that cannot be changed, and 'none' without one.
   */
  async function tellBox(phone, kind, { office, ref = '', state, act, words, ring = false, type, attributes }) {
    const at = now();
    const told = JSON.stringify([ref, state]);
    let row = await rowOf(phone.hash, kind);
    if (row && !notices.sameVenue(row.office, office)) { await drop(row); row = null; } // from the venue it was in before
    if (row && row.state === 'gone') {
      const again = row.ref !== ref || (row.until_ms != null && at >= row.until_ms);
      if (!again) { if (row.until_ms != null) { row.until_ms = null; await keep(row); } return 'away'; }
      row = null;
    }
    // Started, and its token has not come yet: it is given the news when it does.
    if (row && row.state === 'starting') {
      if (row.ref !== ref) { row.ref = ref; await keep(row); }
      if (at - row.started_ms < STANDS) {
        await nudge(phone, row, at);
        return at - row.started_ms < STUCK ? 'box' : 'stuck';
      }
      row = null;
    }
    const message = (event, live, extra = {}) => activityMessage(phone.token, live, { event, state: { ...state, act }, at, stale: at + STALE, ...extra });
    if (row && at - row.started_ms > RENEW) {
      const over = await send(message('end', row.update_token, { dismiss: at }), { which: 'go' });
      // It still stands: tried again.
      if (!current(row) || (!['ok', 'gone'].includes(over) && at - row.started_ms < ENDS)) return 'box';
      await drop(row);
      row = null;
    }
    if (row) {
      if (row.told === told && at - row.sent < FRESH) return 'box';
      const result = await send(message('update', row.update_token, { loud: ring, alert: ring ? { ...words, sound: 'default' } : null }), { which: 'go' });
      if (!current(row)) return 'box';
      if (result === 'ok') { row.told = told; row.sent = at; if (row.ref !== ref) { row.ref = ref; await keep(row); } }
      // Its token is dead: the person, or iOS, took the box away.
      if (result === 'gone') await keep({ ...row, ref, state: 'gone', update_token: null, until_ms: null });
      return 'box';
    }
    const start = phone.start[kind];
    if (!start) return 'none';
    // Kept before it is sent: its token may be here before Firebase's answer is.
    row = { token_hash: phone.hash, kind, office, ref, state: 'starting', update_token: null, started_ms: at, until_ms: null, told, sent: at };
    await keep(row);
    // Apple starts no box without an alert, and priority 5 may wait for the
    // phone to be picked up. It makes a sound only for what is news.
    const result = await send(message('start', start, { type, attributes, loud: true, alert: ring ? { ...words, sound: 'default' } : words }), { which: 'go' });
    if (result === 'ok' || result === 'unsure' || !current(row)) return 'box';
    await drop(row);
    if (result === 'gone') {
      phone.start[kind] = null;
      await quiet(`UPDATE bo_push_live SET start_${kind === 'cast' ? 'cast' : 'orders'} = NULL WHERE token_hash = ?`, [phone.hash]);
    }
    return 'none';
  }

  /** Takes the box away. False when it is still there: not reached, or not to be spoken to yet. */
  async function endBox(phone, kind, state, dismiss) {
    const at = now();
    const row = await rowOf(phone.hash, kind);
    if (!row) return true;
    if (row.state === 'gone') {
      if (kind === 'cast') await drop(row);
      else if (row.until_ms == null) { row.until_ms = at + QUIET; await keep(row); }
      return true;
    }
    // It is ended when its token comes.
    if (row.state === 'starting' && at - row.started_ms < STANDS) { await nudge(phone, row, at); return false; }
    if (row.state === 'starting') { await drop(row); return true; }
    const result = await send(activityMessage(phone.token, row.update_token, { event: 'end', state, at, dismiss }), { which: 'go' });
    const over = ['ok', 'gone'].includes(result) && current(row);
    if (over) await drop(row);
    return over;
  }

  /** Not a device for the kitchen's orders, or not any more: the box it has goes now. */
  async function takeAway(phone, v) {
    const row = await rowOf(phone.hash, 'orders');
    if (!row) return;
    if (row.state === 'gone') { await drop(row); return; }
    const at = now();
    const last = v.final || { stage: 0, number: '', place: '', items: 1, since: Math.floor(at / 1000), amount: '' };
    await endBox(phone, 'orders', { ...last, live: 0, act: '' }, at);
  }

  /** Signed out of this venue: its boxes went from the phone with it, and nothing of them is kept. */
  async function forget(hash, office) {
    for (const kind of ['orders', 'cast']) {
      const row = await rowOf(hash, kind);
      if (row && notices.sameVenue(row.office, office)) await drop(row);
      ended.delete(keyOf(hash, kind));
    }
    await quiet('DELETE FROM bo_push_live WHERE token_hash = ? AND office = ?', [hash, office]);
  }
  /** The same phone under a new token of Firebase's: its boxes go with it, and the TVs it put on. */
  async function moveTo(from, to) {
    const [now] = await quiet('SELECT token FROM bo_push_devices WHERE token_hash = ?', [to]);
    for (const c of now ? [...casts.values()].filter((x) => x.hash === from) : []) saveCast(Object.assign(c, { token: now.token, hash: to, told: null }));
    const [live] = await quiet('SELECT * FROM bo_push_live WHERE token_hash = ?', [from]);
    for (const kind of ['orders', 'cast']) {
      const row = await rowOf(from, kind);
      if (!row) continue;
      await drop(row);
      if (!(await rowOf(to, kind))) await keep({ ...row, token_hash: to, began: live ? live[`start_${kind}`] : null });
    }
    await quiet('DELETE FROM bo_push_live WHERE token_hash = ?', [from]);
  }
  notices.onChange(async (office, { left, moved }) => {
    phones.delete(office);
    if (left) await forget(left, office);
    if (moved) await moveTo(...moved);
    phones.delete(office);
    touched(office);
  });

  // ---- The phones ----------------------------------------------------------------------------------

  /** The venue's devices with Vesopa Go, and what each is to be told, read once a minute. */
  const phones = new Map();
  async function phonesOf(office) {
    const kept = phones.get(office);
    if (kept && now() - kept.at < MIN) return kept.list;
    // Whatever changes while this reads (a switch, a sign-out) is read again.
    const reading = { at: 0, list: [] };
    phones.set(office, reading);
    const [devices, tokens] = await Promise.all([
      quiet('SELECT * FROM bo_push_devices WHERE office = ?', [office]),
      quiet('SELECT * FROM bo_push_live WHERE office = ? AND platform = ?', [office, 'ios']),
    ]);
    const mine = devices.filter((d) => !d.app || d.app === 'go');
    const here = new Set(await notices.signedIn(pool, office, mine.filter((d) => !d.disabled_at)));
    const modes = mine.length ? await notices.modesOf(pool, office) : null;
    const roles = new Map();
    const list = [];
    for (const d of mine) {
      const live = tokens.find((x) => x.token_hash === d.token_hash);
      const on = here.has(d); // else signed out, or gone: told nothing, and what stands there goes
      list.push({
        hash: d.token_hash, id: d.token_hash.slice(0, 10), token: d.token,
        box: Boolean(live), start: live ? { orders: live.start_orders, cast: live.start_cast } : {},
        // Its Go says what it runs as, so it knows an ordinary notification of the kitchen's.
        said: Boolean(d.mode),
        // The same permission as the notification of a new order.
        kitchen: on && notices.wants(d, 'kitchen', modes) && await bo.allowed(pool, d, 'orders', roles),
        tv: on && notices.wants(d, 'tv', modes),
      });
    }
    if (phones.get(office) === reading) phones.set(office, { at: now(), list });
    return list;
  }

  // ---- The TVs --------------------------------------------------------------------------------------

  const casts = new Map(); // id -> { id, office, role, till, tv, token, hash, platform, since, on, seen, over, stopped, told, tries }
  const saveCast = (c) => quiet(
    `INSERT INTO bo_live_casts (id, office, role, till, tv, token, platform, since, over_ms, stopped) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
     ON DUPLICATE KEY UPDATE role = VALUES(role), till = VALUES(till), token = VALUES(token), over_ms = VALUES(over_ms), stopped = VALUES(stopped)`,
    [c.id, c.office, c.role, c.till, c.tv, c.token, c.platform, c.since, c.over, c.stopped ? 1 : 0]);
  const fromRow = (r) => ({ id: r.id, office: r.office, role: r.role, till: r.till || null, tv: r.tv, token: r.token || null, hash: r.token ? bo.hash(r.token) : '', platform: r.platform || null, since: Number(r.since), on: true, seen: now(), over: r.over_ms == null ? null : Number(r.over_ms), stopped: Boolean(Number(r.stopped)), told: null, tries: 0 });
  async function castRow(id, office) {
    const [row] = await quiet('SELECT * FROM bo_live_casts WHERE id = ? AND office = ?', [String(id), office]);
    return row ? fromRow(row) : null;
  }
  const actsOf = (c, by) => Object.fromEntries(ACTS.tv.map((act) => [act, signAct(secret, { office: c.office, kind: 'tv', id: c.id, act, by }, now())]));
  const tokenOf = (c) => tv.castToken(secret, c.office, c.role, c.till, c.id).token;

  /**
   * A phone is putting a screen on a TV. The same TV, given another screen by the
   * same phone, stays the same cast: its notification changes, and is not a second.
   */
  function begin(office, { role, till = null, tv: name, fcm, platform }) {
    const called = clean(name, 60) || 'TV';
    const token = bo.FCM_TOKEN.test(String(fcm || '')) ? String(fcm) : null;
    let c = token && [...casts.values()].find((x) => x.office === office && x.token === token && x.tv === called && !x.over);
    if (c) Object.assign(c, { role, till: till || null, seen: now(), told: null });
    else {
      c = { id: crypto.randomBytes(12).toString('base64url'), office, role, till: till || null, tv: called, token, hash: token ? bo.hash(token) : '', platform: ['ios', 'android'].includes(platform) ? platform : null, since: Math.floor(now() / 1000), on: false, seen: now(), over: null, stopped: false, told: null, tries: 0 };
      casts.set(c.id, c);
    }
    saveCast(c);
    if (c.on) touched(office);
    return { id: c.id, act: actsOf(c) };
  }

  /**
   * A TV said it is on: over /ws (`hello`), or by reading its screen while its
   * connection is down. Answers the screen it should show, which is not the one
   * in its token when a button changed it meanwhile.
   */
  async function tvSeen(t, { hello = false } = {}) {
    const same = { role: t.r, till: t.t || null };
    let c = casts.get(t.c);
    if (!c) {
      c = await castRow(t.c, t.o);
      // Stopped, and on again: somebody else opened it. That is not this cast.
      if (!c || c.stopped) return same;
      c = casts.get(t.c) || c;
      casts.set(c.id, c);
    }
    if (c.office !== t.o || c.stopped) return same;
    const news = !c.on || c.over;
    if (c.over) { c.over = null; saveCast(c); }
    c.on = true;
    c.seen = now();
    if (news) touched(c.office);
    if (c.role === t.r) return same;
    if (hello) tv.toTv(c.id, { type: 'cast.role', token: tokenOf(c) });
    return { role: c.role, till: c.till };
  }
  /** The TV now shows another cast's screen: this one is over. */
  const tvLeft = (id) => { const c = casts.get(id); if (c && !c.over) end(c); };

  function end(c, stopped = false) {
    c.over = now();
    c.stopped = stopped;
    saveCast(c);
    touched(c.office);
  }
  const showing = (c) => c.on && !c.over && now() - c.since * 1000 < LONGEST;

  async function tellAndroid(c, phones, count) {
    // Its switch is off, it was signed out, or it is another venue's now: the TV goes on, the phone says nothing of it.
    const phone = phones.find((p) => p.hash === c.hash);
    const [row] = phone ? [] : await quiet('SELECT office FROM bo_push_devices WHERE token_hash = ?', [c.hash]);
    const wanted = phone ? phone.tv : !row || notices.sameVenue(row.office, c.office);
    const on = showing(c) && wanted;
    const forget = () => { if (c.over && casts.get(c.id) === c) casts.delete(c.id); };
    if (!c.token) return forget();
    const told = JSON.stringify([on, c.role, count.ready, count.making]);
    if (c.told === told || (!on && (c.told ? JSON.parse(c.told)[0] === false : !wanted))) return forget();
    const before = c.told ? JSON.parse(c.told) : [null, null, 0];
    const high = before[0] !== on || before[1] !== c.role || count.ready > before[2];
    const result = await send(castMessage(c.token, { id: c.id, on, tv: c.tv, role: c.role, since: c.since, ...count, act: on ? actsOf(c) : {} }, { high }), { which: 'go' });
    if (['failed', 'later', 'unsure'].includes(result) && c.tries < 3) { c.tries++; later(c.office, everyMs); return undefined; }
    c.tries = 0;
    c.told = told;
    if (result === 'gone') c.token = null;
    return forget();
  }

  /** One box for a TV on each iPhone: the one it put on last. */
  async function tellIphoneTvs(mine, phones, count, say) {
    const each = new Map();
    for (const c of mine) {
      const best = each.get(c.hash);
      if (!best || Number(showing(c)) - Number(showing(best)) > 0 || (showing(c) === showing(best) && c.since >= best.since)) each.set(c.hash, c);
    }
    const at = now();
    const left = new Set(); // boxes still to be taken away: their TV is kept until they are
    await Promise.all([...each.values()].filter((c) => c.token).map(async (c) => {
      const known = phones.find((p) => p.hash === c.hash);
      const row = known ? null : await rowOf(c.hash, 'cast');
      if (!known && !(row && notices.sameVenue(row.office, c.office))) return; // the phone is another venue's now
      const phone = known || { hash: c.hash, id: c.hash.slice(0, 10), token: c.token, start: {}, tv: true };
      const state = { role: c.role, tv: c.tv, since: c.since, ...count };
      if (!showing(c) || !phone.tv) {
        if (!(await endBox(phone, 'cast', { ...state, act: Object.fromEntries(ACTS.tv.map((a) => [a, ''])) }, at))) left.add(c.hash);
        return;
      }
      await tellBox(phone, 'cast', {
        office: c.office, ref: c.id, state, act: actsOf(c, phone.id), type: 'CastAttributes', attributes: {},
        words: { title: say.roles[c.role], body: `${say.on} ${c.tv}` },
      });
    }));
    for (const c of mine) if (c.over && (!left.has(c.hash) || at - c.over > STANDS)) casts.delete(c.id);
  }

  // ---- A button was pressed ----------------------------------------------------------------------------

  /** Does it, once however often it is pressed. False when the TV cannot be reached just now. */
  async function act(a) {
    if (a.k === 'tv') {
      const c = casts.get(a.i) || await castRow(a.i, a.o);
      if (!c || c.office !== a.o) return true;
      if (c.over) { casts.set(c.id, c); touched(a.o); return true; } // over: the phone is told again
      casts.set(c.id, c);
      if (a.a === 'stop') {
        if (!tv.toTv(c.id, { type: 'cast.stop' })) return false;
        end(c, true);
        return true;
      }
      if (c.role === a.a) return true;
      c.role = a.a;
      saveCast(c);
      // Not connected this second: it is told when it is (tvSeen).
      tv.toTv(c.id, { type: 'cast.role', token: tokenOf(c) });
      touched(c.office);
      return true;
    }
    const v = venueOf(a.o);
    if (a.d) v.by.set(a.i, a.d);
    if (a.a === 'ready') {
      const done = await kitchen.bumpTicket(pool, a.o, a.i, [], 'Vesopa Go');
      // The kitchen's screens, the TVs and the Echos hear it, and so does this (server.js onPush).
      if (done && broadcast) broadcast({ type: 'kitchen.ticket', id: a.i, office: a.o }, { office: a.o });
    } else {
      const t = await ticketOf(a.o, a.i);
      if (t && a.a === 'start' && !isReady(t)) await markOrder(a.i, a.o, 'started_ms', now());
      if (t && a.a === 'served' && isReady(t)) await markOrder(a.i, a.o, 'ended_for', readyAt(t));
    }
    touched(a.o);
    return true;
  }

  // ---- Routes ----------------------------------------------------------------------------------------------

  const router = express.Router();
  const { sessionOrTill, deviceOffice } = bo.deviceAuth({ pool, secret });
  const HEX = /^[0-9a-f]{32,512}$/i;
  const problem = (res, words) => res.status(400).json({ error: words });
  /** The body, taken out of the request first of all: the activity log keeps what is left there, and never a token. */
  const take = [express.json(), (req, _res, next) => { req.taken = req.body || {}; req.body = {}; next(); }];

  /** This phone has a box of this kind, and this is the token it changes with. */
  async function stands(hash, kind, update, office) {
    const had = await rowOf(hash, kind);
    const row = had && notices.sameVenue(had.office, office) ? had : null;
    if (row && row.state === 'on' && row.update_token === update) return;
    const of = [...casts.values()].filter((c) => c.hash === hash && !c.over).sort((x, y) => y.since - x.since)[0];
    await keep({ ...(row || { token_hash: hash, kind, ref: kind === 'cast' && of ? of.id : '', started_ms: now() }), office, state: 'on', update_token: update, until_ms: null, told: null, sent: 0 });
  }
  /** An older Go signs up only when it opens: which device it is, for its mode, from whatever it sends. */
  async function learn(req, hash, office) {
    const { seat, device } = await notices.seatOf(pool, req);
    if (seat) await quiet('UPDATE bo_push_devices SET device_id = COALESCE(device_id, ?), seat_id = COALESCE(seat_id, ?) WHERE token_hash = ? AND office = ?', [device, seat, hash, office]);
  }

  router.post('/api/push/live', take, sessionOrTill, async (req, res, next) => {
    try {
      const b = req.taken;
      const token = String(b.token || '').trim();
      const platform = String(b.platform || '').toLowerCase();
      if (!bo.FCM_TOKEN.test(token)) return problem(res, 'That is not a notification token.');
      if (!['android', 'ios'].includes(platform)) return problem(res, 'Platform must be android or ios.');
      const start = b.start || {};
      const boxes = b.boxes || {};
      if (['orders', 'cast'].some((k) => [start[k], boxes[k]].some((t) => t != null && !HEX.test(String(t))))) return problem(res, 'That is not a Live Activity token.');
      const office = await deviceOffice(req);
      if (!office) return res.status(401).json({ error: 'Not signed in' });
      await ensure();
      const hash = bo.hash(token);
      // A start token is one phone's: whoever else has it is this one, before Firebase gave it a new token.
      for (const k of ['orders', 'cast'].filter((x) => start[x])) {
        for (const old of await quiet(`SELECT token_hash FROM bo_push_live WHERE start_${k} = ? AND token_hash <> ?`, [start[k], hash])) {
          await quiet('UPDATE bo_push_devices SET disabled_at = NOW() WHERE token_hash = ?', [old.token_hash]);
          await moveTo(old.token_hash, hash);
        }
      }
      await pool.query(
        `INSERT INTO bo_push_live (token_hash, office, platform, token, start_orders, start_cast) VALUES (?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE office = VALUES(office), platform = VALUES(platform),
           start_orders = COALESCE(VALUES(start_orders), start_orders), start_cast = COALESCE(VALUES(start_cast), start_cast)`,
        [hash, office, platform, token, start.orders || null, start.cast || null]);
      for (const kind of ['orders', 'cast']) {
        const came = start[kind] ? await rowOf(hash, kind) : null;
        // It came with this phone (moveTo), which starts its boxes with another token
        // now: Go was deleted and put back, and its boxes were deleted with it.
        if (came && came.began && came.began !== start[kind]) await drop(came);
        else if (came) came.began = null;
        if (boxes[kind]) await stands(hash, kind, String(boxes[kind]), office);
        // None stands there, though one was started: the next may be. One of the last minute may be on its way.
        const row = boxes[kind] === null ? await rowOf(hash, kind) : null;
        if (row && row.state === 'starting' && now() - row.started_ms > MIN) await drop(row);
      }
      await learn(req, hash, office);
      phones.delete(office);
      touched(office);
      return res.status(201).json({ ok: true });
    } catch (e) { return next(e); }
  });

  router.post('/api/push/live/activity', take, sessionOrTill, async (req, res, next) => {
    try {
      const b = req.taken;
      const token = String(b.token || '').trim();
      if (!bo.FCM_TOKEN.test(token)) return problem(res, 'That is not a notification token.');
      if (!['orders', 'cast'].includes(b.kind)) return problem(res, 'Kind must be orders or cast.');
      if ([b.update, b.was].some((t) => t != null && !HEX.test(String(t)))) return problem(res, 'That is not a Live Activity token.');
      const office = await deviceOffice(req);
      if (!office) return res.status(401).json({ error: 'Not signed in' });
      await ensure();
      const hash = bo.hash(token);
      await learn(req, hash, office);
      const had = await rowOf(hash, b.kind);
      const row = had && notices.sameVenue(had.office, office) ? had : null;
      if (b.update) {
        await stands(hash, b.kind, String(b.update), office);
        phones.delete(office);
        touched(office);
      } else if (row && b.was && b.was !== row.update_token) {
        // An old copy was swiped away, not the box that stands.
      } else if (row && row.state !== 'gone') {
        // The box this server ended a moment ago leaves the screen by itself,
        // which is nobody's wish about the one that followed it.
        const over = ended.get(keyOf(hash, b.kind));
        if (!(over && now() - over < LINGER + MIN)) await keep({ ...row, state: 'gone', update_token: null, until_ms: null });
      }
      return res.json({ ok: true });
    } catch (e) { return next(e); }
  });

  // Public: the signature is the whole of the sign-in, and nothing about the
  // venue is in any answer. A venue's phones share one address on its Wi-Fi.
  router.post('/live/act', take, limiter(60, MIN), async (req, res) => {
    const a = readAct(secret, req.taken.t, now());
    if (a) req.body = { kind: a.k, act: a.a };
    res.set('Cache-Control', 'no-store');
    if (!a) return res.status(401).json({ error: 'This button has run out. Open Vesopa Go.' });
    try {
      if (await act(a)) return res.json({ ok: true });
      return res.status(503).json({ error: 'The TV did not answer. Try again.' });
    } catch (e) {
      log.warn && log.warn('[live] act', e.message);
      return res.status(500).json({ error: 'That did not work. Try again.' });
    }
  });

  // ---- The clock --------------------------------------------------------------------------------------------

  let looked = 0;
  /** Which TVs have gone; and once a minute, every venue with something showing. */
  async function sweep() {
    const at = now();
    for (const c of [...casts.values()]) {
      if (c.over) { if (!firebase()) casts.delete(c.id); continue; } // nobody to tell
      if (tv.tvOn(c.id)) c.seen = at;
      else if (at - c.seen >= goneMs) end(c);
    }
    if (at - looked < MIN) return;
    looked = at;
    const offices = new Set([...casts.values()].map((c) => c.office));
    if (firebase()) for (const r of await quiet("SELECT DISTINCT office FROM bo_push_live_boxes WHERE state <> 'gone' OR until_ms IS NULL")) offices.add(r.office);
    for (const o of offices) touched(o);
  }

  /** After a restart: the TVs that were on have 90 seconds to say that they still are. One that is over, whose box still stands, has it taken away. */
  async function resume() {
    if (!firebase()) return;
    const at = now();
    for (const b of await quiet("SELECT ref, office FROM bo_push_live_boxes WHERE kind = 'cast' AND state <> 'gone'")) {
      const c = casts.has(b.ref) ? null : await castRow(b.ref, b.office);
      if (c && !casts.has(c.id)) casts.set(c.id, c);
    }
    for (const r of await quiet('SELECT * FROM bo_live_casts WHERE over_ms IS NULL AND since > ?', [Math.floor((at - 24 * HOUR) / 1000)])) if (!casts.has(r.id)) casts.set(r.id, fromRow(r));
    await quiet('DELETE FROM bo_live_casts WHERE since < ?', [Math.floor((at - 7 * 24 * HOUR) / 1000)]);
    await quiet('DELETE FROM bo_live_orders WHERE made_ms < ?', [at - 7 * 24 * HOUR]);
  }

  function start() {
    resume();
    const t = setInterval(() => { sweep().catch((e) => log.warn && log.warn('[live] sweep', e.message)); }, 5000);
    if (t.unref) t.unref();
    return () => clearInterval(t);
  }

  return { router, touched, paid, begin, tvSeen, tvLeft, act, sweep, resume, start, ensure, casts };
}

module.exports = { createGoLive, signAct, readAct, castMessage, activityMessage, kitchenMessage, placeOf };
