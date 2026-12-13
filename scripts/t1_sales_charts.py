"""T1 销售结构：订单购买结构与支付方式两张图。

数据来源
    `outputs/tables/t1_basket_structure_2026-12-13.tsv`、`t1_payment_methods_2026-12-13.tsv`（Navicat 1-1 导出）。

生成的图（outputs/charts/）
    t1_basket_structure.png  每单商品项数分组的订单数占比与商品成交额占比；对应报告 2.3
    t1_payment_methods.png   各支付方式的支付金额占比；对应报告 2.4

注意点
    - 支付方式只映射四种（credit_card / boleto / voucher / debit_card），未在字典中的类型会原样显示英文。
    - 支付图按占比降序，横轴固定 0–100%，同图内可直接比长短。
    - 购买结构两根柱子的分母不同（全期订单数 / 全期 GMV），只能分别看，不能互相加总。
    - 复用 t1_time_charts 的配色与标题样式，需在 scripts/ 目录下运行以解析同级导入。
"""

import matplotlib.pyplot as plt
from matplotlib.ticker import PercentFormatter
import numpy as np
import pandas as pd

from t1_time_charts import GRID, INK, MUTED, style_axis, title_and_note
from t7_charts import BLUE, ORANGE, TABLES, save, setup_plot


RESULT_DATE = "2026-12-13"
PERIOD = "2017 年 1 月至 2018 年 8 月"
PAYMENT_LABELS = {
    "credit_card": "信用卡",
    "boleto": "银行缴费单（Boleto）",
    "voucher": "代金券",
    "debit_card": "借记卡",
}


def plot_basket_structure(baskets):
    positions = np.arange(len(baskets))
    width = 0.32
    fig, ax = plt.subplots(figsize=(10.8, 5.3))
    fig.subplots_adjust(left=0.102, right=0.965, top=0.76, bottom=0.21)
    title_and_note(fig, "订单购买结构", PERIOD)

    orders = ax.bar(positions - width / 2, baskets["order_share_pct"], width,
                    color=BLUE, label="订单数占比")
    gmv = ax.bar(positions + width / 2, baskets["gmv_share_pct"], width,
                 color=ORANGE, label="商品成交额占比")
    for bars in (orders, gmv):
        ax.bar_label(bars, fmt="%.2f%%", padding=4, color=INK, fontsize=10)

    style_axis(ax, "")
    ax.set_ylim(0, 100)
    ax.set_yticks(range(0, 101, 20))
    ax.yaxis.set_major_formatter(PercentFormatter(xmax=100, decimals=0))
    ax.set_xticks(positions, baskets["basket_group"])
    ax.set_xlabel("每单商品项数", color=MUTED, labelpad=10)
    fig.legend(loc="upper left", bbox_to_anchor=(0.06, 0.87), ncol=2, frameon=False)
    save(fig, "t1_basket_structure.png")


def plot_payment_methods(payments):
    ordered = payments.sort_values("payment_share_pct", ascending=False, kind="stable")
    labels = ordered["payment_type"].replace(PAYMENT_LABELS)
    fig, ax = plt.subplots(figsize=(10.8, 4.8))
    fig.subplots_adjust(left=0.16, right=0.965, top=0.80, bottom=0.22)
    title_and_note(fig, "支付方式", PERIOD)

    bars = ax.barh(labels, ordered["payment_share_pct"], height=0.58, color=BLUE)
    ax.bar_label(bars, fmt="%.2f%%", padding=6, color=INK, fontsize=11)
    style_axis(ax, "")
    ax.grid(False, axis="y")
    ax.grid(axis="x", color=GRID, linewidth=0.8)
    ax.tick_params(axis="y", labelsize=11)
    ax.set_xlim(0, 100)
    ax.set_xticks(range(0, 101, 20))
    ax.xaxis.set_major_formatter(PercentFormatter(xmax=100, decimals=0))
    ax.invert_yaxis()
    ax.set_xlabel("支付金额占比", color=MUTED, labelpad=10)
    save(fig, "t1_payment_methods.png")


def main():
    setup_plot()
    baskets = pd.read_csv(TABLES / f"t1_basket_structure_{RESULT_DATE}.tsv", sep="\t")
    payments = pd.read_csv(TABLES / f"t1_payment_methods_{RESULT_DATE}.tsv", sep="\t")
    plot_basket_structure(baskets)
    plot_payment_methods(payments)


if __name__ == "__main__":
    main()
