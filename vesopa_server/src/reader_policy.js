'use strict';

/**
 * Which version the Vesopa Readers run, and when they take it (owner,
 * 2026-12-25: "publish the OTA updates with release versions ... I just need
 * to choose the working hours", "like we do in the EPOS and other apps").
 *
 * One choice for every registered reader, made in admin.vesopa.com > Readers:
 *
 *   version   'none'     only when somebody presses Update (until it is chosen)
 *             'newest'   each new release as it comes
 *             '0.12.0'   up to that one and no further. A reader never goes
 *                        back: the firmware refuses an older version
 *   from, to  the working hours. A reader updates by itself only outside them,
 *             by the clock of its own venue (region.js), and only when it has
 *             not been used for ten minutes (reader_firmware.js). The same time
 *             twice: any hour will do
 *
 * Update pressed, there or in the back office or in Vesopa Go, never waits.
 */

const VERSION = /^\d{1,4}\.\d{1,4}\.\d{1,4}$/;
const TIME = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
const DEFAULTS = { version: 'none', from: '09:00', to: '23:00' };
const HOME = 'Europe/London';
/** A venue's clock is asked for again after this long. */
const ZONE_MS = 60 * 60 * 1000;

/** The time on the wall there, "HH:MM". An unknown zone is taken as the UK. */
function clockIn(zone, at) {
  const show = (z) => new Intl.DateTimeFormat('en-GB', { timeZone: z, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date(at));
  try { return show(zone); } catch { return show(HOME); }
}

/** Is `time` within from..to? Hours that run past midnight (18:00 to 03:00) are fine. */
function working(time, { from, to }) {
  if (from === to) return false;
  return from < to ? time >= from && time < to : time >= from || time < to;
}

function readerPolicy({ pool = null, now = () => Date.now(), zoneOf = null } = {}) {
  let policy = { ...DEFAULTS, setAt: null, setBy: null };
  /** office -> { zone, at } */
  const zones = new Map();
  const region = zoneOf || (async (office) => {
    if (!pool) return HOME;
    const { regionStore } = require('./region');
    region.store = region.store || regionStore(pool);
    return (await region.store.regionFor(office)).timezone;
  });
  const ready = !pool ? Promise.resolve() : (async () => {
    await pool.query(`CREATE TABLE IF NOT EXISTS bo_reader_settings (
      k VARCHAR(32) NOT NULL PRIMARY KEY,
      v TEXT NOT NULL,
      set_at DATETIME(3) NOT NULL,
      set_by VARCHAR(191) NULL
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`);
    const [[row]] = await pool.query("SELECT v, set_at, set_by FROM bo_reader_settings WHERE k = 'updates'");
    if (row) policy = { ...DEFAULTS, ...JSON.parse(row.v), setAt: new Date(row.set_at).getTime(), setBy: row.set_by || null };
  })().catch((e) => console.warn('[reader_policy] could not read the settings:', e.message));

  /** The venue's clock, or null while it is being asked for: then nothing starts yet. */
  function zone(office) {
    const z = zones.get(office);
    if (!z || now() - z.at > ZONE_MS) {
      zones.set(office, { zone: z ? z.zone : null, at: now() });
      Promise.resolve().then(() => region(office)).catch(() => HOME).then((got) => zones.set(office, { zone: got || HOME, at: now() }));
    }
    return z ? z.zone : null;
  }

  return {
    ready,
    get: () => ({ ...policy }),
    /** May a reader at this venue start updating by itself now? Until hours are saved, at any time, as before them. */
    mayStart(office) {
      if (!policy.setAt) return true;
      const z = zone(office);
      return !!z && !working(clockIn(z, now()), policy);
    },
    /** Saved: null, or what is wrong with it in words. */
    async set({ version, from, to }, by) {
      if (version !== 'none' && version !== 'newest' && !VERSION.test(version || '')) return 'Which version should the readers run?';
      if (!TIME.test(from || '') || !TIME.test(to || '')) return 'Choose when the working hours start and end.';
      const at = now();
      if (pool) {
        await pool.query(`INSERT INTO bo_reader_settings (k, v, set_at, set_by) VALUES ('updates', ?, ?, ?)
          ON DUPLICATE KEY UPDATE v = VALUES(v), set_at = VALUES(set_at), set_by = VALUES(set_by)`, [JSON.stringify({ version, from, to }), new Date(at), by || null]);
      }
      policy = { version, from, to, setAt: at, setBy: by || null };
      return null;
    },
  };
}

module.exports = { readerPolicy, working, clockIn, DEFAULTS };
