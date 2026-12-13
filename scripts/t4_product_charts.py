"""T4 商品结构：热门品类、同期品类增量、成交价格带、畅销商品四张图。

数据来源
    `outputs/tables/t4_category_contribution_2026-12-12.tsv`、`t4_popular_categories_2026-12-12.tsv`、
    `t4_price_bands_positive_2026-12-12.tsv`、`t4_top_products_2026-12-12.tsv`（Navicat 商品分析导出，只读）。

生成的图（outputs/charts/）
    t4_category_full.png        全期热门品类 Top 10（订单量柱 + GMV 折线双轴）；对应报告 5.1
    t4_category_same_period.png 同期（2018 vs 2017 的 1–8 月）GMV 增量 Top 10；对应报告 5.3
    t4_price_bands.png          五档价格带的商品项数占比与 GMV 占比；对应报告 5.2
    t4_top_products.png         畅销商品 Top 10（按商品项数）；对应报告 5.2，完整 Top 50 见报告附录

注意点
    - 品类名优先用英文翻译，缺翻译时回落到葡语原名并去掉下划线、转 title case，不隐藏缺失。
    - 价格带只用正价格商品项（`price_bands_positive`），缺价和负价已在 T4 查询中排除。
    - 全期热门品类图右侧 GMV 是独立坐标轴（twiny），只用于看形状，折点位置不能与左侧柱子的数值直接比较。
    - 同期增量图只画正向 Top 10；负向品类金额很小，不能据此理解为“没有下滑品类”。
    - 商品 ID 截断为前 8 位只为图面可读，核对时以结果表的完整 product_id 为准。
    - 依赖 scripts/ 为工作目录（从 t7_charts 导入公共配色与保存函数）。
"""

from t7_charts import BLUE, ORANGE, TABLES, save, setup_plot

import matplotlib.pyplot as plt
from matplotlib.ticker import FuncFormatter, PercentFormatter
import pandas as pd


DATE = "2026-12-12"
INK = "#20344A"
MUTED = "#526477"
GRID = "#E4EBF1"
GMV_LINE = "#B45309"
LIMIT = 10


def read_result(name: str) -> pd.DataFrame:
    return pd.read_csv(TABLES / f"t4_{name}_{DATE}.tsv", sep="\t")


def category_names(values: pd.Series, translations: dict) -> pd.Series:
    return values.map(translations).fillna(values).str.replace("_", " ").str.title()


def style_axis(ax, title: str, direction: str, title_pad=14):
    ax.set_title(title, loc="left", fontsize=13, weight="bold", color=INK, pad=title_pad)
    ax.tick_params(axis="both", length=0, labelsize=10, colors=MUTED, pad=6)
    ax.set_axisbelow(True)
    ax.grid(axis=direction, color=GRID, linewidth=0.8)
    for spine in ax.spines.values():
        spine.set_visible(False)


def horizontal_panel(ax, labels, values, title, unit, color, fmt, *, title_pad=14):
    positions = range(len(values))
    bars = ax.barh(positions, values, height=0.64, color=color, zorder=3)
    ax.set_yticks(positions, labels)
    ax.invert_yaxis()
    ax.set_xlim(0, max(values) * 1.19)
    ax.bar_label(bars, labels=[fmt(value) for value in values], padding=5,
                 fontsize=9, color=INK)
    ax.set_xlabel(unit, color=MUTED, labelpad=10)
    style_axis(ax, title, "x", title_pad=title_pad)


def figure_single(title: str, subtitle: str, footer: str, *, left=0.20, top=0.76,
                  bottom=0.20, figsize=(9.8, 5.8)):
    fig, ax = plt.subplots(figsize=figsize)
    fig.subplots_adjust(left=left, right=0.97, top=top, bottom=bottom)
    fig.text(0.065, 0.94, title, fontsize=20, color=INK, weight="bold", va="top")
    if subtitle:
        fig.text(0.065, 0.865, subtitle, fontsize=10.5, color=MUTED, va="top")
    fig.text(0.065, 0.045, footer, fontsize=9, color=MUTED)
    return fig, ax


def plot_categories_full(popular, translations):
    top_popular = popular.sort_values("rank_no").head(LIMIT)
    fig, ax_popular = figure_single(
        "全期热门品类",
        "2017 年 1 月至 2018 年 8 月",
        "按去重订单数排名 Top 10；同一订单可包含多个品类。",
        left=0.22, top=0.70, bottom=0.20,
    )
    horizontal_panel(
        ax_popular, category_names(top_popular["category_pt"], translations),
        top_popular["order_count"], "全期热门品类 Top 10",
        "去重订单数（笔）", BLUE, lambda value: f"{value:,.0f}",
    )
    ax_popular.xaxis.set_major_formatter(FuncFormatter(lambda x, _: f"{x:,.0f}"))
    ax_gmv = ax_popular.twiny()
    gmv_values = top_popular["gmv_brl"] / 10_000
    ax_gmv.plot(gmv_values, range(len(top_popular)), color=GMV_LINE, linewidth=2.3)
    ax_gmv.set_xlim(0, gmv_values.max() * 1.13 * 2 / 1.5)
    ax_gmv.set_xticks([0, 40, 80, 120])
    ax_gmv.set_xlabel("品类 GMV（万 BRL）", color=GMV_LINE, labelpad=6)
    ax_gmv.tick_params(axis="x", colors=GMV_LINE, length=0, pad=5, labelsize=10)
    for spine in ax_gmv.spines.values():
        spine.set_visible(False)
    save(fig, "t4_category_full.png")


def plot_categories_same_period(growth, translations):
    top_growth = growth.nlargest(LIMIT, "gmv_delta")
    fig, ax = figure_single(
        "同期品类增长贡献",
        "2018 年 1–8 月对比 2017 年 1–8 月",
        "展示 GMV 增量最高的 10 个品类；负向品类金额很小，未进入 Top 10。",
        left=0.22, top=0.76, bottom=0.20,
    )
    horizontal_panel(
        ax, category_names(top_growth["category_pt"], translations),
        top_growth["gmv_delta"] / 10_000, "同期品类 GMV 增量 Top 10",
        "GMV 增量（万 BRL）", ORANGE, lambda value: f"+{value:.1f}",
    )
    save(fig, "t4_category_same_period.png")


def plot_prices(bands):
    fig, ax_bands = figure_single(
        "成交价格带",
        "2017 年 1 月至 2018 年 8 月",
        "份额以正价格商品项为基础；商品成交额仅含商品价格。",
        left=0.10, top=0.76, bottom=0.20,
    )
    positions = range(len(bands))
    width = 0.38
    item_bars = ax_bands.bar([x - width / 2 for x in positions], bands["item_share_pct"],
                           width, color=BLUE, label="商品项数占比", zorder=3)
    gmv_bars = ax_bands.bar([x + width / 2 for x in positions], bands["gmv_share_pct"],
                          width, color=ORANGE, label="GMV 占比", zorder=3)
    for bars in (item_bars, gmv_bars):
        ax_bands.bar_label(bars, labels=[f"{bar.get_height():.1f}%" for bar in bars],
                           padding=4, fontsize=9, color=INK)
    ax_bands.set_xticks(positions, bands["price_band_brl"].replace("[500, +inf)", "500 及以上"))
    ax_bands.set_ylim(0, 43)
    ax_bands.set_yticks(range(0, 41, 10))
    ax_bands.yaxis.set_major_formatter(PercentFormatter(100, decimals=0))
    ax_bands.set_xlabel("商品项成交价（BRL）", color=MUTED, labelpad=10)
    style_axis(ax_bands, "各价格带的商品项数与 GMV 占比", "y")
    ax_bands.legend(loc="upper right", frameon=False, fontsize=9, ncol=2)
    save(fig, "t4_price_bands.png")


def plot_products(products, translations):
    fig, ax_products = figure_single(
        "畅销商品 Top 10",
        "2017 年 1 月至 2018 年 8 月",
        "按商品项数排名；商品 ID 缩写至前 8 位；完整 Top 50 见附录。",
        left=0.30, top=0.76, bottom=0.20, figsize=(10.5, 6.2),
    )
    top_products = products.sort_values("rank_no").head(LIMIT)
    product_labels = (top_products["product_id"].str.slice(0, 8) + "  ·  "
                      + category_names(top_products["category_pt"], translations))
    horizontal_panel(
        ax_products, product_labels, top_products["item_count"],
        "按商品项数排名", "商品项数（项）", BLUE,
        lambda value: f"{value:,.0f}",
    )
    save(fig, "t4_top_products.png")


def main():
    setup_plot()
    growth = read_result("category_contribution")
    translations = growth.set_index("category_pt")["category_en"].dropna().to_dict()
    plot_categories_full(read_result("popular_categories"), translations)
    plot_categories_same_period(growth, translations)
    plot_prices(read_result("price_bands_positive"))
    plot_products(read_result("top_products"), translations)


if __name__ == "__main__":
    main()
