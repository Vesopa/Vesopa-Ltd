/**
 * Training mode, on the server's side.
 *
 * "Sales made in Training Mode should not be sent to the back office and should
 * not count towards the sales figures on the till."
 *
 * The till does the real work (1.7.3.0 and later): a bill rung up by a training
 * account is marked, kept on that till, left out of its X and Z, and never put
 * in the outbox. This file is the other half -- the server refusing to record
 * one anyway -- because "the till will not send it" is a promise about software
 * that is not always the latest version:
 *
 *   * an older till never heard of training accounts, so `/till/staff` does not
 *     give it any (see `staffFilter`) -- a trainee cannot sign on there at all;
 *   * anything that still arrives marked `training`, or rung up by a training
 *     account, is answered 200 and written nowhere (see `isTrainingSale`).
 *
 * 200 and not an error, on purpose. The till's outbox retries anything that is
 * not a success, so refusing a training sale would have a till retry it for
 * ever and report a sync fault that is not one.
 */

/** The answer to a training sale: taken, and recorded nowhere. */
const IGNORED = Object.freeze({ status: 'ignored', reason: 'training' });

/** Said to a till that asks to move money in training. */
const REFUSED =
  'Training mode: no gift card, deposit, voucher or points were used.';

/**
 * Whether this tenant key is a practice venue's (demo_venue.js).
 *
 * Asked of the address and not the database, because it is asked on every
 * sale: `.invalid` cannot be registered (RFC 2606), so no real venue has one.
 */
function isPracticeOffice(office) {
  return String(office || '').trim().toLowerCase().endsWith('@vesopa.invalid');
}

/**
 * Whether this till understands training accounts.
 *
 * Asked by the till, not guessed from a version string: `/till/staff?features=
 * training`. A till that does not say so is given no training accounts, because
 * on it a trainee's sales would be real.
 */
function tillUnderstandsTraining(req) {
  const asked = String((req.query && req.query.features) || '');
  if (asked.split(',').map((s) => s.trim()).includes('training')) return true;
  // A practice venue (demo_venue.js) holds only training accounts and takes no
  // money, so any device signed in to one is given them -- Vesopa Go asks
  // without `features=training`, and found an empty staff list there, so no
  // PIN could sign on (owner, 2026-10-30).
  return isPracticeOffice(req.office);
}

/**
 * Whether a member of staff is a training account.
 *
 * A missing column (a server whose migration has not run) means nobody is, which
 * is exactly true: there is nowhere yet to have marked anybody.
 */
async function isTrainingStaff(db, office, staffId) {
  const id = Number(staffId);
  if (!office || !Number.isInteger(id) || id <= 0) return false;
  try {
    const [[row]] = await db.query(
      'SELECT training FROM bo_clarks WHERE id = ? AND email = ?',
      [id, office]
    );
    return !!(row && Number(row.training) === 1);
  } catch (e) {
    if (e.code === 'ER_BAD_FIELD_ERROR') return false;
    throw e;
  }
}

/** The same question, for the routes that carry a PIN rather than an id. */
async function isTrainingPin(db, office, pin) {
  if (!office || !pin) return false;
  try {
    const [[row]] = await db.query(
      'SELECT training FROM bo_clarks WHERE email = ? AND pin_code = ? LIMIT 1',
      [office, String(pin)]
    );
    return !!(row && Number(row.training) === 1);
  } catch (e) {
    if (e.code === 'ER_BAD_FIELD_ERROR') return false;
    throw e;
  }
}

/**
 * Whether a payment was made with a test card, so no money came in: Vesopa Go's
 * sandbox card reader and its pretend Tap to Pay say so in the reference
 * (pay_page.dart). Only a card that says so: anything less certain is money,
 * a deposit or a voucher somebody named "test:" among them.
 */
function isTestPayment(payment) {
  return Boolean(payment) && payment.method === 'card' && String(payment.reference || '').startsWith('test:');
}

/**
 * A finished sale that test cards paid the whole of. A bill still open is never
 * one (it has no `closed_at`): it has to stay on the shared plan.
 */
function isTestCardSale(body) {
  const paid = body && body.closed_at && Array.isArray(body.payments) ? body.payments : [];
  return paid.length > 0 && paid.every(isTestPayment);
}

// The test card sales just thrown away. The member's points are asked for in a
// request of their own straight after the sale, and that says nothing about how
// it was paid. The last few are enough.
const testSales = new Set();

function rememberTestSale(id) {
  if (!id) return;
  testSales.add(String(id));
  if (testSales.size > 500) testSales.delete(testSales.values().next().value);
}

/** Whether points are asked for a sale that a test card paid. */
const wasTestSale = (orderId) => testSales.has(String(orderId || ''));

/**
 * Whether a sale, a void or a bill is a training one.
 *
 * Either the till said so, or it was rung up by a training account -- the
 * second catches a till that marks nothing, which is the whole reason for a
 * server-side check.
 *
 * NEVER one inside a practice venue (2026-12-23). Only training accounts sign
 * on there, so this used to answer yes to everything they did: every practice
 * sale, table, void and kitchen ticket was answered 200 and thrown away, and
 * the practice venue's reports, tables and kitchen screens stayed empty. The
 * filter is for keeping practice out of a LIVE venue; a practice venue is
 * where it is meant to be written down.
 *
 * A sale paid with test cards alone is one too (2026-12-25): it was filed as an
 * ordinary card sale, in the takings and the Z, though no money arrived.
 */
async function isTrainingSale(db, office, body) {
  if (!body) return false;
  if (isPracticeOffice(office)) return false;
  // First, as a newer Go marks its own as training: points may be asked for
  // those too, by a loyalty card tapped after the sale.
  if (isTestCardSale(body)) {
    rememberTestSale(body.id);
    return true;
  }
  if (body.training === true || body.training === 1) return true;
  if (await isTrainingStaff(db, office, body.staff_id)) return true;
  if (await isTrainingPin(db, office, body.clerk_pin)) return true;
  return false;
}

module.exports = {
  IGNORED,
  REFUSED,
  isPracticeOffice,
  isTestPayment,
  wasTestSale,
  tillUnderstandsTraining,
  isTrainingStaff,
  isTrainingPin,
  isTrainingSale,
};
