'use strict';

/**
 * Vesopa Reader on the Windows till (owner, 2026-12-17): "no need to replace
 * Dojo and Teya, rather add another option for Vesopa Readers from Vesopa
 * EPOS ... two types of Vesopa Readers should be available to be paired: one
 * is Android/iOS Vesopa Go as Tap to Pay and Vesopa hardware reader".
 *
 * The till's Card payments get a third tab, Dojo | Teya | Vesopa Reader. A
 * till pairs one reader:
 *
 *   go      a Vesopa Go phone or tablet in Card terminal mode. The till asks
 *           for a code, the phone shows it (src/go_terminal.js, on its
 *           hello), the clerk types it on the till. Payments then go through
 *           src/go_terminal.js exactly as before; the phone takes the card
 *           with Stripe Tap to Pay.
 *   reader  the Vesopa Reader hardware (src/vesopa_reader.js). The till sends
 *           it a `read` job and the clerk taps any card on that box within
 *           30 seconds. Its payments are TESTS (no money moves): the till
 *           keeps them as training sales.
 *
 * Pairing sets this till's card provider to `vesopa` (Devices, Terminals),
 * so the till's Card button goes to the reader and the back office shows it.
 * Unpairing puts the till back on the venue's provider.
 *
 * Only at the venues in VESOPA_READER_OFFICES (comma separated contact
 * emails; default The Vesopa Kitchen) while it is tested.
 *
 *   A till (terminal token; till_id = the till's own device id)
 *     GET    /api/till/vesopa-reader?till_id=     switched on here? this till's
 *                                                 reader, and the readers awake
 *     POST   /api/till/vesopa-reader/pair         start: { till_id, kind, device_id }
 *     POST   /api/till/vesopa-reader/pair/confirm a Go's code: { till_id, device_id, code }
 *     GET    /api/till/vesopa-reader/pair/status  a box's tap: ?till_id=&device_id=
 *     DELETE /api/till/vesopa-reader?till_id=     unpair
 *
 *   The back office (signed in)
 *     GET    /api/backoffice/vesopa-readers        switched on here? each till's reader
 *     DELETE /api/backoffice/vesopa-readers/:till  unpair a till
 */

const express = require('express');
const { requireTerminal } = require('./auth');
const { goDeviceNames } = require('./go_device_names');

const KINDS = new Set(['go', 'reader']);
const TAP_MS = 30 * 1000;
const clamp = (v, n) => String(v == null ? '' : v).trim().slice(0, n);

/** Whether a venue (its contact email) may use Vesopa Reader on its tills. */
function vesopaReaderAllowed(office, list = process.env.VESOPA_READER_OFFICES) {
  const allowed = String(list == null ? 'manager@vesopa.co.uk' : list)
    .split(',').map((x) => x.trim().toLowerCase()).filter(Boolean);
  return allowed.includes(String(office || '').trim().toLowerCase());
}

function tillReaderRoutes({
  secret,
  pool = null,
  goTerminal,
  readers,
  broadcast = () => {},
  setProvider = async () => true,
  setTillProvider = async () => true,
  getProvider = async () => '',
  auth = null,
  officeOf = async (req) => req.user && req.user.email,
  now = () => Date.now(),
  allowed = vesopaReaderAllowed,
}) {
  const router = express.Router();
  const terminal = requireTerminal(secret);
  const json = express.json();

  /** Memory copy when there is no database (the tests). office -> till -> link */
  const mem = new Map();
  /** office|till -> { device, job, expires } : a box waiting for its tap */
  const taps = new Map();

  let ready = null;
  function ensure() {
    if (!pool) return Promise.resolve();
    ready ||= pool.query(`CREATE TABLE IF NOT EXISTS epos_till_vesopa_readers (
        office VARCHAR(191) NOT NULL,
        till_id VARCHAR(64) NOT NULL,
        kind VARCHAR(8) NOT NULL,
        reader_id VARCHAR(64) NOT NULL,
        reader_name VARCHAR(80) NULL,
        till_name VARCHAR(80) NULL,
        updated_by VARCHAR(191) NULL,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        PRIMARY KEY (office, till_id)
      )`).catch((e) => { ready = null; throw e; });
    return ready;
  }

  const view = (row) => (row ? {
    till_id: String(row.till_id),
    kind: row.kind,
    device_id: String(row.reader_id),
    name: row.reader_name || (row.kind === 'go' ? 'Vesopa Go' : 'Vesopa Reader'),
    till_name: row.till_name || null,
    test_only: row.kind === 'reader',
  } : null);

  async function linkOf(office, till) {
    if (!pool) return view((mem.get(office) || new Map()).get(till));
    await ensure();
    const [[row]] = await pool.query('SELECT * FROM epos_till_vesopa_readers WHERE office = ? AND till_id = ?', [office, till]);
    return view(row);
  }

  async function linksOf(office) {
    if (!pool) return [...(mem.get(office) || new Map()).values()].map(view);
    await ensure();
    const [rows] = await pool.query('SELECT * FROM epos_till_vesopa_readers WHERE office = ? ORDER BY till_name', [office]);
    return rows.map(view);
  }

  async function save(office, till, link, by) {
    const row = { till_id: till, kind: link.kind, reader_id: link.device_id, reader_name: clamp(link.name, 80) || null, till_name: clamp(link.till_name, 80) || null };
    if (!pool) {
      if (!mem.has(office)) mem.set(office, new Map());
      mem.get(office).set(till, row);
    } else {
      await ensure();
      await pool.query(
        `INSERT INTO epos_till_vesopa_readers (office, till_id, kind, reader_id, reader_name, till_name, updated_by)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE kind = VALUES(kind), reader_id = VALUES(reader_id), reader_name = VALUES(reader_name),
           till_name = VALUES(till_name), updated_by = VALUES(updated_by)`,
        [office, till, row.kind, row.reader_id, row.reader_name, row.till_name, clamp(by, 191) || null]);
    }
    return view(row);
  }

  async function drop(office, till) {
    if (!pool) { if (mem.has(office)) mem.get(office).delete(till); return; }
    await ensure();
    await pool.query('DELETE FROM epos_till_vesopa_readers WHERE office = ? AND till_id = ?', [office, till]);
  }

  /** The till's id in the Go terminal pairings: in [device]'s list only, or none. */
  async function goLinks(office, till, device, by) {
    const api = goTerminal && goTerminal.api;
    if (!api) return;
    for (const l of await api.linksOf(office)) {
      if (l.device_id !== device && l.tills.includes(till)) {
        await api.saveLink(office, l.device_id, { ...l, tills: l.tills.filter((t) => t !== till) }, by);
      }
    }
    if (!device) return;
    const mine = await api.linkOf(office, device);
    // Paired to a till, the phone takes the till's amounts and keeps its own
    // keypad (owner: standalone "available to the Vesopa Go app as well ...
    // after the pair").
    await api.saveLink(office, device, { ...mine, mode: 'both', tills: [...new Set([...mine.tills, till])] }, by);
  }

  function tell(office, till) {
    try { broadcast({ type: 'vesopa-reader.till', till_id: till }, { office }); } catch (_) { /* ignore */ }
  }

  async function paired(req, till, link) {
    const by = `till:${clamp(req.body && req.body.till_name, 60) || till}`;
    const saved = await save(req.office, till, link, by);
    await goLinks(req.office, till, link.kind === 'go' ? link.device_id : null, by);
    await setProvider(req, 'vesopa', by);
    tell(req.office, till);
    return saved;
  }

  const gate = (req, res, next) => (allowed(req.office)
    ? next()
    : res.status(403).json({ error: 'Vesopa Reader is not switched on for this venue yet.', allowed: false }));
  const tillOf = (req) => clamp((req.body && req.body.till_id) || req.query.till_id, 64);

  router.get('/api/till/vesopa-reader', terminal, async (req, res, next) => {
    try {
      res.set('Cache-Control', 'no-store');
      if (!allowed(req.office)) return res.json({ allowed: false });
      const till = tillOf(req);
      const mine = till ? await linkOf(req.office, till) : null;
      const goes = (goTerminal && goTerminal.api ? goTerminal.api.awake(req.office) : [])
        .filter((t) => t.device_id !== till)
        .map((t) => ({ kind: 'go', device_id: t.device_id, name: t.name, ready: t.ready !== false, why: t.why || null, busy: t.busy, test_only: false }));
      const boxes = (readers && readers.api ? readers.api.online(req.office) : [])
        .map((r) => ({ kind: 'reader', device_id: r.reader_id, name: r.name, ready: true, why: null, busy: false, test_only: true }));
      const names = await goDeviceNames(pool, req.office);
      const awake = [...goes, ...boxes].map((a) => ({ ...a, name: names.of(a.name) }));
      if (mine) mine.name = names.of(mine.name);
      if (mine) mine.online = awake.some((a) => a.kind === mine.kind && a.device_id === mine.device_id);
      // This till's card provider (Devices, Terminals): 'vesopa' means its Card
      // button goes to the paired reader.
      let provider = '';
      try { provider = (await getProvider(req)) || ''; } catch (_) { provider = ''; }
      res.json({ allowed: true, provider, active: provider === 'vesopa' && !!mine, paired: mine, readers: awake });
    } catch (e) { next(e); }
  });

  router.post('/api/till/vesopa-reader/pair', terminal, gate, json, async (req, res, next) => {
    try {
      const b = req.body || {};
      const till = tillOf(req);
      const kind = clamp(b.kind, 8);
      const device = clamp(b.device_id, 64);
      if (!till || !device || !KINDS.has(kind)) return res.status(400).json({ error: 'Which till and which reader?' });
      if (kind === 'go') {
        const there = goTerminal.api.awake(req.office).find((t) => t.device_id === device);
        if (!there) return res.status(409).json({ error: 'That Vesopa Go is not awake. Open Vesopa Go on it, in Card terminal mode.' });
        const p = goTerminal.api.startPairing(req.office, device, till, clamp(b.till_name, 80));
        return res.json({ kind, device_id: device, expires_in: p.expires_in, step: 'code' });
      }
      const job = readers.api.startRead(req.office, device);
      if (!job) return res.status(409).json({ error: 'That Vesopa Reader is not online. Is it plugged in and on the Wi-Fi?' });
      const key = `${req.office}|${till}`;
      const was = taps.get(key);
      if (was) readers.api.cancel(req.office, was.device, was.job);
      taps.set(key, { device, job, expires: now() + TAP_MS, tillName: clamp(b.till_name, 80) });
      res.json({ kind, device_id: device, expires_in: TAP_MS / 1000, step: 'tap' });
    } catch (e) { next(e); }
  });

  router.post('/api/till/vesopa-reader/pair/confirm', terminal, gate, json, async (req, res, next) => {
    try {
      const b = req.body || {};
      const till = tillOf(req);
      const device = clamp(b.device_id, 64);
      if (!till || !device) return res.status(400).json({ error: 'Which till and which Vesopa Go?' });
      const verdict = goTerminal.api.checkPairing(req.office, device, till, b.code);
      if (verdict === 'wrong') return res.status(400).json({ error: 'That is not the code on the Vesopa Go screen. Try again.' });
      if (verdict !== 'ok') return res.status(410).json({ error: 'The code has run out. Start pairing again.' });
      const name = (goTerminal.api.awake(req.office).find((t) => t.device_id === device) || {}).name || 'Vesopa Go';
      const link = await paired(req, till, { kind: 'go', device_id: device, name, till_name: b.till_name });
      res.json({ ok: true, paired: link });
    } catch (e) { next(e); }
  });

  router.get('/api/till/vesopa-reader/pair/status', terminal, gate, async (req, res, next) => {
    try {
      res.set('Cache-Control', 'no-store');
      const till = tillOf(req);
      const key = `${req.office}|${till}`;
      const t = taps.get(key);
      if (!t || t.device !== clamp(req.query.device_id, 64)) return res.json({ state: 'expired' });
      const job = readers.api.job(req.office, t.device, t.job);
      const status = job && job.result && job.result.status;
      if (status === 'read' || status === 'approved') {
        taps.delete(key);
        const link = await paired(Object.assign(req, { body: { till_name: t.tillName } }), till, {
          kind: 'reader', device_id: t.device, name: readers.api.nameOf(req.office, t.device) || 'Vesopa Reader', till_name: t.tillName,
        });
        return res.json({ state: 'paired', paired: link });
      }
      if ((job && job.state === 'done') || now() > t.expires) {
        taps.delete(key);
        readers.api.cancel(req.office, t.device, t.job);
        return res.json({ state: 'expired', message: status === 'timeout' || now() > t.expires ? 'No card was tapped in time.' : (job && job.result && job.result.message) || 'The reader did not read a card.' });
      }
      res.json({ state: 'waiting', expires_in: Math.max(0, Math.round((t.expires - now()) / 1000)) });
    } catch (e) { next(e); }
  });

  router.delete('/api/till/vesopa-reader', terminal, json, async (req, res, next) => {
    try {
      const till = tillOf(req);
      if (!till) return res.status(400).json({ error: 'Which till?' });
      const was = await linkOf(req.office, till);
      await drop(req.office, till);
      if (was && was.kind === 'go') await goLinks(req.office, till, null, `till:${till}`);
      await setProvider(req, '', `till:${till}`);
      tell(req.office, till);
      res.json({ ok: true });
    } catch (e) { next(e); }
  });

  if (auth) {
    router.get('/api/backoffice/vesopa-readers', auth, async (req, res, next) => {
      try {
        const office = await officeOf(req);
        if (!allowed(office)) return res.json({ allowed: false, links: [] });
        const names = await goDeviceNames(pool, office);
        res.json({ allowed: true, links: (await linksOf(office)).map((l) => ({ ...l, name: names.of(l.name), till_name: names.of(l.till_name) })) });
      } catch (e) { next(e); }
    });

    router.delete('/api/backoffice/vesopa-readers/:till', auth, async (req, res, next) => {
      try {
        const office = await officeOf(req);
        const till = clamp(req.params.till, 64);
        const was = await linkOf(office, till);
        await drop(office, till);
        if (was && was.kind === 'go') await goLinks(office, till, null, req.user.email);
        // The till goes back to the venue's card provider.
        if (was) await setTillProvider(office, till, '', req.user.email);
        tell(office, till);
        res.json({ ok: true });
      } catch (e) { next(e); }
    });
  }

  return router;
}

module.exports = { tillReaderRoutes, vesopaReaderAllowed };
