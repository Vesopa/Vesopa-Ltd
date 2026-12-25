-- ---------------------------------------------------------------------------
-- Services a venue has connected to its back office, such as Xero, so that
-- /account/apps can show them (src/connections.js, 2026-12-25).
--
-- Xero is not an application here: the venue connects it in the back office,
-- which tells this server with POST /api/app/venue-connections. Nothing here
-- can reach the service: there is no token, key or account number, only names,
-- a state, and the addresses of the people who may see the line.
--
-- src/connections.js makes the same two tables on first use, so the feature
-- does not wait for this file to be run. Re-runnable; adds only.
-- ---------------------------------------------------------------------------

SET NAMES utf8mb4 COLLATE utf8mb4_general_ci;

CREATE TABLE IF NOT EXISTS venue_connections (
  id             INT UNSIGNED NOT NULL AUTO_INCREMENT,
  application_id INT UNSIGNED NOT NULL,
  service        VARCHAR(32)  CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
  venue_email    VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  venue_name     VARCHAR(120) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL DEFAULT '',
  account_name   VARCHAR(160) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL DEFAULT '',
  state          ENUM('connected','reconnect') NOT NULL,
  manage_url     VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL,
  created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uq_venue_connection (application_id, service, venue_email),
  CONSTRAINT fk_venue_connection_app FOREIGN KEY (application_id) REFERENCES applications (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

CREATE TABLE IF NOT EXISTS venue_connection_people (
  connection_id INT UNSIGNED NOT NULL,
  email_norm    VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  PRIMARY KEY (connection_id, email_norm),
  KEY idx_venue_connection_person (email_norm),
  CONSTRAINT fk_venue_connection_person FOREIGN KEY (connection_id) REFERENCES venue_connections (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
