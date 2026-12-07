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
 *     POST /api/reader/hello               "I am here": firmware, address
 *     GET  /api/reader/jobs                its next job; waits up to 20 s
 *     POST /api/reader/jobs/:job/result    what the card said
 *     POST /api/reader/logs                its log lines, for the back office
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
 *     GET  /api/backoffice/readers/:id/jobs/:job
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
const jwt = require('jsonwebtoken');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');
const { requireTerminal, requireAuth } = require('./auth');

const ALIVE_MS = 30 * 1000;
const JOB_MS = 5 * 60 * 1000;
const LOG_LINES = 300;
const CODE_MS = 15 * 60 * 1000;
const WAIT_MS = 20 * 1000;
const clamp = (v, n) => String(v == null ? '' : v).trim().slice(0, n);
const ID = /^[A-Za-z0-9_-]{4,40}$/;
const IPV4 = /^(?:\d{1,3}\.){3}\d{1,3}$/;
const KINDS = new Set(['pay', 'read']);
const STATES = new Set(['approved', 'declined', 'cancelled', 'timeout', 'error', 'read']);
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

/** The venue a back-office user works in: its contact email, as the tills' tokens carry it. */
async function officeOfUser(pool, user) {
  if (pool && user && user.officeId) {
    const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [user.officeId]);
    if (o) return o.contact_email;
  }
  return user && user.email;
}

function vesopaReaderRoutes({ secret, pool = null, now = () => Date.now(), limit = {}, officeOf = (user) => officeOfUser(pool, user) }) {
  const router = express.Router();
  router.use(['/api/go/readers', '/api/reader', '/api/backoffice/readers'], readerRateLimit(limit));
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
    if (!all.has(id)) all.set(id, { name: 'Vesopa Reader', jobs: new Map(), waiters: [], seen: 0, logs: [], logSeq: 0 });
    return all.get(id);
  };
  const prune = (reader) => {
    const t = now();
    for (const [jid, job] of reader.jobs) if (t - job.at > JOB_MS) reader.jobs.delete(jid);
  };
  const nextJob = (reader) => [...reader.jobs.values()].find((j) => j.state === 'pending');
  const wake = (reader) => {
    const job = nextJob(reader);
    if (!job) return;
    const w = reader.waiters.shift();
    if (w) w(job);
  };

  /** The reader's own token: which venue and which reader, nothing more. */
  function requireReader(req, res, next) {
    const header = req.headers.authorization || '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : '';
    try {
      const c = jwt.verify(token, secret);
      if (c.scope !== 'reader' || !c.office || !ID.test(c.reader || '')) throw new Error('scope');
      req.office = c.office;
      req.readerId = c.reader;
      next();
    } catch {
      res.status(401).json({ error: 'This reader is not paired. Add it again from Vesopa Go.' });
    }
  }

  const publicJob = (job) => ({
    id: job.id, kind: job.kind, amount_minor: job.amount_minor, currency: job.currency, test: true,
    state: job.state, result: job.result || null,
  });

  // ---- Vesopa Go ----------------------------------------------------------

  router.post('/api/go/readers/pair', terminal, json, (req, res) => {
    const b = req.body || {};
    const id = clamp(b.reader_id, 40);
    if (!ID.test(id)) return res.status(400).json({ error: 'Which reader?' });
    const reader = readerFor(req.office, id);
    reader.name = clamp(b.name, 60) || reader.name;
    reader.device = clamp(b.device_id, 64) || null;
    const token = jwt.sign({ scope: 'reader', office: req.office, reader: id }, secret, { expiresIn: '730d' });
    res.json({ ok: true, token });
  });

  router.get('/api/go/readers', terminal, (req, res) => {
    const t = now();
    res.set('Cache-Control', 'no-store');
    res.json({
      readers: [...readersOf(req.office)].map(([id, r]) => ({
        reader_id: id, name: r.name, device_id: r.device || null, fw: r.fw || null, local: r.local || null,
        online: t - r.seen <= ALIVE_MS, polling: r.polledAt != null && t - r.polledAt <= ALIVE_MS,
      })),
    });
  });

  /** A job for a reader of this venue; answers like the route. */
  function addJob(office, id, b, res) {
    const kind = clamp(b.kind, 8);
    const jid = clamp(b.id, 40);
    if (!ID.test(id) || !ID.test(jid) || !KINDS.has(kind)) return res.status(400).json({ error: 'Which job?' });
    const amount = Number(b.amount_minor);
    if (kind === 'pay' && !(Number.isInteger(amount) && amount > 0 && amount <= 1000000)) {
      return res.status(400).json({ error: 'How much?' });
    }
    const reader = readersOf(office).get(id);
    if (!reader || now() - reader.seen > ALIVE_MS) {
      return res.status(404).json({ error: 'That reader is not online. Is it plugged in and on the Wi-Fi?' });
    }
    prune(reader);
    if (!reader.jobs.has(jid)) {
      reader.jobs.set(jid, {
        id: jid, kind, amount_minor: kind === 'pay' ? amount : 0,
        currency: /^[A-Z]{3}$/.test(clamp(b.currency, 3)) ? clamp(b.currency, 3) : 'GBP',
        state: 'pending', at: now(),
      });
    }
    wake(reader);
    return res.json({ ok: true, job: publicJob(reader.jobs.get(jid)) });
  }

  router.post('/api/go/readers/:id/jobs', terminal, json, (req, res) => addJob(req.office, clamp(req.params.id, 40), req.body || {}, res));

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
    if (job.state === 'pending') job.state = 'done', job.result = { status: 'cancelled' };
    else if (job.state === 'sent') job.cancel = true;
    res.json({ job: publicJob(job) });
  });

  // ---- The reader ---------------------------------------------------------

  router.post('/api/reader/hello', requireReader, json, (req, res) => {
    const b = req.body || {};
    const reader = readerFor(req.office, req.readerId);
    reader.seen = now();
    reader.fw = clamp(b.fw, 24) || reader.fw;
    const ip = clamp(b.ip, 15);
    const port = Number(b.port);
    reader.local = IPV4.test(ip) && Number.isInteger(port) && port > 0 && port < 65536 ? { ip, port } : null;
    // Jobs the clerk cancelled while the reader had them.
    const cancel = [...reader.jobs.values()].filter((j) => j.state === 'sent' && j.cancel).map((j) => j.id);
    res.json({ ok: true, cancel });
  });

  router.get('/api/reader/jobs', requireReader, (req, res) => {
    const reader = readerFor(req.office, req.readerId);
    reader.seen = now();
    reader.polledAt = now();
    prune(reader);
    res.set('Cache-Control', 'no-store');
    const send = (job) => {
      job.state = 'sent';
      res.json({ job: { id: job.id, kind: job.kind, amount_minor: job.amount_minor, currency: job.currency, test: true } });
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
    const reader = readerFor(req.office, req.readerId);
    const job = reader.jobs.get(clamp(req.params.job, 40));
    if (!job) return res.status(404).json({ error: 'No such job.' });
    const b = req.body || {};
    if (PANISH.test(JSON.stringify(b))) {
      return res.status(400).json({ error: 'A whole card number never leaves the reader.' });
    }
    const status = clamp(b.status, 12);
    if (!STATES.has(status)) return res.status(400).json({ error: 'How did it go?' });
    job.state = 'done';
    job.result = { status, card: cardOf(b.card), message: clamp(b.message, 140) || null, test: true };
    reader.seen = now();
    res.json({ ok: true });
  });

  router.post('/api/reader/logs', requireReader, json, (req, res) => {
    const reader = readerFor(req.office, req.readerId);
    reader.seen = now();
    const lines = Array.isArray((req.body || {}).lines) ? req.body.lines.slice(0, 50) : [];
    for (const l of lines) {
      const line = clamp(l, 200);
      // A card number never reaches a log, even if a reader would send one.
      if (!line || PANISH.test(line)) continue;
      reader.logSeq += 1;
      reader.logs.push({ seq: reader.logSeq, at: now(), line });
    }
    if (reader.logs.length > LOG_LINES) reader.logs.splice(0, reader.logs.length - LOG_LINES);
    res.json({ ok: true });
  });

  /** A reader set up over USB: the code a back-office user got, once. */
  router.post('/api/reader/claim', json, (req, res) => {
    const b = req.body || {};
    const code = clamp(b.code, 6);
    const id = clamp(b.reader_id, 40);
    const c = codes.get(code);
    if (!/^\d{6}$/.test(code) || !ID.test(id) || !c || now() > c.until) {
      return res.status(403).json({ error: 'That code is not right or has run out. Get a new one in the back office, Devices.' });
    }
    codes.delete(code);
    const reader = readerFor(c.office, id);
    reader.name = clamp(b.name, 60) || reader.name;
    reader.seen = now();
    const token = jwt.sign({ scope: 'reader', office: c.office, reader: id }, secret, { expiresIn: '730d' });
    res.json({ ok: true, token });
  });

  // ---- The back office -----------------------------------------------------

  router.get('/api/backoffice/readers', signedIn, backOffice, (req, res) => {
    const t = now();
    res.set('Cache-Control', 'no-store');
    res.json({
      readers: [...readersOf(req.office)].map(([id, r]) => ({
        reader_id: id, name: r.name, fw: r.fw || null, local: r.local || null,
        online: t - r.seen <= ALIVE_MS, seen_at: r.seen ? new Date(r.seen).toISOString() : null,
        busy: [...r.jobs.values()].some((j) => j.state !== 'done'),
      })),
    });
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
    codes.set(code, { office: req.office, until });
    res.json({ code, expires_at: new Date(until).toISOString() });
  });

  router.post('/api/backoffice/readers/:id/jobs', signedIn, backOffice, json, (req, res) => addJob(req.office, clamp(req.params.id, 40), req.body || {}, res));

  router.get('/api/backoffice/readers/:id/jobs/:job', signedIn, backOffice, (req, res) => {
    const reader = readersOf(req.office).get(clamp(req.params.id, 40));
    const job = reader && reader.jobs.get(clamp(req.params.job, 40));
    res.set('Cache-Control', 'no-store');
    if (!job) return res.status(404).json({ error: 'No such job.' });
    res.json({ job: publicJob(job) });
  });

  return router;
}

module.exports = { vesopaReaderRoutes, cardOf, PANISH };
