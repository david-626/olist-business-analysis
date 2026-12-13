# Olist 电商经营分析

巴西 Olist 电商公开数据集的经营概览分析。计算以 SQL 为主，pandas 只做独立复核和读取结果表出图；报告中的数字以 SQL 结果为准。

- 分析窗口：购买时间 `[2017-01-01, 2018-09-01)`，共 20 个月
- 核心指标：商品成交额（GMV）、已交付订单数、客单价（AOV）
- 交付物：[经营概览报告](outputs/reports/report_ch1_business.md)、15 张图表、数据底座验收脚本

## 结论摘要

- **销售表现**：全期商品成交额 13,181,027.13 BRL，已交付订单 96,211 笔，客单价 137.00 BRL；2017 年 11 月为峰值月（987,765.37 BRL）。
- **增长来源**：2018 年 1–8 月商品成交额同比增加 422.47 万 BRL，其中订单量贡献 99.40%，客单价贡献 0.60%。
- **客户结构**：同期净增订单主要来自购买用户规模扩大；SP、MG、RJ 三州合计贡献 66.17% 的成交额净增量；2018 年 1–5 月首购客户 90 天复购率 1.86%，较上年同期下降 0.34 个百分点。
- **商品结构**：美妆健康、钟表礼品两个品类增量居前，前十品类合计贡献 67.58% 的净增量。

## 口径

完整口径与决策记录见 [docs/decisions.md](docs/decisions.md)，此处只列影响复现的关键约定：

| 指标 | 定义 |
|---|---|
| 商品成交额（GMV） | 已交付订单的商品项 `SUM(price)`，运费单列不并入 |
| 客单价（AOV） | 已交付商品成交额 / 已交付订单数 |
| 订单口径 | `is_delivered = 1`，按购买时间归属月份 |
| 同期比较 | 2017 年与 2018 年各自的 1–8 月 |
| 用户标识 | `customer_unique_id`（`customer_id` 是一单一客，不等于用户） |
| 品类 | 保留葡语原名与英文翻译，未分类与仅缺翻译分开统计 |

## 目录结构

```text
sql/01_quality/     第 0 章：建库建表、双粒度分析表、只读验收
sql/02_overview/    第 1 章：经营概览查询与图表导出 SQL（旧版/ 不推送）
scripts/            导入、数据画像、TSV 导出与出图脚本
notebooks/          pandas 独立复核（T6）
outputs/tables/     结果表与校验证据（TSV / CSV / JSON / LOG）
outputs/charts/     图表（旧版/ 为历史留档）
outputs/reports/    经营概览报告与结果表 HTML
docs/               数据质量核验与业务口径
data/               原始与中间数据，不纳入版本管理
```

## 数据准备

从 Kaggle 下载 [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce)，把 CSV 解压到 `data/raw/`：

| 文件 | 目标表 |
|---|---|
| `olist_orders_dataset.csv` | `orders` |
| `olist_order_items_dataset.csv` | `order_items` |
| `olist_customers_dataset.csv` | `customers` |
| `olist_order_reviews_dataset.csv` | `reviews` |
| `olist_order_payments_dataset.csv` | `payments` |
| `olist_products_dataset.csv` | `products` |
| `olist_sellers_dataset.csv` | `sellers` |
| `product_category_name_translation.csv` | `product_category_translation` |
| `olist_geolocation_dataset.csv` | 不入库（邮编重复率高，地区分析用 `customer_state`） |

`data/` 已在 `.gitignore` 中排除，克隆仓库后需自行下载。文件行数基准与质量核验结论见 [docs/data_quality.md](docs/data_quality.md)。

## 环境要求

- Python 3.9+（开发环境为 Anaconda）
- MySQL 8.0，工作库固定为 `olist_self`
- 依赖安装：

```bash
pip install -r requirements.txt
```

- MySQL 客户端路径：脚本按 `MYSQL_BIN` 环境变量 → 本机默认路径 → PATH 中的 `mysql` 顺序查找。找不到时会直接报错，不静默失败。
- 登录配置：脚本使用 `mysql.exe --login-path`，不读取也不打印密码。默认 login path 为 `olist`，可用 `MYSQL_LOGIN_PATH` 覆盖。首次使用先配置：

```bash
mysql_config_editor set --login-path=olist --host=127.0.0.1 --port=3306 --user=root -p
```

## 破坏性操作警告

> **`python scripts/d0_1_import.py --rebuild` 会执行 `sql/01_quality/00_setup.sql`，该文件第一条语句是 `DROP DATABASE IF EXISTS olist_self`。**
> 这意味着 `olist_self` 会被整库删除后重建：原始 8 张表、`item_detail`、`order_analysis` 以及库内任何自建对象都会丢失，且不可回滚。

执行前请确认：

1. 目标库确实是 `olist_self`，不是其他工作库；
2. 库内没有尚未导出的结果或临时表；
3. 必要时先备份：`mysqldump --login-path=olist olist_self > olist_self_backup.sql`。

其余两种模式的行为：

| 模式 | 行为 |
|---|---|
| 默认（不带参数） | 建库建表已完成时逐表插入；**任一张目标表非空就整体拒绝导入**，防止重复导入 |
| `--rebuild` | 先 `DROP DATABASE` 再重建 8 张空表，然后导入 |
| `--verify-only` | 只读复核：复用已保存的导入回执，校验源文件与库内行数、字段类型，不写库 |

`--rebuild` 与 `--verify-only` 互斥。另外 `sql/01_quality/01_build_item_detail.sql`、`02_build_order_analysis.sql` 内部也会 `DROP TABLE IF EXISTS` 后重建，重跑会覆盖同名分析表。

## 复现步骤

按顺序执行，前一步通过后再做下一步：

| 步骤 | 操作 | 产出 |
|---|---|---|
| 1 | MySQL 中执行 `sql/01_quality/00_setup.sql` | 建 `olist_self` 与 8 张原始表（**含 DROP DATABASE**） |
| 2 | `python scripts/d0_1_import.py` | 导入 8 表并写行数、类型、保真校验回执到 `outputs/tables/` |
| 3 | 执行 `sql/01_quality/01_build_item_detail.sql` | 商品项粒度表 `item_detail` |
| 4 | 执行 `sql/01_quality/02_build_order_analysis.sql` | 订单粒度表 `order_analysis` |
| 5 | 执行 `sql/01_quality/03_acceptance_checks.sql` | 只读验收：金额对平、支付差异拆解、异常与时间范围 |
| 6 | 在 `scripts/` 下运行 `python t7_charts.py` | 导出 T1–T4 结果表并绘制对应图表 |
| 7 | 执行 `sql/02_overview/01–04`，按固定文件名导出 TSV | 其余结果表 |
| 8 | 在 `scripts/` 下运行各 `t*_charts.py` | 补全报告所需图表 |
| 9 | 打开 `outputs/reports/report_ch1_business.md` | 经营概览报告 |

说明：

- 第 2 步要求 `olist_self` 的 8 张空表已存在；库内已有数据时脚本会拒绝导入，需先确认是否要 `--rebuild`。
- 第 3、4 步依赖第 2 步完成；第 5 步纯 `SELECT`，不修改数据。
- 第 6 步的 `t7_charts.py` 同时是公共绘图模块，其他图表脚本从它导入颜色、路径和 `save`/`setup_plot`，因此必须在 `scripts/` 目录下运行。
- 数据质量画像可选：`python scripts/profile_raw.py`，输出 `outputs/raw_profile.txt`。
- pandas 独立复核见 `notebooks/02_overview_check.ipynb`，结果写入 `outputs/tables/t6_pandas_check_2026-12-13.tsv`。

## 图表依赖固定日期 TSV

各图表脚本**不重新查库**，只读取 `outputs/tables/` 下文件名写死的结果表。文件名与日期常量必须完全对应，否则报 `FileNotFoundError`。

| 脚本 | 日期常量 | 读取的 TSV | 生成的图 |
|---|---|---|---|
| `t7_charts.py` | `DATE = "2026-12-10"` | 先由 `00_chart_exports.sql` 导出 `t1_monthly_trend`、`t2_decomposition`、`t3_state_structure`、`t3_state_full_period`、`t3_state_period_detail`、`t4_category_contribution` | `t1_monthly_trend.png`、`t2_decomposition.png`、`t3_state_full.png`、`t3_state_change_v2.png`、`t4_category.png` |
| `t1_time_charts.py` | `DATE = "2026-12-12"` | `t1_monthly_time`、`t1_quarterly_sales`、`t1_hourly_sales` | `t1_monthly_sales_combined.png`、`t1_quarterly_sales.png`、`t1_hourly_sales.png` |
| `t1_sales_charts.py` | `RESULT_DATE = "2026-12-13"` | `t1_basket_structure`、`t1_payment_methods` | `t1_basket_structure.png`、`t1_payment_methods.png` |
| `t3_customer_charts.py` | `DATE = "2026-12-12"` | `t3_city_top10`、`t3_customer_segments`、`t3_repurchase_90d` | `t3_city_distribution.png`、`t3_customer_segments.png`、`t3_repurchase_monthly.png` |
| `t4_product_charts.py` | `DATE = "2026-12-12"` | `t4_popular_categories`、`t4_category_contribution`、`t4_top_products`、`t4_price_bands_positive` | `t4_category_full.png`、`t4_category_same_period.png`、`t4_price_bands.png`、`t4_top_products.png` |

注意事项：

1. 除 `t7_charts.py` 自带的导出外，其余 TSV 需要在 MySQL 客户端执行 `sql/02_overview/01–04` 中对应查询后手动导出，文件名必须带脚本要求的日期后缀。
2. 同名结果表存在多个日期版本（如 `t4_category_contribution_2026-12-10.tsv` 与 `_2026-12-12.tsv`），脚本只读其中固定的一份，不会自动选最新。
3. 重新导出时两种做法二选一：保持 TSV 文件名不变；或同步修改脚本顶部的日期常量，否则图表会用旧数据或直接报错。
4. 报告引用的是上述固定版本，重跑导出到新日期不会自动影响已发布图表。

## SQL 文件说明

第 0 章（`sql/01_quality/`）：

| 仓库文件 | Navicat 原文件 | 作用 |
|---|---|---|
| `00_setup.sql` | `0-0建表导入` | 建 `olist_self` 与 8 张原始表（**含 DROP DATABASE**） |
| `01_build_item_detail.sql` | `01-1建表item_detail` | 商品项粒度表 |
| `02_build_order_analysis.sql` | `01-2建表order_analysis` | 订单粒度表 |
| `03_acceptance_checks.sql` | `01data` | 只读验收 |

第 1 章（`sql/02_overview/`）：

| 仓库文件 | Navicat 原文件 | 作用 |
|---|---|---|
| `00_chart_exports.sql` | — | 仅服务 `t7_charts.py` 的 T1–T4 结果表导出 |
| `01_sales_analysis.sql` | `02sales_analysis` | 总体指标、月度/季度/小时趋势、购买结构、支付方式 |
| `02_growth_decomposition.sql` | `03growth_decomposition` | 同期增长拆解与月度对称拆解 |
| `03_customer_analysis.sql` | `04customer_analysis` | 州结构、城市 Top 10、客户分层、90 天复购 |
| `04_product_analysis.sql` | `05product_analysis` | 热门品类、品类贡献、畅销商品、价格带 |

**Navicat 编号比仓库编号大 1**，对应关系以本表为准。`00_chart_exports.sql` 只用于出图复现，业务口径查询以 `01–04` 为准。

## 输出物

- 报告：[outputs/reports/report_ch1_business.md](outputs/reports/report_ch1_business.md)（15 张图，附录含结果表索引与畅销商品 Top 50）
- 结果表 HTML：[outputs/reports/report_ch1_tables.html](outputs/reports/report_ch1_tables.html)
- 图表：`outputs/charts/`，每张图对应报告一个章节；`outputs/charts/旧版/` 为不再引用的历史版本
- 数据底座证据：`outputs/tables/d0_*`（导入回执、金额核对、异常清单）

## 已知限制

- 2018 年 9 月窗口仅保留极少订单，边界月不做单独结论；同期比较只用两年各自的 1–8 月。
- 支付金额与「商品 + 运费」存在待解释差异（匹配订单 2,870.39 BRL），报告中单列，不作为分析口径。
- `order_items.shipping_limit_date` 有 4 条落在 2020 年，属异常值，经营指标未使用该字段。
- 复购只做 90 天同期对照与轻量购买次数分层，未做完整 RFM 与 cohort。
- 除 `t7_charts.py` 外，结果表 TSV 需手动导出，仓库未提供自动导出脚本。

## 不随仓库发布的内容

以下内容在 `.gitignore` 中排除，克隆后不可见：

| 路径 | 原因 |
|---|---|
| `data/` | 原始数据约 162 MB，按上述 Kaggle 链接自行下载 |
| `AGENTS.md` | 内部协作约定，引用了未发布的进度文档 |
| `docs/project_state.md` | 内部进度与交接记录 |
| `docs/handoff_*.md` | 内部接续快照 |
| `outputs/reports/report_outline_business.md` | 早期报告大纲，数字为占位符，已被正式报告取代 |
| `开始项目.ipynb` | 项目启动模板，TODO 未完成，保留作本地草稿 |
| `sql/02_overview/旧版/` | 历史归档 SQL（`001-经营分析.sql`、独立价格带旧版），不再作为当前查询来源 |
