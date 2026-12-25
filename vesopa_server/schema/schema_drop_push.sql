-- Vesopa Drop: live order notifications (owner, 2026-12-24: "also add the live
-- notification system"). Read and written by src/drop_push.js only.
--
-- One new table and nothing else: no table that already exists is changed, and
-- no foreign key ties a restaurant's order to it, so orders can be moved and
-- deleted exactly as before.
--
-- One row is one device following one order. There is no list of devices: a row
-- goes 24 hours after its order is finished, always within 3 days, and at once
-- when the person turns order notifications off.
--
-- Safe to run more than once.

CREATE TABLE IF NOT EXISTS drop_push_watch (
  id               INT AUTO_INCREMENT PRIMARY KEY,
  -- dinein_orders.id
  dinein_order_id  INT NOT NULL,
  -- 'apns' (iPhone, iPad) or 'fcm' (Android).
  kind             VARCHAR(8) NOT NULL,
  -- The device's address with Apple or Google. Google's can be 4096 long, too
  -- long for a unique key, so its SHA-256 is what rows are found by.
  token            VARCHAR(4096) NOT NULL,
  token_hash       CHAR(64) NOT NULL,
  -- The address of this order's Live Activity on that iPhone, while there is one.
  live_token       VARCHAR(512) NULL,
  -- The newest stage this device has been told, or is being told now, and how
  -- many steps of the progress line it had reached.
  last_key         VARCHAR(16) NOT NULL,
  last_stage       TINYINT NOT NULL DEFAULT 0,
  -- Set while last_key has still to get through: how often it has been tried,
  -- when to try next, and whether to do it without a sound.
  tries            TINYINT NOT NULL DEFAULT 0,
  next_try_at      DATETIME NULL,
  quiet            TINYINT(1) NOT NULL DEFAULT 0,
  -- UTC, all three (UTC_TIMESTAMP()): the clocks changing must not hold a
  -- notification back for an hour.
  finished_at      DATETIME NULL,
  created_at       DATETIME NOT NULL,
  UNIQUE KEY uq_drop_push_order_device (dinein_order_id, token_hash),
  INDEX idx_drop_push_device (token_hash, finished_at),
  INDEX idx_drop_push_open (finished_at),
  INDEX idx_drop_push_created (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
