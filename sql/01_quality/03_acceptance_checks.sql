-- ============================================================
-- 03_acceptance_checks.sql
-- 作用：数据底座只读验收：金额四组对平、支付差异拆解、异常缺失、时间范围
-- 依赖：00_setup + 01_build_item_detail + 02_build_order_analysis
-- 注意：全部为 SELECT，不修改数据；预期值见各段注释
-- 执行顺序：00_setup -> 01_build_item_detail -> 02_build_order_analysis -> 03_acceptance_checks
-- 来源：Navicat 01data.sql（2026-12-13 归档）
-- ============================================================
-- ============================================================
-- 数据底座验收：金额、支付差异、异常缺失、时间范围
-- 口径：金额单位 BRL；
-- ============================================================

-- ------------------------------------------------------------
-- 1. 金额四组对平
-- 目的：确认分析表没有丢金额、没有重复计算
-- 比较：原始 order_items / payments vs 分析表 order_analysis
--   SUM 会自动忽略 NULL，不会被当成 0
-- 预期：raw_gmv 13,591,643.70
--       raw_freight 2,251,909.54
--       raw_payment 16,008,872.12
--       三个 gap 均为 0.00
-- ------------------------------------------------------------
SELECT
    (SELECT SUM(price) FROM order_items) AS raw_gmv,
    (SELECT SUM(freight_value) FROM order_items) AS raw_freight,
    (SELECT SUM(payment_value) FROM payments) AS raw_payment,
    (SELECT SUM(gmv) FROM order_analysis) AS ana_gmv,
    (SELECT SUM(freight_total) FROM order_analysis) AS ana_freight,
    (SELECT SUM(payment_total) FROM order_analysis) AS ana_payment,
    (SELECT SUM(price) FROM order_items)
        - (SELECT SUM(gmv) FROM order_analysis) AS gmv_gap,
    (SELECT SUM(freight_value) FROM order_items)
        - (SELECT SUM(freight_total) FROM order_analysis) AS freight_gap,
    (SELECT SUM(payment_value) FROM payments)
        - (SELECT SUM(payment_total) FROM order_analysis) AS payment_gap;

-- ------------------------------------------------------------
-- 2. 支付差异拆解
--
-- 目的：
--   支付表按订单汇总后，与“商品金额 + 运费”并不完全相等。
--   这项检查把差额拆成可解释的三块，
--   确认没有“既不是无商品、也不是无支付、也不是逐单小额差异”的黑洞。
--
-- 为什么会有差异：
--   ① 部分订单没有商品项，但可能仍有支付记录；
--   ② 个别订单有商品项，但没有支付记录；
--   ③ 同时有商品和支付的订单，支付额与商品+运费仍可能有小额差异，
--      可能来自分期费用、利息、优惠或记录方式，数据字典未明确。
--
-- 六个输出列：
--   no_item_orders         无商品项订单数
--   payment_without_items  这些无商品订单上的支付总额
--   no_payment_orders      无支付记录订单数
--   item_without_payment   这些无支付订单上的商品+运费
--   matched_gap            同时有商品和支付的订单，逐单差额合计
--   total_gap              全量支付总额 - 全量商品+运费
--
-- 恒等式：
--   total_gap = matched_gap
--               + payment_without_items
--               - item_without_payment
--
--   推导：
--   全量支付 = 匹配订单支付 + 无商品订单支付
--   全量商品+运费 = 匹配订单商品+运费 + 无支付订单商品+运费
--   两边相减，就得到上面的三块。
--
-- 预期（olist_self 对照值）：
--   775 / 162,591.95 / 1 / 143.46 / 2,870.39 / 165,318.88
--   代回恒等式：
--   2,870.39 + 162,591.95 - 143.46 = 165,318.88
--
-- 读法：
--   如果 total_gap 对得上，但 matched_gap 明显偏离 2,870.39，
--   先查匹配订单集合是否被 JOIN 放大或少算；
--   如果 no_item_orders / no_payment_orders 对不上，
--   先查 item_count 和 payment_total 的 NULL 处理。
-- ------------------------------------------------------------
SELECT
    -- 无商品项订单数：item_count = 0，说明该订单在 item_detail 中没有记录
    SUM(CASE WHEN item_count = 0 THEN 1 ELSE 0 END) AS no_item_orders,

    -- 无商品订单上的支付总额：这些钱没有对应的商品金额
    SUM(CASE WHEN item_count = 0 THEN payment_total ELSE 0 END)
        AS payment_without_items,

    -- 无支付记录订单数：payment_total IS NULL，说明 payments 中没有该订单
    SUM(CASE WHEN payment_total IS NULL THEN 1 ELSE 0 END)
        AS no_payment_orders,

    -- 无支付订单上的商品+运费：这些商品金额没有对应的支付
    SUM(CASE WHEN payment_total IS NULL THEN gmv + freight_total ELSE 0 END)
        AS item_without_payment,

    -- 匹配订单的逐单差额：同时有商品和支付，才计算 payment - (gmv+freight)
    -- ELSE 0 是为了让不满足条件的行不参与合计，不影响 SUM
    SUM(CASE WHEN item_count > 0 AND payment_total IS NOT NULL
             THEN payment_total - (gmv + freight_total)
             ELSE 0 END) AS matched_gap,

    -- 全量差额：SUM 自动忽略 NULL，
    -- 所以无商品/无支付订单不会把 NULL 当成 0
    SUM(payment_total) - SUM(gmv + freight_total) AS total_gap
FROM order_analysis;

-- 逐单差异 > 0.01 的订单
--
-- 目的：
--   给报告里的“待解释差异”留明细，不强行对平。
--
-- 为什么用 ABS(...) > 0.01：
--   正负差异都要看，不能只抓“支付多于商品”的方向。
--   0.01 与金额字段 DECIMAL(14,2) 的最小单位一致；
--   小于 1 分钱的差异视为舍入，不进入明细。
--
-- 预期：
--   约 381 单；结果建议导出到 outputs/tables/。
--
-- 说明：
--   差异可能来自分期费用/利息，数据字典未明确，
--   报告中标“待解释”，不能直接断言原因。
--
-- 读法：
--   如果订单数远大于 381，先查是否有订单被重复 JOIN；
--   如果差额方向几乎全为正，优先核对分期和支付方式。
SELECT order_id, gmv, freight_total, payment_total,
       payment_total - (gmv + freight_total) AS gap
FROM order_analysis
WHERE item_count > 0 AND payment_total IS NOT NULL
  AND ABS(payment_total - (gmv + freight_total)) > 0.01
ORDER BY ABS(payment_total - (gmv + freight_total)) DESC;

-- ------------------------------------------------------------
-- 3. 异常与缺失
--
-- 目的：
--   把“日期异常、缺商品、缺支付”单独计数，避免它们被静默当成
--   0、正常订单或准时订单。这些数量要写进报告的数据质量页。
--
-- 五个输出列：
--   delivered_missing_actual   已交付但缺客户签收日期的订单数
--   actual_before_purchase     已交付且签收早于购买的订单数
--   estimated_before_purchase  已交付且预估签收早于购买的订单数
--   no_item_orders             无商品项订单数（全状态）
--   no_payment_orders          无支付记录订单数（全状态）
--
-- 为什么日期异常都加 is_delivered = 1：
--   is_delivered 的定义是 order_status = 'delivered'，
--   不是“有签收日期”。
--   只有 delivered 订单才应该有签收日期；
--   非 delivered 订单没有签收是正常的，不应算作“缺签收”。
--   不加这个条件，非 delivered 订单的 NULL 会被误算成缺失。
--
-- 为什么“缺签收”和“签收早于购买”要分开：
--   前者是 NULL，后者是有值但逻辑错误；
--   两种问题的处理方式不同，不能合并成一个“异常数”。
--
-- 为什么预估日期用 DATE()：
--   预估日期带时间，但业务上按自然日判断；
--   直接比较 DATETIME 会把“同日 15:00 签收”误判为晚于
--   “同日 00:00 预估”，必须转 DATE 再比。
--
-- 为什么 no_item / no_payment 不加 is_delivered：
--   这两个是订单结构缺口，不是日期异常；
--   它们在全部订单范围内统计，用于金额口径和覆盖说明。
--
-- 预期（olist_self 对照值）：
--   8 / 0 / 0 / 775 / 1
--   8：已交付但缺签收日期
--   0：没有签收早于购买
--   0：没有预估早于购买
--   775：无商品项订单（多为 unavailable / canceled）
--   1：有商品但无支付
--
-- 读法：
--   如果 delivered_missing_actual 对不上，先查 is_delivered 是否
--   只包含 status = 'delivered'；
--   如果 no_item_orders 对不上，先查 item_detail 是否漏行。
-- ------------------------------------------------------------
SELECT
    -- 已交付但缺客户签收日期：这些订单不能进入配送时长/延迟率分母
    SUM(CASE WHEN is_delivered = 1
              AND order_delivered_customer_date IS NULL
             THEN 1 ELSE 0 END) AS delivered_missing_actual,

    -- 已交付且签收早于购买：逻辑异常，不能当准时订单填 0
    SUM(CASE WHEN is_delivered = 1
              AND order_delivered_customer_date < order_purchase_timestamp
             THEN 1 ELSE 0 END) AS actual_before_purchase,

    -- 已交付且预估签收早于购买：预估日期异常，需单列
    -- 用 DATE() 是因为业务按自然日判断，不按具体时刻
    SUM(CASE WHEN is_delivered = 1
              AND DATE(order_estimated_delivery_date)
                  < DATE(order_purchase_timestamp)
             THEN 1 ELSE 0 END) AS estimated_before_purchase,

    -- 无商品项订单：全状态统计，不只看 delivered
    -- 这些订单的 gmv 为 NULL，金额指标要单列
    SUM(CASE WHEN item_count = 0 THEN 1 ELSE 0 END) AS no_item_orders,

    -- 无支付订单：全状态统计
    -- 这些订单的 payment_total 为 NULL，不能当 0 参与客单价
    SUM(CASE WHEN payment_total IS NULL THEN 1 ELSE 0 END)
        AS no_payment_orders
FROM order_analysis;

-- 发货期限落在 2020 年的异常记录
--
-- 目的：
--   记录源数据异常，不让它进入履约主指标。
--
-- 预期：
--   4 条；如果数量变化，先查源文件是否被改动。
--
-- 说明：
--   shipping_limit_date 只有分钟精度，且这 4 条明显离群；
--   履约延迟用签收/预估日期，不用该字段。
SELECT COUNT(*) AS shipping_limit_2020
FROM item_detail
WHERE shipping_limit_date >= '2020-01-01';

-- ------------------------------------------------------------
-- 4. 时间范围与边界月
-- 目的：确认分析窗口径和边界月覆盖
-- 窗口：>= '2017-01-01' 且 < '2018-09-01'，左闭右开
-- 预期：最早 2016-09-04，最晚 2018-10-17
--       窗内 99,092，窗外 349
-- ------------------------------------------------------------
SELECT MIN(order_purchase_timestamp) AS min_purchase,
       MAX(order_purchase_timestamp) AS max_purchase
FROM order_analysis;

SELECT
    SUM(CASE WHEN order_purchase_timestamp >= '2017-01-01'
              AND order_purchase_timestamp < '2018-09-01'
             THEN 1 ELSE 0 END) AS in_window,
    SUM(CASE WHEN order_purchase_timestamp < '2017-01-01'
              OR order_purchase_timestamp >= '2018-09-01'
             THEN 1 ELSE 0 END) AS out_window
FROM order_analysis;

-- 边界月覆盖：2016-12、2017-01、2018-08、2018-09、2018-10
-- 预期：1 / 800 / 6,512 / 16 / 4
SELECT purchase_month, COUNT(*) AS orders
FROM order_analysis
WHERE purchase_month IN
      ('2016-12', '2017-01', '2018-08', '2018-09', '2018-10')
GROUP BY purchase_month
ORDER BY purchase_month;