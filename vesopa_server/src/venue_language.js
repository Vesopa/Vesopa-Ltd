'use strict';

/**
 * The venue's language: English or Welsh (owner, 2026-12-20: "Welsh language
 * for Vesopa EPOS, Vesopa Go and Vesopa back office").
 *
 * One setting per venue, chosen in the back office (Settings > Language, or by
 * Vesopa support signed in to the venue). It is the default everywhere: the
 * back office, every Vesopa Go device and every Vesopa EPOS till. Each of
 * those can still pick its own language in its own settings, which wins on
 * that device (the back office per browser, Go and EPOS per device).
 *
 *   GET  /api/venue/language    back office, any signed-in user (dashboard.view)
 *   PUT  /api/venue/language    back office, commerce.edit (Owner, Manager, Vesopa support)
 *   GET  /api/tap/language      a Go device or EPOS till (terminal token)
 *   GET  /api/device/language   a kitchen screen, customer display or kiosk (its own token)
 *
 * Mounted from tap.js, not server.js (whose live copy was edited on the
 * server, so Back office - patch will not replace it).
 */

const express = require('express');

const LANGUAGES = Object.freeze(['en', 'cy']);
const DEFAULT = 'en';

const clean = (v) => (LANGUAGES.includes(String(v || '').toLowerCase()) ? String(v).toLowerCase() : null);

let ready = null;
function ensureTable(pool) {
  ready = ready || pool.query(`CREATE TABLE IF NOT EXISTS bo_venue_language (
      office     VARCHAR(255) NOT NULL PRIMARY KEY,
      language   VARCHAR(8)   NOT NULL DEFAULT 'en',
      updated_by VARCHAR(255) NULL,
      updated_at TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    )`).catch((e) => { ready = null; throw e; });
  return ready;
}

async function languageOf(pool, office) {
  if (!office) return DEFAULT;
  try {
    await ensureTable(pool);
    const [[row]] = await pool.query('SELECT language FROM bo_venue_language WHERE office = ?', [office]);
    return clean(row && row.language) || DEFAULT;
  } catch {
    return DEFAULT;
  }
}

async function setLanguage(pool, office, language, by) {
  const l = clean(language);
  if (!l) {
    const e = new Error(`Language must be one of ${LANGUAGES.join(', ')}`);
    e.status = 400;
    throw e;
  }
  await ensureTable(pool);
  await pool.query(
    `INSERT INTO bo_venue_language (office, language, updated_by) VALUES (?, ?, ?)
     ON DUPLICATE KEY UPDATE language = VALUES(language), updated_by = VALUES(updated_by)`,
    [office, l, String(by || '').slice(0, 255)]);
  return l;
}

/**
 * @param {{ pool, terminal, guard: (perm: string) => any[], officeOf: (req) => Promise<string>, device? }} o
 */
function venueLanguageRoutes({ pool, terminal, device, guard, officeOf }) {
  const router = express.Router();
  router.get('/api/venue/language', guard('dashboard.view'), async (req, res, next) => {
    try {
      res.set('Cache-Control', 'no-store');
      res.json({ language: await languageOf(pool, await officeOf(req)), languages: LANGUAGES });
    } catch (e) { next(e); }
  });
  router.put('/api/venue/language', guard('commerce.edit'), express.json(), async (req, res, next) => {
    try {
      const language = await setLanguage(pool, await officeOf(req), (req.body || {}).language, req.user && req.user.email);
      res.json({ language });
    } catch (e) {
      if (e.status === 400) return res.status(400).json({ error: e.message });
      next(e);
    }
  });
  const forDevice = async (req, res, next) => {
    try {
      res.set('Cache-Control', 'no-store');
      res.json({ language: await languageOf(pool, req.office), languages: LANGUAGES });
    } catch (e) { next(e); }
  };
  router.get('/api/tap/language', terminal, forDevice);
  if (device) router.get('/api/device/language', device, forDevice);
  return router;
}

module.exports = { venueLanguageRoutes, languageOf, setLanguage, LANGUAGES, DEFAULT, clean };
