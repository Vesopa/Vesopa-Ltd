-- ===========================================================================
-- Dine-in: GROUP baskets (Scrum V Express, owner 2026-12-13).
-- ===========================================================================
--
-- "Shared basket by link": a host starts a basket and shares its code; friends
-- add dishes from their own phones; the host checks out once and it becomes
-- ONE ordinary order (collection or delivery), so the tills and kitchen
-- screens get one ticket, each line marked "For <name>".
--
-- A group holds no order of its own until checkout. `status` moves
--   open -> locked (host stops changes) -> ordering (checkout running)
--        -> ordered (order_public_id set)        or closed (host gave up).
-- Checkout claims the group with one UPDATE ... WHERE status IN ('open',
-- 'locked'), so two presses, two phones or a retry can never place it twice
-- (src/dinein_groups.js).
--
-- Keys are random and stored only as SHA-256 hashes. RE-RUNNABLE.
-- ===========================================================================

CREATE TABLE IF NOT EXISTS dinein_groups (
  id              INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  office_id       INT NOT NULL,
  code            CHAR(6) NOT NULL,
  status          VARCHAR(12) NOT NULL DEFAULT 'open',
  order_public_id VARCHAR(64) NULL,
  created_at      TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at      TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  expires_at      DATETIME NOT NULL,
  UNIQUE KEY uq_group_code (code),
  KEY by_office (office_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS dinein_group_members (
  id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  group_id    INT UNSIGNED NOT NULL,
  key_hash    CHAR(64) NOT NULL,
  name        VARCHAR(40) NOT NULL,
  is_host     TINYINT(1) NOT NULL DEFAULT 0,
  lines_json  TEXT NULL,
  joined_at   TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at  TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_member_key (key_hash),
  KEY by_group (group_id),
  CONSTRAINT fk_group_member FOREIGN KEY (group_id) REFERENCES dinein_groups (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
