"""Export marts to static JSON for the site. Reads marts only; no logic beyond shaping rows.

Writes to $SITE_DIR/data/:
  tokens.json            one row per stock that traded (every issuer's token together): dim_asset + latest 24h split
  wrappers.json          per stock, each wrapper's 24h split (issuer, chains, Solana DEX, other DEX, CEX)
  league.json            issuers and chains ranked for all stocks together, latest 24h snapshot
  chains.json            per asset, DEX volume by network in the latest 24h snapshot
  cex.json               per asset, CEX volume and 2% depth by exchange in the latest 24h snapshot
  market.json            latest 24h split for two scopes: solana (stocks with a Solana token) and all (whole market)
  sessions.json          real-pool DEX volume by US market session, last 28 days, market and per asset
  reserves.json          real-pool reserves per stock and chain bucket, latest pool snapshot against the one before
  buckets.json           volume, liquidity and holders per venue bucket, per scope, level (market, sector, issuer,
                         asset) and key, latest 24h snapshot
  history.json           weekly DEX volume by chain and issuer since 2025, weekly issuer market cap
  concentration.json     per token, share of supply in the largest and top 10 wallets
  trades.json            trade size mix from each real pool's latest 300 trades
  gaps.json              price gap between issuers' tokens of a stock, by US market session
  holders.json           per asset, weekly holder counts on Solana and on other chains since launch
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
    tmp.mkdir(parents=True)

    snap = con.execute("select max(snapshot_date), min(snapshot_date) from marts.fct_token_venue_24h").fetchone()
    tokens = rows(con, f"""
        select d.*,
            n.solana_dex_volume_usd as sol_24h, n.other_dex_volume_usd as oth_24h, n.cex_volume_usd as cex_24h,
            n.total_volume_usd as total_24h, n.solana_share as solana_share_24h,
            n.solana_share_of_dex as solana_share_of_dex_24h, n.cex_exchanges, n.wrappers_traded, n.window_end_at
        from marts.dim_asset as d
        inner join marts.fct_asset_venue_24h as n on n.asset_id = d.asset_id and n.snapshot_date = date '{snap[0]}'
        where n.total_volume_usd > 0
        order by n.total_volume_usd desc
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
        select asset_id, network_id, network_name, dex_volume_usd, reserve_usd, share_of_dex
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

    # Latest 24h split for the site's scope (stocks with a Solana token) and for the whole market.
    market = {r.pop("scope"): r for r in rows(con, f"""
        select scope, solana_dex_volume_usd, other_dex_volume_usd, cex_volume_usd, total_volume_usd, tokens, assets, window_end_at
        from marts.agg_market_24h where snapshot_date = date '{snap[0]}'
    """)}
    # CEX depth on Ondo's own mint and redeem venue ("Ondo Stocks"), kept in CEX depth but named on the site.
    for r in rows(con, f"""
        select coalesce(sum(c.depth_2pct_usd), 0) as d_all,
            coalesce(sum(c.depth_2pct_usd) filter (where a.on_solana), 0) as d_sol
        from marts.fct_asset_cex_24h as c
        inner join marts.dim_asset as a using (asset_id)
        where c.snapshot_date = date '{snap[0]}' and c.exchange_id = 'ondo_global_markets'
    """):
        market.get("all", {})["ondo_venue_depth_usd"] = r["d_all"]
        market.get("solana", {})["ondo_venue_depth_usd"] = r["d_sol"]
    (tmp / "market.json").write_text(json.dumps(market))

    # Volume, liquidity and holders per bucket: {scope: {level: {key: {bucket: {...}}}}}. Asset level only in
    # scope 'all' (a stock is either on Solana or not, so 'all' holds every stock).
    buckets = {}
    for r in rows(con, f"""
        select scope, level, key, bucket, volume_usd as v, liquidity_usd as l, holders as h, real_pools as pools,
            tokens_traded as tokens, assets_traded as assets
        from marts.agg_bucket_24h
        where snapshot_date = date '{snap[0]}' and (level <> 'asset' or scope = 'all')
    """):
        buckets.setdefault(r.pop("scope"), {}).setdefault(r.pop("level"), {}).setdefault(r.pop("key"), {})[r.pop("bucket")] = r
    (tmp / "buckets.json").write_text(json.dumps(buckets))

    # Volume by US market session: {window: [...], scope: {level: {key: {bucket: {session: {...}}}}}}
    sessions = {}
    for r in rows(con, """
        select scope, level, key, bucket, session, volume_usd as v, volume_per_hour as vph, hours as h, pools,
            cast(window_start as varchar) as ws, cast(window_end as varchar) as we
        from marts.agg_session_28d
    """):
        sessions["window"] = [r.pop("ws"), r.pop("we")]
        sessions.setdefault(r.pop("scope"), {}).setdefault(r.pop("level"), {}).setdefault(r.pop("key"), {}) \
            .setdefault(r.pop("bucket"), {})[r.pop("session")] = r
    (tmp / "sessions.json").write_text(json.dumps(sessions))

    # Real-pool reserve change per stock and chain bucket, latest pool snapshot against the one before.
    drops = rows(con, """
        select cast(c.snapshot_date as varchar) as day, cast(c.prev_date as varchar) as prev, c.asset_id, c.bucket,
            c.reserve_before_usd as before, c.reserve_after_usd as after, c.change_usd, c.change_pct,
            c.pools_before, c.pools_after, d.on_solana
        from marts.fct_asset_reserve_change_daily as c
        inner join marts.dim_asset as d using (asset_id)
        where c.snapshot_date = (select max(snapshot_date) from marts.fct_asset_reserve_change_daily)
          and greatest(c.reserve_before_usd, c.reserve_after_usd) >= 10000
        order by c.change_usd
    """)
    (tmp / "reserves.json").write_text(json.dumps(drops))

    # History tab: weekly DEX volume by chain and issuer, weekly issuer market cap.
    hist = {"dex": {"chain": {}, "issuer": {}}, "mcap": {}, "names": {}}
    for r in rows(con, "select week, level, key, volume_usd from marts.agg_dex_weekly order by week"):
        hist["dex"][r["level"]].setdefault(r["key"], {})[r["week"][:10]] = r["volume_usd"]
    for r in rows(con, "select week, issuer, market_cap_usd from marts.agg_issuer_market_cap_weekly order by week"):
        hist["mcap"].setdefault(r["issuer"], {})[r["week"][:10]] = r["market_cap_usd"]
    for r in rows(con, "select network_id, network_name from staging.stg_onchain__networks"):
        hist["names"][r["network_id"]] = r["network_name"]
    (tmp / "history.json").write_text(json.dumps(hist))

    # Holders tab: concentration per token, latest weekly top holders snapshot.
    conc = rows(con, """
        select network_id, symbol, asset_id, issuer, holders, top1_share, top10_share, top10_value_usd, balances_stale,
            cast(snapshot_date as varchar) as day
        from marts.fct_token_holder_concentration
        where top10_share is not null
    """)
    (tmp / "concentration.json").write_text(json.dumps(conc))

    # Trading tab: trade size mix and price gaps between issuers.
    (tmp / "trades.json").write_text(json.dumps(rows(con, """
        select bucket, band, band_label, trades, volume_usd, pools from marts.agg_trade_size order by bucket, band
    """)))
    gaps = {}
    for r in rows(con, "select level, key, session, median_gap, hours, tokens, assets from marts.agg_price_gap_28d"):
        gaps.setdefault(r.pop("level"), {}).setdefault(r.pop("key"), {})[r.pop("session")] = r
    (tmp / "gaps.json").write_text(json.dumps(gaps))

    # Weekly holders per asset: {asset_id: [[week, solana, other], ...]}
    holders = {}
    for r in rows(con, """
        select d.asset_id, h.week,
            sum(h.holders) filter (where h.network_id = 'solana') as sol,
            sum(h.holders) filter (where h.network_id <> 'solana') as oth
        from marts.fct_token_holders_weekly as h
        inner join marts.dim_token as d using (coingecko_id)
        group by d.asset_id, h.week
        order by d.asset_id, h.week
    """):
        holders.setdefault(r["asset_id"], []).append([r["week"], r["sol"] or 0, r["oth"] or 0])
    (tmp / "holders.json").write_text(json.dumps(holders))

    (tmp / "meta.json").write_text(json.dumps({
        "exported_at": datetime.now(timezone.utc).isoformat(),
        "snapshot_date": snap[0].isoformat() if snap[0] else None,
        "first_snapshot_date": snap[1].isoformat() if snap[1] else None,
        "tokens": len(tokens),
    }))
    con.close()

    # dbt docs: copy the static page written by `dbt docs generate --static`, if it is there.
    docs = ROOT / "warehouse" / "target" / "static_index.html"
    if docs.exists():
        (SITE_DIR / "docs").mkdir(parents=True, exist_ok=True)
        shutil.copy(docs, SITE_DIR / "docs" / "index.html")

    final = SITE_DIR / "data"
    old = SITE_DIR / "data.old"
    shutil.rmtree(old, ignore_errors=True)
    if final.exists():
        final.rename(old)
    tmp.rename(final)
    shutil.rmtree(old, ignore_errors=True)
    print(f"export: {len(tokens)} stocks, snapshot {snap[0]}")


if __name__ == "__main__":
    main()
