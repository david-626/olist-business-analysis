-- ============================================================
-- 01_build_item_detail.sql
-- 作用：建 item_detail 明细粒度表（一行一订单商品项），并写入建表后核对
-- 依赖：00_setup.sql 已完成建库（olist_self）与原始 8 表导入
-- 注意：本脚本会 DROP TABLE IF EXISTS item_detail 后重建
-- 执行顺序：00_setup -> 01_build_item_detail -> 02_build_order_analysis -> 03_acceptance_checks
-- 来源：Navicat 01-1建表item_detail.sql（2026-12-13 归档）
-- ============================================================
USE olist_self;
SET NAMES utf8mb4;

DROP TABLE IF EXISTS item_detail;
CREATE TABLE item_detail (
    order_id VARCHAR(32) NOT NULL,
    order_item_id INT NOT NULL,
    product_id VARCHAR(32) NULL,
    seller_id VARCHAR(32) NULL,
    category_pt VARCHAR(255) NOT NULL,
    category_en VARCHAR(255) NULL,
    category_flag VARCHAR(20) NOT NULL,
    price DECIMAL(14,2) NULL,
    freight_value DECIMAL(14,2) NULL,
    shipping_limit_date DATETIME NULL,
    PRIMARY KEY (order_id, order_item_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO item_detail (
    order_id, order_item_id, product_id, seller_id,
    category_pt, category_en, category_flag,
    price, freight_value, shipping_limit_date
)
SELECT 
  oi.order_id,
  oi.order_item_id,
  oi.product_id,
  oi.seller_id,
  COALESCE(p.product_category_name, '未分类') AS category_pt,
  t.product_category_name_english AS category_en,
  CASE 
    WHEN p.product_category_name IS NULL THEN 'uncategorized'
    WHEN t.product_category_name_english IS NULL THEN 'missing_translation'
    ELSE 'ok'
    END AS category_flag,
  oi.price,
  oi.freight_value,
  oi.shipping_limit_date
FROM order_items oi
LEFT JOIN products p ON oi.product_id = p.product_id
LEFT JOIN product_category_translation t ON p.product_category_name = t.product_category_name
;


#建表后的核对
SELECT COUNT(*) FROM item_detail;  -- 112,650

SELECT COUNT(*) 
FROM (
    SELECT order_id, order_item_id
    FROM item_detail
    GROUP BY order_id, order_item_id
    HAVING COUNT(*) > 1
) d;  -- 0

SELECT SUM(price), SUM(freight_value) FROM item_detail;
-- 13,591,643.70 / 2,251,909.54

SELECT category_flag, COUNT(*), SUM(price)
FROM item_detail
GROUP BY category_flag;
-- 预期 ok 111,023 / missing_translation 24 / uncategorized 1,603

SELECT COUNT(*) FROM item_detail WHERE category_pt IS NULL;  -- 0
SELECT COUNT(*) FROM item_detail WHERE category_en IS NULL;  -- 预期 1,627（1,603 + 24）