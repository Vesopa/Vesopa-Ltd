'use strict';

/**
 * Vesopa Go as a card terminal (2026-11-16).
 *
 * The owner: "I want another different system in Go to use as only Terminal,
 * can be connected from other till, like in iPad another Android can be that
 * terminal." A phone running Go in Card terminal mode does one thing: it waits
 * for a till in its venue to send an amount, takes the card with its own Tap
 * to Pay, and says how it went. The till that asked is a Windows till or
 * another Go device; both use these routes.
 *
 *   The terminal (the phone)
 *     POST /api/go/terminal/hello                 "I am here", every few
 *                                                 seconds; answers with the
 *                                                 payment waiting for it
 *     POST /api/go/terminal/requests/:id/update   where the payment has got to,
 *                                                 and how it ended
 *
 *   The till that asks
 *     GET  /api/go/terminals                      the terminals awake now
 *     POST /api/go/terminal/pay                   send one an amount
 *     GET  /api/go/terminal/requests/:id          follow it to its verdict
 *     POST /api/go/terminal/requests/:id/cancel   ask it to stop
 *
 * Every route takes a terminal token and works only inside that token's venue.
 *
 * 2026-12-15 (owner): the back office decides which tills use which terminal
 * and whether a terminal is integrated (amounts from a till), standalone (its
 * own keypad, recorded as a Go sale) or both. LAN first, this route as the
 * fallback: a till sends the same request id on both, so one never runs twice.
 *
 *   GET  /api/go/terminal/links                 a till or terminal: the venue's
 *                                               pairings and terminal modes
 *   PUT  /api/go/terminal/links/:device/till    a till: use this terminal, or not
 *   GET  /api/go/terminal-links                 the back office: the same, and
 *                                               the venue's tills to pick from
 *   PUT  /api/go/terminal-links/:device         the back office: mode, tills, tips
 *
 * Requests are written through to epos_go_terminal_requests, so a restart in
 * the middle of one no longer loses a verdict the phone has already given.
 * Each change is pushed on the socket as `go-terminal.request` (id and status
 * only: the amount stays behind the terminal token), so neither side waits
 * for its next poll.
 *
 * Nothing here moves money or records a sale. The phone's own payment goes
 * through the venue's gateway exactly as a tap on that phone always has, and
 * the till that asked records the tender exactly as it does for a card
 * machine. This is only the wire between the two.
 *
 * Kept in memory: a request lives for a minute or two, and a restart in the
 * middle of one leaves the till on "no answer, check before taking it again",
 * which is the right thing to tell a clerk who cannot know either.
 */

const crypto = require('crypto');
const express = require('express');
const { requireTerminal } = require('./auth');
const { goDeviceNames } = require('./go_device_names');
const { cardAsks, TOO_LATE } = require('./card_asks');

const ALIVE_MS = 20 * 1000;
const UNANSWERED_MS = 45 * 1000;
const RUNNING_MS = 5 * 60 * 1000;
const KEEP_MS = 60 * 60 * 1000;
const FINAL = new Set(['paid', 'declined', 'cancelled', 'failed', 'expired']);
const clamp = (v, n) => String(v == null ? '' : v).trim().slice(0, n);

const TERMINAL_MODES = ['integrated', 'standalone', 'both'];
const RECEIPTS = ['ask', 'none', 'email', 'print'];

function goTerminalRoutes({ secret, now = () => Date.now(), pool = null, broadcast = () => {}, auth = null, manager = [] }) {
  const router = express.Router();
  const asks = cardAsks(pool);
  const terminal = requireTerminal(secret);
  const json = express.json();

  /** office -> device id -> { name, seen, gateway, ready, why } */
  const awake = new Map();
  /** id -> the request */
  const requests = new Map();
  /**
   * office -> device id -> { code, till, tillName, expires } (2026-12-17): a
   * Windows till pairing this terminal as its Vesopa Reader. The terminal
   * shows the code (it rides on its next hello); the till's clerk types it.
   */
  const pairings = new Map();
  const PAIR_MS = 3 * 60 * 1000;
  const pairingFor = (office, device) => {
    const p = (pairings.get(office) || new Map()).get(device);
    if (!p) return null;
    if (now() > p.expires) { pairings.get(office).delete(device); return null; }
    return p;
  };

  // ---- the database (optional: the tests run without one) ----------------

  let ready = null;
  function ensure() {
    if (!pool) return Promise.resolve();
    ready ||= Promise.all([
      pool.query(`CREATE TABLE IF NOT EXISTS epos_go_terminal_links (
        office VARCHAR(191) NOT NULL,
        device_id VARCHAR(64) NOT NULL,
        mode VARCHAR(12) NOT NULL DEFAULT 'integrated',
        tills TEXT NULL,
        tips TINYINT(1) NOT NULL DEFAULT 0,
        receipt VARCHAR(12) NOT NULL DEFAULT 'ask',
        updated_by VARCHAR(191) NULL,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        PRIMARY KEY (office, device_id)
      )`),
      pool.query(`CREATE TABLE IF NOT EXISTS epos_go_terminal_requests (
        id VARCHAR(64) NOT NULL PRIMARY KEY,
        office VARCHAR(191) NOT NULL,
        device_id VARCHAR(64) NOT NULL,
        amount_minor INT NOT NULL,
        reference VARCHAR(80) NULL,
        from_name VARCHAR(80) NULL,
        clerk VARCHAR(80) NULL,
        status VARCHAR(16) NOT NULL,
        step VARCHAR(24) NULL,
        payment_id VARCHAR(120) NULL,
        gateway VARCHAR(24) NULL,
        card_brand VARCHAR(24) NULL,
        card_last4 VARCHAR(4) NULL,
        auth_code VARCHAR(24) NULL,
        message VARCHAR(300) NULL,
        uncertain TINYINT(1) NOT NULL DEFAULT 0,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        KEY office_device (office, device_id)
      )`),
    ]).catch((e) => { ready = null; throw e; });
    return ready;
  }

  /** Write a request through. A database hiccup never stops a payment. */
  async function persist(r) {
    if (!pool) return;
    try {
      await ensure();
      await pool.query(
        `INSERT INTO epos_go_terminal_requests
           (id, office, device_id, amount_minor, reference, from_name, clerk, status, step,
            payment_id, gateway, card_brand, card_last4, auth_code, message, uncertain)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE status = VALUES(status), step = VALUES(step),
           payment_id = VALUES(payment_id), gateway = VALUES(gateway), card_brand = VALUES(card_brand),
           card_last4 = VALUES(card_last4), auth_code = VALUES(auth_code), message = VALUES(message),
           uncertain = VALUES(uncertain)`,
        [r.id, r.office, r.device, r.amount, r.reference, r.from, r.clerk, r.status, r.step || null,
          r.paymentId || null, r.gateway || null, r.cardBrand || null, r.last4 || null, r.authCode || null,
          r.message || null, r.uncertain ? 1 : 0]);
    } catch (e) {
      console.error('[go-terminal] could not save request', r.id, e.message);
    }
  }

  /** A request this process no longer holds (a restart): read it back, final ones only matter. */
  async function recall(id, office) {
    if (!pool) return null;
    try {
      await ensure();
      const [[row]] = await pool.query(
        'SELECT * FROM epos_go_terminal_requests WHERE id = ? AND office = ?', [id, office]);
      if (!row) return null;
      const r = {
        id: row.id,
        office: row.office,
        device: row.device_id,
        amount: row.amount_minor,
        reference: row.reference,
        from: row.from_name,
        clerk: row.clerk,
        status: row.status,
        step: row.step,
        paymentId: row.payment_id,
        gateway: row.gateway,
        cardBrand: row.card_brand,
        last4: row.card_last4,
        authCode: row.auth_code,
        message: row.message,
        uncertain: row.uncertain === 1,
        created: new Date(row.created_at).getTime() || now(),
        updated: now(),
      };
      if (!FINAL.has(r.status)) {
        // It was running when the server stopped: only the phone knows.
        r.status = 'failed';
        r.uncertain = true;
        r.message = 'The server restarted during this payment. Check it before taking it again.';
        await persist(r);
      }
      requests.set(r.id, r);
      return r;
    } catch (e) {
      console.error('[go-terminal] could not read request', id, e.message);
      return null;
    }
  }

  async function find(id, office) {
    const r = requests.get(id);
    if (r) return r.office === office ? r : null;
    return recall(id, office);
  }

  /** Tell the venue's sockets something moved; they fetch the detail with their token. */
  function nudge(r) {
    try {
      broadcast({ type: 'go-terminal.request', id: r.id, device_id: r.device, status: r.status, cancel: r.cancel === true }, { office: r.office });
    } catch (_) { /* a socket problem never stops a payment */ }
  }

  function saved(r) {
    nudge(r);
    return persist(r);
  }

  const terminalsOf = (office) => {
    if (!awake.has(office)) awake.set(office, new Map());
    return awake.get(office);
  };

  function sweep() {
    const t = now();
    for (const [id, r] of requests) {
      if (FINAL.has(r.status)) {
        if (t - r.updated > KEEP_MS) requests.delete(id);
        continue;
      }
      // Sent, and the terminal never picked it up: it was asleep or out of
      // signal. Nothing was charged.
      if (r.status === 'waiting' && t - r.created > UNANSWERED_MS) {
        r.status = 'expired';
        r.message = 'The card terminal did not answer. Nothing was taken.';
        r.updated = t;
        saved(r);
      }
      // Started, then silence. Whether the card was charged is not known.
      if (r.status !== 'waiting' && t - r.updated > RUNNING_MS) {
        r.status = 'failed';
        r.uncertain = true;
        r.message = 'The card terminal stopped answering. Check it before taking the payment again.';
        r.updated = t;
        saved(r);
      }
    }
    for (const [office, devices] of awake) {
      for (const [id, d] of devices) if (t - d.seen > 10 * ALIVE_MS) devices.delete(id);
      if (!devices.size) awake.delete(office);
    }
  }

  const activeFor = (office, device) =>
    [...requests.values()].find((r) => r.office === office && r.device === device && !FINAL.has(r.status)) || null;

  const view = (r) => ({
    id: r.id,
    device_id: r.device,
    amount_minor: r.amount,
    reference: r.reference,
    from: r.from,
    clerk: r.clerk,
    status: r.status,
    step: r.step || null,
    cancel: r.cancel === true,
    payment_id: r.paymentId || null,
    gateway: r.gateway || null,
    card_brand: r.cardBrand || null,
    card_last4: r.last4 || null,
    auth_code: r.authCode || null,
    message: r.message || null,
    uncertain: r.uncertain === true,
  });

  // ---- the terminal ------------------------------------------------------

  router.post('/api/go/terminal/hello', terminal, json, async (req, res) => {
    sweep();
    const body = req.body || {};
    const device = clamp(body.device_id, 64);
    if (!device) return res.status(400).json({ error: 'device_id is required' });
    terminalsOf(req.office).set(device, {
      name: clamp(body.name, 80) || 'Card terminal',
      gateway: clamp(body.gateway, 24) || null,
      ready: body.ready !== false,
      why: clamp(body.why, 200) || null,
      seen: now(),
    });
    const waiting = activeFor(req.office, device);
    // Its own settings ride along, so a change in the back office reaches the
    // phone within one hello.
    let config = null;
    try { config = await linkOf(req.office, device); } catch (_) { config = null; }
    // A till asking to pair (2026-12-17): the code to show on this screen.
    const p = pairingFor(req.office, device);
    const pairing = p ? { code: p.code, till: p.tillName, expires_in: Math.max(0, Math.round((p.expires - now()) / 1000)) } : null;
    res.json({ request: waiting ? view(waiting) : null, config, pairing });
  });

  router.post('/api/go/terminal/requests/:id/update', terminal, json, async (req, res) => {
    const body = req.body || {};
    let r = await find(req.params.id, req.office);
    // A payment a till sent over the local link (2026-12-15): the terminal
    // reports it here too, so it is saved, and the till can follow it through
    // the server if the local link drops halfway.
    if (!r && body.create === true && /^[A-Za-z0-9-]{8,64}$/.test(req.params.id)) {
      const amount = Math.round(Number(body.amount_minor));
      const device = clamp(body.device_id, 64);
      if (device && Number.isFinite(amount) && amount > 0 && amount <= 10000000) {
        const t = now();
        r = {
          id: req.params.id,
          office: req.office,
          device,
          amount,
          reference: clamp(body.reference, 80) || null,
          from: clamp(body.from, 80) || 'A till',
          clerk: clamp(body.clerk, 80) || null,
          status: 'started',
          via: 'lan',
          created: t,
          updated: t,
        };
        requests.set(r.id, r);
      }
    }
    if (!r) return res.status(404).json({ error: 'No such payment' });
    if (clamp(body.device_id, 64) !== r.device) return res.status(403).json({ error: 'Not this terminal\'s payment' });
    // A verdict is never rewritten: the first one stands. Except the server's
    // own "we do not know", which the terminal's answer settles.
    const status = clamp(body.status, 16);
    const settles = r.status === 'failed' && r.uncertain && body.uncertain !== true && FINAL.has(status);
    if (FINAL.has(r.status) && !settles) return res.json(view(r));
    if (!['started', 'paid', 'declined', 'cancelled', 'failed'].includes(status)) {
      return res.status(400).json({ error: 'Not a status' });
    }
    r.status = status;
    r.step = clamp(body.step, 24) || r.step;
    r.message = clamp(body.message, 300) || null;
    r.uncertain = body.uncertain === true;
    const named = clamp(body.payment_id, 120);
    const newPayment = !!named && named !== r.paymentId;
    if (named) r.paymentId = named;
    if (body.gateway) r.gateway = clamp(body.gateway, 24);
    if (body.card_brand) r.cardBrand = clamp(body.card_brand, 24);
    if (body.card_last4) r.last4 = clamp(body.card_last4, 4).replace(/\D/g, '') || null;
    if (body.auth_code) r.authCode = clamp(body.auth_code, 24);
    r.updated = now();
    // Steps are many and cheap; the verdict is what must survive a restart, and
    // the payment a till looks up when there is none.
    if (FINAL.has(r.status) || newPayment || !r.savedStart) {
      r.savedStart = true;
      await saved(r);
    } else {
      nudge(r);
    }
    res.json(view(r));
  });

  // ---- the till that asks ------------------------------------------------

  router.get('/api/go/terminals', terminal, (req, res) => {
    sweep();
    const t = now();
    const mine = clamp(req.query.device_id, 64);
    const list = [...terminalsOf(req.office)]
      .filter(([id, d]) => id !== mine && t - d.seen <= ALIVE_MS)
      .map(([id, d]) => ({
        device_id: id,
        name: d.name,
        gateway: d.gateway,
        ready: d.ready,
        why: d.why,
        busy: !!activeFor(req.office, id),
      }))
      .sort((a, b) => a.name.localeCompare(b.name));
    res.json({ terminals: list });
  });

  router.post('/api/go/terminal/pay', terminal, json, async (req, res) => {
    sweep();
    const body = req.body || {};
    // The till may name the request (the same id it sent over the LAN): sent
    // twice, it is one payment.
    const asked = /^[A-Za-z0-9-]{8,64}$/.test(String(body.id || '')) ? String(body.id) : null;
    if (asked) {
      const known = await find(asked, req.office);
      if (known) return res.status(200).json(view(known));
      // The till was told it never arrived: too late to start it now.
      if (asks.isClosed(req.office, asked)) return res.status(409).json({ error: TOO_LATE, started: false });
    }
    const device = clamp(body.device_id, 64);
    const amount = Math.round(Number(body.amount_minor));
    if (!device) return res.status(400).json({ error: 'Which card terminal?' });
    if (!Number.isFinite(amount) || amount <= 0 || amount > 10000000) {
      return res.status(400).json({ error: 'That is not an amount a card can pay.' });
    }
    const there = terminalsOf(req.office).get(device);
    if (!there || now() - there.seen > ALIVE_MS) {
      return res.status(409).json({ error: 'That card terminal is not awake. Open Vesopa Go on it and try again.', asleep: true });
    }
    if (there.ready === false) {
      return res.status(409).json({ error: there.why || 'That card terminal cannot take cards yet.' });
    }
    if (activeFor(req.office, device)) {
      return res.status(409).json({ error: `${there.name} is taking another payment.`, busy: true });
    }
    const t = now();
    const r = {
      id: asked || crypto.randomUUID(),
      office: req.office,
      device,
      amount,
      reference: clamp(body.reference, 80) || null,
      from: clamp(body.from, 80) || 'A till',
      clerk: clamp(body.clerk, 80) || null,
      status: 'waiting',
      created: t,
      updated: t,
    };
    requests.set(r.id, r);
    await saved(r);
    res.status(201).json(view(r));
  });

  router.get('/api/go/terminal/requests/:id', terminal, async (req, res) => {
    sweep();
    const read = () => find(req.params.id, req.office);
    // `?lost=1` (Go, 2026-12-25): a till that never heard back and gives up on
    // a payment that is not here, so the same id coming in late is refused.
    const r = await (req.query.lost === '1' ? asks.lookUp(req.office, req.params.id, read) : read());
    if (!r) return res.status(404).json({ error: 'No such payment', ...(req.query.lost === '1' ? { known: false } : {}) });
    res.json(view(r));
  });

  router.post('/api/go/terminal/requests/:id/cancel', terminal, async (req, res) => {
    const r = await find(req.params.id, req.office);
    if (!r) return res.status(404).json({ error: 'No such payment' });
    if (!FINAL.has(r.status)) {
      if (r.status === 'waiting') {
        // Not picked up yet: it never will be.
        r.status = 'cancelled';
        r.message = 'Cancelled at the till.';
      } else {
        // Running on the phone: only the phone can say whether it stopped in time.
        r.cancel = true;
      }
      r.updated = now();
      await saved(r);
    }
    res.json(view(r));
  });

  // ---- pairing: which tills use which terminal (back office decides) -----

  /** Memory copy when there is no database (the tests). */
  const memLinks = new Map();

  const parseTills = (v) => {
    try {
      const a = Array.isArray(v) ? v : JSON.parse(v || '[]');
      return [...new Set(a.map((x) => clamp(x, 64)).filter(Boolean))].slice(0, 50);
    } catch (_) { return []; }
  };
  const linkView = (row, device) => ({
    device_id: device,
    mode: TERMINAL_MODES.includes(row && row.mode) ? row.mode : 'integrated',
    tills: parseTills(row && row.tills),
    tips: !!(row && Number(row.tips)),
    receipt: RECEIPTS.includes(row && row.receipt) ? row.receipt : 'ask',
  });

  async function linksOf(office) {
    if (!pool) return [...(memLinks.get(office) || new Map())].map(([d, row]) => linkView(row, d));
    await ensure();
    const [rows] = await pool.query('SELECT * FROM epos_go_terminal_links WHERE office = ?', [office]);
    return rows.map((row) => linkView(row, String(row.device_id)));
  }

  async function linkOf(office, device) {
    if (!pool) return linkView((memLinks.get(office) || new Map()).get(device), device);
    await ensure();
    const [[row]] = await pool.query(
      'SELECT * FROM epos_go_terminal_links WHERE office = ? AND device_id = ?', [office, device]);
    return linkView(row, device);
  }

  async function saveLink(office, device, link, by) {
    const row = { mode: link.mode, tills: JSON.stringify(link.tills), tips: link.tips ? 1 : 0, receipt: link.receipt };
    if (!pool) {
      if (!memLinks.has(office)) memLinks.set(office, new Map());
      memLinks.get(office).set(device, row);
    } else {
      await ensure();
      await pool.query(
        `INSERT INTO epos_go_terminal_links (office, device_id, mode, tills, tips, receipt, updated_by)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE mode = VALUES(mode), tills = VALUES(tills), tips = VALUES(tips),
           receipt = VALUES(receipt), updated_by = VALUES(updated_by)`,
        [office, device, row.mode, row.tills, row.tips, row.receipt, clamp(by, 191) || null]);
    }
    try { broadcast({ type: 'go-terminal.links', device_id: device }, { office }); } catch (_) { /* ignore */ }
    return linkView(row, device);
  }

  /** A till, a terminal: the venue's pairings. A till uses the one listing it. */
  router.get('/api/go/terminal/links', terminal, async (req, res, next) => {
    try {
      res.set('Cache-Control', 'no-store');
      const links = await linksOf(req.office);
      // A name to show: what the terminal calls itself, else its seat's name.
      const names = new Map([...terminalsOf(req.office)].map(([id, d]) => [id, d.name]));
      if (pool && links.some((l) => !names.has(l.device_id))) {
        try {
          const [rows] = await pool.query(
            'SELECT device_id, device_name FROM bo_till_seats WHERE office = ? AND device_id IS NOT NULL', [req.office]);
          const go = await goDeviceNames(pool, req.office);
          for (const r of rows) if (!names.has(String(r.device_id)) && r.device_name) names.set(String(r.device_id), go.of(r.device_name));
        } catch (e) {
          if (e.code !== 'ER_NO_SUCH_TABLE' && e.code !== 'ER_BAD_FIELD_ERROR') throw e;
        }
      }
      res.json({ links: links.map((l) => ({ ...l, name: names.get(l.device_id) || 'Card terminal' })) });
    } catch (e) { next(e); }
  });

  /**
   * A till's own Settings: "use this terminal here" (or stop). Only the
   * calling till's id moves; it leaves every other terminal's list, so a till
   * has one terminal at most.
   */
  router.put('/api/go/terminal/links/:device/till', terminal, json, async (req, res, next) => {
    try {
      const device = clamp(req.params.device, 64);
      const till = clamp((req.body || {}).till_id, 64);
      if (!device || !till) return res.status(400).json({ error: 'Which terminal and which till?' });
      const use = (req.body || {}).use !== false;
      for (const l of await linksOf(req.office)) {
        if (l.device_id !== device && l.tills.includes(till)) {
          await saveLink(req.office, l.device_id, { ...l, tills: l.tills.filter((t) => t !== till) }, `till:${till}`);
        }
      }
      const mine = await linkOf(req.office, device);
      const tills = use ? [...new Set([...mine.tills, till])] : mine.tills.filter((t) => t !== till);
      res.json(await saveLink(req.office, device, { ...mine, tills }, `till:${till}`));
    } catch (e) { next(e); }
  });

  if (auth) {
    const officeOf = async (req) => {
      if (pool && req.user.officeId) {
        const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [req.user.officeId]);
        if (o) return o.contact_email;
      }
      return req.user.email;
    };

    /** The back office: pairings, and the venue's tills to choose from. */
    router.get('/api/go/terminal-links', auth, async (req, res, next) => {
      try {
        const office = await officeOf(req);
        let tills = [];
        if (pool) {
          try {
            const [rows] = await pool.query(
              `SELECT device_id, device_name, kind FROM bo_till_seats
                WHERE office = ? AND released_at IS NULL AND device_id IS NOT NULL ORDER BY device_name`, [office]);
            const go = await goDeviceNames(pool, office);
            tills = rows.map((r) => ({ device_id: String(r.device_id), name: go.of(r.device_name) || 'Till', kind: r.kind || null }));
          } catch (e) {
            if (e.code !== 'ER_NO_SUCH_TABLE' && e.code !== 'ER_BAD_FIELD_ERROR') throw e;
          }
        }
        const t = now();
        const live = [...terminalsOf(office)].filter(([, d]) => t - d.seen <= ALIVE_MS).map(([id, d]) => ({
          device_id: id, name: d.name, ready: d.ready, why: d.why, gateway: d.gateway,
        }));
        res.json({ links: await linksOf(office), tills, awake: live, modes: TERMINAL_MODES, receipts: RECEIPTS });
      } catch (e) { next(e); }
    });

    router.put('/api/go/terminal-links/:device', auth, ...manager, json, async (req, res, next) => {
      try {
        const device = clamp(req.params.device, 64);
        const body = req.body || {};
        if (!device) return res.status(400).json({ error: 'Which terminal?' });
        if (body.mode != null && !TERMINAL_MODES.includes(body.mode)) return res.status(400).json({ error: 'Integrated, standalone or both.' });
        if (body.receipt != null && !RECEIPTS.includes(body.receipt)) return res.status(400).json({ error: 'Not a receipt choice.' });
        const office = await officeOf(req);
        const mine = await linkOf(office, device);
        const next_ = {
          mode: body.mode != null ? body.mode : mine.mode,
          tills: body.tills != null ? parseTills(body.tills) : mine.tills,
          tips: body.tips != null ? !!body.tips : mine.tips,
          receipt: body.receipt != null ? body.receipt : mine.receipt,
        };
        // One terminal per till: a till given to this one leaves the others.
        for (const l of await linksOf(office)) {
          if (l.device_id === device) continue;
          const keep = l.tills.filter((x) => !next_.tills.includes(x));
          if (keep.length !== l.tills.length) await saveLink(office, l.device_id, { ...l, tills: keep }, req.user.email);
        }
        res.json(await saveLink(office, device, next_, req.user.email));
      } catch (e) { next(e); }
    });
  }

  /**
   * For src/till_reader.js (a Windows till's Vesopa Reader tab, 2026-12-17):
   * the terminals awake, pairing codes, and the same pairings as above.
   */
  router.api = {
    awake(office) {
      sweep();
      const t = now();
      return [...terminalsOf(office)]
        .filter(([, d]) => t - d.seen <= ALIVE_MS)
        .map(([id, d]) => ({ device_id: id, name: d.name, gateway: d.gateway, ready: d.ready, why: d.why, busy: !!activeFor(office, id) }));
    },
    startPairing(office, device, till, tillName) {
      const code = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
      if (!pairings.has(office)) pairings.set(office, new Map());
      pairings.get(office).set(device, { code, till, tillName: clamp(tillName, 80) || 'A till', expires: now() + PAIR_MS, tries: 0 });
      // The terminal hears at its next hello (2 s); the socket makes it sooner.
      try { broadcast({ type: 'go-terminal.pairing', device_id: device }, { office }); } catch (_) { /* ignore */ }
      return { code, expires_in: PAIR_MS / 1000 };
    },
    /** 'ok', 'wrong' or 'expired'. Five wrong codes end the pairing. */
    checkPairing(office, device, till, code) {
      const p = pairingFor(office, device);
      if (!p || p.till !== till) return 'expired';
      const given = String(code || '').replace(/\D/g, '');
      const a = Buffer.from(given.padEnd(6, ' ').slice(0, 6));
      const b = Buffer.from(p.code);
      if (given.length === 6 && crypto.timingSafeEqual(a, b)) {
        pairings.get(office).delete(device);
        return 'ok';
      }
      p.tries += 1;
      if (p.tries >= 5) { pairings.get(office).delete(device); return 'expired'; }
      return 'wrong';
    },
    clearPairing(office, device) {
      if (pairings.has(office)) pairings.get(office).delete(device);
    },
    linksOf,
    linkOf,
    saveLink,
  };

  return router;
}

module.exports = { goTerminalRoutes, TERMINAL_MODES };
