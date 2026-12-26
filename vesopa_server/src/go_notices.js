/**
 * Which notification a Vesopa Go device gets (owner, 2026-12-25: the kitchen's
 * orders only on a kitchen screen, and a switch for each kind in Settings).
 * What the device runs as decides first, then its own switches:
 *
 *   epos      sales, refunds, offline, orders, daily
 *   kitchen   kitchen: an order for the kitchen (go_live.js)
 *   display   nothing, the customer is looking at it
 *   terminal  nothing
 *   any mode  tv: the box of the TV this very device put a screen on
 *
 * WHAT IT RUNS AS: the mode the back office fixed (go_modes.js), else the one the
 * app sent with its notification token, else the one it last reported, else EPOS.
 * One the venue's plan locks (go_plan.js) does not count.
 *
 * THE SWITCHES come with the token (POST /api/push/device). One the server never
 * received counts as on: a Go from before them has none to turn. As a kitchen screen
 * such a Go keeps the new online, table and kiosk orders until it is updated: it says
 * no mode, and with no box they are the only order notice it has.
 *
 * bo_push.js sends the ordinary notifications and go_live.js the boxes. Nothing
 * here may stop either: what cannot be read is as if it was never there.
 */
'use strict';

const goPlan = require('./go_plan');

const BY_MODE = { epos: ['sales', 'refunds', 'offline', 'orders', 'daily'], kitchen: ['kitchen'], display: [], terminal: [] };
const ANY = ['tv'];
const MODES = Object.keys(BY_MODE);
const KINDS = [...Object.values(BY_MODE).flat(), ...ANY];

const warn = (what, e) => { if (e.code !== 'ER_NO_SUCH_TABLE' && e.code !== 'ER_BAD_FIELD_ERROR') console.warn(`[go_notices] ${what}:`, e.message); };
const read = (raw) => {
  try { return (typeof raw === 'string' ? JSON.parse(raw) : raw) || {}; } catch { return {}; }
};

/** All seven, on unless this device switched it off. */
const switches = (raw) => { const p = read(raw); return Object.fromEntries(KINDS.map((k) => [k, p[k] !== false])); };

/** The same venue, however its address was typed. */
const sameVenue = (a, b) => String(a || '').trim().toLowerCase() === String(b || '').trim().toLowerCase();

/**
 * What the venue's devices are set to and last said they run, for modeOf(). A
 * read of its own and not a join with bo_push_devices: the two tables' collations
 * may differ, and that error would silence everything.
 */
async function modesOf(pool, office) {
  const locked = goPlan.lockedModes(await goPlan.planOf(pool, office));
  const may = (m) => (MODES.includes(m) && !locked.includes(m) ? m : null);
  const of = new Map();
  try {
    const [rows] = await pool.query('SELECT device_id, mode, running FROM bo_go_device_modes WHERE office = ?', [office]);
    for (const r of rows) of.set(String(r.device_id), { set: may(r.mode), running: may(r.running) });
  } catch (e) { warn('modes', e); }
  return { of, may };
}

/** `d` is the device's row in bo_push_devices. */
function modeOf(d, { of, may }) {
  const m = (d.device_id && of.get(String(d.device_id))) || {};
  return m.set || may(d.mode) || m.running || 'epos';
}

/** Is this device to be told of this kind? */
function wants(d, kind, modes) {
  // The delivery app's phones: new orders, to those who asked for them (delivery.js), and never the till's money.
  if (d.app === 'scrumvx') return kind === 'orders' && read(d.prefs).orders !== false;
  if (d.app && d.app !== 'go') return BY_MODE.epos.includes(kind) && read(d.prefs)[kind] !== false;
  const mode = modeOf(d, modes);
  const older = kind === 'orders' && mode === 'kitchen' && !d.mode;
  return (ANY.includes(kind) || older || BY_MODE[mode].includes(kind)) && switches(d.prefs)[kind] === true;
}

/** The licence seat behind a till token, and the device that holds it. */
async function seatOf(pool, req) {
  const seat = req.seatId || (req.terminal && req.terminal.jti) || null;
  if (!seat) return { seat: null, device: null };
  try {
    const [[row]] = await pool.query('SELECT device_id FROM bo_till_seats WHERE id = ? AND office = ?', [seat, req.office]);
    return { seat: String(seat).slice(0, 36), device: row && row.device_id ? String(row.device_id) : null };
  } catch (e) {
    warn('seat', e);
    return { seat: null, device: null };
  }
}

/**
 * Those of `devs` that are still signed in. One whose seat was given back (signed
 * out on the back office's Devices page) can no longer say so itself, so it is
 * switched off here. Seats that cannot be read let it through, as they do a till.
 */
async function signedIn(pool, office, devs) {
  const seats = [...new Set(devs.map((d) => d.seat_id).filter(Boolean).map(String))];
  if (!seats.length) return devs;
  try {
    const [rows] = await pool.query(
      `SELECT id FROM bo_till_seats WHERE office = ? AND released_at IS NOT NULL AND id IN (${seats.map(() => '?').join(', ')})`,
      [office, ...seats]);
    const out = new Set(rows.map((r) => String(r.id)));
    if (!out.size) return devs;
    for (const d of devs.filter((x) => out.has(String(x.seat_id)))) {
      // The seat again: it may have signed in anew this second.
      await pool.query('UPDATE bo_push_devices SET disabled_at = NOW() WHERE id = ? AND seat_id = ?', [d.id, d.seat_id])
        .catch((e) => warn('signed out', e));
    }
    return devs.filter((d) => !out.has(String(d.seat_id)));
  } catch (e) {
    warn('seats', e);
    return devs;
  }
}

/**
 * A venue's devices, their modes or their switches changed: whoever keeps
 * something standing on them looks again (go_live.js). `left`: the hash of a
 * phone that signed out of this venue. `moved`: [old hash, new hash], one phone
 * that Firebase gave another token. Never throws, and need not be waited for.
 */
const listeners = new Set();
const onChange = (fn) => { listeners.add(fn); return () => listeners.delete(fn); };
const changed = (office, what = {}) => Promise.all([...listeners].map(async (fn) => {
  try { await fn(office, what); } catch (e) { warn('changed', e); }
}));

module.exports = { BY_MODE, KINDS, MODES, switches, sameVenue, modesOf, modeOf, wants, seatOf, signedIn, onChange, changed };
