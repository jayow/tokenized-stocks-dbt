"""Export marts to static JSON for the site. Reads marts only; no logic beyond shaping rows.

Writes to $SITE_DIR/data/:
  tokens.json            one row per token with its last 30 day venue split
  series/{coin_id}.json  daily venue split for one token
  meta.json              when this export ran and the latest day covered
Files are written to a temp folder and swapped in, so the site never sees a half written export.
"""
import json
import os
import shutil
from datetime import date, datetime, timezone
from pathlib import Path

import duckdb

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = os.environ.get("WAREHOUSE_PATH") or str(ROOT / "data" / "warehouse.duckdb")
SITE_DIR = Path(os.environ.get("SITE_DIR") or ROOT / "data" / "site")


def rows(con, sql):
    cur = con.execute(sql)
    cols = [d[0] for d in cur.description]
    return [{k: (v.isoformat() if isinstance(v, (date, datetime)) else v) for k, v in zip(cols, r)} for r in cur.fetchall()]


def main():
    con = duckdb.connect(DB_PATH, read_only=True)
    tmp = SITE_DIR / "data.tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    (tmp / "series").mkdir(parents=True)

    latest = con.execute("select max(day) from marts.fct_token_venue_share_daily").fetchone()[0]
    tokens = rows(con, """
        with last30 as (
            select
                coingecko_id,
                sum(solana_dex_volume_usd) as solana_dex_volume_usd,
                sum(other_dex_volume_usd) as other_dex_volume_usd,
                sum(cex_and_other_volume_usd) as cex_and_other_volume_usd,
                sum(total_volume_usd) as total_volume_usd
            from marts.fct_token_venue_share_daily
            where day > (select max(day) from marts.fct_token_venue_share_daily) - 30
            group by coingecko_id
        )
        select
            d.*,
            l.solana_dex_volume_usd as solana_dex_volume_30d_usd,
            l.other_dex_volume_usd as other_dex_volume_30d_usd,
            l.cex_and_other_volume_usd as cex_and_other_volume_30d_usd,
            l.total_volume_usd as total_volume_30d_usd,
            l.solana_dex_volume_usd / nullif(l.total_volume_usd, 0) as solana_share_30d
        from marts.dim_token as d
        left join last30 as l using (coingecko_id)
        order by l.total_volume_usd desc nulls last
    """)
    (tmp / "tokens.json").write_text(json.dumps(tokens))

    series = rows(con, """
        select coingecko_id, day, solana_dex_volume_usd, other_dex_volume_usd, cex_and_other_volume_usd, total_volume_usd
        from marts.fct_token_venue_share_daily
        order by coingecko_id, day
    """)
    by_coin = {}
    for r in series:
        by_coin.setdefault(r.pop("coingecko_id"), []).append(r)
    for coin, rs in by_coin.items():
        (tmp / "series" / f"{coin}.json").write_text(json.dumps(rs))

    (tmp / "meta.json").write_text(json.dumps({
        "exported_at": datetime.now(timezone.utc).isoformat(),
        "latest_day": latest.isoformat() if latest else None,
        "tokens": len(tokens),
    }))
    con.close()

    final = SITE_DIR / "data"
    old = SITE_DIR / "data.old"
    shutil.rmtree(old, ignore_errors=True)
    if final.exists():
        final.rename(old)
    tmp.rename(final)
    shutil.rmtree(old, ignore_errors=True)
    print(f"export: {len(tokens)} tokens, latest day {latest}")


if __name__ == "__main__":
    main()
