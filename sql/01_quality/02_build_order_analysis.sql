-- ============================================================
-- 02_build_order_analysis.sql
-- 作用：建 order_analysis 订单粒度表（一行一订单），并写入建表后核对
-- 依赖：00_setup.sql 的原始 8 表，以及 01_build_item_detail.sql 产出的 item_detail
-- 注意：本脚本会 DROP TABLE IF EXISTS order_analysis 后重建
-- 执行顺序：00_setup -> 01_build_item_detail -> 02_build_order_analysis -> 03_acceptance_checks
-- 来源：Navicat 01-2建表order_analysis.sql（2026-12-13 归档）
-- ============================================================
USE olist_self;
SET NAMES utf8mb4;

DROP TABLE IF EXISTS order_analysis;
CREATE TABLE order_analysis (
    order_id VARCHAR(32) NOT NULL,
    customer_id VARCHAR(32) NULL,
    customer_unique_id VARCHAR(32) NULL,
    customer_state VARCHAR(2) NULL,
    order_status VARCHAR(32) NULL,
    is_valid_order TINYINT NULL,
    is_delivered TINYINT NULL,
    order_purchase_timestamp DATETIME NULL,
    purchase_date DATE NULL,
    purchase_month CHAR(7) NULL,
    item_count INT NULL,
    seller_count INT NULL,
    category_count INT NULL,
    is_multi_seller TINYINT NULL,
    gmv DECIMAL(16,2) NULL,
    freight_total DECIMAL(16,2) NULL,
    payment_total DECIMAL(16,2) NULL,
    order_delivered_customer_date DATETIME NULL,
    order_delivered_carrier_date DATETIME NULL,
    order_estimated_delivery_date DATETIME NULL,
    PRIMARY KEY (order_id)
)ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
  
INSERT INTO order_analysis (
    order_id, customer_id, customer_unique_id, customer_state,
    order_status, is_valid_order, is_delivered,
    order_purchase_timestamp, purchase_date, purchase_month,
    item_count, seller_count, category_count, is_multi_seller,
    gmv, freight_total, payment_total,
    order_delivered_customer_date, order_delivered_carrier_date,
    order_estimated_delivery_date
)
SELECT
    o.order_id,
    o.customer_id,
    c.customer_unique_id,
    c.customer_state,
    o.order_status,
    CASE
        WHEN o.order_status IN ('canceled', 'unavailable') THEN 0
        WHEN o.order_status IS NULL THEN NULL
        ELSE 1
    END AS is_valid_order,
    CASE WHEN o.order_status = 'delivered' THEN 1 ELSE 0 END AS is_delivered,
    o.order_purchase_timestamp,
    DATE(o.order_purchase_timestamp) AS purchase_date,
    DATE_FORMAT(o.order_purchase_timestamp, '%Y-%m') AS purchase_month,
    COALESCE(ia.item_count, 0) AS item_count,
    COALESCE(ia.seller_count, 0) AS seller_count,
    COALESCE(ia.category_count, 0) AS category_count,
    CASE WHEN COALESCE(ia.seller_count, 0) > 1 THEN 1 ELSE 0 END AS is_multi_seller,
    ia.gmv,
    ia.freight_total,
    pa.payment_total,
    o.order_delivered_customer_date,
    o.order_delivered_carrier_date,
    o.order_estimated_delivery_date
FROM orders o
LEFT JOIN customers c
    ON o.customer_id = c.customer_id
LEFT JOIN (
    SELECT
        order_id,
        COUNT(*) AS item_count,
        COUNT(DISTINCT seller_id) AS seller_count,
        COUNT(DISTINCT category_pt) AS category_count,
        SUM(price) AS gmv,
        SUM(freight_value) AS freight_total
    FROM item_detail
    GROUP BY order_id
) ia
    ON o.order_id = ia.order_id
LEFT JOIN (
    SELECT
        order_id,
        SUM(payment_value) AS payment_total
    FROM payments
    GROUP BY order_id
) pa
    ON o.order_id = pa.order_id;
  
#建表后核对：
SELECT COUNT(*) FROM order_analysis;  -- 99,441

SELECT COUNT(*) FROM (
    SELECT order_id FROM order_analysis GROUP BY order_id HAVING COUNT(*) > 1
) d;  -- 0，无重复记录

SELECT SUM(item_count), SUM(gmv), SUM(freight_total), SUM(payment_total)
FROM order_analysis;
-- 112,650 / 13,591,643.70 / 2,251,909.54 / 16,008,872.12

SELECT
    SUM(item_count = 0) AS no_item_orders,
    SUM(payment_total IS NULL) AS no_payment_orders,
    SUM(is_valid_order = 1) AS valid_orders,
    SUM(is_valid_order = 0) AS invalid_orders,
    SUM(is_delivered = 1) AS delivered_orders
FROM order_analysis;
-- 775 / 1 / 98,207 / 1,234 / 96,478

SELECT COUNT(*) FROM order_analysis
WHERE is_multi_seller <> (seller_count > 1);  -- 0