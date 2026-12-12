-- ===========================================================================
-- Dine-in: orders for DELIVERY, by the venue's own drivers.
-- ===========================================================================
--
-- Scrum V Express (owner, 2026-12-12): "a Foodpanda-style delivery platform
-- for Scrum V Café, powered by Vesopa EPOS". The owner's choices: the café's
-- own drivers, a manager assigns each delivery to one, a radius from the
-- venue with a flat fee (free over an amount, a minimum order), the online
-- ordering hours, card online or cash at the door.
--
-- A delivery is written into dinein_orders with no table, exactly as a
-- collection order is (schema_menu_dinein_collection.sql), so every till and
-- kitchen screen that takes a collection order takes this one: no till
-- release is needed. The fee is a real product of the venue's catalogue
-- (`delivery_fee_plu`), a line of the order like any other, so the till rings
-- it up and the takings count it.
--
-- Delivery has its own progress (`delivery_state`) beside `status`, which
-- stays the till's: a driver collecting the food never moves the till's
-- order on its own, so an order nobody has rung up yet cannot drop off the
-- tills (src/delivery.js).
--
-- Off by default. SORT ORDER: alters dinein_venue and dinein_orders, which
-- schema_menu_dinein.sql creates; "_d" sorts after ".". RE-RUNNABLE.
-- ===========================================================================

DROP PROCEDURE IF EXISTS vesopa_add_column;
DELIMITER //
CREATE PROCEDURE vesopa_add_column(
  IN t VARCHAR(64), IN c VARCHAR(64), IN spec VARCHAR(255)
)
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = t AND COLUMN_NAME = c
  ) THEN
    SET @sql = CONCAT('ALTER TABLE `', t, '` ADD COLUMN `', c, '` ', spec);
    PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;
  END IF;
END //
DELIMITER ;

DROP PROCEDURE IF EXISTS vesopa_add_index;
DELIMITER //
CREATE PROCEDURE vesopa_add_index(
  IN t VARCHAR(64), IN i VARCHAR(64), IN cols VARCHAR(255)
)
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = t AND INDEX_NAME = i
  ) THEN
    SET @sql = CONCAT('ALTER TABLE `', t, '` ADD INDEX `', i, '` (', cols, ')');
    PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;
  END IF;
END //
DELIMITER ;

-- The venue's delivery settings ------------------------------------------------
CALL vesopa_add_column('dinein_venue', 'delivery_open', 'TINYINT(1) NOT NULL DEFAULT 0');
-- How far from the venue, in a straight line, in metres.
CALL vesopa_add_column('dinein_venue', 'delivery_radius_m', 'INT NOT NULL DEFAULT 5000');
-- The catalogue product that is the delivery charge: its price is the fee.
CALL vesopa_add_column('dinein_venue', 'delivery_fee_plu', 'INT NULL');
-- Free delivery from this basket value (after any offer). NULL: never free.
CALL vesopa_add_column('dinein_venue', 'delivery_free_over_minor', 'INT NULL');
-- The smallest basket (after any offer) that is delivered.
CALL vesopa_add_column('dinein_venue', 'delivery_min_minor', 'INT NOT NULL DEFAULT 0');
-- Minutes from ordering to the door, shown to the customer.
CALL vesopa_add_column('dinein_venue', 'delivery_minutes', 'INT NOT NULL DEFAULT 45');
-- How a delivery may be paid: online by card (the menu's card set-up) and/or
-- cash at the door.
CALL vesopa_add_column('dinein_venue', 'delivery_card', 'TINYINT(1) NOT NULL DEFAULT 1');
CALL vesopa_add_column('dinein_venue', 'delivery_cash', 'TINYINT(1) NOT NULL DEFAULT 1');
-- Where the venue is, from its postcode (postcodes.io) when the settings are
-- saved. Deliveries are measured from here.
CALL vesopa_add_column('dinein_venue', 'venue_lat', 'DECIMAL(9,6) NULL');
CALL vesopa_add_column('dinein_venue', 'venue_lng', 'DECIMAL(9,6) NULL');

-- The order -------------------------------------------------------------------
-- 'delivery' for a delivery; NULL for everything before this (a table, a
-- collection, a kiosk order), which is how they keep reading exactly as before.
CALL vesopa_add_column('dinein_orders', 'fulfilment', 'VARCHAR(12) NULL');
CALL vesopa_add_column('dinein_orders', 'delivery_address', 'VARCHAR(300) NULL');
CALL vesopa_add_column('dinein_orders', 'delivery_postcode', 'VARCHAR(10) NULL');
CALL vesopa_add_column('dinein_orders', 'delivery_lat', 'DECIMAL(9,6) NULL');
CALL vesopa_add_column('dinein_orders', 'delivery_lng', 'DECIMAL(9,6) NULL');
CALL vesopa_add_column('dinein_orders', 'delivery_distance_m', 'INT NULL');
CALL vesopa_add_column('dinein_orders', 'delivery_fee_minor', 'INT NULL');
CALL vesopa_add_column('dinein_orders', 'delivery_instructions', 'VARCHAR(300) NULL');
-- waiting | assigned | out | delivered | failed
CALL vesopa_add_column('dinein_orders', 'delivery_state', 'VARCHAR(12) NULL');
-- The driver: a back-office user of the venue (backoffice_users.id).
CALL vesopa_add_column('dinein_orders', 'driver_user_id', 'INT NULL');
CALL vesopa_add_column('dinein_orders', 'driver_name', 'VARCHAR(120) NULL');
CALL vesopa_add_column('dinein_orders', 'assigned_at', 'DATETIME NULL');
CALL vesopa_add_column('dinein_orders', 'out_at', 'DATETIME NULL');
CALL vesopa_add_column('dinein_orders', 'delivered_at', 'DATETIME NULL');
CALL vesopa_add_column('dinein_orders', 'delivery_note', 'VARCHAR(300) NULL');
-- Cash to collect at the door (0 when paid online); whether the driver has it.
CALL vesopa_add_column('dinein_orders', 'cash_due_minor', 'INT NULL');
CALL vesopa_add_column('dinein_orders', 'cash_collected', 'TINYINT(1) NOT NULL DEFAULT 0');

CALL vesopa_add_index('dinein_orders', 'idx_dinein_orders_driver', 'office_id, driver_user_id, delivery_state');

-- A customer's saved addresses ------------------------------------------------
CREATE TABLE IF NOT EXISTS dinein_diner_addresses (
  id           INT AUTO_INCREMENT PRIMARY KEY,
  diner_id     INT NOT NULL,
  office_id    INT NOT NULL,
  label        VARCHAR(40) NULL,
  line1        VARCHAR(120) NOT NULL,
  line2        VARCHAR(120) NULL,
  town         VARCHAR(80) NULL,
  postcode     VARCHAR(10) NOT NULL,
  instructions VARCHAR(300) NULL,
  created_at   TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_dinein_addr_diner (diner_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

DROP PROCEDURE IF EXISTS vesopa_add_column;
DROP PROCEDURE IF EXISTS vesopa_add_index;
