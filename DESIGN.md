# Liquidity Migration Map: data design

ELT pipeline. Python extracts and loads raw API responses into DuckDB. dbt Core (dbt-duckdb) does every transform and test in SQL. The dashboard reads exported marts only.

## Flow

```
CoinGecko API ──> pipeline/ (Python: extract + load) ──> DuckDB raw.*  (untouched JSON)
                                                          │
                                        warehouse/ (dbt)  ├─> staging      stg_*   one per source, rename + cast
                                                          ├─> intermediate int_*  joins, universe, dedupe
                                                          └─> marts        fct_* / dim_*  what the dashboard reads
                                                                            │
                                                     pipeline/export.py ──> JSON files for the site
```

## Rules

1. Raw is never edited. Every row keeps `request_key`, `params`, `fetched_at` and the full `payload`, so any model can be rebuilt from raw.
2. Loads are idempotent: a load deletes rows with the same `request_key` before inserting. Re-running a day replaces that day.
3. Pool history is incremental: for each pool we fetch only days newer than the latest loaded day. A backfill pages back to the pool's creation date.
4. All business logic lives in dbt SQL, not Python. Python only decides what to call, based on dbt models (the universe comes from `int_universe`).
5. Every model has tests in its `.yml`: unique and not_null keys, accepted values for networks, non negative volume, source freshness.
6. SQL follows Jake's rules: direct date arithmetic only (no DATEDIFF, EXTRACT EPOCH, DATE_PART, ::interval), strict GROUP BY.
7. Secrets only in `.env`. `.env.example` is committed, `.env` and `data/` are not.

## Raw sources (schema `raw`)

| table | endpoint | request_key | cadence |
| - | - | - | - |
| coins_list | /coins/list?include_platform=true | date | daily |
| coins_markets | /coins/markets (top 1000) | date + page | daily |
| onchain_networks | /onchain/networks | date + page | weekly |
| token_pools | /onchain/networks/{net}/tokens/{addr}/pools | date + net + addr + page | daily |
| pool_ohlcv_day | /onchain/networks/{net}/pools/{pool}/ohlcv/day | net + pool + before_ts | incremental |
| coin_market_chart | /coins/{id}/market_chart (total volume, all venues) | id + date | daily |

Reference data that the API doesn't have goes in dbt seeds: `sunrise_listings.csv` (official Solana mint, origin chain, bridge, listing date, CoinGecko id).

## Models

Staging (views):
1. stg_coins__platforms: one row per coin and chain address.
2. stg_coins__markets: coin, rank, market cap, snapshot date.
3. stg_onchain__networks: network id to CoinGecko platform id.
4. stg_onchain__token_pools: pool, token, network, dex, reserve, 24h volume, created at, snapshot date.
5. stg_onchain__pool_ohlcv_day: pool, day, close, volume_usd (latest fetch wins).
6. stg_coins__market_chart: coin, day, total volume.

Intermediate:
1. int_token_chain_addresses: coin to (network, address), Sunrise mints override CoinGecko where missing.
2. int_universe: coins on Solana plus at least one other chain with DEX data (top 1000 by market cap, plus all Sunrise listings).
3. int_tracked_pools: top pools per token and network, the list Python uses for OHLCV calls.

Marts (tables):
1. dim_token: coin, symbol, origin chain, Sunrise listing date, chains.
2. fct_token_chain_volume_daily: grain coin x network x day, DEX volume in USD.
3. fct_token_venue_share_daily: grain coin x day, Solana DEX, other chain DEX, CEX and other (total minus all DEX), with shares.

## Known limits (shown on the site)

1. DEX volume sums tracked pools only (top pools per chain), so it is a floor.
2. CEX and other is derived (total minus tracked DEX), not per exchange.
3. Liquidity has no history in the API; we snapshot it daily from the first run.
4. Pools that died before our first snapshot may be missing from history.

## Run

1. Local: `make backfill` once, then `make daily`.
2. Railway: one service with a volume at `/data` holding `warehouse.duckdb`. It serves the site and runs `make daily` on a schedule.
