'use strict';

/**
 * Staff PIN rules, shared by the back office (/staff) and the till's own
 * Add staff (/till/staff) so a person created in one can always sign on in
 * the other.
 *
 * A PIN is 1 to 8 digits. The till signs somebody on the moment the digits
 * typed are exactly their PIN, without an Enter key. That only works when no
 * PIN is the start of another: with "1" and "12" on one venue, typing 1 would
 * sign on the first person before the second could press 2. So, beside an
 * exact duplicate, a PIN that starts another person's PIN, or that another
 * person's PIN starts with, is refused too, naming who holds it.
 */

const MIN_PIN = 1;
const MAX_PIN = 8;
const PIN_RULE = `A PIN must be ${MIN_PIN} to ${MAX_PIN} digits, numbers only.`;

function validPin(pin) {
  return /^\d{1,8}$/.test(String(pin ?? ''));
}

/**
 * The reason this PIN cannot be used at this venue, or null when it can.
 * `excludeId` is the person being edited, so keeping their own PIN is fine.
 */
async function pinClash(pool, office, pin, excludeId = null) {
  const mine = String(pin).trim();
  const [rows] = await pool.query(
    `SELECT id, clark_name, pin_code FROM bo_clarks
      WHERE email = ? AND pin_code IS NOT NULL AND pin_code <> ''`,
    [office]
  );
  for (const r of rows) {
    if (excludeId != null && String(r.id) === String(excludeId)) continue;
    const theirs = String(r.pin_code).trim();
    if (!theirs) continue;
    if (theirs === mine) {
      return `That PIN is already in use by ${r.clark_name}. Choose a different PIN.`;
    }
    if (theirs.startsWith(mine) || mine.startsWith(theirs)) {
      return `That PIN overlaps ${r.clark_name}'s PIN (one starts with the other), so the till could not tell you apart. Choose a different PIN.`;
    }
  }
  return null;
}

module.exports = { MIN_PIN, MAX_PIN, PIN_RULE, validPin, pinClash };
