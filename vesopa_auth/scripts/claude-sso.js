/**
 * Claude's single sign-on through auth.vesopa.com (owner, 2026-12-20).
 *
 *     node scripts/claude-sso.js <client-id> <public-key.pem>
 *
 * Anthropic signs Vesopa staff in to Claude through WorkOS "Custom OIDC",
 * with auth.vesopa.com as the identity provider. WorkOS is a server: it needs
 * a confidential ("On a server", client_type web) application with a client
 * secret, the authorisation code grant, PKCE, and openid profile email.
 *
 * The owner made the "Claude" application in the portal as "In the browser",
 * which gets no secret. This puts it right:
 *   - the login redirect URI exactly as WorkOS gives it (REDIRECT below)
 *   - client_type web (its redirect URIs are checked against the web rules first)
 *   - grants authorization_code and refresh_token, scopes openid profile email
 *   - one client secret, labelled "WorkOS (Claude SSO)", made only when no
 *     unrevoked one with that label exists, so a second run makes no second one
 *
 * The repository's Actions logs are public, so the secret is never printed:
 * it is encrypted (RSA-OAEP, SHA-256) to the public key given, and only the
 * ciphertext is printed. Whoever holds the private key reads it.
 * Nothing else changes, and no email is sent.
 */

const crypto = require('crypto');
const fs = require('fs');

const db = require('../src/db');
const portal = require('../src/portal');

const LABEL = 'WorkOS (Claude SSO)';
// The login redirect URI WorkOS gives for Vesopa's connection (Step 2 at
// setup.workos.com). The portal copy was typed with "|" for the capital I;
// sso.claude.com answers "connection-inactive" for this one and
// "callback-url-not-found" for the others (checked 2026-12-20).
const REDIRECT = 'https://sso.claude.com/sso/oidc/hGXcvI4aizYDNrJ5K7XoRj9yV/callback';

async function main() {
  const [clientId, keyFile] = process.argv.slice(2);
  if (!/^[0-9a-f]{32}$/.test(clientId || '') || !keyFile) {
    console.error('usage: node scripts/claude-sso.js <client-id> <public-key.pem>');
    process.exit(1);
  }
  const publicKey = crypto.createPublicKey(fs.readFileSync(keyFile));

  const app = await db.one(
    'SELECT id, name, client_type FROM applications WHERE client_id = ? AND deleted_at IS NULL',
    [clientId],
  );
  if (!app) throw new Error(`no application with client id ${clientId}`);
  if (app.name !== 'Claude') throw new Error(`refusing: that application is "${app.name}", not "Claude"`);
  console.log(`  application: ${app.name} (${clientId}), type ${app.client_type}`);

  // Only this one address on sso.claude.com: a mistyped copy is taken away.
  await db.execute(
    `DELETE FROM application_redirect_uris
      WHERE application_id = ? AND uri LIKE 'https://sso.claude.com/%' AND uri <> ?`,
    [app.id, REDIRECT],
  );
  await db.execute(
    `INSERT IGNORE INTO application_redirect_uris (application_id, uri, kind) VALUES (?, ?, 'login')`,
    [app.id, REDIRECT],
  );

  const uris = await db.query(
    'SELECT uri, kind FROM application_redirect_uris WHERE application_id = ? ORDER BY id',
    [app.id],
  );
  for (const row of uris) {
    const check = portal.checkRedirect(row.uri, 'web');
    console.log(`  redirect (${row.kind}): ${row.uri}  ${check.ok ? 'ok' : `NOT OK: ${check.error}`}`);
    if (!check.ok) throw new Error('a redirect URI is not allowed for a server application; nothing changed');
  }
  if (!uris.some((row) => row.uri.startsWith('https://sso.claude.com/sso/oidc/'))) {
    console.log('  WARNING: no https://sso.claude.com/sso/oidc/... redirect URI is registered');
  }

  if (app.client_type !== 'web') {
    await db.execute("UPDATE applications SET client_type = 'web' WHERE id = ?", [app.id]);
    console.log(`  type: ${app.client_type} -> web (On a server)`);
  }
  for (const grant of ['authorization_code', 'refresh_token']) {
    // eslint-disable-next-line no-await-in-loop -- two rows
    await db.execute(
      'INSERT IGNORE INTO application_grants (application_id, grant_type) VALUES (?, ?)',
      [app.id, grant],
    );
  }
  for (const scope of ['openid', 'profile', 'email']) {
    // eslint-disable-next-line no-await-in-loop -- three rows
    await db.execute(
      `INSERT IGNORE INTO application_scopes (application_id, scope_id)
       SELECT ?, id FROM scopes WHERE name = ?`,
      [app.id, scope],
    );
  }
  const grants = await db.query('SELECT grant_type FROM application_grants WHERE application_id = ?', [app.id]);
  const scopes = await db.query(
    `SELECT s.name FROM application_scopes a JOIN scopes s ON s.id = a.scope_id WHERE a.application_id = ?`,
    [app.id],
  );
  console.log(`  grants: ${grants.map((r) => r.grant_type).join(' ')}`);
  console.log(`  scopes: ${scopes.map((r) => r.name).join(' ')}`);

  const existing = await db.one(
    'SELECT id, hint FROM application_secrets WHERE application_id = ? AND label = ? AND revoked_at IS NULL',
    [app.id, LABEL],
  );
  if (existing) {
    console.log(`  secret: one already exists (ending ${existing.hint}); none made. Revoke it in the portal to make a new one.`);
  } else {
    const { secret } = await portal.mintSecret(app.id, LABEL, null);
    const sealed = crypto.publicEncrypt(
      { key: publicKey, padding: crypto.constants.RSA_PKCS1_OAEP_PADDING, oaepHash: 'sha256' },
      Buffer.from(secret, 'utf8'),
    );
    await db.execute(
      `INSERT INTO audit_log (actor_user_id, actor_type, action, target_type, target_id,
                              application_id, detail, ip, user_agent)
       VALUES (NULL, 'system', 'application.secret_minted', 'application', ?, ?, ?, '', 'claude-sso.js')`,
      [clientId, app.id, JSON.stringify({ hint: secret.slice(-4), label: LABEL })],
    );
    console.log(`  secret: made, ending ${secret.slice(-4)}`);
    console.log(`  SEALED_SECRET=${sealed.toString('base64')}`);
  }
  await db.close();
}

main().catch(async (error) => {
  console.error('failed:', error.message);
  try { await db.close(); } catch (_) { /* already closed */ }
  process.exit(1);
});
