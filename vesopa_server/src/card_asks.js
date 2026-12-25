/**
 * Card payments by the id the device made before it sent them (2026-12-25).
 *
 * A phone that lost the answer to "take £12" cannot tell whether the machine
 * has the payment. It asks again with its own id, and three things here keep
 * that honest:
 *
 *   - a payment still being started is waited for, never started twice;
 *   - an id a device was told "never arrived" is closed: the same message
 *     coming in late, out of a dead spot, is refused and not charged;
 *   - Stripe's readers, Google Pay and Teya give the payment an id of their
 *     own, so epos_card_asks keeps ours beside it. It is written before the
 *     card is asked for, so a restart loses nothing. (Dojo's payments and the
 *     Go card terminals' already carry our id.)
 */
const CLOSED_MS = 60 * 60 * 1000;

function cardAsks(pool) {
  const starting = new Map(); // office|id -> settles when the start is over
  const closed = new Map(); // office|id -> when it was closed
  const keyOf = (office, id) => `${office}|${id}`;

  let ready = null;
  const ensure = () => (ready ||= pool.query(`CREATE TABLE IF NOT EXISTS epos_card_asks (
      office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
      id VARCHAR(80) NOT NULL,
      payment_id VARCHAR(80) NOT NULL DEFAULT '',
      reader VARCHAR(64) NOT NULL DEFAULT '',
      refused TINYINT(1) NOT NULL DEFAULT 0,
      created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
      PRIMARY KEY (office, id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`)
    .catch((e) => { ready = null; throw e; }));

  /** Wait up to [ms] for this payment to finish starting; whether it still is. */
  async function busy(office, id, ms) {
    const key = keyOf(office, id);
    const until = Date.now() + ms;
    while (starting.has(key) && Date.now() < until) {
      let timer;
      await Promise.race([starting.get(key), new Promise((r) => { timer = setTimeout(r, until - Date.now()); })]);
      clearTimeout(timer);
    }
    return starting.has(key);
  }

  return {
    /** An id a device may name a payment by. */
    valid: (id) => /^[A-Za-z0-9][A-Za-z0-9_.:-]{7,79}$/.test(String(id || '')),

    /**
     * Start this payment, once whoever is starting it already is done. Call
     * what it answers when that is over; null when it never was.
     */
    async begin(office, id) {
      const key = keyOf(office, id);
      while (starting.has(key)) if (await busy(office, id, 60000)) return null;
      let over;
      starting.set(key, new Promise((r) => { over = r; }));
      return () => { starting.delete(key); over(); };
    },

    /** Whether a device was told this one never arrived. Ask after begin(). */
    isClosed: (office, id) => closed.has(keyOf(office, id)),

    /**
     * What [find] has of this payment: undefined while it is still being
     * started, null when it never came here. Null is final: the id is closed
     * first and looked for again, so nothing can slip in between.
     */
    async lookUp(office, id, find) {
      if (await busy(office, id, 10000)) return undefined;
      const row = await find();
      if (row) return row;
      const now = Date.now();
      for (const [k, at] of closed) if (now - at > CLOSED_MS) closed.delete(k);
      closed.set(keyOf(office, id), now);
      if (await busy(office, id, 10000)) return undefined;
      return (await find()) || null;
    },

    async save(office, id, { paymentId = '', reader = '' } = {}) {
      await ensure();
      await pool.query(
        `INSERT INTO epos_card_asks (office, id, payment_id, reader) VALUES (?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE payment_id = VALUES(payment_id), reader = VALUES(reader), refused = 0`,
        [office, id, paymentId, reader]);
    },

    /** The card was never asked: the machine or the bank's gateway said no. */
    async refuse(office, id) {
      await ensure();
      await pool.query('UPDATE epos_card_asks SET refused = 1 WHERE office = ? AND id = ?', [office, id]);
    },

    async find(office, id) {
      await ensure();
      const [[row]] = await pool.query('SELECT * FROM epos_card_asks WHERE office = ? AND id = ?', [office, id]);
      return row || null;
    },
  };
}

/** What a message for a closed payment is told. */
const TOO_LATE = 'This payment was already given up on, so nothing was taken. Take it again.';

module.exports = { cardAsks, TOO_LATE };
