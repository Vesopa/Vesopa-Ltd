/**
 * go.vesopa.com's switches (owner, 2026-12-18): "Hide the entry with sound
 * with vesopa V animation for the listing from back office."
 *
 * Kept in adm_settings under 'go_site', changed on Websites (routes.js), and
 * read by the site itself, with no sign-in, from
 *
 *   GET /public/go-site.json   { intro, announce }
 *
 *   intro     the way in: the Vesopa V draws itself, with the choice to
 *             enter with sound or quietly. Off: the page opens straight away
 *             and the Sound button in the header still works.
 *   announce  the "Now on Google Play" launch strip at the top of the page.
 *
 * Both are on until somebody turns them off. When the site cannot reach this
 * address it keeps both on, as they were before the switch existed.
 */
'use strict';

const express = require('express');
const db = require('./db');

const DEFAULTS = Object.freeze({ intro: true, announce: true });
const ORIGINS = new Set(['https://go.vesopa.com', 'https://www.go.vesopa.com']);

async function ensure() {
  await db.run(`CREATE TABLE IF NOT EXISTS adm_settings (
    name VARCHAR(64) NOT NULL PRIMARY KEY,
    value TEXT NOT NULL
  )`);
}

async function read() {
  try {
    await ensure();
    const rows = await db.all("SELECT value FROM adm_settings WHERE name = 'go_site'");
    const saved = rows[0] ? JSON.parse(rows[0].value) : {};
    const out = {};
    for (const key of Object.keys(DEFAULTS)) out[key] = typeof saved[key] === 'boolean' ? saved[key] : DEFAULTS[key];
    return out;
  } catch {
    return { ...DEFAULTS };
  }
}

/** A form's ticks: a box that is not ticked is not sent at all. */
function fromForm(body) {
  const out = {};
  for (const key of Object.keys(DEFAULTS)) out[key] = body != null && (body[key] === '1' || body[key] === 'on' || body[key] === true);
  return out;
}

async function save(values) {
  await ensure();
  await db.run(
    `INSERT INTO adm_settings (name, value) VALUES ('go_site', ?)
     ON DUPLICATE KEY UPDATE value = VALUES(value)`,
    [JSON.stringify(values)]
  );
  return values;
}

const router = express.Router();
router.options('/public/go-site.json', cors, (_req, res) => res.sendStatus(204));
router.get('/public/go-site.json', cors, async (_req, res) => {
  res.set('Cache-Control', 'public, max-age=60');
  res.json(await read());
});

function cors(req, res, next) {
  const origin = req.get('origin');
  if (origin && ORIGINS.has(origin)) {
    res.set({ 'Access-Control-Allow-Origin': origin, 'Access-Control-Allow-Methods': 'GET', Vary: 'Origin' });
  }
  next();
}

module.exports = { DEFAULTS, read, save, fromForm, router };
