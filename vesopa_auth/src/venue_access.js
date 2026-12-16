/**
 * Who may sign in to a venue's applications, managed from admin.vesopa.com.
 *
 * WHY (owner, 2026-12-09). Alltwen RFC's manager was set up in admin.vesopa.com
 * and was then turned away at auth.vesopa.com: "has just not been given access
 * to Vesopa Back Office". The venue apps do not self-enrol, so somebody had to
 * add him a second time, somewhere else. The owner: "add proper features to
 * admin.vesopa.com so we don't have to add permissions in two different
 * places." This is the auth.vesopa.com half: admin.vesopa.com, and only it,
 * may look up, grant and take away an address's access to the venue apps.
 *
 * WHAT IT DOES, per address:
 *
 *   status  the address's membership of each venue application
 *   grant   a membership of every venue application with the venue manager's
 *           roles (backoffice.admin, till.manager), as scripts/grant-venue-apps.js.
 *           An address with no account gets one, silent and UNVERIFIED, as
 *           venues.js does: the emailed code at their first sign-in is the
 *           proof, and nothing here lets anybody in without it.
 *   remove  every venue membership set to 'removed' (the account itself, and
 *           its other applications, are untouched). A later grant restores it.
 *
 * It sends no email and never touches an application outside
 * VENUE_APPLICATIONS. Every change is in the audit log with the admin who
 * asked.
 */

const crypto = require('crypto');

const db = require('./db');
const { newId } = require('./crypto');
const { normaliseEmail } = require('./normalise');
const { VENUE_APPLICATIONS } = require('./venues');
const events = require('./events');

/** Applications allowed to call this, by slug: first-party and confidential. */
const ACCESS_MANAGERS = new Set(['vesopa-admin-console', 'vesopa-backoffice']);
/**
 * Of those, the ones that may only GRANT (and read status): the back office,
 * when a venue registers itself through Vesopa Go or vesopaepos.com (owner,
 * 2026-12-12: "any item activated from Go registration and EPOS website
 * registration should by default enable their specific applications").
 * Taking access away stays with admin.vesopa.com.
 */
const GRANT_ONLY = new Set(['vesopa-backoffice']);
const MANAGER_ROLES = ['backoffice.admin', 'till.manager'];
const SLUGS = [...VENUE_APPLICATIONS];

async function findUser(email) {
  return db.one(
    `SELECT u.id, u.public_id, i.verified_at FROM users u
       JOIN user_identities i ON i.user_id = u.id
      WHERE i.type = 'email' AND i.identifier_norm = ? AND i.revoked_at IS NULL
      LIMIT 1`,
    [email],
  );
}

async function applications() {
  const rows = await db.query(
    `SELECT id, slug, name FROM applications
      WHERE slug IN (${SLUGS.map(() => '?').join(',')}) AND deleted_at IS NULL`,
    SLUGS,
  );
  const missing = SLUGS.filter((s) => !rows.some((r) => r.slug === s));
  // Said out loud: a venue app missing here is a venue that cannot get into
  // it, and the grant used to skip it without a word.
  if (missing.length) console.warn(`[venue_access] no live application for: ${missing.join(', ')}`);
  return SLUGS.map((s) => rows.find((r) => r.slug === s)).filter(Boolean);
}

async function status(email) {
  const norm = normaliseEmail(email);
  if (!norm) return { email, valid: false };
  const user = await findUser(norm);
  const apps = await applications();
  const out = { email: norm, valid: true, account: !!user, verified: !!(user && user.verified_at), apps: {} };
  for (const app of apps) {
    let state = null;
    if (user) {
      // eslint-disable-next-line no-await-in-loop -- five applications
      const m = await db.one(
        'SELECT status FROM application_members WHERE application_id = ? AND user_id = ?',
        [app.id, user.id],
      );
      state = m ? m.status : null;
    }
    out.apps[app.slug] = { name: app.name, status: state };
  }
  out.can_sign_in = Object.values(out.apps).some((a) => a.status === 'active');
  return out;
}

async function grant(email, { actor = '', applicationId = null, ip = '' } = {}) {
  const norm = normaliseEmail(email);
  if (!norm) throw Object.assign(new Error('That does not look like an email address.'), { status: 400 });
  if (norm.endsWith('.invalid')) throw Object.assign(new Error(`${norm} can never receive a sign-in code.`), { status: 400 });

  let user = await findUser(norm);
  let created = false;
  if (!user) {
    const result = await db.execute(
      'INSERT INTO users (public_id, display_name, webauthn_handle) VALUES (?, ?, ?)',
      [newId(), norm.split('@')[0].slice(0, 120), crypto.randomBytes(32)],
    );
    const identity = await db.execute(
      `INSERT INTO user_identities (user_id, type, identifier, identifier_norm)
       VALUES (?, 'email', ?, ?)`,
      [result.insertId, String(email).trim().slice(0, 255), norm],
    );
    await db.execute('UPDATE users SET primary_email_id = ? WHERE id = ?', [identity.insertId, result.insertId]);
    user = await findUser(norm);
    created = true;
  }

  for (const app of await applications()) {
    // eslint-disable-next-line no-await-in-loop -- five applications
    await db.execute(
      `INSERT INTO application_members (application_id, user_id, status)
       VALUES (?, ?, 'active')
       ON DUPLICATE KEY UPDATE status = 'active'`,
      [app.id, user.id],
    );
    // eslint-disable-next-line no-await-in-loop
    const member = await db.one(
      'SELECT id FROM application_members WHERE application_id = ? AND user_id = ?',
      [app.id, user.id],
    );
    // eslint-disable-next-line no-await-in-loop
    await db.execute(
      `INSERT IGNORE INTO application_member_roles (member_id, role_id)
       SELECT ?, r.id FROM application_roles r
        WHERE r.application_id = ? AND (r.is_default = 1 OR r.role_key IN (?, ?))`,
      [member.id, app.id, ...MANAGER_ROLES],
    );
  }

  await events.recordAudit({
    actorType: 'application',
    action: 'venue_access.granted',
    targetType: 'user',
    targetId: user.public_id,
    applicationId,
    detail: { email: norm, by: String(actor).slice(0, 150), created_account: created },
    ip,
  });
  return { ...(await status(norm)), created_account: created };
}

async function remove(email, { actor = '', applicationId = null, ip = '' } = {}) {
  const norm = normaliseEmail(email);
  if (!norm) throw Object.assign(new Error('That does not look like an email address.'), { status: 400 });
  const user = await findUser(norm);
  if (user) {
    const apps = await applications();
    if (apps.length) {
      await db.execute(
        `UPDATE application_members SET status = 'removed'
          WHERE user_id = ? AND application_id IN (${apps.map(() => '?').join(',')})`,
        [user.id, ...apps.map((a) => a.id)],
      );
    }
    await events.recordAudit({
      actorType: 'application',
      action: 'venue_access.removed',
      targetType: 'user',
      targetId: user.public_id,
      applicationId,
      detail: { email: norm, by: String(actor).slice(0, 150) },
      ip,
    });
  }
  return status(norm);
}

module.exports = {
  GRANT_ONLY, ACCESS_MANAGERS, MANAGER_ROLES, status, grant, remove };
