'use strict';

/**
 * A venue's plan and what it allows a Vesopa Go device to run as (owner,
 * 2026-12-12: Kitchen and Customer display "show but locked" for venues
 * registered through Vesopa Go).
 *
 * A venue registered in Go or on go.vesopa.com has offices.plan = 'tap'
 * (tap.js createVenue). It runs its devices as EPOS or a card terminal; a
 * Vesopa Kitchen screen or a customer display needs a till plan. The app shows
 * those two modes with a lock and "Needs a till plan", and the server refuses
 * them here, wherever a mode is set or a kitchen/display credential is asked
 * for. Every other plan is untouched.
 */

const TILL_PLAN_MODES = Object.freeze(['kitchen', 'display']);
const LOCK_NOTE = 'Needs a till plan';

/** offices.plan for a venue, or null (no row, no column, or a failed read). */
async function planOf(pool, office) {
  try {
    const [[row]] = await pool.query('SELECT plan FROM offices WHERE contact_email = ? LIMIT 1', [office]);
    return row && row.plan ? String(row.plan) : null;
  } catch (e) {
    if (e.code !== 'ER_BAD_FIELD_ERROR' && e.code !== 'ER_NO_SUCH_TABLE') console.warn('[go] plan:', e.message);
    return null;
  }
}

/** The modes a venue on `plan` may not use: kitchen and display on 'tap'. */
function lockedModes(plan) {
  return plan === 'tap' ? [...TILL_PLAN_MODES] : [];
}

function isLocked(plan, mode) {
  return lockedModes(plan).includes(mode);
}

/** What the back office and the device are told when a locked mode is asked for. */
function lockedMessage(mode) {
  const what = mode === 'kitchen' ? 'Vesopa Kitchen' : 'A customer display';
  return `${what} needs a till plan. Venues registered through Vesopa Go run their devices as EPOS or a card terminal; ask Vesopa to add a till plan.`;
}

module.exports = { TILL_PLAN_MODES, LOCK_NOTE, planOf, lockedModes, isLocked, lockedMessage };
