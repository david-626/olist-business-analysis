-- ============================================================
-- T2-1 同期销售增长拆解
-- 按购买日期分别取 2017 年 1–8 月和 2018 年 1–8 月已交付订单。
-- 商品成交额不含运费。两期窗口与客户州、品类增长贡献一致。
-- 先用未舍入的客单价计算对称拆解，最后统一展示精度。
-- ============================================================
WITH periods AS (
    SELECT 2017 AS period_year, DATE('2017-01-01') AS start_date, DATE('2017-09-01') AS end_date
    UNION ALL
    SELECT 2018, DATE('2018-01-01'), DATE('2018-09-01')
),
period_totals AS (
    SELECT
        p.period_year,
        COUNT(o.order_id) AS order_count,
        SUM(o.gmv) AS gmv,
        CASE WHEN COUNT(o.gmv) = COUNT(o.order_id) AND MIN(o.item_count) > 0
             THEN CAST(SUM(o.gmv) AS DECIMAL(28, 12)) / NULLIF(COUNT(o.order_id), 0)
        END AS aov
    FROM periods AS p
    LEFT JOIN order_analysis AS o
      ON o.purchase_date >= p.start_date
     AND o.purchase_date < p.end_date
     AND o.is_delivered = 1
    GROUP BY p.period_year
),
effects AS (
    SELECT
        prior.order_count AS orders_2017,
        current_period.order_count AS orders_2018,
        prior.gmv AS gmv_2017_brl,
        current_period.gmv AS gmv_2018_brl,
        prior.aov AS aov_2017,
        current_period.aov AS aov_2018,
        current_period.gmv - prior.gmv AS gmv_delta_brl,
        (current_period.order_count - prior.order_count) * (prior.aov + current_period.aov) / 2 AS order_effect,
        (current_period.aov - prior.aov) * (prior.order_count + current_period.order_count) / 2 AS aov_effect
    FROM period_totals AS prior
    CROSS JOIN period_totals AS current_period
    WHERE prior.period_year = 2017 AND current_period.period_year = 2018
)
SELECT
    '2017-01~08' AS period_2017,
    '2018-01~08' AS period_2018,
    orders_2017,
    orders_2018,
    orders_2018 - orders_2017 AS orders_delta,
    gmv_2017_brl,
    gmv_2018_brl,
    gmv_delta_brl,
    ROUND(aov_2017, 4) AS aov_2017_brl,
    ROUND(aov_2018, 4) AS aov_2018_brl,
    ROUND(aov_2018 - aov_2017, 4) AS aov_delta_brl,
    ROUND(order_effect, 2) AS order_effect_brl,
    ROUND(aov_effect, 2) AS aov_effect_brl,
    ROUND(order_effect * 100 / NULLIF(gmv_delta_brl, 0), 4) AS order_contribution_pct,
    ROUND(aov_effect * 100 / NULLIF(gmv_delta_brl, 0), 4) AS aov_contribution_pct,
    ROUND(gmv_delta_brl - order_effect - aov_effect, 4) AS residual_brl
FROM effects;

-- ============================================================
-- T2-2 月度对称拆解（monthly_decomposition）
-- 目标：把相邻月 GMV 变化拆成订单量效应与客单价效应
-- 输入：olist_self.order_analysis（一行一订单）
-- 窗口：purchase_date >= '2017-01-01' AND purchase_date < '2018-09-01'
-- 口径：已交付订单；GMV 为商品金额，不含运费
-- 粒度：一行一个本期月份，预期 19 行（2017-02 至 2018-08）
-- 公式：
--   gmv_delta    = G1 - G0
--   order_effect = (N1 - N0) * (A0 + A1) / 2
--   aov_effect   = (A1 - A0) * (N0 + N1) / 2
--   residual     = gmv_delta - order_effect - aov_effect
-- 自查：ABS(residual) <= 0.01；首月无上月，不输出
-- 注意：LAG 取结果集上一行，前提是 20 个月连续；若出现缺月，
--       需改用日历骨架或按上一自然月自连接
-- ============================================================
WITH monthly_delivered AS (
    -- ① 作用：月度聚合，一行一月，已交付口径，输出 G / N / 未舍入 A，预期 20 行
    SELECT
        purchase_month,
        COUNT(DISTINCT order_id) AS orders,
        SUM(gmv) AS gmv,
        SUM(gmv) / COUNT(DISTINCT order_id) AS aov
    FROM order_analysis
    WHERE purchase_date >= '2017-01-01'
      AND purchase_date < '2018-09-01'
      AND is_delivered = 1
    GROUP BY purchase_month
),
monthly_lag AS (
    -- ② 作用：用 LAG 取上月 G / N / A，统一命名，一行一月，20 行
    SELECT
        purchase_month,
        orders,
        gmv,
        aov,
        LAG(gmv) OVER (ORDER BY purchase_month) AS gmv_prev,
        LAG(orders) OVER (ORDER BY purchase_month) AS orders_prev,
        LAG(aov) OVER (ORDER BY purchase_month) AS aov_prev
    FROM monthly_delivered
),
monthly_decomposition AS (
    -- ③ 作用：直接用本月 - 上月，计算 delta / 两个效应 / 残差，一行一月，20 行
    SELECT
        purchase_month,
        gmv_prev,
        gmv AS gmv_curr,
        gmv - gmv_prev AS gmv_delta,
        orders_prev,
        orders AS orders_curr,
        aov_prev,
        aov AS aov_curr,
        (orders - orders_prev) * (aov_prev + aov) / 2 AS order_effect,
        (aov - aov_prev) * (orders_prev + orders) / 2 AS aov_effect,
        (gmv - gmv_prev)
            - (orders - orders_prev) * (aov_prev + aov) / 2
            - (aov - aov_prev) * (orders_prev + orders) / 2 AS residual
    FROM monthly_lag
)
-- 最终输出：过滤首行与零订单月，统一舍入，19 行
SELECT
    purchase_month,
    ROUND(gmv_prev, 2) AS gmv_prev,
    ROUND(gmv_curr, 2) AS gmv_curr,
    ROUND(gmv_delta, 2) AS gmv_delta,
    orders_prev,
    orders_curr,
    ROUND(aov_prev, 4) AS aov_prev,
    ROUND(aov_curr, 4) AS aov_curr,
    ROUND(order_effect, 2) AS order_effect,
    ROUND(aov_effect, 2) AS aov_effect,
    ROUND(residual, 2) AS residual
FROM monthly_decomposition
WHERE gmv_prev IS NOT NULL
  AND orders_prev > 0
  AND orders_curr > 0
ORDER BY purchase_month;
