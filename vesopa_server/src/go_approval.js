/**
 * A manager's approval sent by Vesopa Go, checked on the server (2026-12-10).
 *
 * Go asks for a manager's PIN on the phone before a refund or a change of
 * device mode, and then sends only the manager's NAME as `approved_by`. The
 * server took any non-empty text, so anybody holding a Go terminal token
 * could refund money with `approved_by: 'x'` (bug hunt 2026-12-10, id 24).
 *
 * The released Go cannot be changed from here, so this takes two shapes:
 *
 *   - VERIFIED. The call carries `approver_id` (the clerk's id in bo_clarks)
 *     and `approver_pin` (the PIN the manager typed). The clerk must be an
 *     active member of staff of this venue, the PIN must match, and their
 *     permission group must allow it: `is_manager`, or the action's own key
 *     (can_refund for a refund). A clerk in no group is unrestricted, as on
 *     the till. Anything else is refused with 403, and the name recorded is
 *     the clerk's own, not what the phone typed.
 *   - UNVERIFIED. Today's Go sends neither. The call is let through exactly as
 *     before, so no Go in a venue stops refunding, and a warning is logged with
 *     the venue, the action and the name it claimed. Once a Go release sends
 *     the two fields, a later change can refuse this shape.
 */
const crypto = require('crypto');

const hash = (t) => crypto.createHash('sha256').update(String(t)).digest('hex');

class ApprovalError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

/**
 * Checks the approval in `body` for `action` at `office`.
 *
 * Returns { verified, name, clerkId }. Throws ApprovalError(400) when there is
 * no approval at all and ApprovalError(403) when a PIN was sent and is wrong
 * or belongs to somebody who may not approve this.
 */
async function checkApproval(pool, office, body, { action, permission = null, log = console } = {}) {
  const b = body || {};
  const claimed = String(b.approved_by || '').trim().slice(0, 120);
  const pin = b.approver_pin == null ? '' : String(b.approver_pin);
  const clerkId = Number(b.approver_id ?? b.approved_by_id) || 0;

  if (permission && !/^[a-z_]+$/.test(permission)) throw new Error(`Not a permission column: ${permission}`);
  if (pin) {
    if (!clerkId) throw new ApprovalError(403, 'Choose the manager who is approving this.');
    let clerk = null;
    const columns = ['g.is_manager', permission ? `g.${permission}` : null].filter(Boolean).join(', ');
    try {
      [[clerk]] = await pool.query(
        `SELECT c.id, c.clark_name AS name, c.pin_code AS pin, c.permission_group_id AS grp, ${columns}
           FROM bo_clarks c
           LEFT JOIN epos_permission_groups g ON g.id = c.permission_group_id AND g.email = c.email
          WHERE c.id = ? AND c.email = ? AND COALESCE(c.active, 1) = 1`,
        [clerkId, office]
      );
    } catch (e) {
      if (e.code !== 'ER_BAD_FIELD_ERROR') throw e;
      [[clerk]] = await pool.query(
        'SELECT id, clark_name AS name, pin_code AS pin, NULL AS grp FROM bo_clarks WHERE id = ? AND email = ?',
        [clerkId, office]
      );
    }
    const pinOk = !!clerk && clerk.pin != null
      && crypto.timingSafeEqual(Buffer.from(hash(clerk.pin)), Buffer.from(hash(pin)));
    const allowed = !!clerk && (clerk.grp == null
      || Number(clerk.is_manager) === 1
      || (permission && Number(clerk[permission]) === 1));
    if (!pinOk || !allowed) {
      throw new ApprovalError(403, 'That PIN cannot approve this. Ask a manager.');
    }
    return { verified: true, name: String(clerk.name || claimed).slice(0, 120), clerkId: clerk.id };
  }

  if (!claimed) throw new ApprovalError(400, 'This needs a manager\'s approval.');
  if (log && typeof log.warn === 'function') {
    log.warn(`[go-approval] unverified ${action || 'approval'} at ${office}: approved_by "${claimed}" sent with no PIN`);
  }
  return { verified: false, name: claimed, clerkId: clerkId || null };
}

module.exports = { checkApproval, ApprovalError };
