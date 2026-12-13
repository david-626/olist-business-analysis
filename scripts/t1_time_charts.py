"""T1 时间维度：月度、季度、小时三张销售图。

数据来源
    `outputs/tables/t1_monthly_time_2026-12-12.tsv`、`t1_quarterly_sales_2026-12-12.tsv`、
    `t1_hourly_sales_2026-12-12.tsv`（Navicat 1-1 导出，只读，不重复计算）。

生成的图（outputs/charts/）
    t1_monthly_sales_combined.png  商品成交额柱 + 已交付订单量线（双轴）；对应报告 2.2.1
    t1_quarterly_sales.png         季度订单量 / GMV / 客单价三联图，2018 Q3 加斜纹表示仅含 7–8 月；对应报告 2.2.2
    t1_hourly_sales.png            0–23 时订单占比与 GMV 占比；对应报告 2.2.3

注意点
    - `plot_monthly()` 的三面板版 t1_monthly_sales.png 保留但未在 main 中调用，报告使用双轴合并版。
    - 月份刻度隔一个取一个，但强制保留最后一个月，避免 2018-08 边界月被省略。
    - 季度图用 `months_observed < 3` 判不完整季度，只加斜纹和星号提示，不剔除数据。
    - 小时图两侧共用 y 轴上限；两份占比的分母分别是全期订单与全期 GMV，不能跨面板相加。
    - 本文件同时向 t1_sales_charts 提供 INK/MUTED/GRID/style_axis/title_and_note 样式。
"""

from t7_charts import BLUE, GREEN, ORANGE, TABLES, save, setup_plot

import matplotlib.pyplot as plt
from matplotlib.ticker import PercentFormatter
import pandas as pd


DATE = "2026-12-12"
INK = "#20344A"
MUTED = "#526477"
GRID = "#E4EBF1"


def read_result(name):
    return pd.read_csv(TABLES / f"t1_{name}_{DATE}.tsv", sep="\t")


def style_axis(ax, title):
    ax.set_title(title, loc="left", fontsize=12, color=INK, weight="bold", pad=9)
    ax.set_axisbelow(True)
    ax.grid(axis="y", color=GRID, linewidth=0.8)
    ax.tick_params(axis="both", labelsize=9, colors=MUTED, length=0, pad=5)
    for spine in ax.spines.values():
        spine.set_visible(False)


def title_and_note(fig, title, note):
    fig.text(0.065, 0.96, title, color=INK, fontsize=20, weight="bold", va="top")
    fig.text(0.065, 0.025, note, color=MUTED, fontsize=9)


def plot_monthly(monthly):
    x = range(len(monthly))
    fig, (orders, money, aov) = plt.subplots(3, 1, figsize=(12.8, 7.6), sharex=True)
    fig.subplots_adjust(left=0.106, right=0.965, top=0.85, bottom=0.16, hspace=0.60)
    title_and_note(fig, "月度销售趋势", "2017 年 1 月至 2018 年 8 月 · 按购买月份统计")

    orders.plot(x, monthly["delivered_orders"] / 1_000, color=BLUE, linewidth=2)
    orders.set_ylabel("千笔", color=MUTED)
    style_axis(orders, "已交付订单量")

    gmv = monthly["gmv"] / 10_000
    money.bar(x, gmv, width=0.67, color=ORANGE, zorder=3)
    money.set_ylabel("万 BRL", color=MUTED)
    money.set_ylim(0, gmv.max() * 1.24)
    peak = int(gmv.idxmax())
    money.annotate(f"{gmv.iloc[peak]:.1f}", (peak, gmv.iloc[peak]),
                   xytext=(0, 5), textcoords="offset points", ha="center", color=INK)
    style_axis(money, "商品成交额")

    aov.plot(x, monthly["aov"], color=GREEN, linewidth=2.2)
    aov.set_ylabel("BRL", color=MUTED)
    ticks = [i for i in x if i % 2 == 0 and i < len(monthly) - 2] + [len(monthly) - 1]
    aov.set_xticks(ticks, monthly["purchase_month"].iloc[ticks], rotation=28, ha="right")
    style_axis(aov, "客单价")
    save(fig, "t1_monthly_sales.png")


def plot_monthly_combined(monthly):
    """在同一绘图区展示月度商品成交额和已交付订单量。"""
    x = range(len(monthly))
    fig, money = plt.subplots(figsize=(13.2, 5.9))
    fig.subplots_adjust(left=0.085, right=0.905, top=0.77, bottom=0.19)
    title_and_note(
        fig, "月度销售趋势",
        "2017 年 1 月至 2018 年 8 月",
    )
    orders = money.twinx()

    gmv = monthly["gmv"] / 10_000
    money_bars = money.bar(x, gmv, width=0.68, color=ORANGE, alpha=0.42,
                           label="商品成交额")
    delivered_line, = orders.plot(x, monthly["delivered_orders"] / 1_000, color=BLUE,
                                 linewidth=2.4, label="已交付订单量")
    fig.legend(handles=[money_bars, delivered_line],
               loc="upper left", bbox_to_anchor=(0.069, 0.881), ncol=2, frameon=False)

    money.set_ylim(0, gmv.max() * 1.17)
    orders.set_ylim(0, monthly["delivered_orders"].max() / 1_000 * 1.19)
    for ax, unit, color, side in (
        (money, "商品成交额（万 BRL）", ORANGE, "left"),
        (orders, "已交付订单量（千笔）", BLUE, "right"),
    ):
        for spine in ax.spines.values():
            spine.set_visible(False)
        ax.spines[side].set_visible(True)
        ax.spines[side].set_color(color)
        ax.tick_params(axis="y", colors=color, length=0, labelsize=10, pad=5)
        ax.set_ylabel(unit, color=color)
    money.grid(axis="y", color=GRID, linewidth=0.8)
    money.set_axisbelow(True)
    ticks = [i for i in x if i % 2 == 0 and i < len(monthly) - 2] + [len(monthly) - 1]
    money.set_xticks(ticks, monthly["purchase_month"].iloc[ticks], rotation=28, ha="right")
    money.tick_params(axis="x", labelsize=9, colors=MUTED, length=0, pad=6)
    save(fig, "t1_monthly_sales_combined.png")


def plot_quarterly(quarterly):
    x = range(len(quarterly))
    periods = quarterly["purchase_quarter"].str.replace("-", "\n", regex=False)
    is_partial = quarterly["months_observed"] < 3
    ticks = [p + ("*" if partial else "") for p, partial in zip(periods, is_partial)]

    fig, (orders, money, aov) = plt.subplots(1, 3, figsize=(15.2, 5.3))
    fig.subplots_adjust(left=0.065, right=0.975, top=0.77, bottom=0.23, wspace=0.32)
    yoy = quarterly.set_index("purchase_quarter")["gmv_yoy_pct"]
    title_and_note(
        fig, "季度销售与同期对照",
        f"* 2018 年 Q3 仅含 7–8 月。GMV 同比：Q1 {yoy['2018-Q1']:+.2f}%，"
        f"Q2 {yoy['2018-Q2']:+.2f}%，7–8 月 {yoy['2018-Q3']:+.2f}%。",
    )
    delivered = orders.bar(x, quarterly["delivered_orders"] / 1_000,
                           width=0.64, color=BLUE)
    orders.set_ylabel("千笔", color=MUTED)
    style_axis(orders, "已交付订单量")

    by_gmv = money.bar(x, quarterly["delivered_gmv_brl"] / 10_000, width=0.64,
                       color=ORANGE)
    money.set_ylabel("万 BRL", color=MUTED)
    style_axis(money, "商品成交额")

    by_aov = aov.bar(x, quarterly["aov_brl"], width=0.64, color=GREEN)
    aov.set_ylim(0, quarterly["aov_brl"].max() * 1.16)
    aov.bar_label(by_aov, fmt="%.1f", padding=3, fontsize=8, color=INK)
    aov.set_ylabel("BRL", color=MUTED)
    style_axis(aov, "客单价")

    for ax in (orders, money, aov):
        ax.set_xticks(x, ticks)
    for bars in (delivered, by_gmv, by_aov):
        for bar, partial in zip(bars, is_partial):
            if partial:
                bar.set_hatch("///")
                bar.set_edgecolor("white")
    save(fig, "t1_quarterly_sales.png")


def plot_hourly(hourly):
    fig, axes = plt.subplots(1, 2, figsize=(13.4, 5.2), sharey=True)
    fig.subplots_adjust(left=0.083, right=0.97, top=0.77, bottom=0.17, wspace=0.18)
    title_and_note(
        fig, "小时销售分布",
        "2017 年 1 月至 2018 年 8 月 · 按记录的购买时间汇总，占比各以对应指标的全期合计为分母",
    )
    hours = hourly["purchase_hour"]
    shared_top = max(hourly["delivered_order_share_pct"].max(), hourly["gmv_share_pct"].max())
    panels = (
        ("delivered_order_share_pct", "已交付订单占比", BLUE),
        ("gmv_share_pct", "商品成交额占比", ORANGE),
    )
    for ax, (column, title, color) in zip(axes, panels):
        share = hourly[column]
        bars = ax.bar(hours, share, width=0.72, color=color, alpha=0.77)
        peak = int(share.idxmax())
        bars[peak].set_alpha(1)
        ax.annotate(f"{hours.iloc[peak]:02d} 时 · {share.iloc[peak]:.2f}%",
                    (hours.iloc[peak], share.iloc[peak]), xytext=(0, 7),
                    textcoords="offset points", ha="center", color=INK, fontsize=10)
        ax.set_xticks([0, 3, 6, 9, 12, 15, 18, 21, 23])
        ax.set_xlabel("购买小时", color=MUTED, labelpad=9)
        ax.set_ylim(0, shared_top * 1.23)
        ax.yaxis.set_major_formatter(PercentFormatter(xmax=100, decimals=0))
        style_axis(ax, title)
    save(fig, "t1_hourly_sales.png")


def main():
    setup_plot()
    plot_monthly_combined(read_result("monthly_time"))
    plot_quarterly(read_result("quarterly_sales"))
    plot_hourly(read_result("hourly_sales"))


if __name__ == "__main__":
    main()
