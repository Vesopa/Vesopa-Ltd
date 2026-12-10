/**
 * The open till routes, and the token that will close them (2026-12-10).
 *
 * /till/customers, /till/receipts, /till/orders, /till/events, /till/voids,
 * /till/wastage, /till/kitchen/tickets and /reports/end-of-day were written
 * for a till that held no credential, so they take the venue from the body or
 * the query string: anybody who knows a venue's contact email can read its
 * customers and receipts, or post sales, voids and refunds into its books
 * (bug hunt 2026-12-10, ids 1, 2, 3, 5, 6, 7).
 *
 * They cannot simply demand a token today: every Vesopa EPOS till released so
 * far calls them with none, and refusing it would stop venues selling. So this
 * is the first of three steps:
 *
 *   1. (here) A terminal token is ACCEPTED on these routes. When one is sent
 *      (Vesopa Go already sends its own on every call) the venue is the
 *      token's and whatever office the body or query names is ignored. A token
 *      that does not verify is refused, so a client cannot fall back to the
 *      open door by sending rubbish. With no token at all the route answers as
 *      it always has, apart from the limits each route now puts on what an
 *      unsigned call may do.
 *   2. An EPOS release sends its terminal token on these calls.
 *   3. Per venue, once its tills run that release, the owner switches on
 *      "require till token" and token-less calls for that venue are refused.
 *      The switch is read here; nothing turns it on yet.
 *
 * A token with some other valid scope (a kitchen screen's, a display's, a
 * back-office session) is treated as no terminal token: none of those was
 * ever sent to these routes on purpose, and refusing them would be a new way
 * to break a device rather than a way to protect a venue.
 */
const jwt = require('jsonwebtoken');

// ---- The per-venue switch -------------------------------------------------

let tableReady = null;

/** The table behind "require till token", made on first use like other modules do. */
function ensureTillSecurity(pool) {
  tableReady ||= pool.query(
    `CREATE TABLE IF NOT EXISTS epos_till_security (
       office VARCHAR(191) NOT NULL PRIMARY KEY,
       require_till_token TINYINT(1) NOT NULL DEFAULT 0,
       changed_by VARCHAR(191) NULL,
       updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
     ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`
  ).catch((e) => { tableReady = null; throw e; });
  return tableReady;
}

const FLAG_TTL_MS = 60 * 1000;
const flagCache = new Map(); // office -> { on, at }

/**
 * Whether this venue refuses till calls that carry no terminal token.
 *
 * Off unless a row says otherwise. A lookup that fails answers "off": the
 * switch exists to close a door once a venue's tills can all knock, and a
 * database hiccup must never be what stops a venue selling.
 */
async function tillTokenRequired(pool, office, now = Date.now()) {
  const key = String(office || '').trim().toLowerCase();
  if (!key) return false;
  const hit = flagCache.get(key);
  if (hit && now - hit.at < FLAG_TTL_MS) return hit.on;
  let on = false;
  try {
    await ensureTillSecurity(pool);
    const [[row]] = await pool.query(
      'SELECT require_till_token FROM epos_till_security WHERE office = ?', [key]);
    on = !!(row && Number(row.require_till_token) === 1);
  } catch (e) {
    console.warn('[till_guard] could not read require_till_token:', e.message);
    return false;
  }
  flagCache.set(key, { on, at: now });
  return on;
}

/** For the cut-over (phase 3). Nothing calls this yet. */
async function setTillTokenRequired(pool, office, on, by = null) {
  const key = String(office || '').trim().toLowerCase();
  if (!key) throw new Error('An office is required.');
  await ensureTillSecurity(pool);
  await pool.query(
    `INSERT INTO epos_till_security (office, require_till_token, changed_by)
     VALUES (?, ?, ?)
     ON DUPLICATE KEY UPDATE require_till_token = VALUES(require_till_token),
                             changed_by = VALUES(changed_by)`,
    [key, on ? 1 : 0, by ? String(by).slice(0, 191) : null]
  );
  flagCache.delete(key);
}

// ---- The middleware -------------------------------------------------------

/** The office an unsigned call names: query first, then body office, then body email. */
function namedOffice(req) {
  const q = req.query || {};
  const b = req.body && typeof req.body === 'object' ? req.body : {};
  return String(q.office || b.office || b.email || '').trim();
}

/**
 * A terminal token if there is one, else the route as before.
 *
 *   - no Authorization header: req.terminal stays unset; the route reads the
 *     office it was given, unless the venue has "require till token" on, which
 *     answers 401;
 *   - a Bearer token that does not verify (bad signature, expired, not a JWT):
 *     401, never the open path;
 *   - a verified terminal token: req.terminal and req.office from the token.
 *     The seat is not checked here: the signature already proves the venue,
 *     and a seat released in the back office must not turn a phone's queued
 *     sales into lost ones (Go drops what a 4xx refuses). The routes that
 *     need a live seat keep requireTerminal;
 *   - any other verified token: as if none were sent.
 */
function optionalTerminal(secret, { pool } = {}) {
  return async (req, res, next) => {
    const header = String(req.headers.authorization || '');
    if (header.startsWith('Bearer ')) {
      let claims;
      try {
        claims = jwt.verify(header.slice(7), secret);
      } catch {
        return res.status(401).json({
          error: 'This terminal needs to be signed in again.',
        });
      }
      if (claims && claims.scope === 'terminal' && claims.office) {
        req.terminal = claims;
        req.office = claims.office;
        return next();
      }
    }
    if (pool) {
      const office = namedOffice(req);
      if (office && (await tillTokenRequired(pool, office))) {
        return res.status(401).json({
          error: 'This till must be signed in to Vesopa to do this. Update the till, then sign it in again.',
          needs_terminal_token: true,
        });
      }
    }
    next();
  };
}

/** The venue for this call: the token's when there is one, else what was named. */
function tillOffice(req, named) {
  return req.terminal ? req.office : named;
}

// ---- What an order row may show ------------------------------------------

/**
 * Every epos_orders column a receipt shows, and not `clerk_pin`.
 *
 * Written out rather than SELECT *: the order row carries the PIN of the clerk
 * who rang the sale, and both receipt routes handed it to whoever asked (bug
 * hunt 2026-12-10). These are the columns src/sales.js writes, so every one of
 * them exists wherever sales are being recorded.
 */
const RECEIPT_ORDER_COLUMNS = [
  'id', 'email', 'table_number', 'subtotal_minor', 'discount_minor',
  'tax_minor', 'total_minor', 'covers', 'notes', 'customer_name', 'session_id',
  'closed_at', 'created_at', 'voucher_code', 'voucher_minor', 'service_minor',
  'points_earned', 'points_balance', 'clerk_name', 'order_note',
  'gratuity_minor', 'gratuity_bp', 'gift_card_minor', 'gift_card_code',
  'deposit_minor', 'deposit_reference', 'points_redeemed',
  'points_value_minor', 'promo_minor', 'customer_id', 'customer_phone',
  'split_group', 'split_index', 'split_count', 'staff_id', 'room_id',
  'terminal',
];
const RECEIPT_ORDER_SELECT = RECEIPT_ORDER_COLUMNS.join(', ');

// ---- Customers from a till ------------------------------------------------

/**
 * Whether a customer id the caller sent is free to use for this office.
 *
 * The insert is keyed on `id` alone, so an id from another venue used to be
 * renamed by ON DUPLICATE KEY, and then joined to this venue's scheme and
 * numbered here. Answers null when the id is new or this office's own, else a
 * refusal.
 */
async function customerIdProblem(pool, office, id) {
  if (!id) return null;
  const [[row]] = await pool.query('SELECT email_key FROM epos_customers WHERE id = ?', [String(id)]);
  if (row && String(row.email_key) !== String(office)) {
    return { status: 409, error: 'That customer belongs to another venue.' };
  }
  return null;
}

// ---- Refunds from a till --------------------------------------------------

const LEGACY_NOTE = /^Receipt ([0-9a-f-]{36})\b/i;

/**
 * Whether a refund event may stand against the receipt it names.
 *
 * Answers null to record it, or a refusal. Refused with 409, which both the
 * EPOS outbox and Go's take as "the server has dealt with it", so a refused
 * event is dropped rather than retried for ever (the "Syncing" that never
 * empties, Nicki 2026-10-05).
 *
 *   - It names a receipt of another venue: refused.
 *   - It names a receipt nobody has: kept, as before. Its sale may still be in
 *     the till's queue behind a failed post, and an unknown id marks no
 *     receipt refunded.
 *   - It is more than is left of that receipt, counting every other refund
 *     already recorded against it: refused. "Left" is generous on purpose:
 *     the bill's total plus its gratuity, service and card tips, because a
 *     till today stores the gratuity outside the total.
 */
async function refundEventProblem(pool, office, ev) {
  if (!ev || ev.kind !== 'refund') return null;
  let orderId = ev.order_id ? String(ev.order_id) : null;
  if (!orderId) {
    const m = LEGACY_NOTE.exec(String(ev.note || ''));
    orderId = m ? m[1] : null;
  }
  if (!orderId) return null;

  const [[order]] = await pool.query(
    'SELECT id, email, total_minor, gratuity_minor, service_minor FROM epos_orders WHERE id = ?',
    [orderId]
  );
  if (!order) return null;
  if (String(order.email) !== String(office)) {
    return { status: 409, error: 'That receipt is not one of this venue\'s.' };
  }
  const [[tips]] = await pool.query(
    'SELECT COALESCE(SUM(gratuity_minor), 0) AS tips FROM epos_payments WHERE order_id = ?',
    [orderId]
  );
  const [[done]] = await pool.query(
    `SELECT COALESCE(SUM(amount_minor), 0) AS refunded FROM epos_till_events
      WHERE office = ? AND kind = 'refund' AND id <> ?
        AND (order_id = ? OR (order_id IS NULL AND note LIKE ?))`,
    [office, String(ev.id || ''), orderId, `Receipt ${orderId}%`]
  );
  const cap = (Number(order.total_minor) || 0) + (Number(order.gratuity_minor) || 0)
    + (Number(order.service_minor) || 0) + (Number(tips && tips.tips) || 0);
  const left = cap - (Number(done && done.refunded) || 0);
  const amount = Math.abs(Number(ev.amount_minor) || 0);
  if (amount > left) {
    return { status: 409, error: `At most ${(Math.max(left, 0) / 100).toFixed(2)} is left to refund on that receipt.` };
  }
  return null;
}

// ---- Kitchen tickets ------------------------------------------------------

/**
 * A ticket marked `source: 'go'` is queued for a till's kitchen printer
 * (kitchen_prints.js). Only Vesopa Go sends that, and Go always sends its
 * terminal token, so an unsigned one is refused rather than printed.
 */
function goTicketProblem(req, ticket) {
  if (ticket && ticket.source === 'go' && !req.terminal) {
    return { status: 401, error: 'A ticket from Vesopa Go must carry its terminal token.' };
  }
  return null;
}

module.exports = {
  optionalTerminal,
  tillOffice,
  namedOffice,
  tillTokenRequired,
  setTillTokenRequired,
  ensureTillSecurity,
  RECEIPT_ORDER_COLUMNS,
  RECEIPT_ORDER_SELECT,
  customerIdProblem,
  refundEventProblem,
  goTicketProblem,
  _resetForTests() { tableReady = null; flagCache.clear(); },
};
