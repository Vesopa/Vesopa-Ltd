'use strict';

/**
 * Staff cards on the Vesopa Reader (owner, 2026-12-08: "Vesopa Reader modes ...
 * staff cards"; phase 3). A member of staff is a row of bo_clarks (email =
 * the venue), and a card is theirs either because it is linked to them in
 * reader_credentials.js (holder_kind staff, holder_id = bo_clarks.id) or
 * because it is the `swipe_card` the back office already keeps for them (the
 * card the tills and Go's own NFC have always used).
 *
 *   - clock in or out: the server's state decides which, as /till/clock does
 *   - manager approval: refund, void, no-sale, price change, a discount over
 *     the limit; the server checks the approver's permission group, and the
 *     audit log keeps the action, who asked, who approved and when
 *
 * Without a database (tests), the functions are given in place of these.
 */

const clamp = (v, n) => String(v == null ? '' : v).trim().slice(0, n);
const normaliseCard = (raw) => String(raw || '').toUpperCase().replace(/[^0-9A-F]/g, '');

/** What each approval needs (permissions.js): the key, or "Is manager". */
const ACTIONS = {
  refund: 'can_refund',
  void: 'can_void',
  no_sale: 'can_no_sale',
  price: 'can_set_price',
  discount: 'can_discount',
  other: 'is_manager',
};

function readerStaff(pool) {
  const q = (sql, args) => pool.query(sql, args);
  let auditReady = null;
  const ensureAudit = () => (auditReady = auditReady || q(`CREATE TABLE IF NOT EXISTS bo_reader_audit (
      id BIGINT AUTO_INCREMENT PRIMARY KEY,
      office VARCHAR(191) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      at DATETIME(3) NOT NULL,
      action VARCHAR(16) NOT NULL,
      asked_by VARCHAR(120) NULL,
      approved_by_id BIGINT NULL,
      approved_by VARCHAR(120) NULL,
      via VARCHAR(16) NOT NULL,
      reader_id VARCHAR(40) NULL,
      detail VARCHAR(200) NULL,
      KEY office_at (office, at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`).catch((e) => { auditReady = null; throw e; }));

  return {
    /** The member of staff whose swipe_card this is, or null. */
    async byCard(office, uid) {
      const want = normaliseCard(uid);
      if (!want) return null;
      const [rows] = await q("SELECT id, clark_name FROM bo_clarks WHERE email = ? AND COALESCE(active, 1) = 1 AND COALESCE(swipe_card, '') <> ''"
        + ' AND UPPER(REPLACE(REPLACE(REPLACE(swipe_card, \' \', \'\'), \':\', \'\'), \'-\', \'\')) = ? LIMIT 1', [office, want]);
      return rows[0] ? { id: String(rows[0].id), name: rows[0].clark_name } : null;
    },
    /** One member of staff with their group's keys, or null. */
    async get(office, id) {
      if (!/^\d{1,18}$/.test(String(id))) return null;
      const cols = Object.values(ACTIONS).map((c) => `g.${c}`).join(', ');
      const [rows] = await q(`SELECT c.id, c.clark_name, c.permission_group_id, ${cols}
        FROM bo_clarks c LEFT JOIN epos_permission_groups g ON g.id = c.permission_group_id AND g.email = c.email
        WHERE c.email = ? AND c.id = ? AND COALESCE(c.active, 1) = 1 LIMIT 1`, [office, id]).catch(async () =>
        // Before permission groups: everyone has every key.
        q('SELECT id, clark_name FROM bo_clarks WHERE email = ? AND id = ? LIMIT 1', [office, id]));
      return rows[0] || null;
    },
    /** In or out, decided by the open shift (as /till/clock). */
    /** at: when the card was tapped, for a tap the reader kept while it was offline (else now). */
    async clock(office, staff, terminal, at = null) {
      const when = at instanceof Date && !Number.isNaN(at.getTime()) ? at : null;
      const [[shift]] = await q(`SELECT id, clocked_in_at FROM epos_time_clock
        WHERE office = ? AND staff_id = ? AND clocked_out_at IS NULL ORDER BY clocked_in_at DESC LIMIT 1`, [office, Number(staff.id)]);
      if (shift) {
        // A queued tap from before the shift began cannot end it: it is taken as a clock-in that was missed.
        if (when && when < new Date(shift.clocked_in_at)) return { state: 'skipped', shift_id: shift.id };
        await q('UPDATE epos_time_clock SET clocked_out_at = COALESCE(?, NOW()), out_terminal = ? WHERE id = ?', [when, terminal, shift.id]);
        return { state: 'out', shift_id: shift.id, clocked_in_at: shift.clocked_in_at };
      }
      const [r] = await q(`INSERT INTO epos_time_clock (office, staff_id, staff_name, clocked_in_at, in_terminal)
        VALUES (?, ?, ?, COALESCE(?, NOW()), ?)`, [office, Number(staff.id), staff.name || null, when, terminal]);
      return { state: 'in', shift_id: r.insertId };
    },
    async audit(office, row) {
      await ensureAudit();
      await q(`INSERT INTO bo_reader_audit (office, at, action, asked_by, approved_by_id, approved_by, via, reader_id, detail)
        VALUES (?, NOW(3), ?, ?, ?, ?, ?, ?, ?)`, [office, row.action, row.askedBy || null, row.approvedById || null,
        row.approvedBy || null, row.via, row.readerId || null, row.detail || null]);
    },
    async auditList(office, limit = 200) {
      await ensureAudit();
      const [rows] = await q(`SELECT at, action, asked_by, approved_by, via, reader_id, detail FROM bo_reader_audit
        WHERE office = ? ORDER BY at DESC LIMIT ?`, [office, limit]);
      return rows.map((r) => ({ ...r, at: new Date(r.at).toISOString() }));
    },
  };
}

/** May this member of staff approve [action]? No group: every key (as the tills). */
function mayApprove(row, action) {
  if (!row) return false;
  const col = ACTIONS[action] || ACTIONS.other;
  if (row.permission_group_id == null) return true;
  return Number(row.is_manager) === 1 || Number(row[col]) === 1;
}

/** A stand-in for tests: staff given as a list. */
function memoryStaff(list = []) {
  const shifts = new Map();
  const log = [];
  const clocks = [];
  return {
    async byCard(office, uid) {
      const s = list.find((x) => x.office === office && x.card && normaliseCard(x.card) === normaliseCard(uid));
      return s ? { id: String(s.id), name: s.name } : null;
    },
    async get(office, id) {
      const s = list.find((x) => x.office === office && String(x.id) === String(id));
      return s ? { id: s.id, clark_name: s.name, permission_group_id: s.group ?? null, ...(s.keys || {}) } : null;
    },
    async clock(office, staff, terminal, at = null) {
      const k = `${office}|${staff.id}`;
      const when = at ? at.getTime() : Date.now();
      clocks.push({ office, staff: String(staff.id), at: when, terminal });
      if (shifts.has(k)) { shifts.delete(k); return { state: 'out' }; }
      shifts.set(k, when);
      return { state: 'in' };
    },
    async audit(office, row) { log.push({ office, ...row }); },
    async auditList(office) {
      return log.filter((r) => r.office === office).map((r) => ({
        action: r.action, asked_by: r.askedBy || null, approved_by: r.approvedBy || null, via: r.via, reader_id: r.readerId || null, detail: r.detail || null,
      }));
    },
    log,
    clocks,
  };
}

module.exports = { readerStaff, memoryStaff, mayApprove, ACTIONS, normaliseCard, clamp };
