/**
 * Read-only: why can't this address sign in to a venue app?
 *
 *     node scripts/login-check.js <email>
 *
 * Prints the account, its email identities (verified or not), what the
 * `email` claim of a token would say (tokens.js: the primary identity, or the
 * provider-confirmed address when that is unverified) and its membership of
 * each venue application. Changes nothing. Both googlemail.com and gmail.com
 * spellings are looked at.
 */
const db = require('../src/db');
const { normaliseEmail } = require('../src/normalise');
const { VENUE_APPLICATIONS } = require('../src/venues');

async function main() {
  const email = normaliseEmail(String(process.argv[2] || ''));
  if (!email) throw new Error('usage: node scripts/login-check.js <email>');
  const user = await db.one(
    `SELECT u.id, u.status, u.primary_email_id FROM users u
       JOIN user_identities i ON i.user_id = u.id
      WHERE i.type = 'email' AND i.identifier_norm = ? AND i.revoked_at IS NULL LIMIT 1`,
    [email],
  );
  if (!user) { console.log(`auth: ${email} has no account`); return; }
  console.log(`auth: user ${user.id}, status ${user.status}`);
  const ids = await db.query(
    `SELECT id, identifier, verified_at, is_recovery FROM user_identities
      WHERE user_id = ? AND type = 'email' AND revoked_at IS NULL ORDER BY created_at`,
    [user.id],
  );
  for (const i of ids) {
    console.log(`  identity ${i.identifier} ${i.verified_at ? 'verified' : 'NOT verified'}${i.id === user.primary_email_id ? ' (primary)' : ''}${i.is_recovery ? ' recovery' : ''}`);
  }
  const prov = await db.query(
    `SELECT type, asserted_email, asserted_email_verified FROM user_identities
      WHERE user_id = ? AND asserted_email <> '' AND revoked_at IS NULL`,
    [user.id],
  ).catch(() => []);
  for (const p of prov) console.log(`  ${p.type} sign-in confirms ${p.asserted_email} (${p.asserted_email_verified ? 'verified' : 'not verified'})`);
  for (const slug of VENUE_APPLICATIONS) {
    const m = await db.one(
      `SELECT m.status FROM application_members m JOIN applications a ON a.id = m.application_id
        WHERE a.slug = ? AND m.user_id = ?`,
      [slug, user.id],
    );
    console.log(`  ${slug.padEnd(18)} ${m ? m.status : 'no membership'}`);
  }
}

main().then(() => db.close()).then(() => process.exit(0)).catch((e) => { console.error(e.message); process.exit(1); });
