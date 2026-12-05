"""Load layer: writes untouched API responses into DuckDB schema `raw`.

Every raw table has the same shape: request_key, params, fetched_at, payload.
Loads are idempotent: rows with the same request_key are replaced.
"""
import json
import os
from datetime import datetime, timezone
from pathlib import Path

import duckdb

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = os.environ.get("WAREHOUSE_PATH") or str(ROOT / "data" / "warehouse.duckdb")


TABLES = ["coins_list", "coins_markets", "onchain_networks", "token_pools", "pool_ohlcv_day", "coin_market_chart",
          "coin_tickers", "onchain_token_info", "exchanges", "rwas_list", "rwa_tokens", "token_holders_chart",
          "pool_ohlcv_hour", "token_top_holders", "pool_trades"]


def connect():
    """Open the warehouse and make sure every raw table exists, so dbt sources resolve on a fresh database."""
    Path(DB_PATH).parent.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect(DB_PATH)
    con.execute("create schema if not exists raw")
    for t in TABLES:
        con.execute(
            f"""create table if not exists raw.{t} (
                request_key varchar, params json, fetched_at timestamp, payload json)"""
        )
    return con


def save(con, table, request_key, params, payload):
    assert table in TABLES, table
    con.execute(f"delete from raw.{table} where request_key = ?", [request_key])
    con.execute(
        f"insert into raw.{table} values (?, ?, ?, ?)",
        [request_key, json.dumps(params), datetime.now(timezone.utc).replace(tzinfo=None), json.dumps(payload)],
    )


def query(con, sql, params=None):
    """Rows from a dbt model as dicts, or [] if the model does not exist yet."""
    try:
        cur = con.execute(sql, params or [])
    except duckdb.CatalogException:
        return []
    cols = [d[0] for d in cur.description]
    return [dict(zip(cols, r)) for r in cur.fetchall()]
