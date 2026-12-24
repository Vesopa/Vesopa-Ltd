-- Vesopa Drop: one customer account across every restaurant (owner, 2026-12-24:
-- "One Drop account"). Read by src/drop_accounts.js.
--
-- New tables only. Nothing here changes a table that already exists: a venue's
-- own diner accounts (dinein_diners) stay exactly as they are, and the orders
-- stay the venues' own records in dinein_orders. A Drop account only LINKS to
-- the orders its owner placed (drop_customer_orders).
--
-- Safe to run more than once.

CREATE TABLE IF NOT EXISTS drop_customers (
  id             INT AUTO_INCREMENT PRIMARY KEY,
  email          VARCHAR(190) NOT NULL,
  name           VARCHAR(120) NULL,
  phone          VARCHAR(40)  NULL,
  -- Bumped by "sign out everywhere": every token carrying an older number stops working.
  token_version  INT NOT NULL DEFAULT 1,
  created_at     TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_seen_at   DATETIME NULL,
  UNIQUE KEY uq_drop_customer_email (email)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Sign-in codes. The code itself is never stored: a salted SHA-256 only.
CREATE TABLE IF NOT EXISTS drop_otp (
  id           INT AUTO_INCREMENT PRIMARY KEY,
  public_id    CHAR(32) NOT NULL,
  email        VARCHAR(190) NOT NULL,
  code_hash    CHAR(64) NOT NULL,
  code_salt    CHAR(32) NOT NULL,
  attempts     INT NOT NULL DEFAULT 0,
  expires_at   DATETIME NOT NULL,
  consumed_at  DATETIME NULL,
  ip           VARCHAR(64) NULL,
  created_at   TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_drop_otp_public (public_id),
  INDEX idx_drop_otp_email (email, created_at),
  INDEX idx_drop_otp_ip (ip, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS drop_addresses (
  id            INT AUTO_INCREMENT PRIMARY KEY,
  customer_id   INT NOT NULL,
  label         VARCHAR(40)  NULL,
  line1         VARCHAR(120) NOT NULL,
  line2         VARCHAR(120) NULL,
  town          VARCHAR(80)  NULL,
  postcode      VARCHAR(10)  NOT NULL,
  instructions  VARCHAR(300) NULL,
  created_at    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_drop_addresses_customer (customer_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Which orders (at any venue) belong to which Drop account.
CREATE TABLE IF NOT EXISTS drop_customer_orders (
  id               INT AUTO_INCREMENT PRIMARY KEY,
  customer_id      INT NOT NULL,
  dinein_order_id  INT NOT NULL,
  linked_at        TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_drop_order (dinein_order_id),
  INDEX idx_drop_orders_customer (customer_id, linked_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
