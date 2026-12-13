# Olist 电商经营分析

巴西 Olist 电商公开数据集的经营概览分析。计算以 SQL 为主，pandas 只做独立复核和读取结果表出图；报告中的数字以 SQL 结果为准。

- 分析窗口：购买时间 `[2017-01-01, 2018-09-01)`，共 20 个月
- 核心指标：商品成交额（GMV）、已交付订单数、客单价（AOV）
- 交付物：[经营概览报告](outputs/reports/report_ch1_business.md)、15 张图表、数据底座验收脚本

## 业务问题

1. **销售节奏与下单习惯。** 平台在观察期内卖了多少，销售有明显的高低时段吗？顾客一单通常买几件、常用什么方式付款？
2. **销售变化的来源。** 相同月份之间的成交额差了多少，差异主要来自订单数还是每单金额？买家人数和人均下单次数分别带来了多少订单变化？
3. **客户覆盖与再次购买。** 订单的客户地址主要分布在哪些州和城市，哪些地区的交易表现变化较明显？客户首次购买后，在固定观察期内有多少人再次下单？
4. **商品需求与销售结构。** 顾客主要买哪些品类和商品，成交集中在哪些价格区间？对比两个可比期间，哪些品类的销售变化值得进一步调查？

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
outputs/charts/     正式图表
outputs/reports/    经营概览报告与结果表附录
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

## 安装与连接

运行环境与 Python 依赖见 [requirements.txt](requirements.txt)。

```bash
python -m pip install -r requirements.txt
```

首次运行查询前，配置本机 MySQL 的登录路径。脚本默认使用 `olist`，可通过 `MYSQL_LOGIN_PATH` 指定。需要指定客户端位置时，设置 `MYSQL_BIN`。

```bash
mysql_config_editor set --login-path=olist --host=127.0.0.1 --port=3306 --user=root -p
```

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

- [经营概览报告](outputs/reports/report_ch1_business.md)（15 张图）
- [附录 B 完整结果表](outputs/reports/report_ch1_business.md#附录-b-完整结果表)，含畅销商品 Top 50，原始 TSV 位于 `outputs/tables/`。
- [图表目录](outputs/charts/)
- 数据底座证据：`outputs/tables/d0_*`（导入回执、金额核对、异常清单）
