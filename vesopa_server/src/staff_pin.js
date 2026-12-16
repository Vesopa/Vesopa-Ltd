'use strict';

/**
 * Staff PIN rules, shared by the back office (/staff) and the till's own
 * Add staff (/till/staff) so a person created in one can always sign on in
 * the other.
 *
 * A PIN is 1 to 8 digits, and no two people at one venue may have the same
 * PIN (owner, 2026-12-16). Different venues may use the same PINs. A PIN that
 * starts another (1 and 12) is allowed: the till waits a moment for another
 * digit before signing on in that case.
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
  }
  return null;
}

module.exports = { MIN_PIN, MAX_PIN, PIN_RULE, validPin, pinClash };
