/**
 * A customer's page on the till (Vesopa Go's Customers, 2026-12-24): their
 * last visits, and which customers a filter on the list means.
 *
 * A visit is a sale with the customer on it: `epos_orders.customer_id`, which
 * the till and Go both send and src/sales.js writes. Nothing links a sale to a
 * customer who was not put on it, so those are not here, and `customer_name`
 * is not used as a guess (a till writes the name of a tab there too).
 *
 * Read with the venue as well as the customer, so one venue can never read
 * another's by guessing an id, and the columns are named: an order row holds
 * the PIN of the clerk who rang it (till_guard.js).
 */
const tillGuard = require('./till_guard');

const MOST = 20; // visits answered
const NAMES = 4; // different items named on each

/** What a database without the migration (or the table) says. */
const missing = (e) => !!e && (e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE');

/**
 * The one item somebody usually has: on at least half of three or more
 * visits. The most often wins, then the one had most recently. `visits` is
 * newest first, each a list of names. Null when nothing is usual.
 */
function usualItem(visits) {
  if (visits.length < 3) return null;
  const seen = new Map();
  for (const names of visits) {
    for (const name of new Set(names)) seen.set(name, (seen.get(name) || 0) + 1);
  }
  let best = null;
  for (const [name, n] of seen) if (!best || n > best.n) best = { name, n };
  return best && best.n * 2 >= visits.length ? best.name : null;
}

/** The items on each order, in the order they were rung in, each name once. */
async function itemsOf(pool, office, ids) {
  const out = new Map(ids.map((id) => [id, []]));
  if (!ids.length) return out;
  let rows = [];
  try {
    [rows] = await pool.query(
      `SELECT l.order_id, l.name, l.quantity, l.is_modifier
         FROM epos_order_lines l JOIN epos_orders o ON o.id = l.order_id
        WHERE o.email = ? AND l.order_id IN (?) ORDER BY l.order_id, l.line_no`,
      [office, ids]
    );
  } catch (e) {
    if (!missing(e)) throw e;
    // Before schema_screens_modifiers_lines.sql: no line numbers or extras.
    [rows] = await pool.query(
      `SELECT l.order_id, l.name, l.quantity
         FROM epos_order_lines l JOIN epos_orders o ON o.id = l.order_id
        WHERE o.email = ? AND l.order_id IN (?)`, [office, ids]);
  }
  for (const r of rows) {
    const items = out.get(r.order_id);
    const name = String(r.name || '').trim();
    if (!items || !name || Number(r.is_modifier)) continue; // "oat milk" is not what they had
    const quantity = Number(r.quantity) || 0;
    const same = items.find((i) => i.name === name);
    if (same) same.quantity += quantity;
    else items.push({ name, quantity });
  }
  return out;
}

/**
 * The last visits of one of this venue's customers, newest first, and what
 * they usually have. An empty list when no sale can be linked to a customer
 * here (the column arrives with schema_commerce.sql).
 */
async function visitsFor(pool, office, customerId) {
  let orders;
  try {
    [orders] = await pool.query(
      `SELECT id, closed_at, table_number, total_minor
         FROM epos_orders
        WHERE customer_id = ? AND email = ? AND closed_at IS NOT NULL
        ORDER BY closed_at DESC
        LIMIT ${MOST}`,
      [String(customerId), office]
    );
  } catch (e) {
    if (missing(e)) return { visits: [], usual: null };
    throw e;
  }
  const items = await itemsOf(pool, office, orders.map((o) => o.id));
  return {
    visits: orders.map((o) => {
      const all = items.get(o.id) || [];
      return {
        id: o.id,
        closed_at: o.closed_at,
        table_number: o.table_number ?? null,
        total_minor: Number(o.total_minor) || 0,
        items: all.slice(0, NAMES),
        more_items: Math.max(0, all.length - NAMES),
      };
    }),
    usual: usualItem(orders.map((o) => (items.get(o.id) || []).map((i) => i.name))),
  };
}

/** GET /till/customers/:id/visits, the venue as /till/receipts/:id takes it. */
function visitsRoute(pool) {
  return async (req, res, next) => {
    const office = tillGuard.tillOffice(req, req.query.office);
    if (!office) return res.status(400).json({ error: 'An office is required.' });
    try {
      res.json(await visitsFor(pool, office, req.params.id));
    } catch (e) {
      next(e);
    }
  };
}

/**
 * The extra condition for the list's filter (GET /till/customers?show=), so
 * "Ended" searches every customer rather than the first fifty by name.
 * members: a card or number that still counts; no_card: neither; ended: past
 * its last day. '' for anything else. Constants only: nothing a caller sent.
 */
function showOnly(show, { memberNo = true } = {}) {
  const card = `(${memberNo ? 'member_no IS NOT NULL OR ' : ''}COALESCE(card_number, '') <> '')`;
  const ended = '(membership_expiry IS NOT NULL AND membership_expiry < CURDATE())';
  switch (String(show || '')) {
    case 'members': return ` AND ${card} AND NOT ${ended}`;
    case 'no_card': return ` AND NOT ${card} AND NOT ${ended}`;
    case 'ended': return ` AND ${ended}`;
    default: return '';
  }
}

module.exports = { visitsFor, visitsRoute, usualItem, showOnly };
