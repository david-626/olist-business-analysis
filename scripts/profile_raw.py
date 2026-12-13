# -*- coding: utf-8 -*-
"""Olist 经营分析原始 CSV 核验。

本脚本不生成图表，产出 `outputs/raw_profile.txt`（同时打印到终端），共六部分：
文件行数与列名、候选键、购买日期、金额、表间关联覆盖率、订单状态与月份分布。


注意点
    - 只读取 `data/raw` 的 7 张经营必需表，不修改原始文件，用于与 MySQL 导入结果做双侧核对。
    - 统一按字符串读入，保留 order_id 等编号的前导零。
    - 只做原始层画像，不替代 `sql/01_quality/03_acceptance_checks.sql` 中的 SQL 检查。
"""
from pathlib import Path

import pandas as pd

PROJECT_DIR = Path(__file__).resolve().parents[1]
RAW_DIR = PROJECT_DIR / "data" / "raw"
OUT_DIR = PROJECT_DIR / "outputs"
OUT_DIR.mkdir(exist_ok=True)
OUT_FILE = OUT_DIR / "raw_profile.txt"

FILES = {
    "orders": "olist_orders_dataset.csv",
    "order_items": "olist_order_items_dataset.csv",
    "customers": "olist_customers_dataset.csv",
    "payments": "olist_order_payments_dataset.csv",
    "products": "olist_products_dataset.csv",
    "sellers": "olist_sellers_dataset.csv",
    "translation": "product_category_name_translation.csv",
}

_lines: list[str] = []


def log(message: str = "") -> None:
    print(message)
    _lines.append(message)


def read_csv(name: str) -> pd.DataFrame:
    """统一按字符串读取，保留 order_id、邮编等编号的前导零。"""
    return pd.read_csv(
        RAW_DIR / FILES[name],
        dtype=str,
        encoding="utf-8-sig",
    )


def check_key(df: pd.DataFrame, name: str, cols: list[str]) -> None:
    """检查候选键的空值与重复；空值行和重复行分开报告。"""
    null_rows = int(df[cols].isna().any(axis=1).sum())
    dup_rows = int(df.duplicated(cols, keep=False).sum())
    distinct = int(df[cols].drop_duplicates().shape[0])
    log(
        f"{name} 候选键 {cols}: 行数={len(df)}, 空值行={null_rows}, "
        f"重复行(含首次)={dup_rows}, 去重后={distinct}"
    )


def check_dates(df: pd.DataFrame, name: str, cols: list[str]) -> None:
    for col in cols:
        parsed = pd.to_datetime(df[col], errors="coerce")
        valid = parsed.notna()
        if valid.any():
            log(
                f"{name}.{col}: 有效={int(valid.sum())}, 空值/不可解析={int((~valid).sum())}, "
                f"范围={parsed.min()} ~ {parsed.max()}"
            )
        else:
            log(f"{name}.{col}: 全部为空或不可解析")


def check_numeric(df: pd.DataFrame, name: str, cols: list[str]) -> None:
    for col in cols:
        parsed = pd.to_numeric(df[col], errors="coerce")
        log(
            f"{name}.{col}: 空值/不可解析={int(parsed.isna().sum())}, "
            f"<=0={int((parsed <= 0).sum())}, <0={int((parsed < 0).sum())}, "
            f"min={parsed.min()}, max={parsed.max()}"
        )


def check_fk(
    child: pd.DataFrame,
    child_col: str,
    parent: pd.DataFrame,
    parent_col: str,
    label: str,
) -> None:
    child_keys = child[child_col].dropna().drop_duplicates()
    parent_keys = set(parent[parent_col].dropna())
    missing = child_keys[~child_keys.isin(parent_keys)]
    log(
        f"关联覆盖 {label}: 子表去重键={len(child_keys)}, "
        f"未匹配={len(missing)}, 未匹配占比={len(missing) / len(child_keys):.4%}"
        if len(child_keys)
        else f"关联覆盖 {label}: 子表无有效键"
    )


def main() -> None:
    log("Olist 经营分析原始 CSV 核验")
    log("项目目录: .")
    log(f"数据目录: {RAW_DIR.relative_to(PROJECT_DIR).as_posix()}")
    log()

    tables = {name: read_csv(name) for name in FILES}

    log("一、文件行数与列名")
    for name, df in tables.items():
        log(f"{name}: {len(df)} 行, {len(df.columns)} 列")
        log(f"  列名: {list(df.columns)}")
    log()

    log("二、候选键")
    check_key(tables["orders"], "orders", ["order_id"])
    check_key(tables["order_items"], "order_items", ["order_id", "order_item_id"])
    check_key(tables["customers"], "customers", ["customer_id"])
    check_key(tables["payments"], "payments", ["order_id", "payment_sequential"])
    check_key(tables["products"], "products", ["product_id"])
    check_key(tables["sellers"], "sellers", ["seller_id"])
    check_key(tables["translation"], "translation", ["product_category_name"])
    log()

    log("三、购买日期")
    check_dates(
        tables["orders"],
        "orders",
        ["order_purchase_timestamp"],
    )
    log()

    log("四、金额字段")
    check_numeric(tables["order_items"], "order_items", ["price", "freight_value"])
    check_numeric(tables["payments"], "payments", ["payment_value"])
    log()

    log("五、表间关联覆盖率")
    check_fk(tables["orders"], "customer_id", tables["customers"], "customer_id", "orders -> customers")
    check_fk(tables["order_items"], "order_id", tables["orders"], "order_id", "order_items -> orders")
    check_fk(tables["order_items"], "product_id", tables["products"], "product_id", "order_items -> products")
    check_fk(tables["order_items"], "seller_id", tables["sellers"], "seller_id", "order_items -> sellers")
    check_fk(tables["payments"], "order_id", tables["orders"], "order_id", "payments -> orders")
    check_fk(
        tables["products"],
        "product_category_name",
        tables["translation"],
        "product_category_name",
        "products -> translation",
    )
    log()

    log("六、订单状态与月份分布")
    orders = tables["orders"]
    log("order_status 分布:")
    log(orders["order_status"].value_counts().to_string())
    purchase = pd.to_datetime(orders["order_purchase_timestamp"], errors="coerce")
    monthly = purchase.dt.to_period("M").value_counts().sort_index()
    log("按购买月份订单数:")
    log(monthly.to_string())
    log()

    OUT_FILE.write_text("\n".join(_lines), encoding="utf-8")
    print(f"\n已写入: {OUT_FILE.relative_to(PROJECT_DIR).as_posix()}")


if __name__ == "__main__":
    main()
