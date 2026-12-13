-- 4-1 热门品类 Top 30（按去重订单数排名）
-- 目标：找出覆盖订单最多的品类，并展示各品类的 GMV
-- 期间：2017-01～2018-08
-- 订单覆盖率：包含该品类的订单数 / 全期全部已交付订单数
-- GMV：SUM(price)，单位 BRL，运费不并入
-- 排名：订单数降序；并列时按 GMV 降序、品类名称升序
-- ============================================================
WITH delivered_orders AS (
    -- ① 取全期已交付订单，作为品类统计范围和覆盖率分母
    SELECT order_id
    FROM order_analysis
    WHERE is_delivered = 1
      AND purchase_date >= '2017-01-01'
      AND purchase_date <  '2018-09-01'
),
category_summary AS (
    -- ② 按品类统计去重订单数和商品成交额
    SELECT
        i.category_pt,
        COUNT(DISTINCT i.order_id) AS order_count,
        SUM(i.price) AS gmv_brl
    FROM item_detail AS i
    JOIN delivered_orders AS o
        ON o.order_id = i.order_id
    GROUP BY i.category_pt
),
order_total AS (
    -- ③ 统计全期已交付订单总数
    SELECT COUNT(*) AS total_orders
    FROM delivered_orders
)
-- ④ 输出订单数排名前 30 的品类
SELECT
    ROW_NUMBER() OVER (
        ORDER BY c.order_count DESC, c.gmv_brl DESC, c.category_pt ASC
    ) AS rank_no,
    c.category_pt,
    c.order_count,
    ROUND(100.0 * c.order_count / t.total_orders, 2) AS order_coverage_pct,
    c.gmv_brl
FROM category_summary AS c
CROSS JOIN order_total AS t
ORDER BY rank_no
LIMIT 30;

-- ============================================================
-- 4-2 品类增长贡献（category_contribution）
-- 目标：看 GMV 增量集中在哪些品类、哪些品类在拖累
-- 两期：期 0 = 2017-01～2017-08；期 1 = 2018-01～2018-08
-- 口径：已交付订单；商品项粒度；GMV = SUM(price)，运费不并入
-- 分组：category_pt；缺失品类为「未分类」；仅缺英文翻译保留葡语并标记
-- 粒度：一行一品类，按 gmv_delta 降序
-- ============================================================
WITH p0 AS (
    -- ① 作用：期 0 按品类聚合已交付商品金额，一行一品类
    SELECT
        i.category_pt,
        MAX(i.category_en) AS category_en,
        MAX(i.category_flag) AS category_flag,
        SUM(i.price) AS gmv_0
    FROM item_detail i
    JOIN order_analysis o ON o.order_id = i.order_id
    WHERE o.is_delivered = 1
      AND o.purchase_month BETWEEN '2017-01' AND '2017-08'
    GROUP BY i.category_pt
),
p1 AS (
    -- ② 作用：期 1 按品类聚合已交付商品金额，一行一品类
    SELECT
        i.category_pt,
        MAX(i.category_en) AS category_en,
        MAX(i.category_flag) AS category_flag,
        SUM(i.price) AS gmv_1
    FROM item_detail i
    JOIN order_analysis o ON o.order_id = i.order_id
    WHERE o.is_delivered = 1
      AND o.purchase_month BETWEEN '2018-01' AND '2018-08'
    GROUP BY i.category_pt
),
category_base AS (
    -- ③ 作用：两期品类取并集，补齐缺失期，金额缺失记 0
    SELECT
        s.category_pt,
        COALESCE(p0.category_en, p1.category_en) AS category_en,
        COALESCE(p0.category_flag, p1.category_flag) AS category_flag,
        COALESCE(p0.gmv_0, 0) AS gmv_0,
        COALESCE(p1.gmv_1, 0) AS gmv_1
    FROM (SELECT category_pt FROM p0 UNION SELECT category_pt FROM p1) s
    LEFT JOIN p0 ON p0.category_pt = s.category_pt
    LEFT JOIN p1 ON p1.category_pt = s.category_pt
),
category_calc AS (
    -- ④ 作用：计算品类 GMV 增量与总增量，供占比使用
    SELECT
        category_pt,
        category_en,
        category_flag,
        gmv_0,
        gmv_1,
        gmv_1 - gmv_0 AS gmv_delta,
        SUM(gmv_1) OVER () - SUM(gmv_0) OVER () AS total_delta
    FROM category_base
)
-- 最终输出：一行一品类，按 GMV 增量降序；总增量接近 0 时占比为 NULL
SELECT
    category_pt,
    category_en,
    category_flag,
    ROUND(gmv_0, 2) AS gmv_0,
    ROUND(gmv_1, 2) AS gmv_1,
    ROUND(gmv_delta, 2) AS gmv_delta,
    -- 贡献率按百分数展示；内部仍用 gmv_delta / total_delta 的 0-1 比例
    CASE
        WHEN ABS(total_delta) < 0.01 THEN NULL
        ELSE ROUND(gmv_delta / total_delta * 100.0, 4)
    END AS share_of_delta_pct
FROM category_calc
ORDER BY gmv_delta DESC;

-- ============================================================
-- 4-3 畅销商品 Top 50
-- 样本为 2017 年 1 月至 2018 年 8 月购买且已交付的订单。
-- 按商品项数降序排名，并列时按商品成交额降序、商品 ID 升序。
-- 商品成交额与平均成交价均按商品项价格计算，金额单位为巴西雷亚尔。
-- ============================================================
WITH product_summary AS (
    SELECT
        i.product_id,
        MAX(i.category_pt) AS category_pt,
        COUNT(*) AS item_count,
        SUM(i.price) AS gmv_brl,
        AVG(i.price) AS avg_price_brl
    FROM item_detail AS i
    JOIN order_analysis AS o ON o.order_id = i.order_id
    WHERE o.is_delivered = 1
      AND o.order_purchase_timestamp >= '2017-01-01'
      AND o.order_purchase_timestamp < '2018-09-01'
      AND i.product_id IS NOT NULL
    GROUP BY i.product_id
)
SELECT
    ROW_NUMBER() OVER (
        ORDER BY p.item_count DESC, p.gmv_brl DESC, p.product_id ASC
    ) AS rank_no,
    p.product_id,
    p.category_pt,
    p.item_count,
    p.gmv_brl,
    ROUND(p.avg_price_brl, 2) AS avg_price_brl
FROM product_summary AS p
ORDER BY rank_no
LIMIT 50;

-- 4-4 成交价格带
-- 只统计正价格商品项。各档占比分母分别为正价格商品项总数和对应商品成交额。
-- 样本为 2017 年 1 月至 2018 年 8 月购买且已交付的订单。
-- 商品成交额按商品项价格求和，单位为巴西雷亚尔。
WITH price_bands AS (
    SELECT 1 AS band_id, '(0, 50)' AS price_band_brl
    UNION ALL SELECT 2, '[50, 100)'
    UNION ALL SELECT 3, '[100, 200)'
    UNION ALL SELECT 4, '[200, 500)'
    UNION ALL SELECT 5, '[500, +inf)'
),
classified AS (
    SELECT
        i.price,
        CASE
            WHEN i.price < 50 THEN 1
            WHEN i.price < 100 THEN 2
            WHEN i.price < 200 THEN 3
            WHEN i.price < 500 THEN 4
            ELSE 5
        END AS band_id
    FROM olist_self.item_detail AS i
    JOIN olist_self.order_analysis AS o ON o.order_id = i.order_id
    WHERE o.is_delivered = 1
      AND o.order_purchase_timestamp >= '2017-01-01'
      AND o.order_purchase_timestamp < '2018-09-01'
      AND i.price > 0
),
band_amounts AS (
    SELECT band_id, COUNT(*) AS item_count, SUM(price) AS gmv_brl
    FROM classified
    GROUP BY band_id
),
valid_totals AS (
    SELECT SUM(item_count) AS item_count, SUM(gmv_brl) AS gmv_brl
    FROM band_amounts
)
SELECT
    b.price_band_brl,
    COALESCE(a.item_count, 0) AS item_count,
    COALESCE(a.gmv_brl, 0.00) AS gmv_brl,
    ROUND(COALESCE(a.item_count, 0) * 100.0000 / NULLIF(t.item_count, 0), 4) AS item_share_pct,
    ROUND(COALESCE(a.gmv_brl, 0.00) * 100.0000 / NULLIF(t.gmv_brl, 0), 4) AS gmv_share_pct
FROM price_bands AS b
LEFT JOIN band_amounts AS a ON a.band_id = b.band_id
CROSS JOIN valid_totals AS t
ORDER BY b.band_id;
