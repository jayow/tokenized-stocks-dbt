"""Extract + load. Each step calls CoinGecko and saves raw responses; no business logic here.

Steps (run in this order, with `dbt build` between them, see Makefile):
  refs          coins list, top 1000 markets, onchain networks
  rwas          CoinGecko's own stock grouping: every stock and ETF (/rwas/list) and each one's tokens from
                every issuer (/rwas/{id}?tokens=true), refreshed weekly
  pools         top 60 pools of every token holding over $1,000 in pools in the latest snapshot (for real-pool
                reserves), plus every (coin, network) of the history set (for candle history, skipped with LIGHT=1)
  ohlcv         daily OHLCV for every pool in intermediate.int_tracked_pools (--backfill pages to pool creation)
  market_chart  daily market cap and total volume since launch: history set plus every listed coin with
                over $10,000 of market cap or any DEX volume
  snapshot      24h snapshots that have no history in the API, saved daily so history builds up:
                CEX and DEX tickers per coin, GeckoTerminal 24h volume per token and network (all pools),
                and exchange details (centralized or not) for every exchange seen in the tickers
  ohlcv_hour    hourly candles (up to 1000 hours back, then only new hours) for every real pool with over $1,000 of
                24h volume in the latest pool snapshot, plus pools already followed in the last 28 days
  top_holders   top 10 holders per token, weekly (same tokens as holders)
  trades        latest 300 trades of every real pool over $1,000 of 24h volume, latest fetch per pool only
  holders       weekly holder counts back to launch (/holders_chart) for every token with DEX volume or
                reserves in the latest snapshot, refreshed when older than 7 days

Usage: python pipeline/extract.py STEP [--backfill] [--coins id1,id2]
"""
import argparse
import os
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


def _active_tokens(con, min_reserve, min_volume):
    """Tracked (coin, network, address) whose latest GeckoTerminal snapshot shows pools above the floors."""
    return raw.query(con, f"""
        select distinct a.coingecko_id, a.network_id, a.token_address
        from intermediate.int_token_chain_addresses as a
        inner join intermediate.int_universe as u using (coingecko_id)
        inner join staging.stg_snapshot__token_info as t
            on t.network_id = a.network_id and lower(t.token_address) = lower(a.token_address)
        where t.snapshot_date = (select max(snapshot_date) from staging.stg_snapshot__token_info)
          and (t.reserve_usd > {min_reserve} or t.volume_24h_usd > {min_volume})""")


def pools(con, args):
    # Real-pool reserves need the pool list of every token with money in pools; candle history needs the
    # history set's pools (not fetched with LIGHT=1).
    rows = _active_tokens(con, 1000, 1e18)
    # Tokens that had real-pool reserves in the last pool snapshot are fetched again, so a token whose pools
    # emptied today shows as a drop instead of dropping out of the comparison.
    rows += raw.query(con, """
        select distinct p.coingecko_id, a.network_id, a.token_address
        from intermediate.int_pool_tokens as p
        inner join intermediate.int_token_chain_addresses as a using (coingecko_id, network_id)
        where p.snapshot_date = (select max(snapshot_date) from intermediate.int_pool_tokens)
          and p.is_real and not p.is_broken and p.reserve_usd > 0""")
    if os.environ.get("LIGHT") != "1":
        rows += raw.query(con, """
            select a.coingecko_id, a.network_id, a.token_address
            from intermediate.int_token_chain_addresses as a
            inner join intermediate.int_universe as u using (coingecko_id)
            where u.in_history_set""")
    rows = list({(r["network_id"], r["token_address"].lower()): r for r in rows}.values())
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


def ohlcv_hour(con, args):
    """Hourly candles for the market session split. First fetch: 1000 hours back; after that only the hours
    since the last candle (plus a few, so the last partial hour is refetched whole)."""
    only = coin_filter(args)
    pools_ = raw.query(con, """
        select distinct coingecko_id, network_id, pool_address
        from intermediate.int_pool_tokens
        where snapshot_date = (select max(snapshot_date) from intermediate.int_pool_tokens)
          and is_real and not is_broken and volume_24h_usd > 1000
        union
        select distinct p.coingecko_id, h.network_id, h.pool_address
        from staging.stg_onchain__pool_ohlcv_hour as h
        inner join intermediate.int_pool_tokens as p using (network_id, pool_address)
        where h.hour_at > current_timestamp - interval 28 day""")
    pairs = sorted({(p["network_id"], p["pool_address"]) for p in pools_ if not only or p["coingecko_id"] in only})
    last = {(r["network_id"], r["pool_address"]): r["last_hour"] for r in raw.query(con, """
        select network_id, pool_address, max(hour_at) as last_hour
        from staging.stg_onchain__pool_ohlcv_hour group by network_id, pool_address""")}
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    print(f"ohlcv_hour: {len(pairs)} pools, {sum(1 for k in pairs if k not in last)} new", flush=True)

    def get_hours(net, pool, limit):
        p = {"limit": limit, "currency": "usd"}
        try:
            data = cg.get(f"/onchain/networks/{net}/pools/{pool}/ohlcv/hour", **p)
        except cg.NotFound:
            return []
        return [(f"{TODAY}:{net}:{pool}", {"network": net, "pool": pool, **p}, data)]
    calls = []
    for net, pool in pairs:
        have = last.get((net, pool))
        limit = 1000 if have is None else min(1000, int((now - have).total_seconds() // 3600) + 3)
        calls.append((get_hours, net, pool, limit))
    for _ in _run_threads(con, "pool_ohlcv_hour", "ohlcv_hour", calls):
        pass


def market_chart(con, args):
    """Daily market cap and total volume since launch, for the history set plus every listed coin with over
    $10,000 of market cap or any DEX volume in the latest GeckoTerminal snapshot."""
    coins = [r["coingecko_id"] for r in raw.query(con, """
        select coingecko_id from intermediate.int_universe where in_history_set
        union
        select distinct a.coingecko_id
        from intermediate.int_token_chain_addresses as a
        inner join intermediate.int_universe as u using (coingecko_id)
        inner join staging.stg_snapshot__token_info as t
            on t.network_id = a.network_id and lower(t.token_address) = lower(a.token_address)
        where t.snapshot_date = (select max(snapshot_date) from staging.stg_snapshot__token_info)
          and a.coingecko_id not like 'unlisted-%'
          and (t.market_cap_usd > 10000 or t.volume_24h_usd > 0)""")]
    only = coin_filter(args)
    coins = sorted({c for c in coins if not only or c in only})
    print(f"market_chart: {len(coins)} coins", flush=True)
    p = {"vs_currency": "usd", "days": "max", "interval": "daily"}

    def get_chart(cid):
        try:
            return [(cid, p, cg.get(f"/coins/{cid}/market_chart", **p))]
        except cg.NotFound:
            return []
    for _ in _run_threads(con, "coin_market_chart", "market_chart", [(get_chart, c) for c in coins]):
        pass


def _fetch_tickers(cid):
    """Runs in a worker thread: every ticker page for one coin (100 per page), with order book depth."""
    pages = []
    for page in range(1, 200):
        p = {"page": page, "depth": "true", "include_exchange_logo": "false"}
        try:
            data = cg.get(f"/coins/{cid}/tickers", **p)
        except cg.NotFound:
            break
        pages.append((f"{TODAY}:{cid}:{page}", {"coin": cid, **p}, data))
        if len(data.get("tickers", [])) < 100:
            break
    return pages


def _fetch_token_info(net, addrs):
    """Runs in a worker thread: 24h volume across all pools for up to 30 tokens on one network.
    If the batch call fails (an odd address), falls back to one call per token."""
    try:
        data = cg.get(f"/onchain/networks/{net}/tokens/multi/{','.join(addrs)}")
        return [(f"{TODAY}:{net}:multi:{addrs[0]}", {"network": net, "addresses": addrs}, data)]
    except Exception:
        out = []
        for a in addrs:
            try:
                out.append((f"{TODAY}:{net}:{a}", {"network": net, "addresses": [a]}, cg.get(f"/onchain/networks/{net}/tokens/{a}")))
            except Exception as e:
                print(f"  skipped token {net}/{a}: {e}", flush=True)
        return out


def _run_threads(con, table, label, calls):
    failed = 0
    with ThreadPoolExecutor(max_workers=WORKERS) as ex:
        for f in as_completed([ex.submit(fn, *a) for fn, *a in calls]):
            try:
                pages = f.result()
            except Exception as e:  # one bad item must not stop the run
                failed += 1
                print(f"  skipped {label}: {e}", flush=True)
                continue
            for key, params, data in pages:
                raw.save(con, table, key, params, data)
            yield pages
    print(f"{label}: {failed} failed", flush=True)


def snapshot(con, args):
    """Run first in the daily job, at 00:20 UTC, so the 24h windows line up with the UTC day that just closed."""
    only = coin_filter(args)
    # Tokens CoinGecko has not listed yet ("unlisted-" ids, seed issuer_token_addresses) have no tickers; only DEX volume.
    coins = [r["coingecko_id"] for r in raw.query(con, "select coingecko_id from intermediate.int_universe")
             if (not only or r["coingecko_id"] in only) and not r["coingecko_id"].startswith("unlisted-")]
    print(f"snapshot: tickers for {len(coins)} coins", flush=True)
    exchange_ids = set()
    for pages in _run_threads(con, "coin_tickers", "tickers", [(_fetch_tickers, c) for c in coins]):
        for _, _, data in pages:
            exchange_ids.update(t["market"]["identifier"] for t in data.get("tickers", []))

    rows = raw.query(con, """
        select a.coingecko_id, a.network_id, a.token_address
        from intermediate.int_token_chain_addresses as a
        inner join intermediate.int_universe as u using (coingecko_id)""")
    by_net = {}
    for r in rows:
        if not only or r["coingecko_id"] in only:
            by_net.setdefault(r["network_id"], set()).add(r["token_address"])
    batches = [(net, sorted(a)[i:i + 30]) for net, a in sorted(by_net.items()) for i in range(0, len(a), 30)]
    print(f"snapshot: token info, {sum(len(a) for a in by_net.values())} tokens in {len(batches)} batches", flush=True)
    for _ in _run_threads(con, "onchain_token_info", "token info", [(_fetch_token_info, n, b) for n, b in batches]):
        pass

    # Exchange details change rarely: fetch new exchanges, refresh the rest weekly.
    fresh = {r["request_key"] for r in raw.query(con, """
        select request_key from raw.exchanges where fetched_at > current_timestamp - interval 7 day""")}
    todo = sorted(exchange_ids - fresh)
    print(f"snapshot: {len(todo)} exchanges to fetch", flush=True)
    get_ex = lambda e: [(e, {"id": e}, cg.get(f"/exchanges/{e}"))]
    for _ in _run_threads(con, "exchanges", "exchanges", [(get_ex, e) for e in todo]):
        pass


def rwas(con, args):
    """CoinGecko groups every issuer's token of a stock under one RWA id. The list is cheap and saved daily;
    the per-stock token lists (about 1,900 calls) are fetched for new ids and refreshed weekly."""
    listing = cg.get("/rwas/list")
    raw.save(con, "rwas_list", "latest", {}, listing)
    ids = {r["id"] for r in listing if r.get("asset_type") in ("stock", "etf")}
    fresh = {r["request_key"] for r in raw.query(con, """
        select request_key from raw.rwa_tokens where fetched_at > current_timestamp - interval 7 day""")}
    todo = sorted(ids - fresh)
    print(f"rwas: {len(ids)} stocks and ETFs, {len(todo)} token lists to fetch", flush=True)
    get_rwa = lambda i: [(i, {"id": i, "tokens": "true"}, cg.get(f"/rwas/{i}", tokens="true"))]
    for _ in _run_threads(con, "rwa_tokens", "rwa tokens", [(get_rwa, i) for i in todo]):
        pass


def holders(con, args):
    """Weekly holder counts per token since launch. GeckoTerminal updates them weekly, so a token is refetched
    once its last fetch is 7 days old. Tokens with no DEX volume or reserves are skipped."""
    only = coin_filter(args)
    fresh = {r["request_key"] for r in raw.query(con, """
        select request_key from raw.token_holders_chart where fetched_at > current_timestamp - interval 7 day""")}
    rows = [r for r in _active_tokens(con, 0, 0) if not only or r["coingecko_id"] in only]
    todo = sorted({(r["network_id"], r["token_address"]) for r in rows} - {tuple(k.split(":", 1)) for k in fresh})
    print(f"holders: {len(rows)} tokens, {len(todo)} to fetch", flush=True)

    def get_chart(net, addr):
        try:
            return [(f"{net}:{addr}", {"network": net, "token": addr, "days": "max"},
                     cg.get(f"/onchain/networks/{net}/tokens/{addr}/holders_chart", days="max"))]
        except cg.NotFound:
            return []
    for _ in _run_threads(con, "token_holders_chart", "holders", [(get_chart, n, a) for n, a in todo]):
        pass


def top_holders(con, args):
    """Top 10 holders per token, weekly, for every token with DEX volume or reserves. History builds up from
    the weekly snapshots (request key carries the date)."""
    only = coin_filter(args)
    fresh = {tuple(r["request_key"].split(":", 1)[1].split(":", 1)) for r in raw.query(con, """
        select request_key from raw.token_top_holders where fetched_at > current_timestamp - interval 7 day""")}
    rows = [r for r in _active_tokens(con, 0, 0) if not only or r["coingecko_id"] in only]
    todo = sorted({(r["network_id"], r["token_address"]) for r in rows} - fresh)
    print(f"top_holders: {len(rows)} tokens, {len(todo)} to fetch", flush=True)

    def get_top(net, addr):
        try:
            return [(f"{TODAY}:{net}:{addr}", {"network": net, "token": addr},
                     cg.get(f"/onchain/networks/{net}/tokens/{addr}/top_holders"))]
        except cg.NotFound:
            return []
    for _ in _run_threads(con, "token_top_holders", "top_holders", [(get_top, n, a) for n, a in todo]):
        pass


def trades(con, args):
    """Latest 300 trades of every real pool with over $1,000 of 24h volume. Only the latest fetch per pool is
    kept (the payloads are large); for busy pools 300 trades cover less than an hour."""
    only = coin_filter(args)
    pools_ = raw.query(con, """
        select distinct coingecko_id, network_id, pool_address from intermediate.int_pool_tokens
        where snapshot_date = (select max(snapshot_date) from intermediate.int_pool_tokens)
          and is_real and not is_broken and volume_24h_usd > 1000""")
    pairs = sorted({(p["network_id"], p["pool_address"]) for p in pools_ if not only or p["coingecko_id"] in only})
    print(f"trades: {len(pairs)} pools", flush=True)

    def get_trades(net, pool):
        try:
            return [(f"{net}:{pool}", {"network": net, "pool": pool, "day": TODAY},
                     cg.get(f"/onchain/networks/{net}/pools/{pool}/trades"))]
        except cg.NotFound:
            return []
    for _ in _run_threads(con, "pool_trades", "trades", [(get_trades, n, p) for n, p in pairs]):
        pass


STEPS = {"refs": refs, "rwas": rwas, "pools": pools, "ohlcv": ohlcv, "market_chart": market_chart, "snapshot": snapshot,
         "ohlcv_hour": ohlcv_hour, "holders": holders,
         "top_holders": top_holders, "trades": trades}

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
