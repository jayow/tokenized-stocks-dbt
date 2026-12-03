"""Export marts to static JSON for the site. Reads marts only; no logic beyond shaping rows.

Writes to $SITE_DIR/data/:
  tokens.json            one row per asset (a stock with all its wrappers, or a single coin): dim_asset + latest 24h split
  wrappers.json          per stock, each wrapper's 24h split (issuer, chains, Solana DEX, other DEX, CEX)
  league.json            issuers and chains ranked for all stocks together, latest 24h snapshot
  chains.json            per asset, DEX volume by network in the latest 24h snapshot
  cex.json               per asset, CEX volume and 2% depth by exchange in the latest 24h snapshot
  sectors.json           per sector: daily DEX split (history) and the latest 24h split with CEX ("now")
  series/{coin_id}.json  daily DEX split for one token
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
    snap = con.execute("select max(snapshot_date), min(snapshot_date) from marts.fct_token_venue_24h").fetchone()
    tokens = rows(con, f"""
        select d.*,
            n.solana_dex_volume_usd as sol_24h, n.other_dex_volume_usd as oth_24h, n.cex_volume_usd as cex_24h,
            n.total_volume_usd as total_24h, n.solana_share as solana_share_24h,
            n.solana_share_of_dex as solana_share_of_dex_24h, n.cex_exchanges, n.wrappers_traded, n.window_end_at
        from marts.dim_asset as d
        left join marts.fct_asset_venue_24h as n on n.asset_id = d.asset_id and n.snapshot_date = date '{snap[0]}'
        order by n.total_volume_usd desc nulls last
    """)
    (tmp / "tokens.json").write_text(json.dumps(tokens))

    wrappers = {}
    for r in rows(con, f"""
        select asset_id, coingecko_id, issuer, symbol, coin_name, networks,
            solana_dex_volume_usd as sol, other_dex_volume_usd as oth, cex_volume_usd as cex, total_volume_usd as total
        from marts.fct_stock_wrapper_24h
        where snapshot_date = date '{snap[0]}'
        order by asset_id, total_volume_usd desc
    """):
        wrappers.setdefault(r.pop("asset_id"), []).append(r)
    (tmp / "wrappers.json").write_text(json.dumps(wrappers))

    league = {
        "issuers": rows(con, f"""
            select issuer, solana_dex_volume_usd as sol, other_dex_volume_usd as oth, cex_volume_usd as cex,
                total_volume_usd as total, solana_share, share_of_all, stocks_traded, wrappers_traded
            from marts.agg_issuer_24h
            where snapshot_date = date '{snap[0]}' and total_volume_usd > 0
            order by total_volume_usd desc
        """),
        "chains": rows(con, f"""
            select network_id, network_name, dex_volume_usd, share_of_dex, stocks_traded
            from marts.agg_chain_24h
            where snapshot_date = date '{snap[0]}' and dex_volume_usd > 0
            order by network_rank
        """),
    }
    (tmp / "league.json").write_text(json.dumps(league))

    chains = {}
    for r in rows(con, f"""
        select asset_id, network_id, network_name, dex_volume_usd, share_of_dex
        from marts.fct_asset_chain_24h
        where snapshot_date = date '{snap[0]}'
        order by asset_id, network_rank
    """):
        chains.setdefault(r.pop("asset_id"), []).append(r)
    (tmp / "chains.json").write_text(json.dumps(chains))

    cex = {}
    for r in rows(con, f"""
        select asset_id, exchange_name, volume_usd, depth_2pct_usd, markets
        from marts.fct_asset_cex_24h
        where snapshot_date = date '{snap[0]}' and volume_usd > 0
        order by asset_id, volume_usd desc
    """):
        cex.setdefault(r.pop("asset_id"), []).append(r)
    (tmp / "cex.json").write_text(json.dumps(cex))

    # Sector daily DEX split, compact: one column list plus rows of values. From 2021, when DEX history starts.
    cols = ["day", "solana_dex_volume_usd", "other_dex_volume_usd", "solana_share_of_dex"]
    now = {r.pop("sector"): r for r in rows(con, f"""
        select sector, solana_dex_volume_usd, other_dex_volume_usd, cex_volume_usd, total_volume_usd, tokens, assets, window_end_at
        from marts.agg_sector_share_24h where snapshot_date = date '{snap[0]}'
    """)}
    sectors = {"columns": cols, "sectors": {}, "now": now}
    for r in rows(con, f"""
        select sector, {', '.join(cols)}
        from marts.agg_sector_share_daily
        where day >= date '2021-01-01'
        order by sector, day
    """):
        sector = r.pop("sector")
        sectors["sectors"].setdefault(sector, []).append(
            [r["day"]] + [None if r[c] is None else round(r[c], 6 if "share" in c else 0) for c in cols[1:]])
    (tmp / "sectors.json").write_text(json.dumps(sectors, separators=(",", ":")))

    series = rows(con, """
        select coingecko_id, day, solana_dex_volume_usd, other_dex_volume_usd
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
        "snapshot_date": snap[0].isoformat() if snap[0] else None,
        "first_snapshot_date": snap[1].isoformat() if snap[1] else None,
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
    print(f"export: {len(tokens)} assets, latest day {latest}")


if __name__ == "__main__":
    main()
