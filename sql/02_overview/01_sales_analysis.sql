-- T1 前置检查：已交付但无商品项的订单数
-- 作用：确认 aov 分母是否覆盖全部已交付订单；结果为 0 才发布 aov
-- 当前核对：全量 0，分析窗内 0；gmv / freight / item_count 均无 NULL
SELECT COUNT(*) FROM order_analysis
WHERE is_delivered = 1 AND item_count = 0;

-- ============================================================
-- 1-1 总体销售指标
-- 全期已交付订单，商品成交额与订单数使用同一批订单。
-- 客单价为全期商品成交额除以订单数。有缺商品项或缺金额的订单时暂不输出客单价。
-- ============================================================
SELECT
    SUM(gmv) AS delivered_gmv_brl,
    COUNT(*) AS delivered_orders,
    CASE
        WHEN COUNT(gmv) = COUNT(*) AND MIN(item_count) > 0
             AND COUNT(item_count) = COUNT(*)
        THEN ROUND(SUM(gmv) / NULLIF(COUNT(*), 0), 2)
    END AS aov_brl
FROM order_analysis
WHERE is_delivered = 1
  AND order_purchase_timestamp >= '2017-01-01'
  AND order_purchase_timestamp < '2018-09-01';

-- ============================================================
-- 1-2.1 销售时间分析：月度趋势
-- 目标：逐月对比订单量与商品成交额，判断变化由订单量还是客单价驱动
-- 输入：olist_self.order_analysis（一行一订单）
-- 窗口：purchase_date >= '2017-01-01' AND purchase_date < '2018-09-01'
-- 粒度：一行一个购买月，预期 20 行（2017-01 至 2018-08）
-- 输出：purchase_month、valid_orders、delivered_orders、delivered_users、
--       gmv、freight、aov
-- 口径：
--   1) valid_orders：有效订单（is_valid_order = 1）
--   2) delivered_orders / gmv / freight / aov：统一限定 is_delivered = 1
--   3) delivered_users：已交付订单内按 customer_unique_id 去重
--   4) aov = 已交付 GMV / 已交付订单数，最终保留 2 位小数
-- 排序：purchase_month 升序
-- ============================================================
SELECT
  purchase_month,
  -- 订单量：有效订单数（is_valid_order = 1）
  SUM(is_valid_order) AS valid_orders,
  -- 已交付订单数：后续金额与客单价的分母
  SUM(is_delivered) AS delivered_orders,
  -- 已交付购买用户：同一用户跨月会重复计数，不能跨月加总
  COUNT(DISTINCT CASE WHEN is_delivered = 1 THEN customer_unique_id END) AS delivered_users,
  -- 已交付商品成交额：与 delivered_orders 同一批订单
  SUM(CASE WHEN is_delivered = 1 THEN gmv ELSE 0 END) AS gmv,
  -- 已交付运费：单列，不并入 GMV
  SUM(CASE WHEN is_delivered = 1 THEN freight_total ELSE 0 END) AS freight,
  -- 客单价：已交付 GMV / 已交付订单数，最终保留 2 位小数
  ROUND(SUM(CASE WHEN is_delivered = 1 THEN gmv ELSE 0 END) / SUM(is_delivered), 2) AS aov
FROM order_analysis
-- 数据范围：按购买日期半开区间，避免漏掉 2018-08-31 当天
WHERE purchase_date >= '2017-01-01' AND purchase_date < '2018-09-01'
-- 粒度：一行一个购买月
GROUP BY purchase_month
-- 展示顺序：月份升序
ORDER BY purchase_month;

-- ============================================================
-- 1-2.1 补充：2017 年 11 月黑五附近的四天同星期对照
-- 三个窗口都是周五至周一，按购买日期归属已交付订单。
-- 基线为前两个窗口的平均订单数与平均商品成交额，基线客单价用两者相除。
-- 量价贡献用舍入前的客单价计算。月内占比以 11 月整月指标为分母。
-- ============================================================
WITH comparison_windows AS (
    SELECT 1 AS window_id, '11 月 10–13 日' AS window_label,
           DATE('2017-11-10') AS start_date, DATE('2017-11-14') AS end_date
    UNION ALL
    SELECT 2, '11 月 17–20 日', DATE('2017-11-17'), DATE('2017-11-21')
    UNION ALL
    SELECT 4, '11 月 24–27 日', DATE('2017-11-24'), DATE('2017-11-28')
),
november_daily AS (
    SELECT purchase_date, COUNT(*) AS delivered_orders, SUM(gmv) AS gmv_brl
    FROM order_analysis
    WHERE is_delivered = 1
      AND purchase_date >= '2017-11-01'
      AND purchase_date < '2017-12-01'
    GROUP BY purchase_date
),
window_totals AS (
    SELECT
        w.window_id,
        w.window_label,
        COALESCE(SUM(d.delivered_orders), 0) AS delivered_orders,
        SUM(d.gmv_brl) AS gmv_brl
    FROM comparison_windows AS w
    LEFT JOIN november_daily AS d
      ON d.purchase_date >= w.start_date AND d.purchase_date < w.end_date
    GROUP BY w.window_id, w.window_label
),
baseline AS (
    SELECT AVG(delivered_orders) AS delivered_orders, AVG(gmv_brl) AS gmv_brl
    FROM window_totals
    WHERE window_id IN (1, 2)
),
comparison AS (
    SELECT window_id, window_label, delivered_orders, gmv_brl
    FROM window_totals
    UNION ALL
    SELECT 3, '前两个窗口平均', delivered_orders, gmv_brl
    FROM baseline
),
metrics AS (
    SELECT window_id, window_label, delivered_orders, gmv_brl,
           CAST(gmv_brl AS DECIMAL(28, 12)) / NULLIF(delivered_orders, 0) AS aov
    FROM comparison
),
month_total AS (
    SELECT SUM(delivered_orders) AS delivered_orders, SUM(gmv_brl) AS gmv_brl
    FROM november_daily
)
SELECT
    r.window_label,
    r.delivered_orders,
    ROUND(r.gmv_brl, 2) AS gmv_brl,
    ROUND(r.aov, 4) AS aov_brl,
    CASE WHEN r.window_id = 4 THEN ROUND(r.gmv_brl - b.gmv_brl, 2) END AS gmv_delta_brl,
    CASE WHEN r.window_id = 4 THEN
        ROUND((r.delivered_orders - b.delivered_orders) * (r.aov + b.aov) / 2, 2)
    END AS order_effect_brl,
    CASE WHEN r.window_id = 4 THEN
        ROUND((r.aov - b.aov) * (r.delivered_orders + b.delivered_orders) / 2, 2)
    END AS aov_effect_brl,
    CASE WHEN r.window_id = 4 THEN
        ROUND(r.delivered_orders * 100.0000 / NULLIF(m.delivered_orders, 0), 4)
    END AS month_order_share_pct,
    CASE WHEN r.window_id = 4 THEN
        ROUND(r.gmv_brl * 100.0000 / NULLIF(m.gmv_brl, 0), 4)
    END AS month_gmv_share_pct
FROM metrics AS r
JOIN metrics AS b ON b.window_id = 3
CROSS JOIN month_total AS m
ORDER BY r.window_id;

-- ============================================================
-- 1-2.2 销售时间分析：季度销售与同期对照
-- 按购买月份汇总后再合并到季度。客单价按季度总额和总订单数重新计算。
-- 2018 年第三季度只覆盖 7–8 月，对照 2017 年相同月份。
-- ============================================================
WITH monthly AS (
    SELECT
        YEAR(order_purchase_timestamp) AS year_no,
        QUARTER(order_purchase_timestamp) AS quarter_no,
        MONTH(order_purchase_timestamp) AS month_no,
        SUM(is_valid_order) AS valid_orders,
        SUM(is_delivered) AS delivered_orders,
        SUM(CASE WHEN is_delivered = 1 THEN gmv ELSE 0 END) AS gmv
    FROM order_analysis
    WHERE order_purchase_timestamp >= '2017-01-01'
      AND order_purchase_timestamp < '2018-09-01'
    GROUP BY year_no, quarter_no, month_no
),
quarterly AS (
    SELECT year_no, quarter_no, MIN(month_no) AS first_month, MAX(month_no) AS last_month,
           COUNT(*) AS months_observed, SUM(valid_orders) AS valid_orders,
           SUM(delivered_orders) AS delivered_orders, SUM(gmv) AS gmv
    FROM monthly
    GROUP BY year_no, quarter_no
),
prior_matched AS (
    -- 逐月匹配上一年的同月，再合计成可比较的季度或季度片段。
    SELECT
        cur.year_no, cur.quarter_no, COUNT(*) AS months_matched,
        SUM(prev.valid_orders) AS valid_orders, SUM(prev.delivered_orders) AS delivered_orders,
        SUM(prev.gmv) AS gmv
    FROM monthly AS cur
    JOIN monthly AS prev
      ON prev.year_no = cur.year_no - 1 AND prev.month_no = cur.month_no
    GROUP BY cur.year_no, cur.quarter_no
)
SELECT
    CONCAT(q.year_no, '-Q', q.quarter_no) AS purchase_quarter,
    CONCAT(LPAD(q.first_month, 2, '0'), '-', LPAD(q.last_month, 2, '0')) AS months_in_scope,
    q.months_observed,
    CASE q.months_observed
        WHEN 1 THEN '覆盖一个月'
        WHEN 2 THEN '覆盖两个月'
        WHEN 3 THEN '覆盖三个月'
    END AS quarter_coverage,
    q.valid_orders,
    q.delivered_orders,
    q.gmv AS delivered_gmv_brl,
    ROUND(q.gmv / NULLIF(q.delivered_orders, 0), 2) AS aov_brl,
    CASE WHEN p.year_no IS NOT NULL THEN
        CONCAT(q.year_no - 1, '年', q.first_month, '–', q.last_month, '月') END AS prior_period,
    p.valid_orders AS prior_valid_orders,
    p.delivered_orders AS prior_delivered_orders,
    p.gmv AS prior_gmv_brl,
    ROUND(p.gmv / NULLIF(p.delivered_orders, 0), 2) AS prior_aov_brl,
    ROUND((q.valid_orders * 100.0000 / NULLIF(p.valid_orders, 0)) - 100, 2) AS valid_orders_yoy_pct,
    ROUND((q.delivered_orders * 100.0000 / NULLIF(p.delivered_orders, 0)) - 100, 2) AS delivered_orders_yoy_pct,
    ROUND((q.gmv * 100.0000 / NULLIF(p.gmv, 0)) - 100, 2) AS gmv_yoy_pct,
    ROUND((q.gmv * p.delivered_orders * 100.0000 /
        NULLIF(p.gmv * q.delivered_orders, 0)) - 100, 2) AS aov_yoy_pct
FROM quarterly AS q
LEFT JOIN prior_matched AS p
  ON p.year_no = q.year_no
 AND p.quarter_no = q.quarter_no
 AND p.months_matched = q.months_observed
ORDER BY q.year_no, q.quarter_no;

-- ============================================================
-- 1-2.3 销售时间分析：小时销售
-- 按购买时间的记录小时统计 0–23 点的已交付订单量和商品成交额。
-- 占比分母分别是全期已交付订单数和商品成交额。
-- ============================================================
WITH RECURSIVE hours AS (
    SELECT 0 AS purchase_hour
    UNION ALL
    SELECT purchase_hour + 1 FROM hours WHERE purchase_hour < 23
),
hourly AS (
    SELECT
        HOUR(order_purchase_timestamp) AS purchase_hour,
        COUNT(*) AS delivered_orders,
        SUM(gmv) AS delivered_gmv_brl
    FROM order_analysis
    WHERE is_delivered = 1
      AND order_purchase_timestamp >= '2017-01-01'
      AND order_purchase_timestamp < '2018-09-01'
    GROUP BY HOUR(order_purchase_timestamp)
),
hourly_complete AS (
    -- 保留没有已交付订单的小时，便于按 24 小时画图。
    SELECT
        h.purchase_hour,
        COALESCE(a.delivered_orders, 0) AS delivered_orders,
        COALESCE(a.delivered_gmv_brl, 0.00) AS delivered_gmv_brl
    FROM hours AS h
    LEFT JOIN hourly AS a ON a.purchase_hour = h.purchase_hour
)
SELECT purchase_hour,
       delivered_orders,
       ROUND(delivered_orders * 100.0000 / NULLIF(SUM(delivered_orders) OVER (), 0), 4) AS delivered_order_share_pct,
       delivered_gmv_brl,
       ROUND(delivered_gmv_brl * 100.0000 / NULLIF(SUM(delivered_gmv_brl) OVER (), 0), 4) AS gmv_share_pct
FROM hourly_complete
ORDER BY purchase_hour;

-- ============================================================
-- 1-3 订单购买结构
-- 按每单商品项数分组，订单占比与商品成交额占比使用各自的全期总量。
-- 无商品项或件数异常的订单单列。若某组有缺失金额，则该组暂不输出客单价。
-- ============================================================
WITH baskets AS (
    SELECT
        CASE
            WHEN item_count = 1 THEN 1
            WHEN item_count = 2 THEN 2
            WHEN item_count >= 3 THEN 3
            ELSE 0
        END AS basket_size,
        gmv
    FROM order_analysis
    WHERE is_delivered = 1
      AND order_purchase_timestamp >= '2017-01-01'
      AND order_purchase_timestamp < '2018-09-01'
),
basket_summary AS (
    SELECT
        basket_size,
        COUNT(*) AS delivered_orders,
        SUM(gmv) AS delivered_gmv_brl,
        COUNT(gmv) AS orders_with_gmv
    FROM baskets
    GROUP BY basket_size
)
SELECT
    CASE basket_size
        WHEN 1 THEN '1 件'
        WHEN 2 THEN '2 件'
        WHEN 3 THEN '3 件及以上'
        ELSE '无商品项或件数异常'
    END AS basket_group,
    delivered_orders,
    ROUND(delivered_orders * 100.0000 / NULLIF(SUM(delivered_orders) OVER (), 0), 4) AS order_share_pct,
    delivered_gmv_brl,
    ROUND(delivered_gmv_brl * 100.0000 / NULLIF(SUM(delivered_gmv_brl) OVER (), 0), 4) AS gmv_share_pct,
    CASE WHEN basket_size > 0 AND orders_with_gmv = delivered_orders
         THEN ROUND(delivered_gmv_brl / NULLIF(delivered_orders, 0), 2)
    END AS aov_brl
FROM basket_summary
ORDER BY basket_size = 0, basket_size;

-- ============================================================
-- 1-4 支付方式
-- 只关联本期已交付订单。金额按支付记录汇总，支付方式缺失单列。
-- 金额占比分母为本期已交付订单的全部已记录支付金额，含方式未标明的记录。
-- 订单覆盖率以本期全部已交付订单为分母，按方式在组内对订单去重。
-- 同一订单可使用多种支付方式，各方式覆盖率可能合计超过 100%。
-- ============================================================
WITH delivered AS (
    SELECT order_id
    FROM order_analysis
    WHERE is_delivered = 1
      AND order_purchase_timestamp >= '2017-01-01'
      AND order_purchase_timestamp < '2018-09-01'
),
payment_records AS (
    SELECT d.order_id,
        CASE
            WHEN p.payment_type IS NULL OR TRIM(p.payment_type) IN ('', 'not_defined')
            THEN '未标明'
            ELSE TRIM(p.payment_type)
        END AS payment_type,
        p.payment_value
    FROM delivered AS d
    JOIN payments AS p ON p.order_id = d.order_id
),
method_summary AS (
    SELECT
        payment_type,
        SUM(payment_value) AS payment_brl,
        COUNT(DISTINCT order_id) AS covered_orders,
        COUNT(*) - COUNT(payment_value) AS missing_payment_value_records
    FROM payment_records
    GROUP BY payment_type
),
order_total AS (
    SELECT COUNT(*) AS delivered_orders
    FROM delivered
)
SELECT
    m.payment_type,
    m.payment_brl,
    ROUND(m.payment_brl * 100.0000 / NULLIF(SUM(m.payment_brl) OVER (), 0), 4) AS payment_share_pct,
    m.covered_orders,
    ROUND(m.covered_orders * 100.0000 / NULLIF(t.delivered_orders, 0), 4) AS order_coverage_pct,
    m.missing_payment_value_records
FROM method_summary AS m
CROSS JOIN order_total AS t
ORDER BY m.payment_brl DESC, m.payment_type;

