/**
 * Paid online is permanent at a Bangladesh venue (owner, 2026-12-10).
 *
 * "Cannot delete any previous transactions by themselves once it's paid using
 * any online payments": once a customer has paid a bill by QR Pay (BosheBoshe),
 * the venue cannot refund it, cancel it or merge it away. Only Vesopa can,
 * from admin.vesopa.com, and Vesopa's refund is an adjustment in the ledger
 * (bd_merchants.js), never a deletion.
 *
 * One middleware in front of every route, so the whole lock is the list
 * below and one test reads it:
 *
 *   POST   /till/events            kind 'refund' on a sale paid online
 *   DELETE /till/open-bills/:id    ?reason=cancelled|merged, on a bill paid online
 *   every card refund route        Bangladesh venues take no card payments,
 *                                  so nothing there is the venue's to refund
 *
 * A refused attempt is written to bo_bd_audit for Vesopa to see. UK venues,
 * the platform admin and admin.vesopa.com's service key are never affected.
 * The Go app drops a 4xx from its outbox, so a refusal never sticks a till.
 */
'use strict';

const jwt = require('jsonwebtoken');
const bd = require('./bd_merchants');

const CARD_REFUNDS = [
  /^\/api\/tap\/machine-refunds$/,
  /^\/api\/tap\/payments\/[^/]+\/refund$/,
  /^\/api\/till\/(stripe|teya|barclaycard)\/refunds$/,
  /^\/api\/go\/readers\/[^/]+\/jobs\/[^/]+\/refund$/,
  /^\/api\/backoffice\/readers\/[^/]+\/jobs\/[^/]+\/refund$/,
];

/**
 * The venue a request is for, from its token: a device's own office, or a
 * back-office user's. null for no token, a bad one, the platform admin or
 * the service key: those are never locked here.
 */
// A session's office id to its venue email, for a minute: the feature gate
// asks on every gated request, and an office's email hardly ever changes.
const OFFICE_CACHE = new Map();

async function officeOf(pool, secret, req) {
  const header = req.headers.authorization || '';
  if (!header.startsWith('Bearer ')) return null;
  let claims;
  try {
    claims = jwt.verify(header.slice(7), secret);
  } catch {
    return null;
  }
  if (claims.role === 'admin') return null;
  if (claims.office) return String(claims.office).toLowerCase();
  if (claims.scope) return null;
  if (claims.officeId) {
    const hit = OFFICE_CACHE.get(claims.officeId);
    if (hit && hit.until > Date.now()) return hit.email || (claims.email ? String(claims.email).toLowerCase() : null);
    try {
      const [[o]] = await pool.query('SELECT contact_email FROM offices WHERE id = ?', [claims.officeId]);
      const email = o && o.contact_email ? String(o.contact_email).toLowerCase() : null;
      if (OFFICE_CACHE.size > 5000) OFFICE_CACHE.clear();
      OFFICE_CACHE.set(claims.officeId, { email, until: Date.now() + 60 * 1000 });
      if (email) return email;
    } catch (_) { /* fall back to the login's email */ }
  }
  return claims.email ? String(claims.email).toLowerCase() : null;
}

/** What, if anything, this request would change that is locked; null if nothing. */
function lockedAction(req) {
  const path = String(req.path).toLowerCase();
  if (req.method === 'POST' && path === '/till/events') {
    const ev = req.body || {};
    return ev.kind === 'refund' && ev.order_id ? { action: 'refund', orderId: String(ev.order_id), office: ev.office || null } : null;
  }
  const bill = req.method === 'DELETE' && path.match(/^\/till\/open-bills\/([^/]+)$/);
  if (bill) {
    return ['cancelled', 'merged'].includes(req.query.reason) ? { action: `bill_${req.query.reason}`, orderId: decodeURIComponent(bill[1]) } : null;
  }
  if (req.method === 'POST' && CARD_REFUNDS.some((re) => re.test(path))) return { action: 'card_refund', orderId: null };
  return null;
}

/**
 * A per-caller limit that counts only the changes the lock looks at (refunds,
 * cancelling or merging a bill, card refunds), so a till replaying its sales
 * after being offline is never slowed; a caller trying hundreds of refunds a
 * minute is.
 */
function lockLimit({ max = 120, windowMs = 60 * 1000 } = {}) {
  return require('./bd_merchants').callerLimit({ max, windowMs, skip: (req) => !lockedAction(req) });
}

function paidOnlineLock({ pool, secret, regions }) {
  regions = regions || require('./region').regionStore(pool);
  return async (req, res, next) => {
    const locked = lockedAction(req);
    if (!locked) return next();
    try {
      const office = locked.office ? String(locked.office).toLowerCase() : await officeOf(pool, secret, req);
      if (!office || !(await bd.isBD(pool, office, regions))) return next();
      if (locked.orderId && !(await bd.orderPaidOnline(pool, locked.orderId, office))) return next();
      await bd.audit(pool, {
        office,
        actor: (req.body && (req.body.staff_name || req.body.terminal)) || 'venue',
        action: `refused_${locked.action}`,
        note: `${req.method} ${req.path}${locked.orderId ? ` (sale ${locked.orderId})` : ''}`,
      });
      return res.status(403).json({ error: bd.PAID_ONLINE, paid_online: true });
    } catch (e) {
      // A lookup that fails must not stop a UK venue's refund; for a
      // Bangladesh venue the ledger still holds the payment either way.
      console.warn('[bd] paid-online check failed:', e.message);
      return next();
    }
  };
}

module.exports = { lockLimit, paidOnlineLock, officeOf, lockedAction, CARD_REFUNDS };
