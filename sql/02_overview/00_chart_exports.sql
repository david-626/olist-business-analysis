-- ============================================================
-- 图表导出查询（T1–T4）
-- 从旧版 001-经营分析.sql 抽取，仅服务 t7_charts.py 的 TSV/图表复现；
-- 业务口径查询以 01–04 为准。
-- ============================================================

-- ============================================================
-- 说明：本文件仅供 t7_charts.py 导出 T1–T4 结果表；
-- 第 1 章当前业务查询请使用同目录 01_sales_analysis.sql、
-- 02_growth_decomposition.sql、03_customer_analysis.sql、
-- 04_product_analysis.sql。
-- ============================================================

-- T1 前置检查：已交付但无商品项的订单数
-- 作用：确认 aov 分母是否覆盖全部已交付订单；结果为 0 才发布 aov
-- 当前核对：全量 0，分析窗内 0；gmv / freight / item_count 均无 NULL
SELECT COUNT(*) FROM order_analysis
WHERE is_delivered = 1 AND item_count = 0;

-- ============================================================
-- T1：月度趋势拆解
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
-- T2：月度对称拆解（monthly_decomposition）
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

-- ============================================================
-- T3：客户州结构（state_structure）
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

-- ============================================================
-- T3 附加：全期州占比（state_full_period）
-- 期间：2017-01～2018-08；已交付订单；按州 GMV 降序
-- ============================================================
WITH full_period AS (
    -- 作用：全期按客户州聚合已交付订单，输出州订单数与州 GMV
    SELECT
        COALESCE(customer_state, '未知州') AS state,
        COUNT(DISTINCT order_id) AS orders,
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
    ROUND(gmv / SUM(gmv) OVER (), 6) AS gmv_share
FROM full_period
ORDER BY gmv DESC;

-- ============================================================
-- T3 附加：州两期明细（state_period_detail）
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

-- ============================================================
-- T4：品类贡献（category_contribution）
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

-- END T1-T4
