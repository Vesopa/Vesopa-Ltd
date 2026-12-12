-- Scrum V Express (scrumv_express/), the Scrum V Café delivery app, as an
-- application of its own (2026-12-12).
--
-- Its Restaurant mode signs staff in with "Continue with Vesopa" (PKCE, on
-- the phone), the way Vesopa Go does, so this is a copy of the till's native
-- "Vesopa EPOS" client exactly as schema_028_vesopa_go_client.sql made Go's:
-- every column comes across, then the few that make it the app's own are set.
-- The sector salt is kept, so a person has the same pairwise subject here as
-- in the till and in Go. Its own client id lets the back office tell this
-- app's tokens apart (vesopa_server terminal_vesopa.js,
-- VESOPA_AUTH_DELIVERY_CLIENT_ID) and the sign-in page names the right app.
-- Who may use deliveries is decided by the back office (src/delivery.js),
-- from the person's staff login and role, never by this client.
--
-- Re-runnable: nothing happens once slug scrumv-express exists. Adds rows
-- only; changes and deletes nothing. Ends by printing the client id.

SET @epos := (SELECT id FROM applications WHERE name = 'Vesopa EPOS' AND client_type = 'native' AND deleted_at IS NULL ORDER BY id LIMIT 1);
SET @have := (SELECT id FROM applications WHERE slug = 'scrumv-express' LIMIT 1);

DROP TEMPORARY TABLE IF EXISTS sx_app;
CREATE TEMPORARY TABLE sx_app AS SELECT * FROM applications WHERE id = @epos AND @have IS NULL;
UPDATE sx_app SET
  id = 0,
  client_id = REPLACE(UUID(), '-', ''),
  name = 'Scrum V Express',
  slug = 'scrumv-express',
  description = 'Scrum V Café delivery: orders, drivers and deliveries for the café team. Powered by Vesopa EPOS.',
  created_at = NOW(),
  updated_at = NOW();
INSERT INTO applications SELECT * FROM sx_app;
SET @sx := COALESCE(@have, (SELECT id FROM applications WHERE slug = 'scrumv-express' LIMIT 1));
DROP TEMPORARY TABLE IF EXISTS sx_app;

INSERT IGNORE INTO application_redirect_uris (application_id, uri, kind)
  SELECT @sx, uri, kind FROM application_redirect_uris WHERE application_id = @epos AND @sx IS NOT NULL;
-- The app's own address, for Apple's and Android's sign-in sheets.
INSERT IGNORE INTO application_redirect_uris (application_id, uri, kind)
  SELECT @sx, 'com.vesopaepos.scrumvexpress:/oauth/callback', 'login' FROM DUAL WHERE @sx IS NOT NULL;
INSERT IGNORE INTO application_grants (application_id, grant_type)
  SELECT @sx, grant_type FROM application_grants WHERE application_id = @epos AND @sx IS NOT NULL;
INSERT IGNORE INTO application_scopes (application_id, scope_id)
  SELECT @sx, scope_id FROM application_scopes WHERE application_id = @epos AND @sx IS NOT NULL;

SELECT CONCAT('scrumv-express client_id=', client_id) FROM applications WHERE id = @sx;
