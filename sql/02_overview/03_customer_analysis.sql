-- ============================================================
-- 3-1 客户州分布：州内与结构效应（state_structure）
-- 目标：看增长/下降集中在哪些客户州，区分州内客单价变化与州订单占比变化
-- 两期：期 0 = 2017-01～2017-08；期 1 = 2018-01～2018-08
-- 口径：只用已交付订单；state = customer_state，缺失记「未知州」
-- 粒度：一行一州（含未知州），按 state 排序
-- 公式：
--   w0 / w1 = 州订单数 / 当期总订单数
--   a0 / a1 = 州 GMV / 州订单数
--   structure_effect = (w1 - w0) * (a0 + a1) / 2   （仅 both）
--   within_effect    = (a1 - a0) * (w0 + w1) / 2   （仅 both）
--   entry_exit_effect = 新州 w1 * a1；退出州 -w0 * a0
-- ============================================================
WITH p0 AS (
    -- ① 作用：期 0 按客户州聚合已交付订单，输出州订单数与州 GMV
    SELECT
        COALESCE(customer_state, '未知州') AS state,
        COUNT(DISTINCT order_id) AS orders_0,
        SUM(gmv) AS gmv_0
    FROM order_analysis
    WHERE is_delivered = 1
      AND purchase_month BETWEEN '2017-01' AND '2017-08'
    GROUP BY COALESCE(customer_state, '未知州')
),
p1 AS (
    -- ② 作用：期 1 按客户州聚合已交付订单，输出州订单数与州 GMV
    SELECT
        COALESCE(customer_state, '未知州') AS state,
        COUNT(DISTINCT order_id) AS orders_1,
        SUM(gmv) AS gmv_1
    FROM order_analysis
    WHERE is_delivered = 1
      AND purchase_month BETWEEN '2018-01' AND '2018-08'
    GROUP BY COALESCE(customer_state, '未知州')
),
state_base AS (
    -- ③ 作用：两期州列表取并集，补齐缺失期，订单和金额缺失记 0
    SELECT
        s.state,
        COALESCE(p0.orders_0, 0) AS orders_0,
        COALESCE(p0.gmv_0, 0) AS gmv_0,
        COALESCE(p1.orders_1, 0) AS orders_1,
        COALESCE(p1.gmv_1, 0) AS gmv_1
    FROM (SELECT state FROM p0 UNION SELECT state FROM p1) s
    LEFT JOIN p0 ON p0.state = s.state
    LEFT JOIN p1 ON p1.state = s.state
),
state_calc AS (
    -- ④ 作用：计算州占比 w、州客单价 a、期间状态，一行一州
    SELECT
        state,
        orders_0,
        orders_1,
        -- w / a 用高精度，避免先舍入导致三项合计与整体客单价变化对不上
        CAST(orders_0 AS DECIMAL(20,10)) / SUM(orders_0) OVER () AS w0,
        CAST(orders_1 AS DECIMAL(20,10)) / SUM(orders_1) OVER () AS w1,
        CASE WHEN orders_0 > 0 THEN CAST(gmv_0 AS DECIMAL(20,10)) / orders_0 END AS a0,
        CASE WHEN orders_1 > 0 THEN CAST(gmv_1 AS DECIMAL(20,10)) / orders_1 END AS a1,
        CASE
            WHEN orders_0 > 0 AND orders_1 > 0 THEN 'both'
            WHEN orders_0 = 0 AND orders_1 > 0 THEN 'new'
            ELSE 'exit'
        END AS period_status
    FROM state_base
)
-- 最终输出：一行一州，舍入 w / a / 三项效应
SELECT
    state,
    orders_0,
    orders_1,
    -- 占比按百分数展示；内部 w0 / w1 仍用 0-1 份额参与效应计算
    ROUND(w0 * 100.0, 4) AS w0_pct,
    ROUND(w1 * 100.0, 4) AS w1_pct,
    ROUND(a0, 2) AS a0,
    ROUND(a1, 2) AS a1,
    ROUND(CASE WHEN period_status = 'both' THEN (w1 - w0) * (a0 + a1) / 2 ELSE 0 END, 2) AS structure_effect,
    ROUND(CASE WHEN period_status = 'both' THEN (a1 - a0) * (w0 + w1) / 2 ELSE 0 END, 2) AS within_effect,
    ROUND(CASE
              WHEN period_status = 'new' THEN w1 * a1
              WHEN period_status = 'exit' THEN -w0 * a0
              ELSE 0
          END, 2) AS entry_exit_effect,
    period_status
FROM state_calc
ORDER BY state;

-- 3-1 客户州分布：全期订单与购买用户（state_full_period）
-- 期间：2017-01～2018-08；已交付订单；按州 GMV 降序
-- ============================================================
WITH full_period AS (
    -- 作用：全期按客户州聚合已交付订单，输出州订单数、购买用户数与州 GMV
    SELECT
        COALESCE(customer_state, '未知州') AS state,
        COUNT(DISTINCT order_id) AS orders,
        COUNT(DISTINCT customer_unique_id) AS buyers,
        SUM(gmv) AS gmv
    FROM order_analysis
    WHERE is_delivered = 1
      AND purchase_month BETWEEN '2017-01' AND '2018-08'
    GROUP BY COALESCE(customer_state, '未知州')
)
SELECT
    state,
    orders,
    ROUND(gmv, 2) AS gmv,
    ROUND(orders / SUM(orders) OVER (), 6) AS orders_share,
    ROUND(gmv / SUM(gmv) OVER (), 6) AS gmv_share,
    buyers
FROM full_period
ORDER BY gmv DESC;

-- 3-1 客户州分布：两期变化（state_period_detail）
-- 两期：期 0 = 2017-01～2017-08；期 1 = 2018-01～2018-08
-- 口径：已交付订单；按客户州聚合；GMV = SUM(gmv)
-- 输出：两期订单数、订单占比、GMV、GMV 占比及变化
-- 粒度：一行一州（含未知州）
-- ============================================================
WITH p0 AS (
    -- ① 作用：期 0 按州聚合已交付订单，输出订单数与 GMV
    SELECT
        COALESCE(customer_state, '未知州') AS state,
        COUNT(DISTINCT order_id) AS orders_0,
        SUM(gmv) AS gmv_0
    FROM order_analysis
    WHERE is_delivered = 1
      AND purchase_month BETWEEN '2017-01' AND '2017-08'
    GROUP BY COALESCE(customer_state, '未知州')
),
p1 AS (
    -- ② 作用：期 1 按州聚合已交付订单，输出订单数与 GMV
    SELECT
        COALESCE(customer_state, '未知州') AS state,
        COUNT(DISTINCT order_id) AS orders_1,
        SUM(gmv) AS gmv_1
    FROM order_analysis
    WHERE is_delivered = 1
      AND purchase_month BETWEEN '2018-01' AND '2018-08'
    GROUP BY COALESCE(customer_state, '未知州')
),
state_base AS (
    -- ③ 作用：两期州列表取并集，补齐缺失期，缺失记 0
    SELECT
        s.state,
        COALESCE(p0.orders_0, 0) AS orders_0,
        COALESCE(p0.gmv_0, 0) AS gmv_0,
        COALESCE(p1.orders_1, 0) AS orders_1,
        COALESCE(p1.gmv_1, 0) AS gmv_1
    FROM (SELECT state FROM p0 UNION SELECT state FROM p1) s
    LEFT JOIN p0 ON p0.state = s.state
    LEFT JOIN p1 ON p1.state = s.state
),
totals AS (
    -- ④ 作用：两期总订单与总 GMV，作为占比分母
    SELECT
        SUM(orders_0) AS total_orders_0,
        SUM(orders_1) AS total_orders_1,
        SUM(gmv_0) AS total_gmv_0,
        SUM(gmv_1) AS total_gmv_1
    FROM state_base
)
-- 最终输出：一行一州，含两期订单/GMV 及占比变化
SELECT
    state,
    orders_0,
    orders_1,
    orders_1 - orders_0 AS orders_delta,
    ROUND(orders_0 / total_orders_0 * 100.0, 4) AS orders_share_0_pct,
    ROUND(orders_1 / total_orders_1 * 100.0, 4) AS orders_share_1_pct,
    ROUND((orders_1 / total_orders_1 - orders_0 / total_orders_0) * 100.0, 4) AS orders_share_change_pp,
    ROUND(gmv_0, 2) AS gmv_0,
    ROUND(gmv_1, 2) AS gmv_1,
    ROUND(gmv_1 - gmv_0, 2) AS gmv_delta,
    ROUND(gmv_0 / total_gmv_0 * 100.0, 4) AS gmv_share_0_pct,
    ROUND(gmv_1 / total_gmv_1 * 100.0, 4) AS gmv_share_1_pct,
    ROUND((gmv_1 / total_gmv_1 - gmv_0 / total_gmv_0) * 100.0, 4) AS gmv_share_change_pp
FROM state_base
CROSS JOIN totals
ORDER BY gmv_delta DESC;

-- 3-2 客户城市分布 Top 10
-- 按州和城市组合分组。订单资料用 customer_id 连接，购买用户按 customer_unique_id 去重。
WITH city_orders AS (
    SELECT
        COALESCE(NULLIF(TRIM(o.customer_state), ''), '未知州') AS customer_state,
        COALESCE(NULLIF(TRIM(c.customer_city), ''), '未知城市') AS customer_city,
        COUNT(*) AS delivered_orders,
        COUNT(DISTINCT o.customer_unique_id) AS buyers,
        SUM(o.gmv) AS gmv_brl
    FROM order_analysis AS o
    LEFT JOIN customers AS c ON c.customer_id = o.customer_id
    WHERE o.is_delivered = 1
      AND o.order_purchase_timestamp >= '2017-01-01'
      AND o.order_purchase_timestamp < '2018-09-01'
    GROUP BY
        COALESCE(NULLIF(TRIM(o.customer_state), ''), '未知州'),
        COALESCE(NULLIF(TRIM(c.customer_city), ''), '未知城市')
)
SELECT customer_state, customer_city, delivered_orders, buyers, gmv_brl
FROM city_orders
ORDER BY delivered_orders DESC, gmv_brl DESC, customer_state, customer_city
LIMIT 10;

-- 3-3 客户分层
-- 用全期已交付订单次数分组，每位购买用户只归入一组。
WITH buyer_orders AS (
    SELECT customer_unique_id, COUNT(*) AS order_count, SUM(gmv) AS gmv_brl
    FROM order_analysis
    WHERE is_delivered = 1
      AND order_purchase_timestamp >= '2017-01-01'
      AND order_purchase_timestamp < '2018-09-01'
      AND NULLIF(TRIM(customer_unique_id), '') IS NOT NULL
    GROUP BY customer_unique_id
),
buyer_segments AS (
    SELECT LEAST(order_count, 3) AS segment_no,
           COUNT(*) AS buyers, SUM(gmv_brl) AS gmv_brl
    FROM buyer_orders
    GROUP BY LEAST(order_count, 3)
)
SELECT
    CASE segment_no WHEN 1 THEN '1 次' WHEN 2 THEN '2 次' ELSE '3 次及以上' END AS purchase_group,
    buyers,
    ROUND(100.0000 * buyers / NULLIF(SUM(buyers) OVER (), 0), 4) AS buyer_share_pct,
    gmv_brl,
    ROUND(100.0000 * gmv_brl / NULLIF(SUM(gmv_brl) OVER (), 0), 4) AS gmv_share_pct,
    ROUND(gmv_brl / NULLIF(buyers, 0), 2) AS avg_gmv_per_buyer_brl
FROM buyer_segments
ORDER BY segment_no;

-- 3-4 90 天复购率：按首购月份
-- 首购为窗口内首次已交付购买，以购买时间为起点。
-- 首购后的第 90 天结束点须早于数据截止时间，客户才进入分母。
WITH purchase_events AS (
    SELECT
        customer_unique_id,
        order_purchase_timestamp,
        DENSE_RANK() OVER (
            PARTITION BY customer_unique_id ORDER BY order_purchase_timestamp
        ) AS purchase_time_rank
    FROM order_analysis
    WHERE is_delivered = 1
      AND order_purchase_timestamp >= '2017-01-01'
      AND order_purchase_timestamp < '2018-09-01'
      AND NULLIF(TRIM(customer_unique_id), '') IS NOT NULL
),
buyer_dates AS (
    -- 同一时刻的订单归为一次时间事件，复购时间必须晚于首购时间。
    SELECT
        customer_unique_id,
        MIN(order_purchase_timestamp) AS first_purchase,
        MIN(CASE WHEN purchase_time_rank = 2 THEN order_purchase_timestamp END) AS next_purchase
    FROM purchase_events
    GROUP BY customer_unique_id
),
buyer_windows AS (
    SELECT first_purchase, next_purchase,
           first_purchase + INTERVAL 90 DAY AS followup_end
    FROM buyer_dates
),
cohorts AS (
    SELECT DATE_FORMAT(first_purchase, '%Y-%m') AS first_purchase_month,
           COUNT(*) AS first_purchase_buyers,
           SUM(CASE WHEN followup_end < '2018-09-01' THEN 1 ELSE 0 END) AS eligible_buyers,
           SUM(CASE WHEN followup_end < '2018-09-01'
                         AND next_purchase <= followup_end THEN 1 ELSE 0 END) AS repeat_buyers_90d
    FROM buyer_windows
    GROUP BY DATE_FORMAT(first_purchase, '%Y-%m')
)
SELECT first_purchase_month,
       first_purchase_buyers,
       eligible_buyers,
       first_purchase_buyers - eligible_buyers AS insufficient_followup_buyers,
       repeat_buyers_90d,
       ROUND(100.0000 * repeat_buyers_90d / NULLIF(eligible_buyers, 0), 4) AS repeat_rate_90d_pct
FROM cohorts
ORDER BY first_purchase_month;

-- ============================================================
-- 3-4 90 天复购率：2017 与 2018 年 1–5 月首购同期对照
-- 先在完整分析窗口内确定每位客户的首购和下一次购买，再按首购时间取队列。
-- 分母为有完整 90 天观察期的首购客户，分子为 90 天内至少再次购买一次的客户。
-- 按年汇总客户数后计算复购率，2018 年差值按未舍入的两期复购率计算。
-- ============================================================
WITH purchase_events AS (
    SELECT
        customer_unique_id,
        order_purchase_timestamp,
        DENSE_RANK() OVER (
            PARTITION BY customer_unique_id ORDER BY order_purchase_timestamp
        ) AS purchase_time_rank
    FROM order_analysis
    WHERE is_delivered = 1
      AND order_purchase_timestamp >= '2017-01-01'
      AND order_purchase_timestamp < '2018-09-01'
      AND NULLIF(TRIM(customer_unique_id), '') IS NOT NULL
),
buyer_dates AS (
    -- 同一时刻的订单归为一次时间事件，复购时间必须晚于首购时间。
    SELECT
        customer_unique_id,
        MIN(order_purchase_timestamp) AS first_purchase,
        MIN(CASE WHEN purchase_time_rank = 2 THEN order_purchase_timestamp END) AS next_purchase
    FROM purchase_events
    GROUP BY customer_unique_id
),
buyer_windows AS (
    SELECT YEAR(first_purchase) AS cohort_year, next_purchase,
           first_purchase + INTERVAL 90 DAY AS followup_end
    FROM buyer_dates
    WHERE MONTH(first_purchase) BETWEEN 1 AND 5
),
cohort_counts AS (
    SELECT
        cohort_year,
        COUNT(*) AS first_purchase_buyers,
        SUM(CASE WHEN followup_end < '2018-09-01' THEN 1 ELSE 0 END) AS eligible_buyers,
        SUM(CASE WHEN followup_end < '2018-09-01'
                      AND next_purchase <= followup_end THEN 1 ELSE 0 END) AS repeat_buyers_90d
    FROM buyer_windows
    GROUP BY cohort_year
),
rates AS (
    SELECT cohort_year, first_purchase_buyers, eligible_buyers, repeat_buyers_90d,
           100.0000000000 * repeat_buyers_90d / NULLIF(eligible_buyers, 0) AS rate_pct
    FROM cohort_counts
)
SELECT
    cohort_year,
    first_purchase_buyers,
    eligible_buyers,
    repeat_buyers_90d,
    ROUND(rate_pct, 4) AS repeat_rate_90d_pct,
    ROUND(rate_pct - LAG(rate_pct) OVER (ORDER BY cohort_year), 4) AS change_vs_prior_pp
FROM rates
ORDER BY cohort_year;
