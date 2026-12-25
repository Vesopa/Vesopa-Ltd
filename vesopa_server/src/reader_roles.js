'use strict';

/**
 * Always-on Vesopa Reader roles (owner, 2026-12-08: "Vesopa Reader modes";
 * phase 4). A reader's role is a back-office setting, `till` by default:
 *
 *   till     waits for a job from Vesopa Go (pay, read, identify), as before
 *   checkin  a member taps in at the door: a check-in is kept for them
 *   clock    staff tap in or out: epos_time_clock, as /till/clock does
 *   kiosk    anyone taps: the server says whether the card is known
 *
 * In the last three the reader listens all the time and sends each tap
 * ({"t":"tap","id","credential","ts"}); the server answers
 * {"t":"tap_result","id","outcome":"ok|refused|unknown","message"} and the
 * reader beeps (one short: ok, three: refused, one long: unknown). Check-in
 * and clock taps made while the reader was offline come later, oldest first,
 * with the time they were made (`ts`, seconds), so a shift starts when the
 * card was tapped, not when the Wi-Fi came back.
 *
 * The server decides who a card belongs to (reader_credentials.js, then the
 * staff swipe_card for clock); the reader sends what was tapped, never who.
 */

const creds = require('./reader_credentials');
const { PASS_TEXT } = require('./reader_apple_pass');

const ROLES = ['till', 'checkin', 'clock', 'kiosk'];
/** Pins a buzzer may use: outputs that are free on the reader (not the PN532's 21/22, the LED's 2 or BOOT). */
const BUZZER_PINS = [4, 5, 12, 13, 14, 15, 16, 17, 18, 19, 23, 25, 26, 27, 32, 33];
/** A queued tap older than this is refused: it is too late to clock anyone in for it. */
const QUEUED_MAX_MS = 7 * 24 * 3600 * 1000;

const roleOf = (v) => (ROLES.includes(v) ? v : 'till');
/** A buzzer pin, or null (no buzzer: the default). */
const buzzerOf = (v) => {
  if (v === null || v === undefined || v === '' || v === false) return null;
  const n = Number(v);
  return BUZZER_PINS.includes(n) ? n : undefined;  // undefined: not a pin it may use
};

/** Check-ins at the door, kept in bo_reader_checkins. Without a database (tests), memory. */
function checkinStore(pool) {
  const list = [];
  if (!pool) {
    return {
      async add(office, readerId, customerId, at) { list.push({ office, readerId, customerId, at }); },
      async recent(office, limit = 50) { return list.filter((c) => c.office === office).slice(-limit).reverse().map((c) => ({ at: new Date(c.at).toISOString(), reader_id: c.readerId, customer_id: c.customerId })); },
      list,
    };
  }
  let ready = null;
  const ensure = () => (ready = ready || pool.query(`CREATE TABLE IF NOT EXISTS bo_reader_checkins (
      id BIGINT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      at DATETIME(3) NOT NULL,
      reader_id VARCHAR(40) NOT NULL,
      customer_id VARCHAR(36) NOT NULL,
      KEY office_at (office, at),
      KEY office_customer (office, customer_id, at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`).catch((e) => { ready = null; throw e; }));
  return {
    async add(office, readerId, customerId, at) {
      await ensure();
      await pool.query('INSERT INTO bo_reader_checkins (office, at, reader_id, customer_id) VALUES (?, ?, ?, ?)', [office, new Date(at), readerId, customerId]);
    },
    async recent(office, limit = 50) {
      await ensure();
      const [rows] = await pool.query(`SELECT k.at, k.reader_id, k.customer_id, c.name
        FROM bo_reader_checkins k LEFT JOIN epos_customers c ON c.id = k.customer_id AND c.email_key = k.office
        WHERE k.office = ? ORDER BY k.at DESC LIMIT ?`, [office, limit]).catch(() => pool.query(
        'SELECT at, reader_id, customer_id FROM bo_reader_checkins WHERE office = ? ORDER BY at DESC LIMIT ?', [office, limit]));
      return rows.map((r) => ({ at: new Date(r.at).toISOString(), reader_id: r.reader_id, customer_id: r.customer_id, name: r.name || null }));
    },
  };
}

/**
 * One tap on a reader in an always-on role: { outcome, reason?, message }.
 * at: when the card was tapped (ms); the reader's own clock for a queued tap.
 */
async function roleTap({ office, readerId, role, credential, at, queued, credentials, staff, checkins, sun, passes, now }) {
  let cred = creds.credentialOf(credential);
  if (!cred) return { outcome: 'unknown', reason: 'unreadable', message: 'That card could not be read.' };
  if (cred.type === 'phone') {
    credentials.noteTap(office, readerId, cred, role, 'unknown', null);
    return { outcome: 'unknown', reason: 'phone', message: 'A phone gives a new id on every tap: use a card.' };
  }
  if (queued && now() - at > QUEUED_MAX_MS) return { outcome: 'refused', reason: 'too_old', message: 'Tapped too long ago.' };
  // An NTAG 424 DNA tap: checked with the venue's keys (reader_sun.js), or its plain id without them.
  if (sun) {
    const c = sun.check(office, cred);
    if (!c.cred) return { outcome: c.outcome, reason: c.reason, message: c.reason === 'replayed' ? 'That tap was seen before: a copy?' : 'That secure tag did not check out.' };
    cred = c.cred;
  }
  let who;
  if (cred.type === 'vas' || cred.type === 'gst') {
    // A member's card in Apple Wallet (reader_apple_pass.js) or Google Wallet (reader_smart_tap.js).
    who = passes ? await passes.check(office, cred.value, cred) : { outcome: 'unknown', reason: 'pass_off' };
    cred = { ...cred, identity: who.identity };
    if (who.outcome !== 'ok') {
      credentials.noteTap(office, readerId, cred, role, who.outcome, null);
      return { outcome: role === 'kiosk' && who.reason === 'other_venue' ? 'ok' : who.outcome, reason: who.reason, identity: who.identity, message: who.message || PASS_TEXT[who.reason] || 'That Wallet card could not be read.' };
    }
  } else who = credentials.resolve(office, cred);
  // The back office's own staff cards (bo_clarks.swipe_card) count for the clock.
  if (who.outcome === 'unknown' && role === 'clock' && (cred.type === 'uid' || cred.type === 'tag')) {
    const s = await staff.byCard(office, cred.uid || cred.value);
    if (s) who = { outcome: 'ok', holder: { holder_kind: 'staff', holder_id: s.id, status: 'active', ref: null } };
  }
  const h = who.holder;
  const answer = await (async () => {
    if (who.outcome !== 'ok') return { outcome: who.outcome, reason: who.reason, message: who.outcome === 'refused' ? `That card is ${who.reason}.` : 'That card is not known here.' };
    if (role === 'checkin') {
      if (h.holder_kind !== 'member') return { outcome: 'refused', reason: 'not_member', message: 'Not a member card.' };
      await checkins.add(office, readerId, h.holder_id, at);
      return { outcome: 'ok', message: 'Checked in.', holder: { kind: 'member', id: h.holder_id } };
    }
    if (role === 'clock') {
      if (h.holder_kind !== 'staff') return { outcome: 'refused', reason: 'not_staff', message: 'Not a staff card.' };
      const row = await staff.get(office, h.holder_id);
      if (!row) return { outcome: 'unknown', reason: 'staff_gone', message: 'That member of staff is not here any more.' };
      const name = row.clark_name || '';
      const c = await staff.clock(office, { id: h.holder_id, name }, `reader:${readerId}`, queued ? new Date(at) : null);
      if (c.state === 'skipped') return { outcome: 'ok', reason: 'before_shift', message: 'A tap from before the open shift: left out.', holder: { kind: 'staff', id: h.holder_id, name } };
      return { outcome: 'ok', message: `${name || 'Staff'} clocked ${c.state}.`, clock: c.state, holder: { kind: 'staff', id: h.holder_id, name } };
    }
    // kiosk: is the card known, and whose kind.
    return { outcome: 'ok', message: h.holder_kind === 'staff' ? 'Staff card.' : 'Member card.', holder: { kind: h.holder_kind, id: h.holder_id } };
  })();
  credentials.noteTap(office, readerId, cred, role, answer.outcome, answer.outcome === 'ok' ? h : null);
  return cred.type === 'vas' || cred.type === 'gst' ? { ...answer, identity: cred.identity } : answer;
}

module.exports = { ROLES, BUZZER_PINS, QUEUED_MAX_MS, roleOf, buzzerOf, checkinStore, roleTap };
