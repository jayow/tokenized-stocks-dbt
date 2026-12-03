"""Extract + load. Each step calls CoinGecko and saves raw responses; no business logic here.

Steps (run in this order, with `dbt build` between them, see Makefile):
  refs          coins list, top 1000 markets, category members, onchain networks
  pools         pools for every (coin, network) in intermediate.int_token_chain_addresses
  ohlcv         daily OHLCV for every pool in intermediate.int_tracked_pools (--backfill pages to pool creation)
  market_chart  total volume across all venues for every coin in intermediate.int_universe

Usage: python pipeline/extract.py STEP [--backfill] [--coins id1,id2]
"""
import argparse
import csv
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone

import cg
import raw

TODAY = datetime.now(timezone.utc).date().isoformat()  # UTC, same on a laptop and on Railway
WORKERS = 8  # threads overlap network waits; cg.py paces the actual call rate


def coin_filter(args):
    return [c.strip() for c in args.coins.split(",")] if args.coins else None


def refs(con, args):
    raw.save(con, "coins_list", "latest", {"include_platform": True},
             cg.get("/coins/list", include_platform="true"))
    for page in range(1, 5):
        p = {"vs_currency": "usd", "order": "market_cap_desc", "per_page": 250, "page": page}
        raw.save(con, "coins_markets", f"{TODAY}:{page}", p, cg.get("/coins/markets", **p))
    # Category members, for grouping tokens. The category list lives in the dbt seed so it is defined once.
    seed = raw.ROOT / "warehouse" / "seeds" / "token_group_categories.csv"
    for cat in sorted({r["category_id"] for r in csv.DictReader(open(seed))}):
        for page in range(1, 9):
            p = {"vs_currency": "usd", "category": cat, "per_page": 250, "page": page}
            data = cg.get("/coins/markets", **p)
            raw.save(con, "category_markets", f"{TODAY}:{cat}:{page}", p, data)
            if len(data) < 250:
                break
    page = 1
    while True:
        data = cg.get("/onchain/networks", page=page)
        raw.save(con, "onchain_networks", f"latest:{page}", {"page": page}, data)
        if len(data.get("data", [])) < 100:
            break
        page += 1


def _fetch_token_pools(net, token):
    """Runs in a worker thread: top 60 pools (3 pages) for one token on one network."""
    pages = []
    for page in range(1, 4):
        try:
            data = cg.get(f"/onchain/networks/{net}/tokens/{token}/pools", page=page)
        except cg.NotFound:
            break
        pages.append((f"{TODAY}:{net}:{token}:{page}", {"network": net, "token": token, "page": page}, data))
        if len(data.get("data", [])) < 20:
            break
    return pages


def pools(con, args):
    rows = raw.query(con, """
        select a.coingecko_id, a.network_id, a.token_address
        from intermediate.int_token_chain_addresses as a
        inner join intermediate.int_universe as u using (coingecko_id)""")
    only = coin_filter(args)
    rows = [r for r in rows if not only or r["coingecko_id"] in only]
    print(f"pools: {len(rows)} coin/network pairs")
    with ThreadPoolExecutor(max_workers=WORKERS) as ex:
        failed = 0
        for f in as_completed([ex.submit(_fetch_token_pools, r["network_id"], r["token_address"]) for r in rows]):
            try:
                pages = f.result()
            except Exception as e:  # one bad token must not stop the run; it is retried next run
                failed += 1
                print(f"  skipped a token: {e}", flush=True)
                continue
            for key, params, data in pages:
                raw.save(con, "token_pools", key, params, data)
    print(f"pools: {failed} tokens failed", flush=True)


def _fetch_pool_history(net, pool, created, have, backfill):
    """Runs in a worker thread: fetch pages for one pool, newest first. Returns pages to save."""
    path = f"/onchain/networks/{net}/pools/{pool}/ohlcv/day"
    pages, before = [], None
    while True:
        p = {"limit": 1000, "currency": "usd"}
        if before:
            p["before_timestamp"] = before
        try:
            data = cg.get(path, **p)
        except cg.NotFound:
            break
        pages.append((f"{net}:{pool}:{before or 'latest'}", {"network": net, "pool": pool, **p}, data))
        rows = data["data"]["attributes"]["ohlcv_list"]
        if not backfill or len(rows) < 2:
            break
        oldest = min(r[0] for r in rows)
        oldest_day = datetime.fromtimestamp(oldest, timezone.utc).date()
        if created and oldest_day <= created.date():
            break
        if have and have < oldest_day:
            # Days between have and oldest_day are already loaded: jump past them, to our oldest day.
            before = int(datetime(have.year, have.month, have.day, tzinfo=timezone.utc).timestamp())
            have = None
            if created and before <= created.timestamp():
                break
            continue
        before = oldest
    return pages


def ohlcv(con, args):
    pools_ = raw.query(con, "select coingecko_id, network_id, pool_address, pool_created_at from intermediate.int_tracked_pools")
    only = coin_filter(args)
    pools_ = [p for p in pools_ if not only or p["coingecko_id"] in only]
    seen = {(r["network_id"], r["pool_address"]): r["min_day"] for r in raw.query(con, """
        select network_id, pool_address, min(day) as min_day
        from staging.stg_onchain__pool_ohlcv_day group by network_id, pool_address""")}
    pairs = {(p["network_id"], p["pool_address"]): p["pool_created_at"] for p in pools_}
    print(f"ohlcv: {len(pairs)} pools, backfill={args.backfill}")
    # API calls run in threads; DuckDB writes stay on this thread.
    with ThreadPoolExecutor(max_workers=WORKERS) as pool_exec:
        futures = [pool_exec.submit(_fetch_pool_history, net, pool, created, seen.get((net, pool)), args.backfill)
                   for (net, pool), created in pairs.items()]
        failed = 0
        for i, f in enumerate(as_completed(futures), 1):
            try:
                pages = f.result()
            except Exception as e:  # one bad pool must not stop the run; it is retried next run
                failed += 1
                print(f"  skipped a pool: {e}", flush=True)
                continue
            for key, params, data in pages:
                raw.save(con, "pool_ohlcv_day", key, params, data)
            if i % 200 == 0:
                print(f"  {i}/{len(futures)} pools, {cg.calls} calls", flush=True)
    print(f"ohlcv: {failed} pools failed", flush=True)


def market_chart(con, args):
    coins = [r["coingecko_id"] for r in raw.query(con, "select coingecko_id from intermediate.int_universe")]
    only = coin_filter(args)
    coins = [c for c in coins if not only or c in only]
    print(f"market_chart: {len(coins)} coins")
    for cid in coins:
        p = {"vs_currency": "usd", "days": "max", "interval": "daily"}
        try:
            raw.save(con, "coin_market_chart", cid, p, cg.get(f"/coins/{cid}/market_chart", **p))
        except cg.NotFound:
            pass


STEPS = {"refs": refs, "pools": pools, "ohlcv": ohlcv, "market_chart": market_chart}

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("step", choices=STEPS)
    ap.add_argument("--backfill", action="store_true")
    ap.add_argument("--coins", help="comma separated CoinGecko ids, for testing")
    args = ap.parse_args()
    t = time.time()
    con = raw.connect()
    STEPS[args.step](con, args)
    con.close()
    print(f"{args.step}: {cg.calls} API calls in {time.time() - t:.0f}s", file=sys.stderr)
