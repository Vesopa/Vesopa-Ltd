/**
 * The online installers (2026-12-11, installer/online/online_installer.cpp).
 *
 * The owner: "an installer online checking current pc and not installed
 * modules and install if needed", and "while installing the server interacts
 * and verifies every step in milliseconds".
 *
 * Public, no sign-in, the same way /dl/... is (releases.js):
 *
 *   GET  /install/:app.json      the newest published version of an app: its
 *                                signed download address, size and SHA-256,
 *                                and a new install session.
 *   POST /install/:app/events    one step of that session (checking,
 *                                connecting, downloading, verifying,
 *                                installing, extras, done, failed), with how
 *                                many milliseconds it took on the PC. Kept,
 *                                timed on the server too, and checked where
 *                                the server can know the answer:
 *                                  verifying  the SHA-256 the PC worked out
 *                                             must be the release's
 *                                  done       the version Windows now lists
 *                                             must be the one that was sent
 *                                The installer stops when the server says
 *                                "not verified".
 *
 * Which version: the newest published one with a file that is not withdrawn
 * (Downloads). Withdrawing a version on Downloads takes it out of the online
 * installers too.
 */
'use strict';

const crypto = require('crypto');
const express = require('express');

const db = require('./db');
const releases = require('./releases');

const STEPS = new Set(['checking', 'connecting', 'downloading', 'verifying', 'installing', 'extras', 'done', 'failed', 'cancelled']);
const SESSION = /^[a-f0-9]{32}$/;
const MAX_EVENTS = 60;
const SESSION_HOURS = 6;

let ready = null;
function tables() {
  ready ??= (async () => {
    await db.run(`CREATE TABLE IF NOT EXISTS adm_install_sessions (
      id           CHAR(32)     NOT NULL,
      app          VARCHAR(16)  NOT NULL,
      release_id   INT UNSIGNED NOT NULL,
      version      VARCHAR(32)  NOT NULL,
      ip           VARCHAR(64)  NULL,
      agent        VARCHAR(190) NULL,
      started_at   DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
      last_step    VARCHAR(16)  NULL,
      outcome      VARCHAR(16)  NULL,
      events       INT          NOT NULL DEFAULT 0,
      PRIMARY KEY (id),
      KEY idx_install_app (app, started_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
    await db.run(`CREATE TABLE IF NOT EXISTS adm_install_events (
      id           BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
      session_id   CHAR(32)     NOT NULL,
      step         VARCHAR(16)  NOT NULL,
      status       VARCHAR(8)   NOT NULL,
      pc_ms        INT UNSIGNED NOT NULL,
      server_ms    INT UNSIGNED NOT NULL,
      verified     TINYINT(1)   NULL,
      detail       VARCHAR(255) NULL,
      data         TEXT         NULL,
      at           DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
      PRIMARY KEY (id),
      KEY idx_install_event_session (session_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`);
  })().catch((e) => { ready = null; throw e; });
  return ready;
}

/** The release an online installer installs, or null. */
async function latest(app) {
  const list = await releases.list({ app });
  for (const r of list) {
    if (!releases.hasFile(r)) continue;
    const url = releases.deviceUrl(r);
    if (url) return { release: r, url };
  }
  return null;
}

const cut = (v, n) => (v == null ? null : String(v).slice(0, n));

const router = express.Router();

router.get('/install/:app.json', async (req, res, next) => {
  const started = process.hrtime.bigint();
  try {
    const app = releases.BY_KEY[req.params.app];
    if (!app) return res.status(404).json({ error: 'No such app.' });
    const found = await latest(app.key);
    if (!found) return res.status(404).json({ error: 'No published version yet.' });
    await tables();
    const session = crypto.randomBytes(16).toString('hex');
    const r = found.release;
    await db.run(
      'INSERT INTO adm_install_sessions (id, app, release_id, version, ip, agent, last_step) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [session, app.key, r.id, r.version, cut(req.ip, 64), cut(req.get('user-agent'), 190), 'connecting']
    );
    res.set('Cache-Control', 'no-store');
    res.json({
      app: app.key,
      name: app.label,
      version: r.version,
      file: r.file,
      size: Number(r.size),
      sha256: r.sha256,
      signed: !!Number(r.signed),
      url: found.url,
      session,
      server_ms: Number((process.hrtime.bigint() - started) / 1000000n),
    });
  } catch (e) { next(e); }
});

router.post('/install/:app/events', express.json({ limit: '8kb' }), async (req, res, next) => {
  const started = process.hrtime.bigint();
  try {
    const b = req.body || {};
    const app = releases.BY_KEY[req.params.app];
    const step = String(b.step || '');
    const status = b.status === 'start' ? 'start' : b.status === 'fail' ? 'fail' : 'ok';
    const pcMs = Math.round(Number(b.ms));
    if (!app || !SESSION.test(String(b.session || '')) || !STEPS.has(step) || !Number.isFinite(pcMs) || pcMs < 0 || pcMs > 3600000) {
      return res.status(400).json({ ok: false, verified: false, message: 'That step report is not valid.' });
    }
    await tables();
    const s = await db.one('SELECT * FROM adm_install_sessions WHERE id = ? AND app = ?', [b.session, app.key]);
    if (!s) return res.status(404).json({ ok: false, verified: false, message: 'Unknown install session. Start the installer again.' });
    if (Date.now() - new Date(s.started_at).getTime() > SESSION_HOURS * 3600 * 1000) {
      return res.status(410).json({ ok: false, verified: false, message: 'This install session has expired. Start the installer again.' });
    }
    if (s.events >= MAX_EVENTS) return res.status(429).json({ ok: false, verified: false, message: 'Too many step reports.' });

    const data = b.data && typeof b.data === 'object' ? b.data : {};
    let verified = null;
    let message = 'Recorded.';
    if (step === 'verifying' && status !== 'start') {
      const r = await releases.get(s.release_id);
      verified = !!r && typeof data.sha256 === 'string' && data.sha256.toLowerCase() === r.sha256;
      message = verified ? 'The download matches the published version.' : 'The download does not match the published version.';
    } else if (step === 'done' && status !== 'start') {
      // The version sent, or a newer one already there (never moved back).
      const have = releases.normalise(data.installed);
      verified = !!have && releases.byVersion({ version: have }, { version: releases.normalise(s.version) }) <= 0;
      message = verified ? `Version ${have} is installed.` : `Windows lists ${cut(data.installed, 32) || 'nothing'}, not ${s.version}.`;
    }
    const serverMs = Number((process.hrtime.bigint() - started) / 1000000n);
    await db.run(
      'INSERT INTO adm_install_events (session_id, step, status, pc_ms, server_ms, verified, detail, data) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [s.id, step, status, pcMs, serverMs, verified == null ? null : verified ? 1 : 0, cut(b.detail, 255), cut(JSON.stringify(data), 4000)]
    );
    const outcome = step === 'done' && status !== 'start' ? (verified ? 'installed' : 'mismatch')
      : step === 'failed' ? 'failed' : step === 'cancelled' ? 'cancelled' : s.outcome;
    await db.run('UPDATE adm_install_sessions SET last_step = ?, outcome = ?, events = events + 1 WHERE id = ?', [step, outcome, s.id]);
    res.json({ ok: true, verified, message, server_ms: Number((process.hrtime.bigint() - started) / 1000000n) });
  } catch (e) { next(e); }
});

/**
 * The online installers themselves, for anyone to download:
 * https://admin.vesopa.com/get/VesopaEPOS-Online.exe (RELEASES_DIR/online).
 */
const ONLINE = /^Vesopa[A-Za-z]+-Online\.exe$/;
router.get('/get/:file', (req, res, next) => {
  if (!ONLINE.test(req.params.file)) return next();
  const file = require('path').join(require('./config').RELEASES_DIR, 'online', req.params.file);
  if (!require('fs').existsSync(file)) return next();
  res.set('Cache-Control', 'public, max-age=300');
  res.download(file, req.params.file);
});

module.exports = { router, latest, STEPS, ONLINE };
