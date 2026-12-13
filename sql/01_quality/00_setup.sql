-- D0-1: recreate the working database and create eight raw tables.
-- Prepared: 2026-12-05. Run once before importing the CSV files.
-- Destructive scope: olist_self only. Existing contents will be removed.
-- Preserve source columns and missing values; validate candidate keys in D0-2.

DROP DATABASE IF EXISTS `olist_self`;
CREATE DATABASE `olist_self`
    DEFAULT CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;
USE `olist_self`;
SET NAMES utf8mb4;

CREATE TABLE `olist_self`.`orders` (
    `order_id` VARCHAR(32) NULL,
    `customer_id` VARCHAR(32) NULL,
    `order_status` VARCHAR(32) NULL,
    `order_purchase_timestamp` DATETIME NULL,
    `order_approved_at` DATETIME NULL,
    `order_delivered_carrier_date` DATETIME NULL,
    `order_delivered_customer_date` DATETIME NULL,
    `order_estimated_delivery_date` DATETIME NULL
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE `olist_self`.`order_items` (
    `order_id` VARCHAR(32) NULL,
    `order_item_id` INT NULL,
    `product_id` VARCHAR(32) NULL,
    `seller_id` VARCHAR(32) NULL,
    `shipping_limit_date` DATETIME NULL,
    `price` DECIMAL(14,2) NULL,
    `freight_value` DECIMAL(14,2) NULL
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE `olist_self`.`customers` (
    `customer_id` VARCHAR(32) NULL,
    `customer_unique_id` VARCHAR(32) NULL,
    `customer_zip_code_prefix` VARCHAR(5) NULL,
    `customer_city` VARCHAR(255) NULL,
    `customer_state` VARCHAR(2) NULL
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE `olist_self`.`reviews` (
    `review_id` VARCHAR(32) NULL,
    `order_id` VARCHAR(32) NULL,
    `review_score` TINYINT NULL,
    `review_comment_title` TEXT NULL,
    `review_comment_message` TEXT NULL,
    `review_creation_date` DATETIME NULL,
    `review_answer_timestamp` DATETIME NULL
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE `olist_self`.`payments` (
    `order_id` VARCHAR(32) NULL,
    `payment_sequential` INT NULL,
    `payment_type` VARCHAR(32) NULL,
    `payment_installments` INT NULL,
    `payment_value` DECIMAL(14,2) NULL
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE `olist_self`.`products` (
    `product_id` VARCHAR(32) NULL,
    `product_category_name` VARCHAR(255) NULL,
    `product_name_lenght` INT NULL,
    `product_description_lenght` INT NULL,
    `product_photos_qty` INT NULL,
    `product_weight_g` INT NULL,
    `product_length_cm` INT NULL,
    `product_height_cm` INT NULL,
    `product_width_cm` INT NULL
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE `olist_self`.`sellers` (
    `seller_id` VARCHAR(32) NULL,
    `seller_zip_code_prefix` VARCHAR(5) NULL,
    `seller_city` VARCHAR(255) NULL,
    `seller_state` VARCHAR(2) NULL
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE `olist_self`.`product_category_translation` (
    `product_category_name` VARCHAR(255) NULL,
    `product_category_name_english` VARCHAR(255) NULL
) ENGINE=InnoDB DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- Confirm the selected database, its default character set, and eight table names.
SELECT DATABASE() AS working_database,
       @@character_set_database AS database_character_set;
SHOW TABLES FROM `olist_self`;
