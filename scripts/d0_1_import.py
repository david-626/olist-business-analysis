"""D0-1：把 8 个原始 CSV 导入固定库 olist_self，并做行数、类型与保真抽样校验。

本脚本不生成图表，产出的是导入与校验证据，写入 `outputs/tables/`：
    d0_1_import_2026-12-05.log            执行日志（每步时间戳与失败原因）
    d0_1_source_manifest_2026-12-05.json  源文件行数、字节数、SHA256、日期精度画像
    d0_1_row_counts_2026-12-05.csv        pandas / CSV 解析 / MySQL 三方行数对照
    d0_1_field_types_2026-12-05.csv       information_schema 字段类型快照
    d0_1_previews_2026-12-05.tsv          每表 5 行预览
    d0_1_fidelity_checks_2026-12-05.json  换行、前导零邮编、空串转 NULL 抽验
    d0_1_summary_2026-12-05.json          本次执行摘要与范围声明

注意点
    - 只写 olist_self：默认模式下任一目标表非空就整体拒绝导入，防重复导入。
    - `--rebuild` 会执行 `sql/01_quality/00_setup.sql`（含 DROP DATABASE），仅在明确重建时使用；
      `--verify-only` 核对原始文件清单，复用已有行数与字段类型回执，只读抽查 MySQL 保真样例。
      日志与复核结果仍写入 `outputs/tables/`。
    - 复用本机 mysql.exe 的 login path，脚本不读取也不打印密码。
    - MySQL 客户端优先使用环境变量 MYSQL_BIN，未设置时使用 PATH 中的 mysql。
    - 商品项 `shipping_limit_date` 源文件只精确到分钟，导入时补 `:00`，Manifest 已标注“原始秒值不可恢复”。
    - 字符串按 UTF-8 十六进制写入，保证引号、CR/LF、反斜杠与中文原样落库。
"""

import argparse
import csv
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import tempfile
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path

import pandas as pd


ROOT = Path(__file__).resolve().parents[1]
DB = "olist_self"
DATE = "2026-12-05"
MYSQL = os.environ.get("MYSQL_BIN") or "mysql"
SETUP = ROOT / "sql/01_quality/00_setup.sql"
OUT = ROOT / "outputs/tables"
FILES = {
    "orders": "olist_orders_dataset.csv",
    "order_items": "olist_order_items_dataset.csv",
    "customers": "olist_customers_dataset.csv",
    "reviews": "olist_order_reviews_dataset.csv",
    "payments": "olist_order_payments_dataset.csv",
    "products": "olist_products_dataset.csv",
    "sellers": "olist_sellers_dataset.csv",
    "product_category_translation": "product_category_name_translation.csv",
}
STRICT = (
    "SET SESSION sql_mode='STRICT_ALL_TABLES,NO_ZERO_DATE,NO_ZERO_IN_DATE,"
    "ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';\n"
)


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def literal(value, dtype):
    if value == "":
        return "NULL"
    if dtype == "DATETIME":
        # Source shipping_limit_date uses year/month/day and minute precision.
        # Missing seconds become :00, explicitly recorded in the manifest.
        fmt = "%Y/%m/%d %H:%M" if "/" in value else "%Y-%m-%d %H:%M:%S"
        value = datetime.strptime(value, fmt).strftime("%Y-%m-%d %H:%M:%S")
    if dtype == "INT" or dtype == "TINYINT":
        return str(int(Decimal(value)))
    if dtype.startswith("DECIMAL"):
        return str(Decimal(value))
    # Hex encoding preserves quotes, CR/LF, backslashes and UTF-8 exactly.
    return "CONVERT(X'" + value.encode("utf-8").hex() + "' USING utf8mb4) COLLATE utf8mb4_unicode_ci"


def write_csv(path, rows, columns):
    with path.open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        writer.writerows(rows)


class Runner:
    def __init__(self, login_path, log):
        self.command = [
            str(MYSQL), f"--login-path={login_path}", "--protocol=TCP",
            "--host=127.0.0.1", "--port=3306", "--connect-timeout=5",
            "--default-character-set=utf8mb4", "--batch", "--raw",
            "--skip-column-names", "--binary-mode", "--show-warnings",
        ]
        self.log_file = log

    def note(self, message):
        stamp = datetime.now(timezone(timedelta(hours=8))).isoformat(timespec="seconds")
        line = f"{stamp} {message}"
        print(line, flush=True)
        self.log_file.write(line + "\n")
        self.log_file.flush()

    def sql(self, text=None, stream=None, database=True):
        command = self.command + ([f"--database={DB}"] if database else [])
        kwargs = {"stdout": subprocess.PIPE, "stderr": subprocess.PIPE}
        if stream is None:
            kwargs["input"] = (STRICT + text).encode("utf-8")
        else:
            kwargs["stdin"] = stream
        result = subprocess.run(command, **kwargs)
        stdout = result.stdout.decode("utf-8", errors="strict")
        stderr = result.stderr.decode("utf-8", errors="replace")
        if result.returncode or stderr or re.search(r"(?mi)^Warning\b", stdout):
            self.note(f"MYSQL ERROR/WARNING: {stderr or stdout}")
            raise RuntimeError(f"mysql exited {result.returncode}; see import log")
        return stdout


def preflight(setup):
    # Only the reviewed fixed database and the eight declared tables are allowed.
    require(re.findall(r"DROP DATABASE(?: IF EXISTS)? `([^`]+)`", setup) == [DB], "Unsafe DROP target")
    require(re.findall(r"CREATE DATABASE `([^`]+)`", setup) == [DB], "Unsafe CREATE target")
    blocks = re.findall(r"CREATE TABLE `([^`]+)`\.`(\w+)` \((.*?)\) ENGINE=", setup, re.S)
    require(len(blocks) == 8 and all(db == DB for db, _, _ in blocks), "Unsafe table target")
    schemas = {
        table: re.findall(r"^\s*`(\w+)`\s+(.+?)\s+NULL,?$", body, re.M)
        for _, table, body in blocks
    }
    require(set(schemas) == set(FILES), "Unexpected table set")
    frames, manifest = {}, []
    for table, filename in FILES.items():
        path = ROOT / "data/raw" / filename
        frame = pd.read_csv(path, encoding="utf-8-sig", dtype="string", keep_default_na=False)
        require(list(frame.columns) == [name for name, _ in schemas[table]], f"{table}: header mismatch")
        date_profiles = {}
        for name, dtype in schemas[table]:
            values = frame.loc[frame[name].ne(""), name]
            if dtype.startswith("VARCHAR"):
                limit = int(re.search(r"\d+", dtype).group())
                require(values.str.len().le(limit).all(), f"{table}.{name}: text too long")
            elif dtype == "TEXT":
                require(values.map(lambda v: len(v.encode('utf-8'))).le(65535).all(), f"{table}.{name}: TEXT overflow")
            elif dtype == "DATETIME":
                canonical = values.str.fullmatch(r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}")
                minute = values.str.fullmatch(r"\d{4}/\d{1,2}/\d{1,2} \d{1,2}:\d{2}")
                require((canonical | minute).all(), f"{table}.{name}: unsupported date format")
                pd.to_datetime(values.loc[canonical], format="%Y-%m-%d %H:%M:%S", errors="raise")
                pd.to_datetime(values.loc[minute], format="%Y/%m/%d %H:%M", errors="raise")
                date_profiles[name] = {"second_precision_records": int(canonical.sum()), "minute_precision_records": int(minute.sum()), "minute_conversion": "YYYY/M/D H:MM -> YYYY-MM-DD HH:MM:00; source seconds unavailable"}
            else:
                for value in values:
                    number = Decimal(value)
                    require(number.is_finite(), f"{table}.{name}: nonfinite number")
                    if dtype.startswith("DECIMAL"):
                        require(number == number.quantize(Decimal("0.01")) and abs(number) < 10**12, f"{table}.{name}: decimal overflow")
                    else:
                        limit = 128 if dtype == "TINYINT" else 2**31
                        require(number == number.to_integral_value() and -limit <= number < limit, f"{table}.{name}: invalid integer")
        frames[table] = frame
        manifest.append({
            "table": table, "file": filename, "pandas_records": len(frame),
            "bytes": path.stat().st_size, "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "date_formats": date_profiles,
        })
    return schemas, frames, manifest


def import_table(runner, table, schema):
    # The generated SQL is temporary; source CSVs are never changed.
    with tempfile.TemporaryFile(mode="w+b") as sqlfile:
        sqlfile.write((STRICT + "START TRANSACTION;\n").encode())
        columns = ",".join(f"`{name}`" for name, _ in schema)
        prefix = f"INSERT INTO `{DB}`.`{table}` ({columns}) VALUES\n"
        pending, count = [], 0
        with (ROOT / "data/raw" / FILES[table]).open(encoding="utf-8-sig", newline="") as raw:
            reader = csv.reader(raw, strict=True)
            require(next(reader) == [name for name, _ in schema], f"{table}: header changed")
            for row in reader:
                require(len(row) == len(schema), f"{table}: malformed CSV record {count + 1}")
                pending.append("(" + ",".join(literal(value, dtype) for value, (_, dtype) in zip(row, schema)) + ")")
                count += 1
                if len(pending) == 500:
                    sqlfile.write((prefix + ",\n".join(pending) + ";\n").encode("utf-8"))
                    pending.clear()
            if pending:
                sqlfile.write((prefix + ",\n".join(pending) + ";\n").encode("utf-8"))
        sqlfile.write(b"COMMIT;\n")
        sqlfile.seek(0)
        runner.sql(stream=sqlfile)
    runner.note(f"IMPORTED {table}: {count} records; zero rejected rows/warnings")
    return count


def fidelity_checks(runner, frames):
    checks = []
    reviews = frames["reviews"]
    selected = reviews.loc[reviews["review_comment_message"].str.contains(r"[\r\n]", regex=True)].head(5)
    require(len(selected) > 0, "No multiline review sample found")
    for _, row in selected.iterrows():
        expected = row["review_comment_message"].encode("utf-8").hex().upper()
        where = " AND ".join(f"`{name}`={literal(row[name], 'VARCHAR')}" for name in ("review_id", "order_id"))
        result = runner.sql(f"SELECT HEX(`review_comment_message`) FROM `{DB}`.`reviews` WHERE {where};")
        actual = result.strip().splitlines()
        passed = bool(actual) and all(value == expected for value in actual)
        checks.append({"check": "review_newlines", "order_id": row["order_id"], "review_id": row["review_id"], "utf8_sha256": hashlib.sha256(row['review_comment_message'].encode()).hexdigest(), "preview": row["review_comment_message"][:160], "pass": passed})
    for table, idcol, zipcol in (
        ("customers", "customer_id", "customer_zip_code_prefix"),
        ("sellers", "seller_id", "seller_zip_code_prefix"),
    ):
        selected = frames[table].loc[frames[table][zipcol].str.startswith("0")].head(3)
        require(len(selected) > 0, f"{table}: no leading-zero sample")
        for _, row in selected.iterrows():
            value = runner.sql(f"SELECT `{zipcol}` FROM `{DB}`.`{table}` WHERE `{idcol}`={literal(row[idcol], 'VARCHAR')};").strip()
            checks.append({"check": "leading_zero_postcode", "table": table, "id": row[idcol], "source": row[zipcol], "mysql": value, "pass": value == row[zipcol]})
    for table, idcol, col in (
        ("orders", "order_id", "order_approved_at"),
        ("reviews", "review_id", "review_comment_message"),
        ("products", "product_id", "product_category_name"),
    ):
        selected = frames[table].loc[frames[table][col].eq("")].head(1)
        require(len(selected) == 1, f"{table}: no empty sample")
        row = selected.iloc[0]
        where = f"`{idcol}`={literal(row[idcol], 'VARCHAR')}"
        if table == "reviews":
            where += f" AND `order_id`={literal(row['order_id'], 'VARCHAR')}"
        value = runner.sql(f"SELECT `{col}` IS NULL FROM `{DB}`.`{table}` WHERE {where};").strip().splitlines()
        checks.append({"check": "empty_to_null", "table": table, "column": col, "id": row[idcol], "source": "", "mysql_is_null": value, "pass": bool(value) and all(item == "1" for item in value)})
    require(all(item["pass"] for item in checks), "Fidelity check failed")
    return checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--login-path", default=os.environ.get("MYSQL_LOGIN_PATH", "olist"))
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--rebuild", action="store_true", help="Delete and recreate ONLY olist_self")
    mode.add_argument(
        "--verify-only",
        action="store_true",
        help="复用已有行数和字段类型回执，只读核验 MySQL 保真样例，写入本地复核结果",
    )
    args = parser.parse_args()
    if not Path(MYSQL).exists() and shutil.which(MYSQL) is None:
        raise FileNotFoundError("找不到 mysql；请设置 MYSQL_BIN 或把 MySQL bin 加入 PATH")
    OUT.mkdir(parents=True, exist_ok=True)
    with (OUT / f"d0_1_import_{DATE}.log").open("a", encoding="utf-8") as log:
        runner = Runner(args.login_path, log)
        try:
            setup = SETUP.read_text(encoding="utf-8")
            schemas, frames, manifest = preflight(setup)
            manifest_path = OUT / f"d0_1_source_manifest_{DATE}.json"
            if args.verify_only:
                require(json.loads(manifest_path.read_text(encoding="utf-8")) == manifest, "Source differs from the saved import manifest")
            else:
                manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
            runner.note("PREFLIGHT PASS: eight source files, headers, field ranges, dates and encoding")
            runner.note("SERVER " + runner.sql("SELECT VERSION(), CURRENT_USER();", database=False).strip())
            if args.rebuild:
                runner.note("REBUILD START: fixed target olist_self; setup_sha256=" + hashlib.sha256(setup.encode()).hexdigest())
                runner.sql(setup, database=False)
                runner.note("REBUILD DONE: eight empty raw tables; charset utf8mb4")
            if args.verify_only:
                runner.note("RESUME: read-only fidelity verification; reuse saved successful counts/types; no reset or import")
                with (OUT / f"d0_1_row_counts_{DATE}.csv").open(encoding="utf-8-sig", newline="") as handle:
                    counts = list(csv.DictReader(handle))
                for row in counts:
                    for name in ("pandas_records", "csv_imported", "mysql_records"):
                        row[name] = int(row[name])
                    require(row["pass"] == "True", "Saved row count check did not pass")
                    row["pass"] = True
                require({row['table'] for row in counts} == set(FILES), "Incomplete count receipt")
                with (OUT / f"d0_1_field_types_{DATE}.csv").open(encoding="utf-8-sig", newline="") as handle:
                    type_rows = list(csv.DictReader(handle))
                mysql_counts = {row['table']: row['mysql_records'] for row in counts}
            else:
                # Refuse the whole import before inserting if ANY destination is nonempty.
                for table in FILES:
                    nonempty = runner.sql(f"SELECT EXISTS(SELECT 1 FROM `{DB}`.`{table}` LIMIT 1);").strip()
                    require(nonempty == "0", f"Refusing import: {table} is nonempty")
                csv_counts = {table: import_table(runner, table, schemas[table]) for table in FILES}
                # Small previews precede the one final set of COUNT(*) checks.
                previews = "\n".join(f"-- {table}\n" + runner.sql(f"SELECT * FROM `{DB}`.`{table}` LIMIT 5;") for table in FILES)
                (OUT / f"d0_1_previews_{DATE}.tsv").write_text(previews, encoding="utf-8")
                count_sql = "\nUNION ALL\n".join(f"SELECT '{table}', COUNT(*) FROM `{DB}`.`{table}`" for table in FILES) + ";"
                mysql_counts = {table: int(value) for table, value in (line.split("\t") for line in runner.sql(count_sql).splitlines())}
                counts = [{"table": table, "pandas_records": len(frames[table]), "csv_imported": csv_counts[table], "mysql_records": mysql_counts[table], "pass": len(frames[table]) == csv_counts[table] == mysql_counts[table]} for table in FILES]
                write_csv(OUT / f"d0_1_row_counts_{DATE}.csv", counts, list(counts[0]))
                require(all(row["pass"] for row in counts), "Row count mismatch")
                type_sql = f"SELECT TABLE_NAME,COLUMN_NAME,COLUMN_TYPE,IS_NULLABLE,CHARACTER_SET_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='{DB}' ORDER BY TABLE_NAME,ORDINAL_POSITION;"
                type_rows = [dict(zip(("table", "column", "type", "nullable", "charset"), line.split("\t"))) for line in runner.sql(type_sql).splitlines()]
                write_csv(OUT / f"d0_1_field_types_{DATE}.csv", type_rows, list(type_rows[0]))
            actual_types = {(row["table"], row["column"]): row["type"].lower() for row in type_rows}
            for table, columns in schemas.items():
                for name, dtype in columns:
                    require(actual_types.get((table, name)) == dtype.lower(), f"Type mismatch: {table}.{name}")
            checks = fidelity_checks(runner, frames)
            (OUT / f"d0_1_fidelity_checks_{DATE}.json").write_text(json.dumps(checks, ensure_ascii=False, indent=2), encoding="utf-8")
            for item in manifest:
                path = ROOT / "data/raw" / item["file"]
                require(hashlib.sha256(path.read_bytes()).hexdigest() == item["sha256"], "Source changed during import")
            summary = {"date": DATE, "executor": "Codex, explicitly authorized by user", "database": DB, "rebuild_in_this_process": args.rebuild, "resumed_verification": args.verify_only, "tables": counts, "field_types_checked": len(type_rows), "fidelity_samples": len(checks), "all_pass": True, "rejected_rows": 0, "import_mysql_warnings": 0, "scope": "D0-1 only; D0-2 through D0-5 not executed; CP1 not yet passed"}
            (OUT / f"d0_1_summary_{DATE}.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8")
            runner.note(f"D0-1 PASS: 8 tables; {sum(mysql_counts.values())} records; {len(type_rows)} field types; {len(checks)} fidelity samples")
            print(json.dumps(counts, ensure_ascii=False, indent=2))
        except Exception as exc:
            runner.note(f"FAILED: {type(exc).__name__}: {exc}")
            raise


if __name__ == "__main__":
    main()
