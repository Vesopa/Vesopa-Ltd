'use strict';

/**
 * Every Vesopa Reader, for admin.vesopa.com (owner, 2026-12-25: "register
 * every device ... what public key every device is using, and what they read
 * last time ... do the OTA updates properly from the admin without the help
 * of any USB ... from the admin, give an option for the reader").
 *
 *   GET   /api/admin/readers                      every device, and the newest firmware
 *   GET   /api/admin/readers/:id                  one device: keys, what it read
 *   POST  /api/admin/readers/:id/register         register it, once { name, note }
 *   PATCH /api/admin/readers/:id                  { name, note, role, buzzer, auto_update }
 *   GET   /api/admin/readers/:id/live?after=      state and log lines, as they come
 *   POST  /api/admin/readers/:id/jobs             { kind: read | identify }
 *   GET   /api/admin/readers/:id/jobs/:job        how it went
 *   POST  /api/admin/readers/:id/jobs/:job/cancel
 *   GET   /api/admin/readers/:id/members?q=       whose card to write
 *   POST  /api/admin/readers/:id/write            { holder_id, office, replace } or { erase: true }
 *   POST  /api/admin/readers/:id/update           update it over the Wi-Fi
 *   POST  /api/admin/readers-update               update every registered reader that is online
 *   PUT   /api/admin/readers-policy               { version, from, to }: which version readers run,
 *                                                 and the working hours (reader_policy.js)
 *   GET   /api/admin/readers-firmware             the newest release here
 *   POST  /api/admin/readers-firmware             put a signed release here (the .bin as the body,
 *                                                 latest.json in X-Reader-Release, base64url)
 *
 * Only the platform admin gets in: admin.vesopa.com with its service key, or a
 * Vesopa admin signed in to this back office (auth.js). The live state and the
 * jobs are vesopa_reader.js's own; a device must be registered before it can be
 * worked from here, so nobody sends one to a venue that Vesopa has not named.
 */

const crypto = require('node:crypto');
const express = require('express');
const roles = require('./reader_roles');
const { iso, masked } = require('./reader_devices');
const { PUBLIC_KEY } = require('./reader_firmware');

const clamp = (v, n) => String(v == null ? '' : v).trim().slice(0, n);
const ID = /^[A-Za-z0-9_-]{4,40}$/;
const MAX_FIRMWARE = '3mb';

/** A public key and its short name: the start of its SHA-256, as a reader reports its own. */
const keyView = (spkiBase64) => ({ public_key: spkiBase64, fingerprint: crypto.createHash('sha256').update(Buffer.from(spkiBase64, 'base64')).digest('hex').slice(0, 16) });
const OTA_KEY = keyView(crypto.createPublicKey(PUBLIC_KEY).export({ format: 'der', type: 'spki' }).toString('base64'));

/** Members by name or card number. office null: every venue (a test reader only). */
async function findMembersIn(pool, office, q) {
  if (!pool) return [];
  const like = `%${q.replace(/[\\%_]/g, '\\$&')}%`;
  const digits = q.replace(/\D/g, '');
  const [rows] = await pool.query(
    `SELECT id, name, card_number, email_key FROM epos_customers
      WHERE ${office ? 'email_key = ? AND ' : ''}(name LIKE ?${digits.length >= 3 ? ' OR card_number LIKE ?' : ''}) ORDER BY name LIMIT 12`,
    [...(office ? [office] : []), like, ...(digits.length >= 3 ? [`%${digits}%`] : [])],
  );
  return rows.map((r) => ({ id: r.id, name: r.name, card_number: r.card_number, office: r.email_key }));
}

function readerAdminRoutes(core) {
  const { signedIn, limit, pool, devices, updates, policy, store, isTestOffice, venueName, live, alive, socketOpen, publicJob } = core;
  const findMembers = core.findMembers || ((office, q) => findMembersIn(pool, office, q));
  const router = express.Router();
  const json = express.json({ limit: '16kb' });
  const admin = (req, res, next) => (req.user && req.user.role === 'admin' ? next() : res.status(403).json({ error: 'Administrator access only' }));
  router.use(['/api/admin/readers', '/api/admin/readers-update', '/api/admin/readers-policy', '/api/admin/readers-firmware'], limit, signedIn, admin, (_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });

  const wrap = (fn) => (req, res, next) => Promise.resolve(fn(req, res)).catch(next);
  /** The device asked about, or answers 404 and null. */
  const deviceOf = (req, res) => {
    const id = clamp(req.params.id, 40);
    const d = ID.test(id) ? devices.get(id) : null;
    if (!d) res.status(404).json({ error: 'No such reader. It appears here the first time it reaches the Vesopa server.' });
    return d;
  };
  /** As deviceOf, and registered. */
  const registered = (req, res) => {
    const d = deviceOf(req, res);
    if (!d || d.registeredAt) return d;
    res.status(409).json({ error: 'Register this reader first.' });
    return null;
  };

  /** Which keys a device works with. Public halves only; the private ones never leave their place. */
  function keysOf(d, r) {
    const { google, apple } = core.keys();
    return {
      google: google && { ...keyView(google.publicKey), collector_id: google.collectorId, version: google.keyVersion, used: !!(r && r.smartTap) },
      apple: (apple ? apple.keys : []).map((k) => ({ ...keyView(k.public_key), id: k.id, used: !!(r && r.passes) })),
      apple_types: apple ? apple.types : [],
      // What the reader says it checks updates with; before 0.12.0 it does not say.
      update: { ...OTA_KEY, reported: (d.board && d.board.ota_key) || null, matches: d.board && d.board.ota_key ? d.board.ota_key === OTA_KEY.fingerprint : null },
    };
  }

  async function view(d) {
    const r = d.office ? live(d.office, d.id) : null;
    const row = (d.office && store.get(d.office, d.id)) || null;
    return {
      reader_id: d.id, name: d.name, note: d.note, registered_at: iso(d.registeredAt), registered_by: d.registeredBy,
      first_seen_at: iso(d.firstSeen), seen_at: iso(Math.max(d.lastSeen || 0, (r && r.seen) || 0)), online: alive(r), live: !!r && socketOpen(r),
      office: d.office, venue: d.office ? await venueName(d.office) : null, test_venue: isTestOffice(d.office), removed: !!(row && row.revokedAt),
      venue_label: row ? row.name : null, role: roles.roleOf(row && row.role), buzzer: row ? row.buzzer ?? null : null,
      fw: d.fw, ip: d.ip, board: d.board,
      can: { apple: !!(r && r.passes), google: !!(r && r.smartTap), write: !!(r && r.writes) },
      last_read: d.lastRead, last_read_at: iso(d.lastReadAt), read_count: d.readCount,
      waiting: r ? [...r.jobs.values()].filter((j) => j.state !== 'done').map(publicJob) : [],
      update: updates.view(row || {}, r),
    };
  }
  const release = () => { const l = updates.latest(); return l && { version: l.version, size: l.size, sha256: l.sha256, notes: l.notes, released_at: l.releasedAt }; };

  const releases = () => updates.list().map((l) => ({ version: l.version, size: l.size, notes: l.notes, released_at: l.releasedAt }));
  const rule = () => { const p = policy.get(); return { version: p.version, from: p.from, to: p.to, set_at: iso(p.setAt), set_by: p.setBy }; };

  router.get('/api/admin/readers', wrap(async (_req, res) => {
    await Promise.all([devices.ready, policy.ready]);
    const readers = await Promise.all(devices.list().map(view));
    readers.sort((a, b) => Number(b.online) - Number(a.online) || String(b.seen_at || '').localeCompare(String(a.seen_at || '')));
    res.json({ readers, firmware: release(), releases: releases(), policy: rule() });
  }));

  router.put('/api/admin/readers-policy', json, wrap(async (req, res) => {
    const b = req.body || {};
    const version = clamp(b.version, 16);
    if (!['none', 'newest'].includes(version) && !updates.list().some((l) => l.version === version)) return res.status(400).json({ error: 'That version is not on this server.' });
    const wrong = await policy.set({ version, from: clamp(b.from, 5), to: clamp(b.to, 5) }, clamp(req.user.email, 191));
    if (wrong) return res.status(400).json({ error: wrong });
    res.json({ policy: rule() });
  }));

  router.get('/api/admin/readers/:id', wrap(async (req, res) => {
    await devices.ready;
    const d = deviceOf(req, res);
    if (!d) return;
    res.json({ reader: await view(d), keys: keysOf(d, d.office ? live(d.office, d.id) : null), reads: await devices.reads(d.id, req.query.limit), firmware: release(), policy: rule(), roles: roles.ROLES, buzzer_pins: roles.BUZZER_PINS });
  }));

  router.post('/api/admin/readers/:id/register', json, wrap(async (req, res) => {
    const d = deviceOf(req, res);
    if (!d) return;
    const b = req.body || {};
    await devices.register(d.id, { name: b.name, note: b.note, by: req.user.email });
    res.json({ reader: await view(d) });
  }));

  router.patch('/api/admin/readers/:id', json, wrap(async (req, res) => {
    const d = registered(req, res);
    if (!d) return;
    const b = req.body || {};
    const change = {};
    if ('role' in b) {
      if (!roles.ROLES.includes(b.role)) return res.status(400).json({ error: 'Which role? Till, check-in, staff clock or kiosk.' });
      change.role = b.role;
    }
    if ('buzzer' in b) {
      change.buzzer = roles.buzzerOf(b.buzzer);
      if (change.buzzer === undefined) return res.status(400).json({ error: `A buzzer goes on GPIO ${roles.BUZZER_PINS.join(', ')} (or none).` });
    }
    if ((Object.keys(change).length || typeof b.auto_update === 'boolean') && !(await core.setUp(d.office, d.id, change))) {
      return res.status(409).json({ error: 'This reader is not paired with a venue.' });
    }
    if (typeof b.auto_update === 'boolean') core.setAuto(d.office, d.id, b.auto_update);
    if ('name' in b || 'note' in b) await devices.register(d.id, { name: b.name, note: b.note, by: req.user.email });
    res.json({ reader: await view(d) });
  }));

  router.get('/api/admin/readers/:id/live', wrap(async (req, res) => {
    const d = deviceOf(req, res);
    if (!d) return;
    const r = d.office ? live(d.office, d.id) : null;
    const after = Number(req.query.after) || 0;
    res.json({
      reader: await view(d), seq: r ? r.logSeq : 0,
      logs: r ? r.logs.filter((l) => l.seq > after).map((l) => ({ seq: l.seq, at: iso(l.at), line: l.line })) : [],
      reads: await devices.reads(d.id, 20),
    });
  }));

  router.post('/api/admin/readers/:id/jobs', json, wrap(async (req, res) => {
    const d = registered(req, res);
    if (!d) return;
    const kind = clamp((req.body || {}).kind, 8);
    if (!['read', 'identify'].includes(kind)) return res.status(400).json({ error: 'Read a card, or identify a member?' });
    core.addJob(d.office, d.id, { id: `ad-${crypto.randomBytes(9).toString('hex')}`, kind, purpose: 'any' }, res);
  }));

  const jobOf = (req, res) => {
    const d = deviceOf(req, res);
    if (!d) return {};
    const r = d.office ? live(d.office, d.id) : null;
    const job = r && r.jobs.get(clamp(req.params.job, 40));
    if (!job) res.status(404).json({ error: 'No such job.' });
    return { r, job };
  };
  router.get('/api/admin/readers/:id/jobs/:job', (req, res) => {
    const { job } = jobOf(req, res);
    if (job) res.json({ job: publicJob(job) });
  });
  router.post('/api/admin/readers/:id/jobs/:job/cancel', (req, res) => {
    const { r, job } = jobOf(req, res);
    if (!job) return;
    core.cancelJob(r, job);
    res.json({ job: publicJob(job) });
  });

  router.get('/api/admin/readers/:id/members', wrap(async (req, res) => {
    const d = registered(req, res);
    if (!d) return;
    const q = clamp(req.query.q, 60);
    if (q.length < 2) return res.json({ members: [] });
    const rows = await findMembers(isTestOffice(d.office) ? null : d.office, q);
    res.json({ members: await Promise.all(rows.map(async (m) => ({ id: m.id, name: m.name, card: masked(m.card_number), office: m.office, venue: await venueName(m.office) }))) });
  }));

  router.post('/api/admin/readers/:id/write', json, wrap(async (req, res) => {
    const d = registered(req, res);
    if (!d) return;
    const b = req.body || {};
    const office = clamp(b.office, 191) || d.office;
    // Another venue's member only on a test reader: a card written at one club never opens another.
    if (office !== d.office && !isTestOffice(d.office)) return res.status(403).json({ error: 'That member is not at this reader\'s venue.' });
    const [status, body] = await core.startWrite(d.office, d.id, { erase: b.erase, replace: b.replace, holder_kind: 'member', holder_id: b.holder_id, name: b.name, office }, clamp(req.user.email, 191));
    res.status(status).json(body);
  }));

  router.post('/api/admin/readers/:id/update', wrap(async (req, res) => {
    const d = registered(req, res);
    if (!d) return;
    core.startUpdate(d.office, d.id, res);
  }));

  router.post('/api/admin/readers-update', wrap(async (_req, res) => {
    const out = [];
    for (const d of devices.list()) {
      const r = d.registeredAt && d.office ? live(d.office, d.id) : null;
      if (!r || !alive(r) || !updates.view(store.get(d.office, d.id) || {}, r).available) continue;
      // startUpdate answers like a route; here each answer is one line of the list.
      const line = { reader_id: d.id, ok: false };
      core.startUpdate(d.office, d.id, { status() { return this; }, json(body) { line.ok = !!body.ok; line.error = body.error; return this; } });
      out.push(line);
    }
    res.json({ started: out.filter((l) => l.ok).length, readers: out });
  }));

  router.get('/api/admin/readers-firmware', (_req, res) => res.json({ firmware: release(), key: OTA_KEY }));

  router.post('/api/admin/readers-firmware', express.raw({ type: 'application/octet-stream', limit: MAX_FIRMWARE }), (req, res) => {
    let manifest;
    try { manifest = JSON.parse(Buffer.from(String(req.headers['x-reader-release'] || ''), 'base64url').toString('utf8')); } catch { manifest = null; }
    const out = updates.put(manifest, Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0));
    if (out.error) return res.status(out.status).json({ error: out.error });
    console.log(`[reader_admin] firmware ${out.version} put here by ${clamp(req.user.email, 190)}`);
    res.json({ ok: true, firmware: release() });
  });

  return router;
}

module.exports = { readerAdminRoutes, findMembersIn, keyView, OTA_KEY };
