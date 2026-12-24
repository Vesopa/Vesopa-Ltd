/**
 * The seasonal look of vesopaepos.com and vesopasoftware.com (owner,
 * 2026-12-24: "Create a theme for the Christmas ... new year eve and new year
 * and then we back to the regular at 7th January and a way to control it using
 * the admin.vesopa.com"). The look itself is shared/season; this is its switch.
 *
 * Kept in adm_settings under 'season', changed on Websites (routes.js), and
 * read by both sites, with no sign-in, from
 *
 *   GET /public/season.json
 *     { show, dates: { christmas, eve, newyear, end }, epos, software, motion, countdown, now }
 *
 *   show       auto: follow the dates; christmas, eve, newyear: that one until
 *              it is changed; off: both sites as they always are
 *   dates      the day each look begins, and the day the regular look is back
 *   epos, software   each site on or off
 *   motion     snow, swinging and confetti move (never for a visitor who has
 *              asked their device for less motion)
 *   countdown  to midnight, on New Year's Eve
 *   now        this server's clock, for a visitor whose own is badly wrong
 *
 * The sites follow the same dates by themselves when this cannot be reached.
 */
'use strict';

const express = require('express');
const db = require('./db');

const DEFAULTS = Object.freeze({
  show: 'auto',
  dates: Object.freeze({ christmas: '2026-12-24', eve: '2026-12-31', newyear: '2027-01-01', end: '2027-01-07' }),
  epos: true, software: true, motion: true, countdown: true,
});
const LOOKS = Object.freeze({ christmas: 'Christmas', eve: 'New Year’s Eve', newyear: 'New Year', off: 'Regular' });
const DATES = ['christmas', 'eve', 'newyear', 'end'];
const TICKS = ['epos', 'software', 'motion', 'countdown'];
const ORIGINS = new Set(['https://vesopaepos.com', 'https://www.vesopaepos.com', 'https://vesopasoftware.com', 'https://www.vesopasoftware.com']);

/** A real calendar day, written 2027-01-07. */
function isDay(v) {
  if (typeof v !== 'string' || !/^20\d{2}-\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

/** What is wrong with four dates, in words, or null. */
function datesProblem(d) {
  if (!d || !DATES.every((k) => isDay(d[k]))) return 'Fill in all four dates.';
  if (!DATES.every((k, i) => !i || d[k] > d[DATES[i - 1]])) return 'The dates must follow each other: Christmas, New Year’s Eve, New Year, then back to regular.';
  return null;
}

/** One of the choices under "What shows now". */
const isShow = (v) => typeof v === 'string' && (v === 'auto' || Object.hasOwn(LOOKS, v));

/** Whatever was saved, made whole: anything missing or wrong is its default. */
function clean(saved) {
  const s = saved && typeof saved === 'object' ? saved : {};
  const out = {
    show: isShow(s.show) ? s.show : DEFAULTS.show,
    dates: datesProblem(s.dates) ? { ...DEFAULTS.dates } : Object.fromEntries(DATES.map((k) => [k, s.dates[k]])),
  };
  for (const k of TICKS) out[k] = typeof s[k] === 'boolean' ? s[k] : DEFAULTS[k];
  return out;
}

async function ensure() {
  await db.run(`CREATE TABLE IF NOT EXISTS adm_settings (
    name VARCHAR(64) NOT NULL PRIMARY KEY,
    value TEXT NOT NULL
  )`);
}

let last = null; // the last answer the database gave
let lastAt = 0;

async function read() {
  try {
    await ensure();
    const rows = await db.all("SELECT value FROM adm_settings WHERE name = 'season'");
    last = clean(rows[0] ? JSON.parse(rows[0].value) : null);
    lastAt = Date.now();
    return last;
  } catch (e) {
    // A saved "off" must not turn into baubles because the database is busy.
    return (!(e instanceof SyntaxError) && last) || clean(null);
  }
}

/**
 * The form on the Websites page. A box that is not ticked is not sent at all.
 * "Back to regular now" (do=off) changes only what shows, whatever else is in
 * the form. Throws, in words, when the dates cannot be used.
 */
function fromForm(body, saved) {
  const b = body || {};
  if (b.do === 'off') return { ...clean(saved), show: 'off' };
  const dates = Object.fromEntries(DATES.map((k) => [k, typeof b[k] === 'string' ? b[k].trim() : '']));
  const problem = datesProblem(dates);
  if (problem) throw new Error(problem);
  if (!isShow(b.show)) throw new Error('Choose what shows now.');
  const out = { show: b.show, dates };
  for (const k of TICKS) out[k] = b[k] === '1' || b[k] === 'on' || b[k] === true;
  return out;
}

/** What a refused form held, to show it again: its good choices, and any date as typed. */
function typed(body, saved) {
  const b = body || {};
  const out = { show: isShow(b.show) ? b.show : saved.show, dates: {} };
  for (const k of DATES) out.dates[k] = isDay(b[k]) ? b[k] : '';
  for (const k of TICKS) out[k] = b[k] === '1';
  return out;
}

async function save(values) {
  await ensure();
  await db.run(
    `INSERT INTO adm_settings (name, value) VALUES ('season', ?)
     ON DUPLICATE KEY UPDATE value = VALUES(value)`,
    [JSON.stringify(values)]
  );
  last = clean(values);
  lastAt = Date.now();
  return values;
}

/** Today in the UK, as 2026-12-31. */
const ukDay = (t = Date.now()) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(t));

/** The look showing at that moment: christmas, eve, newyear or off. */
function lookAt(s, t = Date.now()) {
  if (s.show !== 'auto') return s.show;
  const day = ukDay(t);
  if (day < s.dates.christmas || day >= s.dates.end) return 'off';
  return day >= s.dates.newyear ? 'newyear' : day >= s.dates.eve ? 'eve' : 'christmas';
}

const say = (day) => new Date(`${day}T12:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', timeZone: 'Europe/London' });

/** One or two sentences for the top of the card. */
function status(s, t = Date.now()) {
  const sites = [s.epos && 'vesopaepos.com', s.software && 'vesopasoftware.com'].filter(Boolean);
  const look = lookAt(s, t);
  if (!sites.length) return 'Off: neither site is ticked, so both have their regular look.';
  const where = sites.join(' and ');
  if (s.show === 'off') return 'Off: both sites have their regular look until you change this.';
  if (s.show !== 'auto') return `${LOOKS[look]} is showing on ${where} until you change this.`;
  if (look !== 'off') return `${LOOKS[look]} is showing on ${where}. The regular look is back by itself on ${say(s.dates.end)}.`;
  return ukDay(t) < s.dates.christmas
    ? `The regular look, for now. Christmas starts on ${where} on ${say(s.dates.christmas)}.`
    : 'The season is over: both sites have their regular look. Set the next dates when you are ready.';
}

const router = express.Router();
router.options('/public/season.json', cors, (_req, res) => res.sendStatus(204));
router.get('/public/season.json', cors, async (_req, res) => {
  // A minute old at most, or a switch in admin would seem not to work. The
  // database is asked once in five seconds, however many visitors there are.
  res.set('Cache-Control', 'public, max-age=60');
  const s = last && Date.now() - lastAt < 5000 ? last : await read();
  res.json({ ...s, now: Date.now() });
});

function cors(req, res, next) {
  const origin = req.get('origin');
  res.set('Vary', 'Origin');
  if (origin && ORIGINS.has(origin)) res.set({ 'Access-Control-Allow-Origin': origin, 'Access-Control-Allow-Methods': 'GET' });
  next();
}

module.exports = { DEFAULTS, LOOKS, read, save, clean, fromForm, typed, lookAt, status, router };
