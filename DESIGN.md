# Where Tokenized Stocks Trade: data design

ELT pipeline. Python extracts and loads raw API responses into DuckDB. dbt Core (dbt-duckdb) does every transform and test in SQL. The dashboard reads exported marts only.

## Flow

```
CoinGecko API ──> pipeline/ (Python: extract + load) ──> DuckDB raw.*  (untouched JSON)
                                                          │
                                        warehouse/ (dbt)  ├─> staging      stg_*   one per source, rename + cast
                                                          ├─> intermediate int_*  grouping, universe, dedupe
                                                          └─> marts        fct_* / dim_* / agg_*  what the site reads
                                                                            │
                                                     pipeline/export.py ──> JSON files + dbt docs for the site
```

## Rules

1. Raw is never edited. Every row keeps `request_key`, `params`, `fetched_at` and the full `payload`, so any model can be rebuilt from raw.
2. Loads are idempotent: a load deletes rows with the same `request_key` before inserting. Re-running a day replaces that day.
3. Pool history is incremental: for each pool we fetch only days newer than the latest loaded day. A backfill pages back to the pool's creation date.
4. All business logic lives in dbt SQL, not Python. Python only decides what to call, based on dbt models (the universe comes from `int_universe`).
5. Every model has tests in its `.yml`: unique and not_null keys, accepted values, non negative volume, shares that sum to one, source freshness.
6. Every number comes from a CoinGecko or GeckoTerminal endpoint. Nothing is estimated or derived by subtraction.
7. SQL uses direct date arithmetic only (no DATEDIFF, EXTRACT EPOCH, DATE_PART, ::interval) and strict GROUP BY.
8. Secrets only in `.env`. `.env.example` is committed, `.env` and `data/` are not.

## Raw sources (schema `raw`)

| table | endpoint | request_key | cadence |
| - | - | - | - |
| rwas_list | /rwas/list (every stock, ETF and commodity CoinGecko tracks) | latest | daily |
| rwa_tokens | /rwas/{id}?tokens=true (every issuer's token for one stock) | rwa id | new ids daily, refresh weekly |
| coin_tickers | /coins/{id}/tickers?depth=true, every page | date + coin + page | daily snapshot, first step at 00:20 UTC |
| onchain_token_info | /onchain/networks/{net}/tokens/multi/{addrs} (24h volume and reserves across all pools) | date + net + batch | daily snapshot |
| exchanges | /exchanges/{id} (centralized flag) | exchange id | new exchanges daily, refresh weekly |
| coins_list | /coins/list?include_platform=true (contract addresses) | latest | daily |
| coins_markets | /coins/markets (top 1000, for rank) | date + page | daily |
| onchain_networks | /onchain/networks | latest + page | daily |
| token_pools | /onchain/networks/{net}/tokens/{addr}/pools | date + net + addr + page | daily, history set only |
| pool_ohlcv_day | /onchain/networks/{net}/pools/{pool}/ohlcv/day | net + pool + before_ts | daily, history set only |
| coin_market_chart | /coins/{id}/market_chart days=max | coin id | daily, history set only |

The snapshot tables (tickers, token info) have no history in the API. Saving them daily is the only way to get a verified CEX and DEX split over time. The last three tables are the history layer: DEX candles kept for a later history view.

## Models

Staging (views):
1. stg_rwas__tokens: CoinGecko's own grouping, one row per stock and token, with the issuer.
2. stg_snapshot__tickers: snapshot day, coin, exchange, pair, 24h volume, stale and anomaly flags, ±2% depth.
3. stg_snapshot__exchanges: exchange, centralized flag.
4. stg_snapshot__token_info: snapshot day, network, token address, GeckoTerminal 24h volume and reserves across all pools.
5. stg_coins__platforms, stg_coins__markets, stg_onchain__networks: addresses, rank, network ids.
6. stg_onchain__token_pools, stg_onchain__pool_ohlcv_day, stg_coins__market_chart: the history layer.

Intermediate:
1. int_stock_underlying: the real stock or ETF behind each token, from /rwas. One row per token.
2. int_token_chain_addresses: token to (network, address), from CoinGecko platforms.
3. int_universe: every token of a stock that has at least one Solana token and whose tokens span two or more chains. in_history_set (top 1000 by market cap) limits the candle history pulls.
4. int_asset_map: each token's stock (asset_id = CoinGecko RWA id).
5. int_tracked_pools: top pools per token and network, the list Python uses for candle calls.

Marts (tables):
1. dim_token, dim_asset: one row per token and per stock (issuers, chains, token count).
2. fct_token_venue_24h: grain token x snapshot day. Solana DEX and other DEX (GeckoTerminal 24h, all pools) and CEX (centralized tickers, no stale or anomaly). All measured, none derived.
3. fct_token_cex_24h, fct_token_chain_24h: the same snapshot per exchange and per network.
4. fct_asset_venue_24h, fct_asset_cex_24h, fct_asset_chain_24h: the 24h marts summed per stock, every issuer's token together.
5. fct_stock_wrapper_24h: each token's 24h split with its issuer, for the per stock table.
6. agg_issuer_24h, agg_chain_24h: issuers and chains ranked across all stocks.
7. agg_market_24h: all stocks together, the headline split.
8. History layer, not on the site yet: fct_token_chain_volume_daily, fct_token_venue_share_daily, agg_token_windows, agg_token_chain_30d, agg_market_daily (DEX only, from pool candles).

## Dashboard (web/index.html)

Static page, no framework. Shows the latest 24h snapshot. It reads `meta.json` fresh, then the other JSON files tagged with the export time, so a new export shows at once. Sections: headline split (CEX vs Solana DEX vs other DEX), tiles, issuers and chains head to head, per stock detail (24h split, CEX by exchange with ±2% depth, DEX by chain, volume by token), leaderboard. dbt docs (model lineage) are served at `/docs`.

## Why CEX is not derived from total volume (checked 3 Dec 2026)

CoinGecko's total volume equals the sum of its listed tickers minus stale and anomaly tickers and minus some excluded exchanges. Its DEX part covers only listed pools: pump.fun, PumpSwap and part of Raydium were missing for NVDAx on Solana. So total minus GeckoTerminal DEX is not a CEX figure. CEX comes from centralized tickers, which only exist as a 24h snapshot.

## Known limits (shown on the site)

1. CEX volume exists only from the first daily snapshot (3 Dec 2026). CoinGecko has no per-token CEX history.
2. Volume is raw, with no wash trading filter. Some exchanges are known for inflated volume.
3. DEX reserves and CEX ±2% depth are different measures, so they are shown side by side, never converted.
4. A few onchain order books are CoinGecko DEX tickers but not GeckoTerminal pools, so their volume is in no bucket.
5. Chains GeckoTerminal does not index are left out of the DEX split.

## Call budget

1. Daily snapshot: about 3,200 ticker calls (one or more per token, 3,198 tokens after the /rwas grouping), a few hundred token info batches and a few exchanges.
2. /rwas: 1 list call daily, about 1,900 token list calls a week.
3. History layer: pool list and candle calls for the top 1000 by market cap.
4. The free Analyst key ends 31 Dec 2026. After that, set `LIGHT=1` to skip the history layer.

## Run

1. Local: `make setup`, `make backfill` once, then `make daily`. `make serve` shows the site at localhost:8080, `make docs` serves the dbt docs.
2. Railway: one service built from the Dockerfile, with a volume mounted at `/data` holding `warehouse.duckdb` and the exported site files in `/data/site`. `server.py` serves the site and runs `pipeline/run.py daily` every day at RUN_AT_UTC (00:20 UTC). Variables: COINGECKO_API_KEY, RUN_AT_UTC, LIGHT.
3. Each run writes `/status.json` (steps, seconds, ok or error). If a step fails, later steps stop and the site keeps serving the last good export.
