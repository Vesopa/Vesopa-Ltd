/**
 * How a venue's Echo screens look (owner, 2026-12-22: "motions and graphics
 * and animations branding Vesopa and follow venue choice ... settings of
 * Alexa inside Vesopa Play settings").
 *
 *   look     'vesopa'  the Vesopa Go icon and Vesopa's lime
 *            'venue'   the venue's own logo and colour: what it chose for its
 *                      app, Wallet card or dine-in page (loyalty_app.js
 *                      brandFor), so there is nothing to type in twice
 *   motion   the icon draws itself when the skill opens, new orders slide in
 *   adverts  the customer display adverts play on Echos too
 *   sounds   a bell on a Kitchen Display when a new order comes
 *   locked   a Customer Display is not changed by voice, only in Go or here
 *
 * Changed in Vesopa Go and the back office (Vesopa Play > Alexa) and at
 * play.vesopa.com/alexa.
 */
'use strict';

const LIME = '#C6E24A';
const DEFAULTS = Object.freeze({ look: 'vesopa', motion: true, adverts: true, sounds: true, locked: false });
const SWITCHES = ['motion', 'adverts', 'sounds', 'locked'];

const rgb = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
const luminance = (c) => c.map((v) => v / 255).map((v) => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4))
  .reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0);
const contrast = (a, b) => { const [x, y] = [luminance(a), luminance(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };

/** `hex`, made lighter until it reads on the screens' near-black (4.5 to 1). */
function onDark(hex) {
  let c = rgb(hex);
  const ground = rgb('#20201D'); // the cards, the lightest ground it is used on
  for (let i = 0; i < 20 && contrast(c, ground) < 4.5; i++) c = c.map((v) => Math.round(v + (255 - v) * 0.12));
  return `#${c.map((v) => v.toString(16).padStart(2, '0')).join('')}`.toUpperCase();
}

/** A colour, rather than a black, white or grey. */
const isColour = (hex) => /^#[0-9a-f]{6}$/i.test(hex || '') && Math.max(...rgb(hex)) - Math.min(...rgb(hex)) >= 40;

function createSettings({ pool, mediaBase, brandFor = (...a) => require('./loyalty_app').brandFor(...a), log = console }) {
  const TABLE = `CREATE TABLE IF NOT EXISTS epos_play_alexa_settings (
      office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL PRIMARY KEY,
      look VARCHAR(16) NOT NULL DEFAULT 'vesopa',
      motion TINYINT(1) NOT NULL DEFAULT 1,
      adverts TINYINT(1) NOT NULL DEFAULT 1
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`;

  // The table was live for a day before these two.
  const UPGRADE = 'ALTER TABLE epos_play_alexa_settings ADD COLUMN IF NOT EXISTS sounds TINYINT(1) NOT NULL DEFAULT 1, ADD COLUMN IF NOT EXISTS locked TINYINT(1) NOT NULL DEFAULT 0';

  async function get(office) {
    const [[row]] = await pool.query('SELECT look, motion, adverts, sounds, locked FROM epos_play_alexa_settings WHERE office = ?', [office]);
    return row ? { look: row.look === 'venue' ? 'venue' : 'vesopa', ...Object.fromEntries(SWITCHES.map((k) => [k, Boolean(row[k])])) } : { ...DEFAULTS };
  }

  /** Only what is named changes; anything else sent is ignored. */
  async function save(office, patch = {}) {
    const s = await get(office);
    if (['vesopa', 'venue'].includes(patch.look)) s.look = patch.look;
    for (const k of SWITCHES) if (typeof patch[k] === 'boolean') s[k] = patch[k];
    await pool.query(
      `INSERT INTO epos_play_alexa_settings (office, look, motion, adverts, sounds, locked) VALUES (?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE look = VALUES(look), motion = VALUES(motion), adverts = VALUES(adverts), sounds = VALUES(sounds), locked = VALUES(locked)`,
      [office, s.look, ...SWITCHES.map((k) => (s[k] ? 1 : 0))]);
    return s;
  }

  /** The venue's own colour and logo, as an Echo can draw them. */
  async function venueBrand(office) {
    try {
      const [[app]] = await pool.query('SELECT * FROM epos_loyalty_app WHERE office = ?', [office]);
      const brand = await brandFor(pool, office, app);
      const [[receipt]] = await pool.query('SELECT logo_url FROM epos_branding WHERE office = ?', [office]);
      const colour = [brand.colours.primary, brand.colours.accent].find(isColour);
      let logo = null;
      for (const l of [brand.logo, receipt && receipt.logo_url]) {
        if (logo || !l) continue;
        const u = new URL(l, mediaBase);
        if (u.protocol === 'https:' && !/\.svg$/i.test(u.pathname)) logo = u.href;
      }
      return { accent: colour ? onDark(colour) : LIME, logo };
    } catch (e) {
      if (log.warn) log.warn('[alexa] venue look', e.message);
      return { accent: LIME, logo: null };
    }
  }

  /** What the screens are drawn with. */
  async function lookOf(office) {
    const s = await get(office);
    return { own: s.look === 'venue', motion: s.motion, ...(s.look === 'venue' ? await venueBrand(office) : { accent: LIME, logo: null }) };
  }

  return { TABLE, UPGRADE, get, save, lookOf, venueBrand };
}

module.exports = { createSettings, onDark, isColour, DEFAULTS };
