-- One card, one Apple Account (src/wallet_account_lock.js, owner 2026-12-24).
--
-- A row per member's card once they have opened the page that ties it to their
-- Apple Account. `key_hash` and `binding` are what the card carries: a public
-- key's fingerprint and a signature, no Apple ID, no name, no email. Both are
-- empty until the phone has answered. `generation` goes up when staff untie a
-- card, so the next account makes a key of its own.
CREATE TABLE IF NOT EXISTS epos_wallet_account_locks (
  office        VARCHAR(190) NOT NULL,
  kind          VARCHAR(16)  NOT NULL,
  subject_id    VARCHAR(64)  NOT NULL,
  generation    INT UNSIGNED NOT NULL DEFAULT 1,
  session_id    VARCHAR(40)      NULL,
  session_until DATETIME         NULL,
  key_hash      CHAR(64)         NULL,
  binding       TEXT             NULL,
  locked_at     DATETIME         NULL,
  problem       VARCHAR(120)     NULL,
  PRIMARY KEY (office, kind, subject_id),
  UNIQUE KEY uq_wallet_lock_session (session_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
