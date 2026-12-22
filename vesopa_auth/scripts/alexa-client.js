/**
 * Alexa's own application in Vesopa Auth (owner, 2026-12-22: "create another
 * PKCE auth ... with the logo for Alexa like Claude has").
 *
 *     node scripts/alexa-client.js <logo.png> [<secret-file>]
 *
 * Vesopa Play's account linking (vesopa_server/src/alexa_link.js) and
 * play.vesopa.com/alexa sign people in with it, so the consent page and
 * "Connected apps" say Alexa, with its logo, and not the back office. PKCE is
 * required of every client here.
 *
 * It answers with the same subject for a person as the back office does
 * (subject type and salt are copied): the back office finds its user by it.
 * Anybody may sign in; the back office then decides who may connect a venue.
 *
 * With <secret-file>, one client secret is made and written there (0600, never
 * printed). Safe to run again: only what is missing is added, so a logo or a
 * sign-in type changed later in the portal stays as it was changed.
 */

const crypto = require('crypto');
const fs = require('fs');

const db = require('../src/db');
const portal = require('../src/portal');
const logos = require('../src/logos');
const { KNOWN } = require('../src/authmethods');

const SLUG = 'vesopa-alexa';
const REDIRECTS = [
  'https://backoffice.vesopaepos.com/alexa/callback',
  'https://play.vesopa.com/alexa/callback',
];

async function main() {
  const [logo, secretFile] = process.argv.slice(2);
  if (!logo) throw new Error('usage: node scripts/alexa-client.js <logo.png> [<secret-file>]');
  for (const uri of REDIRECTS) {
    const check = portal.checkRedirect(uri, 'web');
    if (!check.ok) throw new Error(`${uri}: ${check.error}`);
  }

  const find = () => db.one(
    'SELECT id, client_id, logo_path FROM applications WHERE slug = ? AND deleted_at IS NULL', [SLUG],
  );
  let app = await find();
  const made = !app;
  if (made) {
    await db.execute(
      `INSERT INTO applications
         (organisation_id, client_id, name, slug, description, client_type, app_display_name,
          homepage_url, privacy_url, terms_url, is_first_party, show_consent, allow_self_enroll,
          auth_policy, subject_type, sector_salt, access_token_ttl, refresh_token_ttl, status, created_by)
       SELECT organisation_id, ?, 'Alexa', ?,
              'Shows your venue''s orders and plays its music on Amazon Echo, with Vesopa Play.', 'web', 'Alexa',
              'https://play.vesopa.com/alexa', 'https://vesopasoftware.com/privacy', 'https://vesopasoftware.com/terms',
              1, 1, 1, auth_policy, subject_type, sector_salt, access_token_ttl, refresh_token_ttl, 'active', created_by
         FROM applications WHERE slug = 'vesopa-backoffice' AND deleted_at IS NULL`,
      [crypto.randomBytes(16).toString('hex'), SLUG],
    );
    app = await find();
    if (!app) throw new Error('the back office application was not found; nothing made');
    // Every sign-in type (owner, 2026-12-22). One this server has no keys for
    // is not drawn (authmethods.js).
    for (const [i, method] of Object.keys(KNOWN).entries()) {
      // eslint-disable-next-line no-await-in-loop -- eight rows
      await db.execute(
        'INSERT IGNORE INTO application_auth_methods (application_id, method, enabled, sort) VALUES (?, ?, 1, ?)',
        [app.id, method, (i + 1) * 10],
      );
    }
  }
  console.log(`  Alexa's Vesopa Auth client: ${app.client_id} (${made ? 'made' : 'already there'})`);

  for (const uri of REDIRECTS) {
    // eslint-disable-next-line no-await-in-loop -- two rows
    await db.execute(
      "INSERT IGNORE INTO application_redirect_uris (application_id, uri, kind) VALUES (?, ?, 'login')", [app.id, uri],
    );
  }
  await db.execute(
    "INSERT IGNORE INTO application_grants (application_id, grant_type) VALUES (?, 'authorization_code')", [app.id],
  );
  await db.execute(
    `INSERT IGNORE INTO application_scopes (application_id, scope_id)
     SELECT ?, id FROM scopes WHERE name IN ('openid', 'profile', 'email')`, [app.id],
  );
  if (!app.logo_path) {
    await logos.store(app.id, app.client_id, fs.readFileSync(logo), 'image/png');
    console.log('  logo: set');
  }

  if (secretFile) {
    const { secret } = await portal.mintSecret(app.id, 'back office server', null);
    fs.writeFileSync(secretFile, `${app.client_id}\n${secret}\n`, { mode: 0o600, flag: 'wx' });
    await db.execute(
      `INSERT INTO audit_log (actor_user_id, actor_type, action, target_type, target_id,
                              application_id, detail, ip, user_agent)
       VALUES (NULL, 'system', 'application.secret_minted', 'application', ?, ?, ?, '', 'alexa-client.js')`,
      [app.client_id, app.id, JSON.stringify({ hint: secret.slice(-4) })],
    );
    console.log('  secret: made, in its file');
  }
  await db.close();
}

main().catch(async (error) => {
  console.error('failed:', error.message);
  try { await db.close(); } catch (_) { /* already closed */ }
  process.exit(1);
});
