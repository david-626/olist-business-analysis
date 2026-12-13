"""T3 客户结构：城市分布、购买频次分层、90 天复购三张图。

数据来源
    `outputs/tables/t3_city_top10_2026-12-12.tsv`、`t3_customer_segments_2026-12-12.tsv`、
    `t3_repurchase_90d_2026-12-12.tsv`（Navicat 客户分析导出，只读）。

生成的图（outputs/charts/）
    t3_city_distribution.png  城市 Top 10 的已交付订单量与商品成交额；对应报告 4.1
    t3_customer_segments.png  购买次数分层的客户占比与 GMV 占比；对应报告 4.3
    t3_repurchase_monthly.png 按首购月份的 90 天复购率；对应报告 4.3

注意点
    - `plot_state_buyers()` 已停止调用：州维度改由 t7_charts 出图（订单量 + GMV），此函数仅留作历史。
    - 城市按“州 + 城市”组合命名并做 title case；左右两侧共用同一订单量排序，避免两张图顺序错位。
    - 复购率分母只含“首购 + 90 天早于 2018-09-01”的用户；2018-06 样本不完整、7–8 月留空，
      灰色带是观察期不足的提示区间，空白不能读成 0 复购。
    - 客户分层每人只归一组，客户占比与 GMV 占比各自合计 100%，人数不可跨组相加。
    - 依赖 scripts/ 为工作目录（从 t7_charts 导入公共配色与保存函数）。
"""

from t7_charts import BLUE, GREEN, ORANGE, TABLES, save, setup_plot

import matplotlib.pyplot as plt
from matplotlib.ticker import FuncFormatter, PercentFormatter
import pandas as pd


DATE = "2026-12-12"
INK = "#20344A"
MUTED = "#526477"
GRID = "#E4EBF1"


def read_result(name):
    return pd.read_csv(TABLES / f"t3_{name}_{DATE}.tsv", sep="\t")


def title_and_note(fig, title, note):
    fig.text(0.055, 0.945, title, color=INK, fontsize=20, weight="bold", va="top")
    fig.text(0.055, 0.035, note, color=MUTED, fontsize=9)


def style_axis(ax, title, direction):
    ax.set_title(title, loc="left", fontsize=12, weight="bold", color=INK, pad=12)
    ax.set_axisbelow(True)
    ax.grid(axis=direction, color=GRID, linewidth=0.8)
    ax.tick_params(axis="both", length=0, labelsize=10, colors=MUTED, pad=5)
    for spine in ax.spines.values():
        spine.set_visible(False)


def horizontal_bars(ax, values, color, label, fmt):
    bars = ax.barh(range(len(values)), values, height=0.66, color=color)
    ax.set_xlim(0, max(values) * 1.19)
    ax.set_xlabel(label, color=MUTED, labelpad=9)
    ax.xaxis.set_major_formatter(FuncFormatter(lambda value, _: f"{value:,.0f}"))
    ax.bar_label(bars, labels=[fmt(value) for value in values], padding=5,
                 fontsize=9, color=INK)


def plot_state_buyers(states):
    top = states.nlargest(10, "buyers")
    fig, ax = plt.subplots(figsize=(10.8, 5.5))
    fig.subplots_adjust(left=0.135, right=0.95, top=0.75, bottom=0.17)
    title_and_note(
        fig, "客户州分布 · 购买用户 Top 10",
        "2017 年 1 月至 2018 年 8 月 · 同一用户跨州购买时可在各州分别计入，州级用户数不能直接相加",
    )
    horizontal_bars(ax, top["buyers"], BLUE, "去重购买用户数（人）", lambda n: f"{n:,.0f}")
    ax.set_yticks(range(len(top)), top["state"])
    ax.invert_yaxis()
    style_axis(ax, "各州覆盖的购买用户", "x")
    save(fig, "t3_state_buyers.png")


def plot_city(cities):
    fig, (orders, gmv) = plt.subplots(1, 2, figsize=(13.2, 5.6), sharey=True)
    fig.subplots_adjust(left=0.235, right=0.97, top=0.75, bottom=0.17, wspace=0.33)
    title_and_note(
        fig, "客户城市分布 · 订单量 Top 10",
        "2017 年 1 月至 2018 年 8 月 · 按州和城市分组，两侧采用相同的订单量排序",
    )
    labels = cities["customer_state"] + " · " + cities["customer_city"].str.title()
    horizontal_bars(orders, cities["delivered_orders"], BLUE, "已交付订单量（笔）",
                    lambda n: f"{n:,.0f}")
    horizontal_bars(gmv, cities["gmv_brl"] / 10_000, ORANGE, "商品成交额（万 BRL）",
                    lambda v: f"{v:,.1f}")
    orders.set_yticks(range(len(cities)), labels)
    orders.invert_yaxis()
    style_axis(orders, "已交付订单量", "x")
    style_axis(gmv, "对应城市的商品成交额", "x")
    save(fig, "t3_city_distribution.png")


def plot_segments(segments):
    fig, groups = plt.subplots(figsize=(9.5, 5.5))
    fig.subplots_adjust(left=0.10, right=0.97, top=0.73, bottom=0.20)
    title_and_note(
        fig, "客户购买频次分层",
        "2017 年 1 月至 2018 年 8 月 · 全期已交付订单 · 每位购买用户只归入一组",
    )
    x = range(len(segments))
    width = 0.34
    customers = groups.bar([i - width / 2 for i in x], segments["buyer_share_pct"],
                           width, color=BLUE, label="客户占比")
    gmv = groups.bar([i + width / 2 for i in x], segments["gmv_share_pct"],
                     width, color=ORANGE, label="GMV 占比")
    for bars in (customers, gmv):
        groups.bar_label(bars, labels=[f"{bar.get_height():.2f}%" for bar in bars],
                         padding=4, fontsize=9, color=INK)
    groups.set_xticks(x, segments["purchase_group"])
    groups.set_ylim(0, 111)
    groups.set_xlabel("全期已交付购买次数", color=MUTED)
    groups.yaxis.set_major_formatter(PercentFormatter(100, decimals=0))
    groups.legend(loc="upper right", bbox_to_anchor=(1, 1.13), frameon=False,
                  ncol=2, fontsize=9)
    style_axis(groups, "客户分层", "y")
    save(fig, "t3_customer_segments.png")


def plot_repurchase(cohorts):
    fig, repeat = plt.subplots(figsize=(10.5, 5.5))
    fig.subplots_adjust(left=0.09, right=0.97, top=0.73, bottom=0.23)
    title_and_note(
        fig, "按首购月份的 90 天复购率",
        "2017 年 1 月至 2018 年 8 月 · 首购加 90 天早于窗口截止才进入分母；2018 年 6 月仅部分样本，7–8 月留空",
    )
    observed = cohorts["eligible_buyers"] > 0
    partial = cohorts["insufficient_followup_buyers"] > 0
    overall = 100 * cohorts["repeat_buyers_90d"].sum() / cohorts["eligible_buyers"].sum()
    x = list(range(len(cohorts)))
    if partial.any():
        repeat.axvspan(cohorts.index[partial][0] - 0.5, x[-1] + 0.5, color="#F0F3F6")
    repeat.bar(cohorts.index[observed], cohorts.loc[observed, "repeat_rate_90d_pct"],
               width=0.70, color=GREEN, zorder=3)
    repeat.axhline(overall, linestyle="--", color=INK, linewidth=1.2,
                   label=f"整体复购率 {overall:.2f}%", zorder=4)
    ticks = x[::3]
    repeat.set_xticks(ticks, cohorts["first_purchase_month"].iloc[ticks], rotation=25, ha="right")
    repeat.set_xlim(-0.5, x[-1] + 0.5)
    repeat.set_ylim(0, cohorts["repeat_rate_90d_pct"].max() * 1.17)
    repeat.set_xlabel("首购月份", color=MUTED)
    repeat.yaxis.set_major_formatter(PercentFormatter(100, decimals=1))
    repeat.legend(loc="upper right", frameon=False, fontsize=9)
    style_axis(repeat, "按首购月份的 90 天复购率", "y")
    save(fig, "t3_repurchase_monthly.png")


def main():
    setup_plot()
    plot_city(read_result("city_top10"))
    plot_segments(read_result("customer_segments"))
    plot_repurchase(read_result("repurchase_90d"))


if __name__ == "__main__":
    main()
