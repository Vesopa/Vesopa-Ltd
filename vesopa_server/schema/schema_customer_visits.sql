-- A customer's last visits (Vesopa Go's Customers, 2026-12-24).
--
-- src/customer_visits.js asks for the sales one customer was on, newest first.
-- epos_orders.customer_id has been there since schema_commerce.sql with no
-- index, so without this a quiet customer costs a read of every sale the venue
-- has ever made. The page works without it, only slower.
--
-- RE-RUNNABLE. Every deploy replays every file here.

DROP PROCEDURE IF EXISTS vesopa_add_index;
DELIMITER //
CREATE PROCEDURE vesopa_add_index(IN t VARCHAR(64), IN i VARCHAR(64), IN spec VARCHAR(255))
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = t AND INDEX_NAME = i
  ) THEN
    SET @sql = CONCAT('ALTER TABLE `', t, '` ADD INDEX `', i, '` ', spec);
    PREPARE stmt FROM @sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;
  END IF;
END //
DELIMITER ;

CALL vesopa_add_index('epos_orders', 'idx_orders_customer', '(customer_id, closed_at)');

DROP PROCEDURE IF EXISTS vesopa_add_index;
