"""T7：导出 T1–T4 结果表，并生成月度拆解、州结构与品类贡献图。

数据来源
    读取 `sql/02_overview/00_chart_exports.sql`（T1–T4 图表导出查询；业务口径以 01–04 为准），
    用 mysql.exe --login-path 只读执行，按 BLOCKS 标记切块导出 TSV。

生成的结果表（outputs/tables/，日期后缀 2026-12-10）
    t1_monthly_trend / t2_decomposition / t3_state_structure / t3_state_full_period /
    t3_state_period_detail / t4_category_contribution

生成的图（outputs/charts/）
    t1_monthly_trend.png    双面板月度订单量与 GMV；报告已改用 t1_monthly_sales_combined.png，此图仅留档
    t2_decomposition.png    月度 GMV 变化的订单量贡献与客单价贡献；对应报告 3.2
    t3_state_full.png       全期州 Top 10（订单量 + GMV）；对应报告 4.1
    t3_state_change_v2.png  两期州订单数与 GMV 变化（2018 vs 2017 的 1–8 月）；对应报告 4.2
    t4_category.png         GMV 增量 Top 10 与主要负向品类；报告已改用 t4_category_same_period.png，此图仅留档

注意点
    - 本文件同时是公共绘图模块：其他 t*_charts.py 从这里导入 BLUE/ORANGE/TABLES/save/setup_plot，
      因此需在 scripts/ 目录下运行，保证同级导入可解析。
    - MySQL 客户端优先使用环境变量 MYSQL_BIN，未设置时使用 PATH 中的 mysql。
    - 登录配置优先读 MYSQL_LOGIN_PATH，默认 olist。
    - 只画 T1–T4，不导出其他结果表。
    - 计算仍在 SQL，pandas 只读取结果表，不做二次聚合。
    - 结果表与图带固定日期后缀，重跑不会覆盖其他日期的导出；报告引用的是其中固定版本。
"""

import os
import shutil
import subprocess
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
# 图表导出查询；业务口径查询见 sql/02_overview/01–04
QUERY = ROOT / "sql/02_overview/00_chart_exports.sql"
MYSQL = os.environ.get("MYSQL_BIN") or "mysql"
LOGIN_PATH = os.environ.get("MYSQL_LOGIN_PATH", "olist")
TABLES = ROOT / "outputs/tables"
CHARTS = ROOT / "outputs/charts"
DATE = "2026-12-10"

BLUE = "#2E86AB"
ORANGE = "#F18F01"
RED = "#C73E1D"
GREEN = "#2A9D8F"
GRAY = "#6C757D"

BLOCKS = {
    "t1_monthly_trend": ("-- T1：月度趋势拆解", "-- T2：月度对称拆解"),
    "t2_decomposition": ("-- T2：月度对称拆解", "-- T3：客户州结构"),
    "t3_state_structure": ("-- T3：客户州结构", "-- T3 附加：全期州占比"),
    "t3_state_full_period": ("-- T3 附加：全期州占比", "-- T3 附加：州两期明细"),
    "t3_state_period_detail": ("-- T3 附加：州两期明细", "-- T4：品类贡献"),
    "t4_category_contribution": ("-- T4：品类贡献", "-- END T1-T4"),
}


def extract_block(text: str, start: str, end: str | None) -> str:
    i = text.index(start)
    j = text.index(end, i + len(start)) if end else len(text)
    return text[i:j]


def run_sql(sql: str) -> str:
    cmd = [
        str(MYSQL),
        f"--login-path={LOGIN_PATH}",
        "--protocol=TCP",
        "--host=127.0.0.1",
        "--port=3306",
        "--default-character-set=utf8mb4",
        "--batch",
        "--database=olist_self",
    ]
    result = subprocess.run(
        cmd,
        input=sql.encode("utf-8"),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.decode("utf-8", errors="replace"))
    return result.stdout.decode("utf-8")


def setup_plot() -> None:
    plt.rcParams["font.sans-serif"] = ["Microsoft YaHei", "SimHei", "Arial Unicode MS"]
    plt.rcParams["axes.unicode_minus"] = False
    plt.rcParams["figure.facecolor"] = "white"
    plt.rcParams["axes.facecolor"] = "white"
    plt.rcParams["axes.edgecolor"] = "#D9D9D9"
    plt.rcParams["axes.linewidth"] = 0.8


def save(fig: plt.Figure, name: str) -> None:
    path = CHARTS / name
    fig.savefig(path, dpi=300, bbox_inches="tight")
    plt.close(fig)
    print(f"saved {path}")


def chart_monthly(t1: pd.DataFrame) -> None:
    months = t1["purchase_month"].tolist()
    x = list(range(len(t1)))

    fig, (ax1, ax2) = plt.subplots(
        2, 1, figsize=(11, 7.5), sharex=True, gridspec_kw={"height_ratios": [1, 1.2]}
    )
    ax1.plot(x, t1["valid_orders"], marker="o", markersize=3, label="有效订单", color=BLUE)
    ax1.plot(x, t1["delivered_orders"], marker="o", markersize=3, label="已交付订单", color=ORANGE)
    ax1.set_ylabel("订单数")
    ax1.legend(frameon=False, loc="upper left")
    ax1.grid(axis="y", alpha=0.25)

    ax2.bar(x, t1["gmv"], color=BLUE, alpha=0.75, label="已交付 GMV")
    ax2.set_ylabel("BRL")
    ax2.set_xlabel("购买月份")
    ax2.grid(axis="y", alpha=0.25)

    peak = int(t1["gmv"].idxmax())
    ax2.annotate(
        f"2017-11\n{t1.loc[peak, 'gmv']:,.0f}",
        xy=(peak, t1.loc[peak, "gmv"]),
        xytext=(-14, 12),
        textcoords="offset points",
        ha="right",
        fontsize=9,
    )
    ax2.annotate(
        "边界月",
        xy=(len(t1) - 1, t1.iloc[-1]["gmv"]),
        xytext=(-6, 12),
        textcoords="offset points",
        ha="right",
        fontsize=9,
    )

    ticks = x[::2]
    if x[-1] not in ticks:
        # Keep the final boundary month, but drop a too-close neighbour.
        ticks = [t for t in ticks if x[-1] - t >= 2] + [x[-1]]
    ax1.set_xticks(ticks)
    ax1.set_xticklabels([months[i] for i in ticks], rotation=45, ha="right", fontsize=8)
    fig.suptitle("月度趋势：订单量与商品成交额（2017-01～2018-08）", fontsize=13)
    fig.tight_layout()
    save(fig, "t1_monthly_trend.png")


def chart_decomposition(t2: pd.DataFrame) -> None:
    x = list(range(len(t2)))
    width = 0.38

    fig, ax = plt.subplots(figsize=(11, 5.5))
    ax.bar([i - width / 2 for i in x], t2["order_effect"], width, label="订单量贡献", color=BLUE)
    ax.bar([i + width / 2 for i in x], t2["aov_effect"], width, label="客单价贡献", color=ORANGE)
    ax.plot(x, t2["gmv_delta"], color="black", marker="o", markersize=3, linewidth=1.2, label="GMV 变化")
    ax.axhline(0, color=GRAY, linewidth=0.8)
    ax.set_xticks(x)
    ax.set_xticklabels(t2["purchase_month"], rotation=45, ha="right")
    ax.set_ylabel("BRL")
    ax.legend(frameon=False, ncol=3, loc="upper left")
    ax.grid(axis="y", alpha=0.25)
    ax.set_title("月度 GMV 变化拆解：订单量贡献 vs 客单价贡献（2017-02～2018-08）", fontsize=12)
    fig.text(
        0.01,
        0.01,
        "两项贡献之和等于 GMV 变化；2017-11 增量最大，2017-12 回落。",
        fontsize=8,
        color=GRAY,
    )
    fig.tight_layout()
    save(fig, "t2_decomposition.png")


def _state_bars(ax, data: pd.DataFrame, col: str, title: str, fmt) -> None:
    y = list(range(len(data)))
    ax.barh(y, data[col], color=BLUE)
    ax.set_yticks(y)
    ax.set_yticklabels(data["state"])
    ax.invert_yaxis()
    ax.set_xlabel("订单数（笔）" if col == "orders" else "BRL")
    ax.set_title(title, fontsize=11)
    offset = data[col].max() * 0.01
    for i, value in enumerate(data[col]):
        ax.text(value + offset, i, fmt(value), va="center", fontsize=8)


def chart_state_full(t3f: pd.DataFrame) -> None:
    by_orders = t3f.sort_values("orders", ascending=False).head(10).copy()
    by_gmv = t3f.sort_values("gmv", ascending=False).head(10).copy()
    fig, axes = plt.subplots(1, 2, figsize=(13, 5.5))
    _state_bars(axes[0], by_orders, "orders", "订单量 Top 10", lambda v: f"{v:,.0f}")
    _state_bars(axes[1], by_gmv, "gmv", "商品成交额 Top 10", lambda v: f"{v / 1e6:.2f}M")
    fig.suptitle("客户州 Top 10：订单量与商品成交额（2017-01～2018-08）", fontsize=13)
    fig.tight_layout()
    save(fig, "t3_state_full.png")


def chart_state_change(t3f: pd.DataFrame, t3d: pd.DataFrame) -> None:
    top_states = t3f.sort_values("gmv", ascending=False).head(10)["state"].tolist()
    d = t3d.set_index("state").loc[top_states].reset_index()
    y = list(range(len(d)))

    fig, axes = plt.subplots(1, 2, figsize=(14, 6))
    panels = [
        (axes[0], "orders_delta", "两期订单数变化（单）", "int"),
        (axes[1], "gmv_delta", "两期 GMV 变化（BRL）", "brl"),
    ]
    for ax, col, title, kind in panels:
        values = d[col]
        colors = [BLUE if value >= 0 else RED for value in values]
        ax.barh(y, values, color=colors)
        ax.set_yticks(y)
        ax.set_yticklabels(d["state"])
        ax.invert_yaxis()
        ax.axvline(0, color=GRAY, linewidth=0.8)
        ax.set_title(title, fontsize=11)
        ax.grid(axis="x", alpha=0.2)
        span = max(abs(values.min()), abs(values.max()), 1)
        for i, value in enumerate(values):
            text = f"{value:+,.0f}" if kind == "int" else f"{value / 1e6:+.2f}M"
            ax.text(
                value + (span * 0.03 if value >= 0 else -span * 0.03),
                i,
                text,
                va="center",
                ha="left" if value >= 0 else "right",
                fontsize=8,
            )

    fig.suptitle(
        "州结构变化：两期订单与 GMV（2018 Jan–Aug vs 2017 Jan–Aug；按全期 GMV Top 10）",
        fontsize=12,
    )
    fig.text(0.01, 0.01, "州顺序按全期 GMV Top 10；数据来自 state_period_detail。", fontsize=8, color=GRAY)
    fig.tight_layout()
    save(fig, "t3_state_change_v2.png")


def chart_category(t4: pd.DataFrame) -> None:
    t4 = t4.copy()
    t4["label"] = t4["category_en"].fillna(t4["category_pt"])
    top = t4.sort_values("gmv_delta", ascending=False).head(10)
    bottom = t4.sort_values("gmv_delta").head(5)
    plot = pd.concat([top, bottom]).drop_duplicates(subset=["category_pt"]).sort_values("gmv_delta")

    y = list(range(len(plot)))
    colors = [BLUE if value >= 0 else RED for value in plot["gmv_delta"]]
    fig, ax = plt.subplots(figsize=(12, 7))
    ax.barh(y, plot["gmv_delta"], color=colors)
    ax.set_yticks(y)
    ax.set_yticklabels(plot["label"])
    ax.axvline(0, color=GRAY, linewidth=0.8)
    ax.set_xlabel("GMV 增量（BRL）")
    ax.set_title("品类贡献：GMV 增量 Top 10 与主要负向品类（2018 Jan–Aug vs 2017 Jan–Aug）", fontsize=12)

    for i, (value, pct) in enumerate(zip(plot["gmv_delta"], plot["share_of_delta_pct"])):
        ax.text(
            value + (5000 if value >= 0 else -5000),
            i,
            f"{pct:+.2f}%",
            va="center",
            ha="left" if value >= 0 else "right",
            fontsize=8,
        )

    top5 = top.head(5)["share_of_delta_pct"].sum()
    top10 = top["share_of_delta_pct"].sum()
    uncategorized = t4.loc[t4["category_flag"] == "uncategorized", "share_of_delta_pct"].sum()
    fig.text(
        0.01,
        0.01,
        f"Top 5 贡献 {top5:.1f}%，Top 10 贡献 {top10:.1f}%；未分类 {uncategorized:.2f}%。",
        fontsize=8,
        color=GRAY,
    )
    fig.tight_layout()
    save(fig, "t4_category.png")


def main() -> None:
    if not Path(MYSQL).exists() and shutil.which(MYSQL) is None:
        raise FileNotFoundError("找不到 mysql；请设置 MYSQL_BIN 或把 MySQL bin 加入 PATH")
    if not QUERY.exists():
        raise FileNotFoundError(f"找不到图表导出 SQL：{QUERY}")
    TABLES.mkdir(parents=True, exist_ok=True)
    CHARTS.mkdir(parents=True, exist_ok=True)
    setup_plot()

    text = QUERY.read_text(encoding="utf-8")
    frames = {}
    for name, (start, end) in BLOCKS.items():
        sql = extract_block(text, start, end)
        output = run_sql(sql)
        path = TABLES / f"{name}_{DATE}.tsv"
        path.write_text(output, encoding="utf-8")
        frames[name] = pd.read_csv(path, sep="\t", na_values=["NULL"])
        print(f"{name}: {len(frames[name])} rows -> {path}")

    chart_monthly(frames["t1_monthly_trend"])
    chart_decomposition(frames["t2_decomposition"])
    chart_state_full(frames["t3_state_full_period"])
    chart_state_change(frames["t3_state_full_period"], frames["t3_state_period_detail"])
    chart_category(frames["t4_category_contribution"])


if __name__ == "__main__":
    main()
