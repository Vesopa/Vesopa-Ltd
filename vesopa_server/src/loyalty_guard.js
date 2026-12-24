/**
 * Guessing limits for loyalty-app sign-in (bug hunt 2026-12-10, ids 50, 51).
 *
 * ONE TRY IS TAKEN BEFORE A CODE IS COMPARED. The emailed code allowed five
 * tries, but it read the count, compared, and only then added one: thousands
 * of guesses sent at once all read "no tries yet" and were all compared. Now
 * each guess first claims a try with one conditional UPDATE, which MySQL runs
 * one at a time on the row, and only a guess that got a try is compared.
 *
 * A PER-ADDRESS LIMIT ON VERIFY. In memory (express-rate-limit), keyed on the
 * caller's address; `trust proxy` is 1 in server.js, so behind nginx that is
 * the member's own address. Generous, because a clubhouse's members can share
 * one Wi-Fi address on a match day.
 *
 * PASSWORDS COUNT THEIR FAILURES. Per member (venue + email) and per address,
 * kept in a table of their own made on first use. Eight wrong passwords for
 * one address in fifteen minutes, or thirty from one caller, and the answer is
 * "wait" until the window passes. It is the same answer whether or not the
 * address is a member, so it tells a stranger nothing.
 */
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');

const VERIFY_WINDOW_MS = 15 * 60 * 1000;
const VERIFY_PER_IP = 60;

const PASSWORD_WINDOW_MIN = 15;
const PASSWORD_FAILS_PER_ACCOUNT = 8;
const PASSWORD_FAILS_PER_IP = 30;

const TOO_MANY = 'Too many tries. Please wait 15 minutes and try again.';

/** At most VERIFY_PER_IP code checks per caller address in 15 minutes. */
function verifyLimiter({ limit = VERIFY_PER_IP, windowMs = VERIFY_WINDOW_MS } = {}) {
  return rateLimit({
    windowMs,
    limit,
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    keyGenerator: (req) => `ip:${ipKeyGenerator(req.ip || '')}`,
    message: { error: TOO_MANY },
  });
}

/**
 * Claim one try against the codes still live for an address, newest first.
 *
 * Every try is counted on the newest code, and the limit is what the others
 * have not already used, so the total across them stays at `limit`. The
 * UPDATE only moves the row while it is under that, so parallel guesses
 * cannot all get through: answers true when this call got a try.
 */
async function claimCodeTry(pool, live, limit) {
  if (!live || !live.length) return false;
  const others = live.slice(1).reduce((n, r) => n + (Number(r.attempts) || 0), 0);
  const room = limit - others;
  if (room <= 0) return false;
  const [result] = await pool.execute(
    'UPDATE epos_loyalty_app_codes SET attempts = attempts + 1 WHERE id = ? AND attempts < ?',
    [live[0].id, room]
  );
  return !!result && Number(result.affectedRows) === 1;
}

// ---- Passwords -------------------------------------------------------------

let failuresReady = null;
function ensureFailures(pool) {
  failuresReady ||= pool.query(
    `CREATE TABLE IF NOT EXISTS epos_loyalty_password_failures (
       id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
       office VARCHAR(191) NOT NULL,
       email VARCHAR(191) NOT NULL,
       ip_address VARCHAR(64) NOT NULL DEFAULT '',
       created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
       KEY office_email (office, email, created_at),
       KEY ip_at (ip_address, created_at)
     ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`
  ).catch((e) => { failuresReady = null; throw e; });
  return failuresReady;
}

/** True when this member or this caller has failed too often lately. */
async function passwordLocked(pool, office, email, ip) {
  await ensureFailures(pool);
  const [[row]] = await pool.query(
    `SELECT
       COALESCE(SUM(office = ? AND email = ?), 0) AS by_account,
       COALESCE(SUM(ip_address = ?), 0) AS by_ip
     FROM epos_loyalty_password_failures
     WHERE ((office = ? AND email = ?) OR ip_address = ?)
       AND created_at > NOW() - INTERVAL ${PASSWORD_WINDOW_MIN} MINUTE`,
    [office, email, ip, office, email, ip]
  );
  return Number(row && row.by_account) >= PASSWORD_FAILS_PER_ACCOUNT
    || (!!ip && Number(row && row.by_ip) >= PASSWORD_FAILS_PER_IP);
}

async function recordPasswordFailure(pool, office, email, ip) {
  await ensureFailures(pool);
  await pool.execute(
    'INSERT INTO epos_loyalty_password_failures (office, email, ip_address) VALUES (?, ?, ?)',
    [office, String(email).slice(0, 191), String(ip || '').slice(0, 64)]
  );
}

/** A right password clears that member's count (the caller's stays). */
async function clearPasswordFailures(pool, office, email) {
  await ensureFailures(pool);
  await pool.execute(
    'DELETE FROM epos_loyalty_password_failures WHERE office = ? AND email = ?',
    [office, email]
  );
}

/** Old rows, for the loyalty sweep. */
async function sweepPasswordFailures(pool) {
  await ensureFailures(pool);
  await pool.execute('DELETE FROM epos_loyalty_password_failures WHERE created_at < NOW() - INTERVAL 1 DAY');
}

module.exports = {
  verifyLimiter,
  claimCodeTry,
  passwordLocked,
  recordPasswordFailure,
  clearPasswordFailures,
  sweepPasswordFailures,
  TOO_MANY,
  VERIFY_PER_IP,
  PASSWORD_FAILS_PER_ACCOUNT,
  PASSWORD_FAILS_PER_IP,
  _resetForTests() { failuresReady = null; },
};
