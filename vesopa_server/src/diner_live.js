'use strict';
/**
 * Is the account a customer's token names still theirs?
 *
 * A diner token is a signed claim, checked without the database, and lives for
 * 90 days. Two things the signature alone cannot see (Scrum V Express launch
 * review, 2026-12-17):
 *
 *  - the account was deleted (POST /account/delete), and the token kept on
 *    placing orders and reading addresses against an id nobody owns;
 *  - somebody registered an address that was not theirs, kept the token, and
 *    waited. When the real owner proves the address — with a code, or by
 *    signing in with Vesopa — the account becomes theirs (dinein_otp.js
 *    findOrCreate and dinein_auth.js clear the squatter's password), and every
 *    token issued BEFORE that first proof stops working here.
 *
 * `email_verified_at` is the first time the address was proved; nothing moves
 * it later. The comparison is made by the database, against its own clock and
 * time zone, so it cannot drift from the NOW() that stamped it.
 *
 * Returns `who` unchanged when it is still good, null otherwise. A guest (null
 * in) is null out, so call sites read the same as before.
 */
async function liveDiner(pool, who) {
  if (!who || !Number.isFinite(who.id)) return null;
  const iat = Number.isFinite(who.iat) ? who.iat : 0;
  const [[row]] = await pool.query(
    'SELECT (email_verified_at IS NOT NULL AND email_verified_at > FROM_UNIXTIME(?)) AS stale' +
      ' FROM dinein_diners WHERE id = ? AND office_id = ?',
    [iat, who.id, who.office]
  );
  if (!row || Number(row.stale)) return null;
  return who;
}

module.exports = { liveDiner };
