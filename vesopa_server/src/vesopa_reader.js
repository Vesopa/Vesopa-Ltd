'use strict';

/**
 * Vesopa Reader: an ESP32 + PN532 NFC reader paired to one Vesopa Go device
 * (owner, 2026-12-07: "Wi-Fi mode must needed from now on ... first we're
 * gonna take test payments with this and then we go for verification").
 *
 * Go talks to its reader on the venue's Wi-Fi first (the reader's own little
 * server, found by Bonjour/NSD as `_vesopago._tcp` with mode `reader`); this
 * server is the way when that does not answer, as for the TVs (go_remote.js).
 *
 *   Vesopa Go (terminal token)
 *     POST /api/go/readers/pair            a reader set up over Bluetooth:
 *                                          its id and name in, the reader's
 *                                          own token out (Go hands it to the
 *                                          reader over Bluetooth)
 *     GET  /api/go/readers                 the venue's readers heard lately
 *     POST /api/go/readers/:id/jobs        ask a reader to read a card
 *                                          (`read`) or take a TEST payment
 *                                          (`pay`, amount in pence)
 *     GET  /api/go/readers/:id/jobs/:job   how it went
 *     POST /api/go/readers/:id/jobs/:job/cancel
 *
 *   The reader (reader token)
 *     GET  /api/reader/ws  (WebSocket)     the live link (owner, 2026-12-08:
 *                                          "ultra fast communication ... must
 *                                          use the secure layer"): one TLS
 *                                          connection the reader keeps open;
 *                                          jobs and cancels are pushed down
 *                                          it the moment they exist, and
 *                                          hello, results and log lines come
 *                                          up it. JSON text frames:
 *                                            reader -> {t:hello, fw, ip, port}
 *                                                      {t:log, lines:[...]}
 *                                                      {t:result, id, status, card, message}
 *                                            server -> {t:hello, cancel:[...]}
 *                                                      {t:job, id, kind, amount_minor, currency, test}
 *                                                      {t:cancel, id}
 *                                                      {t:update, version, size, sha256, sig}
 *                                          and, while a Google Wallet phone is
 *                                          held on it (reader_smart_tap.js):
 *                                            reader -> {t:gtap, id, select}
 *                                            server -> {t:gtap, id, neg, get, seq}
 *                                                      {t:ack, id} / {t:error, id, error}
 *                                          The token goes in the Authorization
 *                                          header of the upgrade. The routes
 *                                          below stay for readers without it.
 *     POST /api/reader/hello               "I am here": firmware, address
 *     GET  /api/reader/jobs                its next job; waits up to 20 s
 *     POST /api/reader/jobs/:job/result    what the card said
 *     POST /api/reader/logs                its log lines, for the back office
 *     GET  /api/reader/firmware/:version   the newest firmware, for a reader
 *                                          told to update (reader_firmware.js)
 *     POST /api/reader/claim               (no token yet) a pairing code from
 *                                          the back office in, its token out
 *
 *   The back office (a signed-in venue user; owner, 2026-12-07: "make this
 *   available to the back office while a reader is connected ... show the
 *   live logs")
 *     GET  /api/backoffice/readers                 the venue's readers
 *     GET  /api/backoffice/readers/:id/logs?after= its log, as it comes
 *     POST /api/backoffice/readers/code            a 6-digit pairing code
 *                                                  (15 minutes, once): typed
 *                                                  into the reader over USB
 *     POST /api/backoffice/readers/:id/jobs        a test read or payment
 *                                                  or `bank`: pay by bank, sandbox
 *                                                  only (reader_bank.js)
 *     GET  /api/backoffice/readers/:id/jobs/:job   and .../qr, its link as a QR code
 *     POST /api/backoffice/readers/:id/update      update its firmware over the
 *                                                  Wi-Fi (Go: /api/go/readers/:id/update);
 *                                                  "Update automatically" is
 *                                                  auto_update in the PATCH
 *                                                  (Go: .../auto-update)
 *     POST /api/backoffice/readers/:id/write       write a member's card onto an
 *                                                  NFC card or tag, or wipe one
 *                                                  (reader_tags.js)
 *
 *   admin.vesopa.com: every reader of every venue, registered once
 *     /api/admin/readers...                        reader_admin.js
 *
 * Payments are TESTS only: no money moves and nothing is sent to a bank. A
 * PN532 on an ESP32 is not a certified payment terminal (EMV L1/L2, PCI PTS),
 * so no acquirer takes its payments; this is for trying the flow until a
 * certified route exists. The reader keeps the card number to itself: what
 * comes back is the scheme, the last four digits, the expiry and whether it
 * was a phone or watch. Anything that looks like a whole card number is
 * refused here as well.
 *
 * Kept in memory, like the TVs: readers say hello every few seconds, and a
 * job lives for a few minutes.
 */

const crypto = require('node:crypto');
const express = require('express');
const { WebSocketServer } = require('ws');
const jwt = require('jsonwebtoken');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');
const { requireTerminal, requireAuth } = require('./auth');
const creds = require('./reader_credentials');
const staffCards = require('./reader_staff');
const roles = require('./reader_roles');
const { sunStore } = require('./reader_sun');
const { readerUpdates, newer } = require('./reader_firmware');
const { readerPolicy } = require('./reader_policy');
const { applePasses, PASS_TEXT } = require('./reader_apple_pass');
const { smartTaps, SMART_TAP_TEXT } = require('./reader_smart_tap');
const { deviceStore, masked } = require('./reader_devices');
const { newToken, urlOf, memberCardPage } = require('./reader_tags');
const { readerAdminRoutes } = require('./reader_admin');
const testCardList = require('./reader_test_cards');
const { goDeviceNames } = require('./go_device_names');
const qr = require('./qr');

const ALIVE_MS = 30 * 1000;
const JOB_MS = 5 * 60 * 1000;
/** A pay by bank job waits for the customer and their bank; the link itself runs out after ten minutes. */
const BANK_JOB_MS = 15 * 60 * 1000;
const LOG_LINES = 300;
const CODE_MS = 15 * 60 * 1000;
const WAIT_MS = 20 * 1000;
const SOCKET_PATH = '/api/reader/ws';
const PING_MS = 15 * 1000;
const SOCKET_MESSAGES_PER_MIN = 240;
/** How long a new job waits for the reader to let go of a cancelled one. */
const LET_GO_MS = 2500;
const clamp = (v, n) => String(v == null ? '' : v).trim().slice(0, n);
const ID = /^[A-Za-z0-9_-]{4,40}$/;
const IPV4 = /^(?:\d{1,3}\.){3}\d{1,3}$/;
const KINDS = new Set(['pay', 'read', 'identify']);
const STATES = new Set(['approved', 'declined', 'cancelled', 'timeout', 'error', 'read', 'written']);
/** Cards this server names by itself: in Apple Wallet, in Google Wallet, or written by a reader. */
const OWN_CARDS = new Set(['vas', 'gst', 'tag']);
const OWN_WHERE = { vas: 'in Apple Wallet', gst: 'in Google Wallet', tag: 'on an NFC card' };
const OWN_TEXT = {
  ...PASS_TEXT,
  ...SMART_TAP_TEXT,
  tag_unknown: 'That card holds a Vesopa membership that is not known here: removed, written again since, or a copy.',
};
/** What a read is called in admin.vesopa.com's list. */
const READ_KINDS = { vas: 'apple', gst: 'google', tag: 'written', uid: 'card', sun: 'secure', phone: 'phone' };
const SCHEMES = new Set(['visa', 'mastercard', 'amex', 'maestro', 'discover', 'jcb', 'unionpay', 'diners', 'other', 'tag']);
// A run of 12 or more digits, with or without spaces: a card number. Never kept.
const PANISH = /(?:\d[ -]?){12,}/;

/** The card as the reader may report it, and nothing else. */
function cardOf(v) {
  if (!v || typeof v !== 'object') return null;
  const card = {};
  const scheme = clamp(v.scheme, 16).toLowerCase();
  if (SCHEMES.has(scheme)) card.scheme = scheme;
  const last4 = clamp(v.last4, 8);
  if (/^\d{4}$/.test(last4)) card.last4 = last4;
  const expiry = clamp(v.expiry, 8);
  if (/^\d{2}\/\d{2}$/.test(expiry)) card.expiry = expiry;
  if (v.wallet === true) card.wallet = true;
  // A phone or watch: its id is new on every tap, so it is not a card number.
  if (v.phone === true) card.phone = true;
  const label = clamp(v.label, 40);
  if (label && !PANISH.test(label)) card.label = label;
  // A tag or a plastic member card: its UID (4, 7 or 10 bytes, hex).
  const uid = clamp(v.uid, 20).toUpperCase();
  if (/^(?:[0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$/.test(uid)) card.uid = uid;
  return Object.keys(card).length ? card : null;
}

/**
 * At most `max` requests a minute from one caller (its token, else its
 * address) on these routes. A reader asks about every 15 s and Go about once
 * a second while a payment is on, so this is far above real use and only
 * stops a runaway or hostile client. express-rate-limit, in memory: the live
 * back office needs the package installed before this code is deployed.
 */
function readerRateLimit({ max = 240, windowMs = 60 * 1000 } = {}) {
  return rateLimit({
    windowMs,
    limit: max,
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    keyGenerator: (req) => {
      const auth = String(req.headers.authorization || '');
      return auth ? `t:${auth.slice(-48)}` : `ip:${ipKeyGenerator(req.ip || '')}`;
    },
    message: { error: 'Too many requests. Wait a moment and try again.' },
  });
}

/**
 * Which readers belong to which venue, kept in the database so a restart or a
 * deploy forgets nothing, and so a reader the venue removed stays removed: its
 * token is refused from then on, and so is any token from before it was paired
 * again (`paired_at`). Read once at start into memory, so the check on every
 * request and on the live link's upgrade needs no query; every change is
 * written through. Without a database (tests), memory only.
 */
function readerStore(pool) {
  const rows = new Map();  // "office|id" -> { office, id, name, pairedAt, revokedAt }
  const key = (office, id) => `${office}|${id}`;
  let saving = Promise.resolve();
  const q = (sql, args) => (pool ? pool.query(sql, args) : Promise.resolve([[]]));
  const ready = !pool ? Promise.resolve() : (async () => {
    await q(`CREATE TABLE IF NOT EXISTS bo_vesopa_readers (
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      reader_id VARCHAR(40) NOT NULL,
      name VARCHAR(60) NOT NULL DEFAULT 'Vesopa Reader',
      paired_at DATETIME(3) NOT NULL,
      paired_by VARCHAR(191) NULL,
      revoked_at DATETIME(3) NULL,
      revoked_by VARCHAR(191) NULL,
      role VARCHAR(8) NOT NULL DEFAULT 'till',
      buzzer TINYINT NULL,
      auto_update TINYINT NOT NULL DEFAULT 0,
      update_to VARCHAR(24) NULL,
      update_state VARCHAR(8) NULL,
      update_note VARCHAR(160) NULL,
      update_at DATETIME(3) NULL,
      update_tries TINYINT NOT NULL DEFAULT 0,
      PRIMARY KEY (office, reader_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    // Reader roles (phase 4, reader_roles.js): a table from before them gains the columns.
    for (const sql of ["ALTER TABLE bo_vesopa_readers ADD COLUMN role VARCHAR(8) NOT NULL DEFAULT 'till'",
      'ALTER TABLE bo_vesopa_readers ADD COLUMN buzzer TINYINT NULL',
      // Updates over the Wi-Fi (reader_firmware.js).
      'ALTER TABLE bo_vesopa_readers ADD COLUMN auto_update TINYINT NOT NULL DEFAULT 0',
      'ALTER TABLE bo_vesopa_readers ADD COLUMN update_to VARCHAR(24) NULL',
      'ALTER TABLE bo_vesopa_readers ADD COLUMN update_state VARCHAR(8) NULL',
      'ALTER TABLE bo_vesopa_readers ADD COLUMN update_note VARCHAR(160) NULL',
      'ALTER TABLE bo_vesopa_readers ADD COLUMN update_at DATETIME(3) NULL',
      'ALTER TABLE bo_vesopa_readers ADD COLUMN update_tries TINYINT NOT NULL DEFAULT 0']) await q(sql).catch(() => {});
    const [all] = await q('SELECT office, reader_id, name, paired_at, revoked_at, role, buzzer, auto_update, update_to, update_state, update_note, update_at, update_tries FROM bo_vesopa_readers');
    for (const r of all) {
      rows.set(key(r.office, r.reader_id), {
        office: r.office, id: r.reader_id, name: r.name,
        pairedAt: new Date(r.paired_at).getTime(), revokedAt: r.revoked_at ? new Date(r.revoked_at).getTime() : null,
        role: roles.roleOf(r.role), buzzer: r.buzzer == null ? null : Number(r.buzzer),
        autoUpdate: !!Number(r.auto_update), updateTo: r.update_to || null, updateState: r.update_state || null, updateNote: r.update_note || null,
        updateAt: r.update_at ? new Date(r.update_at).getTime() : null, updateTries: Number(r.update_tries) || 0,
      });
    }
  })().catch((e) => console.warn('[vesopa_reader] could not read the readers table:', e.message));
  const write = (p) => p.catch((e) => console.warn('[vesopa_reader] could not save a reader:', e.message));
  return {
    ready,
    get: (office, id) => rows.get(key(office, id)) || null,
    /** May this token act? A reader paired before readers were kept is taken on as it is. */
    allows(office, id, issuedMs) {
      const row = rows.get(key(office, id));
      if (!row) {
        rows.set(key(office, id), { office, id, name: 'Vesopa Reader', pairedAt: issuedMs, revokedAt: null });
        write(q(`INSERT IGNORE INTO bo_vesopa_readers (office, reader_id, name, paired_at) VALUES (?, ?, 'Vesopa Reader', ?)`,
          [office, id, new Date(issuedMs)]));
        return true;
      }
      return !row.revokedAt && issuedMs >= row.pairedAt;
    },
    list: (office) => [...rows.values()].filter((r) => r.office === office && !r.revokedAt),
    /** Paired (again): its name, the time from which its tokens count, not removed. */
    async pair(office, id, name, by, at) {
      const was = rows.get(key(office, id)) || {};
      rows.set(key(office, id), { ...was, office, id, name: name || 'Vesopa Reader', pairedAt: at, revokedAt: null, role: roles.roleOf(was.role), buzzer: was.buzzer ?? null });
      await q(`INSERT INTO bo_vesopa_readers (office, reader_id, name, paired_at, paired_by) VALUES (?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE name = VALUES(name), paired_at = VALUES(paired_at), paired_by = VALUES(paired_by),
        revoked_at = NULL, revoked_by = NULL`, [office, id, name || 'Vesopa Reader', new Date(at), by || null]);
    },
    async rename(office, id, name) {
      const row = rows.get(key(office, id));
      if (!row || row.revokedAt) return false;
      row.name = name;
      await q('UPDATE bo_vesopa_readers SET name = ? WHERE office = ? AND reader_id = ?', [name, office, id]);
      return true;
    },
    /** The reader's role and buzzer pin (null: none), reader_roles.js. */
    async setup(office, id, { role, buzzer }) {
      const row = rows.get(key(office, id));
      if (!row || row.revokedAt) return false;
      if (role !== undefined) row.role = role;
      if (buzzer !== undefined) row.buzzer = buzzer;
      await q('UPDATE bo_vesopa_readers SET role = ?, buzzer = ? WHERE office = ? AND reader_id = ?', [row.role || 'till', row.buzzer ?? null, office, id]);
      return true;
    },
    /** Its firmware update (reader_firmware.js): any of autoUpdate, updateTo, updateState, updateNote, updateAt, updateTries. */
    setUpdate(office, id, u) {
      const row = rows.get(key(office, id));
      if (!row) return;
      Object.assign(row, u);
      // One after another: an update's steps can follow each other faster than the database answers.
      const v = [row.autoUpdate ? 1 : 0, row.updateTo || null, row.updateState || null, row.updateNote || null, row.updateAt ? new Date(row.updateAt) : null, row.updateTries || 0, office, id];
      saving = saving.then(() => write(q('UPDATE bo_vesopa_readers SET auto_update = ?, update_to = ?, update_state = ?, update_note = ?, update_at = ?, update_tries = ? WHERE office = ? AND reader_id = ?', v)));
    },
    async revoke(office, id, by, at) {
      const row = rows.get(key(office, id));
      if (!row || row.revokedAt) return false;
      row.revokedAt = at;
      await q('UPDATE bo_vesopa_readers SET revoked_at = ?, revoked_by = ? WHERE office = ? AND reader_id = ?',
        [new Date(at), by || null, office, id]);
      return true;
    },
  };
}

/** The venue a back-office user works in: its contact email, as the tills' tokens carry it. */
async function officeOfUser(pool, user) {
  if (pool && user && user.officeId) {
    const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [user.officeId]);
    if (o) return o.contact_email;
  }
  return user && user.email;
}

/** Is there such a member (epos_customers, by id) at this venue? True without a database (tests). */
async function customerOf(pool, office, id) {
  if (!pool) return true;
  if (!/^[0-9a-f-]{36}$/i.test(String(id || ''))) return false;
  const [[row]] = await pool.query('SELECT id FROM epos_customers WHERE email_key = ? AND id = ? LIMIT 1', [office, id]);
  return !!row;
}

/** The venue a card number (or a member's id) belongs to, whichever venue that is; null when none. For test venues. */
async function venueOfCardNumber(pool, identity) {
  const asked = String(identity || '').trim();
  const byId = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(asked);
  const number = byId ? asked.toLowerCase() : asked.replace(/\D/g, '');
  if (!pool || !number) return null;
  const [[row]] = await pool.query(`SELECT email_key FROM epos_customers WHERE ${byId ? 'id' : 'card_number'} = ? LIMIT 1`, [number]);
  return row ? row.email_key : null;
}

/** What a member's QR code says: their card number, or their id when they have none. */
async function cardNumberOf(pool, office, id) {
  if (!pool) return null;
  const [[row]] = await pool.query('SELECT id, card_number FROM epos_customers WHERE email_key = ? AND id = ? LIMIT 1', [office, id]);
  return row ? String(row.card_number || row.id) : null;
}

async function venueNameOf(pool, office) {
  if (!pool) return office;
  const [[o]] = await pool.query('SELECT name FROM offices WHERE contact_email = ? LIMIT 1', [office]);
  return (o && o.name) || office;
}

function vesopaReaderRoutes({ secret, pool = null, now = () => Date.now(), limit = {}, officeOf = (user) => officeOfUser(pool, user), store = readerStore(pool), stripeTest = require('./reader_stripe_test'), bank = require('./reader_bank'), bankPollMs = 1500, credentials = creds.credentialStore(pool, { now }), customerExists = (office, id) => customerOf(pool, office, id), staff = pool ? staffCards.readerStaff(pool) : staffCards.memoryStaff(), checkins = roles.checkinStore(pool), sun = sunStore(pool, secret, { now }), testCards = pool ? testCardList.testCardsFrom(pool) : async () => ({ prefixes: {}, cards: [] }), isTestOffice = testCardList.isTestOffice, firmware, passes = applePasses({ pool, now }), taps = smartTaps({ pool, now }), devices = deviceStore(pool, { now }), venueOfCard = (identity) => venueOfCardNumber(pool, identity), venueName = (office) => venueNameOf(pool, office), numberOf = (office, id) => cardNumberOf(pool, office, id), findMembers, policy = readerPolicy({ pool, now }) }) {
  const updates = readerUpdates({ store, firmware, now, policy, registered: (id) => !!(devices.get(id) || {}).registeredAt });
  const router = express.Router();
  router.use(['/api/go/readers', '/api/reader', '/api/backoffice/readers', '/api/go/credentials', '/api/backoffice/credentials', '/api/go/audit', '/api/backoffice/reader-audit', '/api/backoffice/reader-checkins', '/api/backoffice/reader-sun-keys'], readerRateLimit(limit));
  const terminal = requireTerminal(secret);
  const signedIn = requireAuth(secret);
  const backOffice = async (req, res, next) => {
    try {
      req.office = await officeOf(req.user);
      if (!req.office) return res.status(403).json({ error: 'Which venue?' });
      next();
    } catch (e) {
      next(e);
    }
  };
  /** The venue's Go devices as people read them: a reader is named after the one it was paired with. */
  const named = async (req, res, next) => {
    req.goNames = await goDeviceNames(pool, req.office);
    next();
  };
  /** code -> { office, until } */
  const codes = new Map();
  const json = express.json({ limit: '8kb' });

  /** office -> reader id -> { name, device, fw, local, seen, jobs: Map, waiters: [] } */
  const venues = new Map();
  const readersOf = (office) => {
    if (!venues.has(office)) venues.set(office, new Map());
    return venues.get(office);
  };
  const readerFor = (office, id) => {
    const all = readersOf(office);
    if (!all.has(id)) all.set(id, { id, office, name: (store.get(office, id) || {}).name || 'Vesopa Reader', jobs: new Map(), waiters: [], cancelling: new Map(), seen: 0, logs: [], logSeq: 0, history: [] });
    return all.get(id);
  };
  const prune = (reader) => {
    const t = now();
    for (const [jid, job] of reader.jobs) if (t - job.at > (job.kind === 'bank' ? BANK_JOB_MS : JOB_MS)) reader.jobs.delete(jid);
  };
  const nextJob = (reader) => [...reader.jobs.values()].find((j) => j.state === 'pending');
  const socketOpen = (reader) => !!(reader.socket && reader.socket.readyState === reader.socket.OPEN);
  const jobBody = (job) => {
    // A phone that taps the reader opens the link (firmware 0.13.0): the reader needs to know no more.
    if (job.kind === 'bank') return { id: job.id, kind: 'link', url: job.link, amount_minor: job.amount_minor, currency: job.currency, test: true };
    const m = { id: job.id, kind: job.kind, amount_minor: job.amount_minor, currency: job.currency, test: true };
    if (job.kind === 'identify') { m.purpose = job.purpose; if (job.prompt) m.prompt = job.prompt; }
    if (job.kind === 'write') Object.assign(m, { url: job.write.erase ? '' : urlOf(job.write.token), replace: job.write.replace });
    return m;
  };
  const jobMessage = (job) => ({ t: 'job', ...jobBody(job) });
  const sendTo = (reader, msg) => {
    try {
      if (socketOpen(reader)) { reader.socket.send(JSON.stringify(msg)); return true; }
    } catch {
      // Going away; the heartbeat ends it.
    }
    return false;
  };
  const wake = (reader) => {
    // The live link first: the job is on its way the moment it exists.
    if (socketOpen(reader)) {
      // Cancelled a moment ago and the reader has not said it let go: it would answer a new job "busy".
      if (nextJob(reader) && [...reader.cancelling.values()].some((c) => Date.now() - c.since < LET_GO_MS)) {
        clearTimeout(reader.letGo);
        reader.letGo = setTimeout(() => wake(reader), 200);
        reader.letGo.unref?.();
        return;
      }
      for (const job of reader.jobs.values()) {
        if (job.state === 'pending' && sendTo(reader, jobMessage(job))) job.state = 'sent';
      }
      return;
    }
    const job = nextJob(reader);
    if (!job) return;
    const w = reader.waiters.shift();
    if (w) w(job);
  };

  /** The reader's own token, from an Authorization header: { office, readerId } or null. */
  function readerOf(header) {
    const h = String(header || '');
    const token = h.startsWith('Bearer ') ? h.slice(7) : '';
    try {
      const c = jwt.verify(token, secret);
      if (c.scope !== 'reader' || !c.office || !ID.test(c.reader || '')) return null;
      // Removed from the venue, or a token from before it was paired again.
      if (!store.allows(c.office, c.reader, (Number(c.iat) || 0) * 1000)) return null;
      return { office: c.office, readerId: c.reader };
    } catch {
      return null;
    }
  }

  /** The reader's own token: which venue and which reader, nothing more. */
  function requireReader(req, res, next) {
    const who = readerOf(req.headers.authorization);
    if (!who) return res.status(401).json({ error: 'This reader is not paired with a venue (or was removed). Pair it again.' });
    req.office = who.office;
    req.readerId = who.readerId;
    next();
  }

  /** "Update automatically" on or off, for one of the venue's readers. */
  function setAuto(office, id, on) {
    const row = store.get(office, id);
    if (!row || row.revokedAt) return false;
    store.setUpdate(office, id, { autoUpdate: on === true });
    return true;
  }

  /** Update pressed (the back office or Vesopa Go): answers like a route. */
  function startUpdate(office, id, res) {
    const reader = readersOf(office).get(id);
    const bad = updates.request(reader, !!reader && now() - reader.seen <= ALIVE_MS);
    if (bad) return res.status(bad[0]).json({ error: bad[1] });
    // On the live link it starts now; a reader without it asks at its next hello.
    if (socketOpen(reader)) {
      const offer = updates.take(reader);
      if (offer) sendTo(reader, { t: 'update', ...offer });
    }
    return res.json({ ok: true, update: updates.view(store.get(office, id), reader) });
  }

  /** Hello from a reader: firmware and address. The jobs the clerk cancelled while it had them. */
  function takeHello(reader, b) {
    reader.seen = now();
    reader.fw = clamp(b.fw, 24) || reader.fw;
    reader.passes = !!b.passes;
    reader.smartTap = !!b.gst;    // 0.12.0: reads Google Wallet cards
    reader.whose = !!b.whose;     // 0.12.2: asks whose card it is on Go's own reads over the Wi-Fi
    reader.writes = !!b.write;    // 0.12.0: writes cards
    const ip = clamp(b.ip, 15);
    const port = Number(b.port);
    reader.local = IPV4.test(ip) && Number.isInteger(port) && port > 0 && port < 65536 ? { ip, port } : null;
    devices.hello(reader.id, { office: reader.office, fw: reader.fw, ip: reader.local && reader.local.ip, board: b.board });
    // Told again at every hello until the reader has answered, in case the first word was lost.
    for (const [id, c] of reader.cancelling) if (now() - c.at > JOB_MS) reader.cancelling.delete(id);
    return [...reader.cancelling.keys()];
  }

  /** A read, for admin.vesopa.com. The whole card number shows at a test venue only (reader_devices.js). */
  function logRead(reader, source, { number, card, ...r }) {
    devices.noteRead(reader.id, { office: reader.office, fw: reader.fw, source, card: number ? (isTestOffice(reader.office) ? number : masked(number)) : card, ...r });
  }

  function logJob(reader, job) {
    const r = job.result || {};
    if (['cancelled', 'timeout'].includes(r.status)) return;
    const c = r.card || {};
    const cred = job.credential || {};
    const card = c.last4 ? `${c.scheme || 'card'} •••• ${c.last4}${c.wallet ? ' (phone)' : ''}` : cred.uid || (['uid', 'phone'].includes(cred.type) ? cred.value : null) || c.uid || null;
    logRead(reader, job.kind, {
      kind: job.kind === 'pay' || job.kind === 'bank' ? 'bank' : job.kind === 'write' ? 'write' : READ_KINDS[cred.type] || READ_KINDS[(r.credential || {}).type] || (c.phone ? 'phone' : c.uid ? 'card' : 'none'),
      outcome: r.outcome || r.status, reason: r.reason, message: r.message, number: job.identity, card,
    });
  }

  /** A finished job, kept for the back office's list of recent results. */
  function remember(reader, job) {
    logJob(reader, job);
    reader.usedAt = now();
    reader.history.unshift({ id: job.id, kind: job.kind, purpose: job.purpose, amount_minor: job.amount_minor, at: new Date(now()).toISOString(), result: job.result });
    if (reader.history.length > 20) reader.history.length = 20;
  }

  /**
   * An approved test payment, run again in Stripe's sandbox (owner, 2026-12-08,
   * reader_stripe_test.js): job.result.stripe goes pending -> succeeded (or
   * whatever Stripe says) or error, with the PaymentIntent's id. Never real
   * money; nothing happens on a server without a Stripe test key.
   */
  function startStripeTest(reader, job) {
    if (job.kind !== 'pay' || !job.result || job.result.status !== 'approved' || job.result.stripe || !stripeTest.enabled()) return;
    const result = job.result;
    result.stripe = { state: 'pending', test: true };
    Promise.resolve()
      .then(() => stripeTest.createTestPayment({
        office: reader.office, readerId: reader.id, jobId: job.id, amountMinor: job.amount_minor, currency: job.currency, card: result.card || {},
      }))
      .then((pi) => {
        result.stripe = {
          state: pi.status || 'unknown', test: true, id: pi.id, amount: pi.amount, currency: pi.currency,
          dashboard: `https://dashboard.stripe.com/test/payments/${pi.id}`,
        };
      })
      .catch((e) => {
        result.stripe = { state: 'error', test: true, message: clamp(e && e.message, 140) || 'Stripe did not answer' };
      });
  }

  /** Refunds a job's sandbox payment: answers like a route. */
  async function refundStripeTest(reader, job, res) {
    const st = job && job.result && job.result.stripe;
    if (!st || !st.id) return res.status(404).json({ error: 'This job has no Stripe test payment.' });
    if (st.state === 'refunded') return res.json({ job: publicJob(job) });
    if (st.state !== 'succeeded') return res.status(409).json({ error: 'Only a succeeded test payment can be refunded.' });
    try {
      const r = await stripeTest.refundTestPayment(st.id);
      st.state = r.status === 'succeeded' || r.status === 'pending' ? 'refunded' : st.state;
      st.refund = r.id;
      return res.json({ job: publicJob(job) });
    } catch (e) {
      return res.status(502).json({ error: clamp(e && e.message, 140) || 'Stripe did not answer' });
    }
  }

  // ---- Pay by bank, sandbox only (reader_bank.js) ---------------------------

  const bankOpen = (job) => job.state !== 'done';
  /** The reader stops offering the link; the payment itself goes on. */
  function takeLinkBack(reader, job) {
    if (job.tap !== 'on') return;
    job.tap = 'off';
    if (job.state === 'pending') { job.state = 'sent'; return; }
    reader.cancelling.set(job.id, { at: now(), since: Date.now() });
    sendTo(reader, { t: 'cancel', id: job.id });
  }
  /** What the reader says of a link it offered. It is not how the payment went: the QR code still works. */
  function linkResult(reader, job, b) {
    reader.seen = now();
    job.tap = 'off';
    if (b && b.status === 'error') job.tapNote = clamp(b.message, 140) || 'The reader could not offer the link';
    return null;
  }
  function endBank(reader, job, result) {
    takeLinkBack(reader, job);
    job.state = 'done';
    job.result = { test: true, ...result };
    remember(reader, job);
    // Heard and seen at the reader too: one short beep for paid, three for not.
    if (['approved', 'declined'].includes(result.status) && job.newReader) sendTo(reader, { t: 'beep', outcome: result.status === 'approved' ? 'ok' : 'refused' });
  }
  const BANK_ENDS = {
    paid: (s) => ({ status: 'approved', bank: { reference: clamp(s.reference, 60), status: clamp(s.bank_status, 12) } }),
    refused: () => ({ status: 'declined', message: 'Not approved at the bank' }),
    unsure: () => ({ status: 'error', message: 'The bank did not say whether it was paid' }),
    expired: () => ({ status: 'timeout', message: 'Nobody paid in ten minutes' }),
    cancelled: () => ({ status: 'cancelled' }),
  };
  function watchBank(reader, job) {
    const look = async () => {
      if (!bankOpen(job)) return;
      let s;
      try { s = await bank.status(job.bankId); } catch (e) {
        // 404: that site restarted and forgot it, so it can no longer be paid. Anything else: ask again.
        if (e.status === 404) s = { status: 'expired' };
      }
      if (!bankOpen(job)) return;
      if (s) {
        if (BANK_ENDS[s.status]) return endBank(reader, job, BANK_ENDS[s.status](s));
        job.step = s.status;
        if (s.status !== 'waiting') takeLinkBack(reader, job);
      }
      if (Date.now() - job.since > BANK_JOB_MS) return endBank(reader, job, BANK_ENDS.unsure());
      setTimeout(look, bankPollMs).unref?.();
    };
    setTimeout(look, bankPollMs).unref?.();
  }
  /** Over at once for whoever pressed Cancel, unless the customer had already paid: then it says so. */
  function cancelBank(reader, job) {
    takeLinkBack(reader, job);
    job.state = 'done';
    job.result = { status: 'cancelled', test: true };
    const settle = (tries) => bank.cancel(job.bankId).then((s) => {
      if (s.status === 'paying' && tries) { setTimeout(() => settle(tries - 1), bankPollMs).unref?.(); return; }
      if (s.status !== 'cancelled' && BANK_ENDS[s.status]) endBank(reader, job, BANK_ENDS[s.status](s));
      else remember(reader, job);
    }).catch((e) => {
      if (e.status !== 404 && tries) { setTimeout(() => settle(tries - 1), bankPollMs).unref?.(); return; }
      remember(reader, job);
    });
    settle(10);
  }
  async function addBankJob(office, id, jid, amount, res) {
    if (!isTestOffice(office)) return res.status(403).json({ error: 'Pay by bank is only at a test venue for now (The Vesopa Kitchen).' });
    if (!bank.enabled()) return res.status(503).json({ error: 'Pay by bank is not set up on this server.' });
    const reader = readersOf(office).get(id);
    reader.asking = reader.asking || new Set();
    if (reader.asking.has(jid)) return res.status(409).json({ error: 'That payment is being started.' });
    reader.asking.add(jid);
    let made;
    try {
      made = await bank.create({ amountMinor: amount, shop: clamp(await venueName(office), 60) || 'Vesopa Demo' });
    } catch (e) {
      console.warn('[vesopa_reader] pay by bank:', e.message);
      return res.status(502).json({ error: 'The pay by bank site did not answer. Try again.' });
    } finally {
      reader.asking.delete(jid);
    }
    // The reader offers the link from 0.13.0 on; with an older one, or one that is busy, there is the QR code.
    const newReader = !newer('0.13.0', reader.fw || '0.0.0');
    const free = ![...reader.jobs.values()].some((j) => j.state !== 'done');
    const tap = newReader && free ? 'on' : 'off';
    const job = {
      id: jid, kind: 'bank', amount_minor: amount, currency: 'GBP', state: tap === 'on' ? 'pending' : 'sent', at: now(), since: Date.now(),
      bankId: made.id, link: made.link, step: 'waiting', tap, newReader,
      ...(tap === 'on' ? {} : { tapNote: newReader ? 'The reader is busy' : 'Tapping needs reader firmware 0.13.0' }),
    };
    reader.jobs.set(jid, job);
    watchBank(reader, job);
    wake(reader);
    return res.json({ ok: true, job: publicJob(job) });
  }

  /** A job's result from a reader: null when kept, else [http status, error]. */
  function takeResult(reader, jid, b) {
    const job = reader.jobs.get(clamp(jid, 40));
    // The reader has let go of a cancelled job: the next one can go to it.
    if (reader.cancelling.delete(clamp(jid, 40))) setImmediate(() => wake(reader));
    if (!job) return [404, 'No such job.'];
    // Already over: cancelled here while the reader was still reading, or told twice. What was cancelled
    // stays cancelled, except a card that was written all the same: it must be known whose it is.
    if (job.state === 'done' && !(job.kind === 'write' && b && b.status === 'written' && job.result.status === 'cancelled')) {
      reader.seen = now();
      return null;
    }
    // A tag's id or a SUN record is hex and may be all digits: it is checked on its own (cardOf, credentialOf).
    const scan = { ...(b || {}), credential: undefined, card: b && b.card && typeof b.card === 'object' ? { ...b.card, uid: undefined } : b && b.card };
    if (PANISH.test(JSON.stringify(scan))) return [400, 'A whole card number never leaves the reader.'];
    if (job.kind === 'bank') return linkResult(reader, job, b);
    const status = clamp(b.status, 12);
    if (!STATES.has(status) || (status === 'written' && job.kind !== 'write')) return [400, 'How did it go?'];
    job.result = { status, card: cardOf(b.card), message: clamp(b.message, 140) || null, test: true };
    if (job.kind === 'identify') {
      // Done once the server knows who it is (a staff card may need a query): until then 'resolving'.
      job.state = 'resolving';
      identified(reader, job, b)
        .catch((e) => { job.result.outcome = 'unknown'; job.result.reason = 'error'; console.warn('[vesopa_reader] identify:', e.message); })
        .finally(() => { job.state = 'done'; remember(reader, job); });
      reader.seen = now();
      return null;
    }
    if (job.kind === 'write' && status === 'written') {
      job.state = 'resolving';
      written(reader, job, b)
        .catch((e) => { console.warn('[vesopa_reader] a written card:', e.message); Object.assign(job.result, { status: 'error', message: 'The card was written but could not be saved here. Write it again.' }); })
        .finally(() => { job.state = 'done'; remember(reader, job); });
      reader.seen = now();
      return null;
    }
    // "Read a card" and it was a membership card of ours: say whose it is, not a number.
    const own = job.kind === 'read' && status === 'read' ? creds.credentialOf(b.credential) : null;
    if (own && OWN_CARDS.has(own.type)) {
      job.state = 'resolving';
      job.credential = own;
      job.result.credential = { type: own.type, tech: own.tech };
      ownRead(reader, own).then(({ identity, number, ...said }) => {
        job.identity = identity;
        Object.assign(job.result, said);
        // Vesopa Go takes the number as it takes the member's QR code, and words when there is none.
        if (job.go && number) job.result.card = { scheme: 'tag', uid: number };
        else if (job.go && !job.result.card) job.result.status = 'error';
        job.state = 'done';
        remember(reader, job);
      });
      reader.seen = now();
      return null;
    }
    job.state = 'done';
    remember(reader, job);
    reader.seen = now();
    startStripeTest(reader, job);
    return null;
  }

  /**
   * Whose a membership card of ours is: { outcome, holder?, identity?, reason?, message?, venue? }.
   * At a test venue (reader_test_cards.js) a card of another Vesopa venue is read too, and says whose
   * venue it is (owner, 2026-12-25: "read every venue" while testing); it never names a member there.
   */
  async function cardWho(reader, cred) {
    const { office } = reader;
    const who = cred.type === 'vas' ? await passes.check(office, cred.value)
      : cred.type === 'gst' ? await taps.check(office, reader.id, cred.value)
        : writtenWho(office, cred);
    if (who.outcome === 'ok') return who;
    if (who.outcome === 'unknown' && isTestOffice(office)) {
      const other = cred.type === 'tag' ? credentials.elsewhere(office, cred) : who.reason === 'pass_no_member' ? await venueOfCard(who.identity) : null;
      if (other && other !== office) {
        const venue = await venueName(other);
        const number = credentials.unseal(other, cred);
        return { outcome: 'unknown', reason: 'other_venue', identity: number || who.identity, ...(number ? { sealed: true } : {}), venue, message: `${venue} membership card ${OWN_WHERE[cred.type]}: ${number ? 'decrypted and ' : ''}read correctly. It belongs to ${venue}, not to this venue.` };
      }
    }
    return { ...who, message: who.outcome === 'refused' && cred.type === 'tag' ? `That card is ${who.reason}.` : OWN_TEXT[who.reason] || null };
  }

  /** A card a reader wrote: whose it is, and the number on it, decrypted (reader_tags.js). */
  function writtenWho(office, cred) {
    const who = credentials.resolve(office, cred);
    // A copy, or a card since written again, opens just as well: its number is not used.
    const number = who.holder ? credentials.unseal(office, cred) : null;
    return number ? { ...who, identity: number, sealed: true } : who;
  }

  /**
   * A membership card of ours on a plain "Read a card": what to say of it, and `number`, what the member's
   * QR code says, for Vesopa Go only. A number is given for a member of this venue; at a test venue also for
   * another venue's card, as admin.vesopa.com shows it there.
   */
  async function ownRead(reader, own) {
    try {
      const who = await cardWho(reader, own);
      const h = who.holder;
      const member = who.outcome === 'ok' && h && h.holder_kind === 'member';
      return {
        identity: who.identity,
        number: member ? (own.type !== 'tag' && who.identity) || await numberOf(reader.office, h.holder_id) : who.reason === 'other_venue' ? who.identity || null : null,
        // Read, and named: at a test venue that is what was asked, whichever venue it belongs to.
        outcome: who.reason === 'other_venue' ? 'ok' : who.outcome,
        ...(who.reason ? { reason: who.reason } : {}),
        ...(who.venue ? { venue: who.venue } : {}),
        ...(who.sealed ? { sealed: true } : {}),
        ...(h ? { holder: { kind: h.holder_kind, id: h.holder_id, status: h.status || 'active', ref: h.ref || null } } : {}),
        message: who.outcome === 'ok' ? `Membership card ${OWN_WHERE[own.type]}${who.sealed ? ', decrypted' : ''}: a ${h && h.holder_kind === 'staff' ? 'member of staff' : 'member'} of this venue.` : who.message || null,
      };
    } catch (e) {
      console.warn('[vesopa_reader] membership card:', e.message);
      return { outcome: 'unknown', reason: 'pass_damaged', message: PASS_TEXT.pass_damaged };
    }
  }

  /**
   * "Whose card is this?" (firmware 0.12.2): Vesopa Go asked its reader for a card over the venue's Wi-Fi,
   * so there is no job here, and only this server can open a Wallet card. The reader passes the answer on
   * to Go, sealed with their pairing key.
   */
  async function whose(reader, m) {
    const id = clamp(m.id, 8);
    const own = creds.credentialOf(m.credential);
    if (!own || !OWN_CARDS.has(own.type)) return { t: 'whose', id, outcome: 'unknown', message: PASS_TEXT.pass_damaged };
    const { identity, number, outcome, reason, message } = await ownRead(reader, own);
    reader.usedAt = now();
    logRead(reader, 'read', { kind: READ_KINDS[own.type], outcome, reason, message, number: identity, card: own.uid || null });
    return { t: 'whose', id, outcome, message, ...(number ? { number } : {}) };
  }

  /** A reader wrote (or wiped) a card: from now on it stands for whom it was asked to. */
  async function written(reader, job, b) {
    const w = job.write;
    const chip = b.credential && typeof b.credential === 'object' ? b.credential : {};
    const cred = creds.credentialOf({ type: 'tag', value: w.token, uid: chip.value, tech: chip.tech });
    if (!cred) throw new Error('no card id');
    job.credential = { type: 'uid', value: cred.uid, tech: cred.tech };
    job.result.credential = { type: 'tag', tech: cred.tech };
    const old = creds.credentialOf({ type: 'tag', value: b.old, uid: cred.uid });
    if (old && old.value !== cred.value) await credentials.forget(old);
    if (w.erase) {
      job.result.outcome = 'ok';
      job.result.message = 'The card was wiped. It can be written again.';
      return;
    }
    const out = await credentials.link(w.office, cred, { holderKind: w.holderKind, holderId: w.holderId, label: w.label, by: w.by, move: true });
    if (out.error) throw new Error(out.error);
    job.result.outcome = 'ok';
    job.result.holder = { kind: w.holderKind, id: w.holderId, status: 'active', ref: out.row.ref };
    if (w.sealed) job.result.sealed = true;
    job.result.message = `Written${w.name ? ` for ${w.name}` : ''}${w.sealed ? ', encrypted' : ''}. Tap it on a reader to check it. It can be written again or wiped.`;
  }

  /** Asks a reader to write a member's card, or to wipe one: [http status, body]. */
  async function startWrite(office, id, b, by) {
    const reader = readersOf(office).get(id);
    if (!reader || now() - reader.seen > ALIVE_MS) return [404, { error: 'That reader is not online. Is it plugged in and on the Wi-Fi?' }];
    if (!reader.writes) return [409, { error: 'This reader needs firmware 0.12.0 or newer to write cards. Update it first.' }];
    if (updates.busy(reader)) return [409, { error: 'The reader is updating. Try again in a minute.' }];
    const erase = b.erase === true;
    const holderKind = clamp(b.holder_kind, 8) || 'member';
    const holderId = clamp(b.holder_id, 64);
    // Another venue's member only from admin.vesopa.com on a test reader (reader_admin.js decides that).
    const holderOffice = b.office || office;
    if (!erase) {
      if (!creds.HOLDERS.has(holderKind) || !holderId) return [400, { error: 'Whose card should it be?' }];
      const there = holderKind === 'member' ? await customerExists(holderOffice, holderId) : await staff.get(holderOffice, holderId);
      if (!there) return [404, { error: holderKind === 'member' ? 'No such member.' : 'No such member of staff.' }];
    }
    prune(reader);
    // The member's number goes on the card encrypted; without one, random bits stand for them.
    await credentials.ready;
    const sealed = !erase && holderKind === 'member' ? credentials.seal(holderOffice, await numberOf(holderOffice, holderId)) : null;
    const jid = `wr-${crypto.randomBytes(9).toString('hex')}`;
    const job = {
      id: jid, kind: 'write', amount_minor: 0, currency: 'GBP', state: 'pending', at: now(),
      write: { token: sealed || newToken(), sealed: !!sealed, erase, replace: b.replace === true, office: holderOffice, holderKind, holderId, name: clamp(b.name, 60) || null, label: clamp(b.label, 60) || 'Written card', by },
    };
    reader.jobs.set(jid, job);
    wake(reader);
    return [200, { ok: true, job: publicJob(job) }];
  }

  /**
   * An identify job's tap: who it is (reader_credentials.js). The credential's
   * value stays with the job for a link (enrol) and never goes back out; the
   * answer carries its type and tech, and the holder when there is one.
   */
  async function identified(reader, job, b) {
    let cred = creds.credentialOf(b.credential);
    // A reader older than 0.7.0 answers an identify job as a plain read.
    if (!cred && b.card && b.card.uid) cred = creds.credentialOf({ type: b.card.phone ? 'phone' : 'uid', value: b.card.uid, tech: b.card.phone ? 'phone' : '' });
    const r = job.result;
    delete r.card;
    // An NTAG 424 DNA tap (phase 5): checked here, or taken by its plain id while the venue has no keys.
    const checked = r.status === 'read' && cred ? sun.check(reader.office, cred) : { cred };
    if (cred && !checked.cred) {
      job.credential = null;
      r.credential = { type: cred.type, tech: cred.tech };
      r.outcome = checked.outcome;
      r.reason = checked.reason;
      return;
    }
    cred = checked.cred;
    // Linking a card by hand goes by its chip, whatever is written on it.
    if (cred && cred.type === 'tag' && job.purpose === 'enrol') cred = { type: 'uid', value: cred.uid, tech: cred.tech };
    job.credential = cred;
    if (r.status !== 'read' || !cred) return;
    let who;
    if (OWN_CARDS.has(cred.type)) {
      // A member's card in Apple or Google Wallet, or one we wrote: the member found by it here.
      who = await cardWho(reader, cred);
      if (cred.type !== 'tag') cred = { ...cred, identity: who.identity };
      job.identity = who.identity;
      if (who.outcome !== 'ok') r.message = who.message || null;
      if (who.venue) r.venue = who.venue;
      if (who.sealed) r.sealed = true;
    } else who = credentials.resolve(reader.office, cred);
    // Not linked here: a staff card the back office already keeps (bo_clarks.swipe_card).
    if (who.outcome === 'unknown' && ['uid', 'tag'].includes(cred.type) && ['staff', 'any'].includes(job.purpose)) {
      const s = await staff.byCard(reader.office, cred.uid || cred.value);
      if (s) who = { outcome: 'ok', holder: { holder_kind: 'staff', holder_id: s.id, status: 'active', ref: null } };
    }
    r.credential = { type: cred.type, tech: cred.tech };
    r.outcome = who.outcome;
    if (who.reason) r.reason = who.reason;
    if (who.holder) r.holder = { kind: who.holder.holder_kind, id: who.holder.holder_id, status: who.holder.status, ref: who.holder.ref };
    if (r.holder && r.holder.kind === 'staff') {
      const row = await staff.get(reader.office, r.holder.id);
      if (row) r.holder.name = row.clark_name;
      else { r.outcome = 'unknown'; r.reason = 'staff_gone'; delete r.holder; }
    }
    if (cred.type === 'phone') r.message = 'A phone gives a new id on every tap. Use the member QR in the app instead.';
    credentials.noteTap(reader.office, reader.id, cred, job.purpose, who.outcome, who.holder);
  }

  /** The reader's role and buzzer, as the live link pushes them ({"t":"config"}); buzzer -1: none. */
  const configOf = (office, id) => {
    const row = store.get(office, id) || {};
    const c = { t: 'config', role: roles.roleOf(row.role), buzzer: row.buzzer == null ? -1 : row.buzzer };
    // Apple Wallet cards (firmware 0.11.0 on): what to ask an iPhone for.
    const live = readersOf(office).get(id);
    if (passes.enabled && live && live.passes) c.passes = passes.hashes;
    // Google Wallet cards (firmware 0.12.0 on): ask an Android phone for them.
    if (taps.enabled && live && live.smartTap) c.gst = 1;
    // Ask us whose card it is on a read Vesopa Go asked the reader for itself (firmware 0.12.2 on).
    if (live && live.whose) c.whose = 1;
    return c;
  };

  /**
   * A tap on an always-on reader (reader_roles.js). The same tap id twice (the
   * reader sent it again, its answer lost) is answered without acting again.
   */
  async function takeTap(reader, m) {
    const id = clamp(m.id, 24);
    const role = roles.roleOf((store.get(reader.office, reader.id) || {}).role);
    reader.tapIds = reader.tapIds || new Map();
    if (id && reader.tapIds.has(id)) return { ...reader.tapIds.get(id), id };
    const t = now();
    const ts = Number(m.ts) * 1000;
    // The reader's clock (NTP): believed unless it is ahead of ours, or not set (0).
    const at = Number.isFinite(ts) && ts > 1.6e12 && ts <= t + 60 * 1000 ? Math.min(ts, t) : t;
    const queued = m.queued === true;
    let r;
    if (role === 'till') r = { outcome: 'refused', reason: 'till', message: 'This reader takes taps from Vesopa Go only.' };
    else r = await roles.roleTap({ office: reader.office, readerId: reader.id, role, credential: m.credential, at, queued, credentials, staff, checkins, sun, passes: { check: (_office, _value, cred) => cardWho(reader, cred) }, now });
    const out = { t: 'tap_result', id, outcome: r.outcome, message: r.message };
    if (r.reason) out.reason = r.reason;
    if (id) {
      reader.tapIds.set(id, { t: 'tap_result', outcome: r.outcome, message: r.message });
      while (reader.tapIds.size > 500) reader.tapIds.delete(reader.tapIds.keys().next().value);
    }
    reader.usedAt = now();
    reader.taps = reader.taps || [];
    reader.taps.unshift({ at: new Date(at).toISOString(), role, outcome: r.outcome, message: r.message, queued, holder: r.holder || null });
    if (reader.taps.length > 20) reader.taps.length = 20;
    const c = creds.credentialOf(m.credential) || {};
    logRead(reader, role, { kind: READ_KINDS[c.type] || 'none', outcome: r.outcome, reason: r.reason, message: r.message, number: r.identity, card: c.uid || (['uid', 'phone'].includes(c.type) ? c.value : null) });
    return out;
  }

  /** Links the card an identify job read to a holder; answers like a route. */
  async function linkFromJob(office, readerId, jid, b, by, res) {
    const reader = readersOf(office).get(clamp(readerId, 40));
    let job = reader && reader.jobs.get(clamp(jid, 40));
    if (!job || job.kind !== 'identify' || !job.result || job.result.status !== 'read') return res.status(404).json({ error: 'Tap the card on the reader first.' });
    if (!job.credential) return res.status(400).json({ error: 'That tap gave nothing to link.' });
    const holderKind = clamp(b.holder_kind, 8) || 'member';
    const holderId = clamp(b.holder_id, 64);
    if (holderKind === 'member' && !(await customerExists(office, holderId))) return res.status(404).json({ error: 'No such member.' });
    if (holderKind === 'staff' && !(await staff.get(office, holderId))) return res.status(404).json({ error: 'No such member of staff.' });
    const out = await credentials.link(office, job.credential, { holderKind, holderId, label: b.label, by, move: b.move === true });
    if (out.error) return res.status(out.status).json({ error: out.error, holder: out.holder || undefined });
    job.result.outcome = 'ok';
    job.result.holder = { kind: out.row.holder_kind, id: out.row.holder_id, status: out.row.status, ref: out.row.ref };
    return res.json({ ok: true, credential: out.row, moved: out.moved });
  }

  /** Log lines from a reader, for the back office. A card number never reaches a log. */
  function takeLogs(reader, lines) {
    reader.seen = now();
    for (const l of (Array.isArray(lines) ? lines.slice(0, 50) : [])) {
      const line = clamp(l, 200);
      if (!line || PANISH.test(line)) continue;
      reader.logSeq += 1;
      reader.logs.push({ seq: reader.logSeq, at: now(), line });
    }
    if (reader.logs.length > LOG_LINES) reader.logs.splice(0, reader.logs.length - LOG_LINES);
  }

  /**
   * Cancel: over at once for whoever pressed it (owner, 2026-12-25: "sometimes
   * the cancel button is not working"), whether or not the reader is quick to
   * hear. The reader is told down the live link, and at every hello until it
   * has answered.
   */
  function cancelJob(reader, job) {
    if (job.state !== 'pending' && job.state !== 'sent') return;
    if (job.kind === 'bank') { cancelBank(reader, job); return; }
    const held = job.state === 'sent';
    job.state = 'done';
    job.result = { status: 'cancelled', test: true };
    remember(reader, job);
    if (!held) return;
    reader.cancelling.set(job.id, { at: now(), since: Date.now() });
    sendTo(reader, { t: 'cancel', id: job.id });
  }

  const publicJob = (job) => ({
    id: job.id, kind: job.kind, amount_minor: job.amount_minor, currency: job.currency, test: true,
    ...(job.kind === 'identify' ? { purpose: job.purpose } : {}),
    ...(job.kind === 'bank' ? { link: job.link, step: job.step, tap: job.tap, tap_note: job.tapNote || null } : {}),
    state: job.state, result: job.result || null,
  });

  // ---- Vesopa Go ----------------------------------------------------------

  /** A token for a reader just paired, counted from now (`iat`, the real clock). */
  async function pairReader(office, id, name, by) {
    const at = Math.floor(Date.now() / 1000) * 1000;
    await store.pair(office, id, name, by, at);
    return jwt.sign({ scope: 'reader', office, reader: id, iat: at / 1000 }, secret, { expiresIn: '730d' });
  }

  router.post('/api/go/readers/pair', terminal, json, async (req, res, next) => {
    try {
      const b = req.body || {};
      const id = clamp(b.reader_id, 40);
      if (!ID.test(id)) return res.status(400).json({ error: 'Which reader?' });
      const reader = readerFor(req.office, id);
      reader.name = clamp(b.name, 60) || reader.name;
      reader.device = clamp(b.device_id, 64) || null;
      const token = await pairReader(req.office, id, reader.name, `Vesopa Go ${reader.device || ''}`.trim());
      res.json({ ok: true, token });
    } catch (e) {
      next(e);
    }
  });

  router.get('/api/go/readers', terminal, named, (req, res) => {
    const t = now();
    res.set('Cache-Control', 'no-store');
    res.json({
      readers: [...readersOf(req.office)].map(([id, r]) => ({
        reader_id: id, name: req.goNames.of(r.name), device_id: r.device || null, fw: r.fw || null, local: r.local || null,
        online: t - r.seen <= ALIVE_MS, polling: r.polledAt != null && t - r.polledAt <= ALIVE_MS,
        live: socketOpen(r),
        update: updates.view(store.get(req.office, id) || {}, r),
      })),
    });
  });

  /** A job for a reader of this venue; answers like the route. go: from Vesopa Go itself. */
  function addJob(office, id, b, res, { go = false, bankToo = false } = {}) {
    const kind = clamp(b.kind, 8);
    const jid = clamp(b.id, 40);
    if (!ID.test(id) || !ID.test(jid) || !(KINDS.has(kind) || (bankToo && kind === 'bank'))) return res.status(400).json({ error: 'Which job?' });
    const amount = Number(b.amount_minor);
    const purpose = clamp(b.purpose, 8) || 'any';
    if (kind === 'identify' && !creds.PURPOSES.has(purpose)) return res.status(400).json({ error: 'What is the tap for?' });
    if (['pay', 'bank'].includes(kind) && !(Number.isInteger(amount) && amount > 0 && amount <= 1000000)) {
      return res.status(400).json({ error: 'How much?' });
    }
    const reader = readersOf(office).get(id);
    if (!reader || now() - reader.seen > ALIVE_MS) {
      return res.status(404).json({ error: 'That reader is not online. Is it plugged in and on the Wi-Fi?' });
    }
    if (updates.busy(reader)) return res.status(409).json({ error: 'The reader is updating. Try again in a minute.' });
    prune(reader);
    if (kind === 'bank' && !reader.jobs.has(jid)) return addBankJob(office, id, jid, amount, res);
    if (!reader.jobs.has(jid)) {
      reader.jobs.set(jid, {
        id: jid, kind, amount_minor: kind === 'pay' ? amount : 0,
        currency: /^[A-Z]{3}$/.test(clamp(b.currency, 3)) ? clamp(b.currency, 3) : 'GBP',
        state: 'pending', at: now(), go,
        ...(kind === 'identify' ? { purpose, prompt: clamp(b.prompt, 60).replace(/[^\x20-\x7E£]/g, '') || null } : {}),
      });
    }
    wake(reader);
    return res.json({ ok: true, job: publicJob(reader.jobs.get(jid)) });
  }

  router.post('/api/go/readers/:id/jobs', terminal, json, (req, res) => addJob(req.office, clamp(req.params.id, 40), req.body || {}, res, { go: true }));

  router.post('/api/go/readers/:id/update', terminal, (req, res) => startUpdate(req.office, clamp(req.params.id, 40), res));

  router.post('/api/go/readers/:id/auto-update', terminal, json, (req, res) => {
    const id = clamp(req.params.id, 40);
    if (!setAuto(req.office, id, (req.body || {}).on)) return res.status(404).json({ error: 'No such reader.' });
    res.json({ ok: true, update: updates.view(store.get(req.office, id), readersOf(req.office).get(id)) });
  });

  router.get('/api/go/readers/:id/jobs/:job', terminal, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    const job = reader && reader.jobs.get(clamp(req.params.job, 40));
    res.set('Cache-Control', 'no-store');
    if (!job) return res.status(404).json({ error: 'No such job.' });
    res.json({ job: publicJob(job) });
  });

  router.post('/api/go/readers/:id/jobs/:job/cancel', terminal, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    const job = reader && reader.jobs.get(clamp(req.params.job, 40));
    if (!job) return res.status(404).json({ error: 'No such job.' });
    cancelJob(reader, job);
    res.json({ job: publicJob(job) });
  });

  /**
   * A test payment Go took on its reader over the Wi-Fi (the server never saw
   * the job): kept like one that came through here, and run in Stripe's
   * sandbox the same way.
   */
  router.post('/api/go/readers/:id/stripe-test', terminal, json, async (req, res, next) => {
    try {
      const id = clamp(req.params.id, 40);
      const b = req.body || {};
      const jid = clamp(b.job_id, 40);
      const amount = Number(b.amount_minor);
      if (!ID.test(id) || !ID.test(jid) || !(Number.isInteger(amount) && amount > 0 && amount <= 1000000)) {
        return res.status(400).json({ error: 'Which payment?' });
      }
      if (PANISH.test(JSON.stringify(b))) return res.status(400).json({ error: 'A whole card number never leaves the reader.' });
      await store.ready;
      if (!store.get(req.office, id)) return res.status(404).json({ error: 'No such reader at this venue.' });
      if (!stripeTest.enabled()) return res.status(503).json({ error: 'Stripe test mode is not set up on this server.' });
      const reader = readerFor(req.office, id);
      prune(reader);
      let job = reader.jobs.get(jid);
      if (!job) {
        job = {
          id: jid, kind: 'pay', amount_minor: amount,
          currency: /^[A-Z]{3}$/.test(clamp(b.currency, 3)) ? clamp(b.currency, 3) : 'GBP',
          state: 'done', at: now(), via: 'wifi',
          result: { status: 'approved', card: cardOf(b.card), message: null, test: true },
        };
        reader.jobs.set(jid, job);
        remember(reader, job);
      }
      startStripeTest(reader, job);
      res.json({ job: publicJob(job) });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/go/readers/:id/jobs/:job/refund', terminal, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    const job = reader && reader.jobs.get(clamp(req.params.job, 40));
    if (!job) return res.status(404).json({ error: 'No such job.' });
    return refundStripeTest(reader, job, res);
  });

  // What a phone shows when it taps a card a reader wrote (reader_tags.js).
  router.get('/mc/:token', memberCardPage);

  // ---- The reader ---------------------------------------------------------

  /** The member of staff an identify job named, or answers like a route and returns null. */
  function staffFromJob(office, readerId, jid, res) {
    const reader = readersOf(office).get(clamp(readerId, 40));
    const job = reader && reader.jobs.get(clamp(jid, 40));
    if (!job || job.kind !== 'identify' || job.state !== 'done' || !job.result) { res.status(404).json({ error: 'Tap the staff card on the reader first.' }); return null; }
    const h = job.result.holder;
    if (job.result.outcome === 'refused') { res.status(403).json({ error: `This card is ${job.result.reason || 'blocked'}.` }); return null; }
    if (!h || h.kind !== 'staff') { res.status(404).json({ error: 'That is not a staff card.' }); return null; }
    if (job.used) { res.status(409).json({ error: 'That tap was already used. Tap again.' }); return null; }
    return { reader, job, staffId: h.id, name: h.name || null };
  }

  // Clock in or out with a staff card (phase 3; the Staff clock role uses it too, phase 4).
  router.post('/api/go/readers/:id/jobs/:job/clock', terminal, json, async (req, res, next) => {
    try {
      const got = staffFromJob(req.office, req.params.id, req.params.job, res);
      if (!got) return;
      got.job.used = true;
      const out = await staff.clock(req.office, { id: got.staffId, name: got.name }, clamp((req.body || {}).terminal, 60) || `Vesopa Reader ${got.reader.id}`);
      res.json({ ...out, staff: { id: got.staffId, name: got.name } });
    } catch (e) { next(e); }
  });

  // Manager approval by card: the server checks the approver's keys and logs it.
  router.post('/api/go/readers/:id/jobs/:job/approve', terminal, json, async (req, res, next) => {
    try {
      const b = req.body || {};
      const action = Object.prototype.hasOwnProperty.call(staffCards.ACTIONS, clamp(b.action, 16)) ? clamp(b.action, 16) : 'other';
      const got = staffFromJob(req.office, req.params.id, req.params.job, res);
      if (!got) return;
      const row = await staff.get(req.office, got.staffId);
      if (!staffCards.mayApprove(row, action)) return res.status(403).json({ error: `${got.name || 'That member of staff'} cannot approve that.` });
      got.job.used = true;
      await staff.audit(req.office, {
        action, askedBy: clamp(b.asked_by, 120), approvedById: Number(got.staffId), approvedBy: got.name, via: 'card',
        readerId: got.reader.id, detail: clamp(b.detail, 200).replace(/(?:\d[ -]?){12,}/g, '…'),
      });
      res.json({ ok: true, approver: { id: got.staffId, name: got.name } });
    } catch (e) { next(e); }
  });

  // An approval by PIN, logged the same way (Go checks the PIN against the staff list it holds).
  router.post('/api/go/audit', terminal, json, async (req, res, next) => {
    try {
      const b = req.body || {};
      const action = Object.prototype.hasOwnProperty.call(staffCards.ACTIONS, clamp(b.action, 16)) ? clamp(b.action, 16) : 'other';
      await staff.audit(req.office, {
        action, askedBy: clamp(b.asked_by, 120), approvedById: Number(b.approved_by_id) || null, approvedBy: clamp(b.approved_by, 120),
        via: clamp(b.via, 16) === 'card' ? 'card' : 'pin', readerId: null, detail: clamp(b.detail, 200).replace(/(?:\d[ -]?){12,}/g, '…'),
      });
      res.json({ ok: true });
    } catch (e) { next(e); }
  });

  // Cards linked to people (reader_credentials.js): enrol from an identify job, list, block, unlink.
  router.post('/api/go/readers/:id/jobs/:job/link', terminal, json, (req, res, next) =>
    linkFromJob(req.office, req.params.id, req.params.job, req.body || {}, 'go', res).catch(next));
  router.get('/api/go/credentials', terminal, (req, res) => credentialList(req, res));
  router.post('/api/go/credentials/:ref/status', terminal, json, (req, res, next) => credentialStatus(req, res).catch(next));

  router.post('/api/reader/hello', requireReader, json, (req, res) => {
    const reader = readerFor(req.office, req.readerId);
    const cancel = takeHello(reader, req.body || {});
    const update = updates.hello(reader, req.body || {}, { fresh: true });
    res.json({ ok: true, cancel, config: configOf(req.office, req.readerId), ...(update ? { update } : {}) });
  });

  // Only the version readers go to now, only to a paired reader; the reader checks Vesopa's signature itself.
  router.get('/api/reader/firmware/:version', requireReader, (req, res) => {
    const goal = updates.latest();
    const l = goal && goal.version === req.params.version ? updates.file(goal.version) : null;
    if (!l) return res.status(404).json({ error: 'No such version.' });
    const reader = readerFor(req.office, req.readerId);
    reader.seen = now();
    updates.fetching(reader);
    // From 0.12.1 on a reader whose download broke off asks for the rest ("Range: bytes=N-"), not all of it again.
    const from = Number((/^bytes=(\d{1,8})-$/.exec(req.headers.range || '') || [])[1] || 0);
    if (from >= l.size) return res.status(416).json({ error: 'There is no more of it.' });
    res.status(from ? 206 : 200).set({
      'Content-Type': 'application/octet-stream', 'Content-Length': String(l.size - from), 'Cache-Control': 'no-store, no-transform', 'Accept-Ranges': 'bytes',
      ...(from ? { 'Content-Range': `bytes ${from}-${l.size - 1}/${l.size}` } : {}),
    });
    res.end(l.data.subarray(from));
  });

  router.get('/api/reader/jobs', requireReader, (req, res) => {
    const reader = readerFor(req.office, req.readerId);
    reader.seen = now();
    reader.polledAt = now();
    prune(reader);
    res.set('Cache-Control', 'no-store');
    const send = (job) => {
      job.state = 'sent';
      res.json({ job: jobBody(job) });
    };
    const ready = nextJob(reader);
    if (ready) return send(ready);
    const wait = Math.min(Math.max(Number(req.query.wait) || 0, 0), WAIT_MS / 1000) * 1000;
    if (!wait) return res.json({ job: null });
    let done = false;
    const waiter = (job) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      // null: the reader was removed from the venue while it waited.
      if (!job) return res.status(401).json({ error: 'This reader was removed from the venue. Pair it again.' });
      send(job);
    };
    const timer = setTimeout(() => {
      if (done) return;
      done = true;
      reader.waiters = reader.waiters.filter((w) => w !== waiter);
      res.json({ job: null });
    }, wait);
    reader.waiters.push(waiter);
    req.on('close', () => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      reader.waiters = reader.waiters.filter((w) => w !== waiter);
    });
  });

  router.post('/api/reader/jobs/:job/result', requireReader, json, (req, res) => {
    const bad = takeResult(readerFor(req.office, req.readerId), req.params.job, req.body || {});
    if (bad) return res.status(bad[0]).json({ error: bad[1] });
    res.json({ ok: true });
  });

  // The Vesopa Reader Sim (an Android phone acting as a reader) lists a TEST venue's cards, so a
  // tester can tap one without the plastic (reader_test_cards.js). A trading venue answers 403.
  router.get('/api/reader/test-cards', requireReader, async (req, res, next) => {
    try {
      if (!isTestOffice(req.office)) return res.status(403).json({ error: 'Test cards are only for a test venue (The Vesopa Kitchen).' });
      const list = await testCards(req.office);
      res.set('Cache-Control', 'no-store');
      res.json({ venue: req.office, ...list });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/reader/logs', requireReader, json, (req, res) => {
    takeLogs(readerFor(req.office, req.readerId), (req.body || {}).lines);
    res.json({ ok: true });
  });

  /** A reader set up over USB: the code a back-office user got, once. */
  router.post('/api/reader/claim', json, async (req, res, next) => {
    const b = req.body || {};
    const code = clamp(b.code, 6);
    const id = clamp(b.reader_id, 40);
    const c = codes.get(code);
    if (!/^\d{6}$/.test(code) || !ID.test(id) || !c || now() > c.until) {
      return res.status(403).json({ error: 'That code is not right or has run out. Get a new one in the back office, Devices.' });
    }
    codes.delete(code);
    try {
      const reader = readerFor(c.office, id);
      reader.name = clamp(b.name, 60) || reader.name;
      reader.seen = now();
      const token = await pairReader(c.office, id, reader.name, c.by);
      res.json({ ok: true, token });
    } catch (e) {
      next(e);
    }
  });

  // ---- The back office -----------------------------------------------------

  router.get('/api/backoffice/readers', signedIn, backOffice, named, async (req, res, next) => {
    try {
      await store.ready;
      const t = now();
      res.set('Cache-Control', 'no-store');
      res.json({
        readers: store.list(req.office).map((row) => {
          const r = readersOf(req.office).get(row.id) || { jobs: new Map(), history: [], seen: 0 };
          return {
            reader_id: row.id, name: req.goNames.of(row.name), fw: r.fw || null, local: r.local || null,
            paired_at: new Date(row.pairedAt).toISOString(),
            online: t - r.seen <= ALIVE_MS, seen_at: r.seen ? new Date(r.seen).toISOString() : null,
            busy: [...r.jobs.values()].some((j) => j.state !== 'done'),
            waiting: [...r.jobs.values()].filter((j) => j.state !== 'done').map(publicJob),
            recent: (r.history || []).slice(0, 10),
            live: socketOpen(r),
            role: roles.roleOf(row.role), buzzer: row.buzzer ?? null,
            wallet: passes.enabled && !!r.passes,
            google_wallet: taps.enabled && !!r.smartTap,
            writes: !!r.writes,
            pay_by_bank: isTestOffice(req.office) && bank.enabled(),
            taps: (r.taps || []).slice(0, 10),
            update: updates.view(row, r),
          };
        }).sort((a, b) => a.name.localeCompare(b.name)),
      });
    } catch (e) {
      next(e);
    }
  });

  router.patch('/api/backoffice/readers/:id', signedIn, backOffice, json, async (req, res, next) => {
    try {
      const id = clamp(req.params.id, 40);
      const b = req.body || {};
      const setup = {};
      if ('role' in b) {
        if (!roles.ROLES.includes(b.role)) return res.status(400).json({ error: 'Which role? Till, check-in, staff clock or kiosk.' });
        setup.role = b.role;
      }
      if ('buzzer' in b) {
        setup.buzzer = roles.buzzerOf(b.buzzer);
        if (setup.buzzer === undefined) return res.status(400).json({ error: `A buzzer goes on GPIO ${roles.BUZZER_PINS.join(', ')} (or none).` });
      }
      const name = 'name' in b ? clamp(b.name, 60) : null;
      const auto = typeof b.auto_update === 'boolean';
      if (name === '' || (name === null && !auto && !Object.keys(setup).length)) return res.status(400).json({ error: 'What should it be called?' });
      if (!store.get(req.office, id) || store.get(req.office, id).revokedAt) return res.status(404).json({ error: 'No such reader.' });
      if (name) await store.rename(req.office, id, name);
      if (Object.keys(setup).length) await store.setup(req.office, id, setup);
      if (auto) setAuto(req.office, id, b.auto_update);
      const live = readersOf(req.office).get(id);
      if (live && name) live.name = name;
      // On the live link the reader takes its new role at once; otherwise on its next hello.
      if (live && live.roles && Object.keys(setup).length) sendTo(live, configOf(req.office, id));
      const row = store.get(req.office, id);
      res.json({ ok: true, name: row.name, role: roles.roleOf(row.role), buzzer: row.buzzer ?? null, ...(auto ? { auto_update: !!row.autoUpdate } : {}) });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/backoffice/readers/:id/write', signedIn, backOffice, json, async (req, res, next) => {
    try {
      const b = req.body || {};
      const [status, body] = await startWrite(req.office, clamp(req.params.id, 40), { erase: b.erase, replace: b.replace, holder_kind: b.holder_kind, holder_id: b.holder_id, name: b.name, label: b.label }, clamp(req.user && (req.user.email || req.user.sub), 191) || 'back office');
      res.status(status).json(body);
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/backoffice/readers/:id/update', signedIn, backOffice, (req, res) => startUpdate(req.office, clamp(req.params.id, 40), res));

  /** Remove a reader from the venue: its token is refused from now on, and its live link closed. */
  router.delete('/api/backoffice/readers/:id', signedIn, backOffice, async (req, res, next) => {
    try {
      const id = clamp(req.params.id, 40);
      if (!(await store.revoke(req.office, id, clamp(req.user && req.user.email, 190), Date.now()))) {
        return res.status(404).json({ error: 'No such reader.' });
      }
      const live = readersOf(req.office).get(id);
      if (live) {
        for (const job of live.jobs.values()) cancelJob(live, job);
        try {
          if (live.socket) live.socket.close(4001, 'removed');
        } catch {
          // already going
        }
        for (const w of live.waiters) w(null);
        readersOf(req.office).delete(id);
      }
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.post('/api/backoffice/readers/:id/jobs/:job/cancel', signedIn, backOffice, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    const job = reader && reader.jobs.get(clamp(req.params.job, 40));
    if (!job) return res.status(404).json({ error: 'No such job.' });
    cancelJob(reader, job);
    res.json({ job: publicJob(job) });
  });

  router.get('/api/backoffice/readers/:id/logs', signedIn, backOffice, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    res.set('Cache-Control', 'no-store');
    if (!reader) return res.status(404).json({ error: 'No such reader.' });
    const after = Number(req.query.after) || 0;
    res.json({ logs: reader.logs.filter((l) => l.seq > after).map((l) => ({ seq: l.seq, at: new Date(l.at).toISOString(), line: l.line })), seq: reader.logSeq });
  });

  router.post('/api/backoffice/readers/code', signedIn, backOffice, (req, res) => {
    for (const [k, c] of codes) if (now() > c.until) codes.delete(k);
    let code;
    do code = String(crypto.randomInt(0, 1000000)).padStart(6, '0'); while (codes.has(code));
    const until = now() + CODE_MS;
    codes.set(code, { office: req.office, until, by: clamp(req.user && req.user.email, 190) || null });
    res.json({ code, expires_at: new Date(until).toISOString() });
  });

  router.post('/api/backoffice/readers/:id/jobs', signedIn, backOffice, json, (req, res, next) => Promise.resolve(addJob(req.office, clamp(req.params.id, 40), req.body || {}, res, { bankToo: true })).catch(next));

  // The link as a QR code, for the customer to scan at the counter.
  router.get('/api/backoffice/readers/:id/jobs/:job/qr', signedIn, backOffice, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    const job = reader && reader.jobs.get(clamp(req.params.job, 40));
    if (!job || job.kind !== 'bank') return res.status(404).json({ error: 'No such job.' });
    res.set('Cache-Control', 'no-store').json({ svg: qr.svg(job.link, { size: 220 }) });
  });

  router.get('/api/backoffice/readers/:id/jobs/:job', signedIn, backOffice, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    const job = reader && reader.jobs.get(clamp(req.params.job, 40));
    res.set('Cache-Control', 'no-store');
    if (!job) return res.status(404).json({ error: 'No such job.' });
    res.json({ job: publicJob(job) });
  });

  router.post('/api/backoffice/readers/:id/jobs/:job/refund', signedIn, backOffice, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    let job = reader && reader.jobs.get(clamp(req.params.job, 40));
    // A job from the recent list that has aged out of the live jobs.
    if (!job && reader) job = reader.history.find((h) => h.id === clamp(req.params.job, 40)) || null;
    if (!job) return res.status(404).json({ error: 'No such job.' });
    return refundStripeTest(reader, job, res);
  });

  function credentialList(req, res) {
    const kind = clamp(req.query.holder_kind, 8) || 'member';
    const id = clamp(req.query.holder_id, 64);
    if (!creds.HOLDERS.has(kind) || !id) return res.status(400).json({ error: 'Whose cards?' });
    res.set('Cache-Control', 'no-store');
    res.json({ credentials: credentials.list(req.office, kind, id) });
  }
  async function credentialStatus(req, res) {
    const out = await credentials.setStatus(req.office, req.params.ref, clamp((req.body || {}).status, 8));
    if (out.error) return res.status(out.status).json({ error: out.error });
    res.json({ credential: out.row });
  }

  router.post('/api/backoffice/readers/:id/jobs/:job/link', signedIn, backOffice, json, (req, res, next) =>
    linkFromJob(req.office, req.params.id, req.params.job, req.body || {}, clamp(req.user && (req.user.email || req.user.sub), 191) || 'back office', res).catch(next));
  router.get('/api/backoffice/credentials', signedIn, backOffice, (req, res) => credentialList(req, res));
  router.post('/api/backoffice/credentials/:ref/status', signedIn, backOffice, json, (req, res, next) => credentialStatus(req, res).catch(next));
  router.delete('/api/backoffice/credentials/:ref', signedIn, backOffice, async (req, res, next) => {
    try {
      const out = await credentials.unlink(req.office, req.params.ref);
      if (out.error) return res.status(out.status).json({ error: out.error });
      res.json({ ok: true });
    } catch (e) { next(e); }
  });
  // Secure tags (NTAG 424 DNA, phase 5): the venue's SDM keys. Set or removed, never shown again.
  router.get('/api/backoffice/reader-sun-keys', signedIn, backOffice, async (req, res) => {
    await sun.ready;
    res.set('Cache-Control', 'no-store');
    res.json(sun.status(req.office));
  });
  router.put('/api/backoffice/reader-sun-keys', signedIn, backOffice, json, async (req, res, next) => {
    try {
      const b = req.body || {};
      const out = await sun.setKeys(req.office, String(b.meta_key || '').trim(), String(b.file_key || '').trim(), clamp(req.user && req.user.email, 190));
      if (out.error) return res.status(out.status).json({ error: out.error });
      res.json(sun.status(req.office));
    } catch (e) {
      next(e);
    }
  });
  router.delete('/api/backoffice/reader-sun-keys', signedIn, backOffice, async (req, res, next) => {
    try {
      await sun.clearKeys(req.office);
      res.json(sun.status(req.office));
    } catch (e) {
      next(e);
    }
  });
  router.get('/api/backoffice/reader-checkins', signedIn, backOffice, async (req, res, next) => {
    try {
      res.set('Cache-Control', 'no-store');
      res.json({ checkins: await checkins.recent(req.office, 100) });
    } catch (e) {
      next(e);
    }
  });
  router.get('/api/backoffice/reader-audit', signedIn, backOffice, async (req, res, next) => {
    try { res.set('Cache-Control', 'no-store'); res.json({ audit: await staff.auditList(req.office) }); } catch (e) { next(e); }
  });
  router.get('/api/backoffice/credentials/:ref/taps', signedIn, backOffice, async (req, res, next) => {
    try { res.json({ taps: await credentials.taps(req.office, req.params.ref) }); } catch (e) { next(e); }
  });

  // ---- The live link (WebSocket) ------------------------------------------

  const sockets = new WebSocketServer({ noServer: true, maxPayload: 16 * 1024, perMessageDeflate: false });

  function onReaderSocket(ws, who) {
    const reader = readerFor(who.office, who.readerId);
    // One link per reader: a new one (the reader restarted) replaces the old.
    if (reader.socket && reader.socket !== ws) {
      try { reader.socket.close(4000, 'replaced'); } catch { /* already gone */ }
    }
    reader.socket = ws;
    reader.seen = now();
    ws.isAlive = true;
    let greeted = false;
    let window = Date.now();
    let count = 0;
    const reply = (msg) => { try { ws.send(JSON.stringify(msg)); } catch { /* going away */ } };
    ws.on('pong', () => { ws.isAlive = true; if (reader.socket === ws) reader.seen = now(); });
    ws.on('close', () => { if (reader.socket === ws) reader.socket = null; });
    ws.on('error', () => { if (reader.socket === ws) reader.socket = null; });
    ws.on('message', (raw, isBinary) => {
      // The same ceiling as the HTTP routes: only a runaway client meets it.
      if (Date.now() - window > 60 * 1000) { window = Date.now(); count = 0; }
      if (++count > SOCKET_MESSAGES_PER_MIN) return ws.close(1008, 'too many messages');
      if (isBinary) return;
      let m;
      try { m = JSON.parse(raw.toString()); } catch { return; }
      if (!m || typeof m !== 'object') return;
      ws.isAlive = true;
      if (m.t === 'hello') {
        reply({ t: 'hello', cancel: takeHello(reader, m) });
        // A reader that knows roles (0.8.0 on) says so; an older one is left as it was.
        if (m.roles) { reader.roles = true; reply(configOf(reader.office, reader.id)); }
        const offer = updates.hello(reader, m, { fresh: !greeted });
        greeted = true;
        if (offer) return reply({ t: 'update', ...offer });
        prune(reader);
        wake(reader);
      } else if (m.t === 'tap') {
        // One at a time per reader, in the order they came: a queue of clock taps is replayed in order.
        reader.tapChain = (reader.tapChain || Promise.resolve()).then(() => takeTap(reader, m)).then(reply, (e) => {
          console.warn('[vesopa_reader] a tap failed:', e.message);
          reply({ t: 'tap_result', id: clamp(m.id, 24), outcome: 'unknown', reason: 'server', message: 'The server could not take that tap.', retry: true });
        });
      } else if (m.t === 'gtap') {
        // A Google Wallet phone is on the reader now: its commands go back at once.
        reply({ t: 'gtap', id: clamp(m.id, 8), ...taps.start(reader.office, reader.id, clamp(m.id, 8), clamp(m.select, 700)) });
      } else if (m.t === 'whose') {
        whose(reader, m).then(reply, (e) => console.warn('[vesopa_reader] whose card:', e.message));
      } else if (m.t === 'log') {
        takeLogs(reader, m.lines);
      } else if (m.t === 'result') {
        const id = clamp(m.id, 40);
        const bad = takeResult(reader, id, m);
        reply(bad ? { t: 'error', id, error: bad[1] } : { t: 'ack', id });
      }
      // Anything else is ignored, so a newer reader is never cut off for it.
    });
    wake(reader);
  }

  // A paired reader silent for five minutes: the venue's people are told once
  // (src/bo_push.js), and again only after it has been back.
  const OFFLINE_MS = 5 * 60 * 1000;
  const quiet = setInterval(() => {
    if (!pool) return;
    const t = now();
    for (const all of venues.values()) {
      for (const reader of all.values()) {
        if (!reader.seen) continue;
        if (t - reader.seen <= ALIVE_MS) { reader.offlineTold = false; continue; }
        if (reader.offlineTold || t - reader.seen < OFFLINE_MS) continue;
        if (!store.get(reader.office, reader.id)) continue; // removed from the venue
        reader.offlineTold = true;
        require('./bo_push').readerOffline(pool, reader, Math.round((t - reader.seen) / 60000));
      }
    }
  }, 60 * 1000);
  quiet.unref?.();

  const heartbeat = setInterval(() => {
    for (const ws of sockets.clients) {
      if (ws.isAlive === false) { ws.terminate(); continue; }
      ws.isAlive = false;
      try { ws.ping(); } catch { /* the next tick ends it */ }
    }
  }, PING_MS);
  heartbeat.unref?.();

  // ---- admin.vesopa.com: every reader, registered once (reader_admin.js) -----
  router.use(readerAdminRoutes({
    signedIn, limit: readerRateLimit({ max: 1200 }), pool, now, devices, updates, policy, store, credentials, isTestOffice, venueName, findMembers,
    keys: () => ({ google: taps.enabled ? taps.config : null, apple: passes.describe && passes.enabled ? passes.describe() : null }),
    live: (office, id) => readersOf(office).get(id) || null,
    alive: (reader) => !!reader && now() - reader.seen <= ALIVE_MS,
    socketOpen, publicJob, addJob, startWrite, startUpdate, cancelJob, setAuto,
    /** Its name at the venue, its role and its buzzer, as the back office sets them. */
    async setUp(office, id, change) {
      if (!store.get(office, id) || store.get(office, id).revokedAt) return false;
      if (change.name) await store.rename(office, id, change.name);
      const setup = {};
      if (change.role !== undefined) setup.role = change.role;
      if (change.buzzer !== undefined) setup.buzzer = change.buzzer;
      if (Object.keys(setup).length) await store.setup(office, id, setup);
      const reader = readersOf(office).get(id);
      if (reader && change.name) reader.name = change.name;
      if (reader && reader.roles && Object.keys(setup).length) sendTo(reader, configOf(office, id));
      return true;
    },
  }));

  /**
   * For the HTTP server's 'upgrade' event: takes the reader's live link and
   * answers true, or false when the request is for something else.
   */
  router.upgrade = (req, socket, head) => {
    const path = String(req.url || '').split('?')[0];
    if (path !== SOCKET_PATH) return false;
    const who = readerOf(req.headers.authorization);
    if (!who) {
      socket.write('HTTP/1.1 401 Unauthorized\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
      socket.destroy();
      return true;
    }
    sockets.handleUpgrade(req, socket, head, (ws) => onReaderSocket(ws, who));
    return true;
  };
  /**
   * For src/till_reader.js (2026-12-17): a Windows till pairs a reader by
   * tapping a card on it, then sends it payments through the routes above.
   */
  router.api = {
    online(office) {
      const t = now();
      return [...readersOf(office)]
        .filter(([, r]) => t - r.seen <= ALIVE_MS)
        .map(([id, r]) => ({ reader_id: id, name: r.name, live: socketOpen(r) }));
    },
    /** A `read` job (tap any card): the job id, or null when the reader is not online. */
    startRead(office, id) {
      const reader = readersOf(office).get(id);
      if (!reader || now() - reader.seen > ALIVE_MS || updates.busy(reader)) return null;
      prune(reader);
      const jid = crypto.randomUUID().replace(/-/g, '').slice(0, 24);
      reader.jobs.set(jid, { id: jid, kind: 'read', amount_minor: 0, currency: 'GBP', state: 'pending', at: now() });
      wake(reader);
      return jid;
    },
    job(office, id, jid) {
      const reader = readersOf(office).get(id);
      const job = reader && reader.jobs.get(jid);
      return job ? publicJob(job) : null;
    },
    cancel(office, id, jid) {
      const reader = readersOf(office).get(id);
      const job = reader && reader.jobs.get(jid);
      if (job) cancelJob(reader, job);
    },
    nameOf(office, id) {
      const r = readersOf(office).get(id);
      return (r && r.name) || (store.get(office, id) || {}).name || null;
    },
  };
  router.close = () => {
    clearInterval(heartbeat);
    for (const ws of sockets.clients) ws.terminate();
    sockets.close();
  };

  return router;
}

module.exports = { vesopaReaderRoutes, cardOf, PANISH };
