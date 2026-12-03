# Solana vs the World: data design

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
| coins_list | /coins/list?include_platform=true | latest (4 MB, replaced daily) | daily |
| coins_markets | /coins/markets (top 1000) | date + page (keeps rank history) | daily |
| onchain_networks | /onchain/networks | latest + page | daily |
| token_pools | /onchain/networks/{net}/tokens/{addr}/pools | date + net + addr + page (keeps liquidity history) | daily |
| pool_ohlcv_day | /onchain/networks/{net}/pools/{pool}/ohlcv/day | net + pool + before_ts ("latest" for the newest page) | daily latest page, backfill pages to pool creation |
| coin_market_chart | /coins/{id}/market_chart days=max (total volume, all venues) | coin id (full history, replaced daily) | daily |
| coin_tickers | /coins/{id}/tickers?depth=true, every page | date + coin + page | daily snapshot, first step at 00:20 UTC |
| onchain_token_info | /onchain/networks/{net}/tokens/multi/{addrs} (24h volume across all pools) | date + net + batch | daily snapshot |
| exchanges | /exchanges/{id} (centralized flag) | exchange id | new exchanges daily, refresh weekly |

The three snapshot tables have no history in the API. Saving them daily is the only way to get a verified CEX figure over time. They are loaded raw now and not yet transformed.

The newest OHLCV page holds about 183 days, so a daily run only needs one call per pool and older pages stay as they were.

Reference data that the API doesn't have goes in dbt seeds:
1. `sunrise_listings.csv`: official Solana mint, origin chain, bridge, listing date, CoinGecko parent coin id (from docs.sunrise.xyz listed assets).
2. `origin_address_overrides.csv`: origin chain addresses CoinGecko lacks, such as wrapped native gas tokens (WAVAX, WMON, WHYPE).

## Models

Staging (views):
1. stg_coins__platforms: one row per coin and chain address.
2. stg_coins__markets: coin, rank, market cap, snapshot date.
3. stg_onchain__networks: network id to CoinGecko platform id.
4. stg_onchain__token_pools: pool, token, network, dex, reserve, 24h volume, created at, snapshot date.
5. stg_onchain__pool_ohlcv_day: pool, day, close, volume_usd (latest fetch wins).
6. stg_coins__market_chart: coin, day, total volume.
7. stg_snapshot__tickers: snapshot day, coin, exchange, pair, 24h volume, stale and anomaly flags, 2% depth.
8. stg_snapshot__exchanges: exchange, centralized flag.
9. stg_snapshot__token_info: snapshot day, network, token address, GeckoTerminal 24h volume across all pools.

Intermediate:
1. int_token_chain_addresses: coin to (network, address), Sunrise mints override CoinGecko where missing.
2. int_universe: tokenized stocks are tracked per real stock: every wrapper of a stock (any issuer, any chain or none) counts, for every stock with at least one Solana wrapper that trades on two or more chains across its wrappers. So Binance's SpaceX bStock (BNB Chain only) counts with SpaceX xStock. Other coins: every coin on Solana plus at least one other chain, any market cap. Plus all Sunrise listings (about 2,800 coins, 1,460 of them stock wrappers for 480 stocks). in_history_set (top 1000 by market cap plus Sunrise, 174 coins) limits the pool candle history pulls to what the API budget allows; the daily 24h snapshot covers the whole universe.
3. int_tracked_pools: top pools per token and network, the list Python uses for OHLCV calls.

5. int_stock_underlying: the real stock behind each tokenized stock wrapper. CoinGecko has no such field, so it is read from the name and symbol: find the issuer from the name (xStocks, Ondo, bStocks, Coinbase, Robinhood, Reality, Backpack, Dinari, ...), remove that issuer's fixed ticker mark (NVDAx, NVDAon, NVDAb, NVDAc, rNVDA), and match issuers with no ticker in the symbol (PreStocks, Tessera, Republic) by company name. Hand fixes go in the seed `stock_underlying_overrides.csv`. Leveraged and inverse ETFs have their own tickers, so they stay separate.
6. int_asset_map: each coin's asset, the page's unit: a stock (all wrappers) or the coin itself.

4. int_token_group: Tokenized stocks, Stablecoins, Other RWA or Crypto, from CoinGecko categories (seed `token_group_categories.csv`) with hand-checked exceptions in `token_group_overrides.csv`.

Marts (tables):
1. dim_token: coin, symbol, group, origin chain, Sunrise listing date, chains.
2. fct_token_chain_volume_daily: grain coin x network x day, DEX volume in USD.
3. fct_token_venue_share_daily: grain coin x day, Solana DEX vs other chains' DEX from pool candles, with CoinGecko's own total kept as context only. DEX only. Today's open candle is left out.
4. agg_token_windows: grain coin, DEX split for the last 30 days, the prior 30 days and the last 90 days, plus the change in Solana's share of DEX volume.
5. agg_token_chain_30d: grain coin x network, DEX volume over the last 30 days with share and rank.
6. agg_sector_share_daily: grain sector x day (token groups plus Sunrise listings and All), Solana DEX vs other DEX volume. The site groups it into daily, weekly or monthly bars.
7. fct_token_venue_24h: grain coin x snapshot day. Solana DEX and other DEX (GeckoTerminal 24h, all pools) and CEX (centralized tickers, no stale or anomaly). All measured, none derived. History starts 3 Dec 2026.
8. fct_token_cex_24h: grain coin x snapshot day x exchange, CEX volume and 2% depth.
9. agg_sector_share_24h: grain sector x snapshot day, the 24h split per sector.
10. fct_token_chain_24h: grain coin x snapshot day x network, GeckoTerminal 24h DEX volume with share and rank.
11. dim_asset, fct_asset_venue_24h, fct_asset_cex_24h, fct_asset_chain_24h: the 24h marts summed per asset, so a stock shows every wrapper together.
12. fct_stock_wrapper_24h: each wrapper's 24h split with its issuer, for the per stock wrapper table.

## Dashboard (web/index.html)

Static page, no framework. Shows the latest 24h snapshot only, until the daily snapshots build a CEX history. It reads `meta.json` fresh, then the other JSON files tagged with the export time, so a new export shows at once. One row per asset: a stock with all its wrappers, or a single coin. Sections: hero (sector chips, 24h split with CEX), tiles and group cards, group filter, detail (24h split, CEX by exchange with depth, DEX by chain, volume by wrapper for stocks), leaderboard. The history marts (DEX candles) are still built for later use. Venue colors are validated for colorblind separation in light and dark mode.

## Why CEX is not derived from total volume (checked 3 Dec 2026)

CoinGecko's total volume equals the sum of its listed tickers minus stale and anomaly tickers and minus some excluded exchanges (NVDAx and HYPE match to the dollar; TSLAx is off by exactly the CoinUp.io ticker). Its DEX part covers only listed pools: for NVDAx on Solana, listed DEXes match GeckoTerminal within 1%, but pump.fun, PumpSwap, Stonkfun and part of Raydium AMM are missing. So total minus GeckoTerminal DEX is not a CEX figure. CEX comes from centralized tickers, which only exist as a 24h snapshot.

## Known limits (shown on the site)

1. DEX volume sums tracked pools only (top pools per chain), so it is a floor.
2. CEX volume exists only from the first daily snapshot (3 Dec 2026). CoinGecko has no per-coin CEX history.
3. Liquidity has no history in the API; we snapshot it daily from the first run.
4. Pools that died before our first snapshot may be missing from history.
5. TAO has no origin chain DEX mapping yet (Bittensor subnet pools are not TAO markets), so its split is Solana vs CEX and other.
6. Total volume points at 00:00 UTC are rolling 24h volume, so they are shifted to the previous day to line up with DEX candles.
7. A few onchain order books are CoinGecko DEX tickers but not GeckoTerminal pools (AlphaX, Dexalot), so their volume is in no bucket. On 3 Dec that was about $150M, mostly stablecoins. Hyperliquid spot and Manifest are covered by GeckoTerminal.
8. The 24h snapshot and DEX candles count different pool sets (all pools vs tracked pools), so 24h DEX numbers run slightly higher than a day of candles.

## Call budget (first full run, 3 Dec 2026)

1. Universe: 174 coins, 966 coin/network pairs, 6,307 tracked pools.
2. Daily run: about 1,700 pool list calls + 6,300 candle calls + 174 total volume calls, about 8k calls a day. Fine on Analyst (500k a month). After the free key ends, a Demo key (10k a month) needs a smaller daily run, for example pools weekly and only the top pools daily.

## Run

1. Local: `make setup`, `make backfill` once, then `make daily`. `make serve` shows the site at localhost:8080.
2. Railway (project liquidity-migration-map, service web): one service built from the Dockerfile, with a volume mounted at `/data` holding `warehouse.duckdb` and the exported JSON in `/data/site`. `server.py` serves the site and runs `pipeline/run.py daily` every day at RUN_AT_UTC (00:20 UTC, 08:20 Manila). Variables: COINGECKO_API_KEY, RUN_AT_UTC.
3. Each run writes `/status.json` (steps, seconds, ok or error). If a step fails, later steps stop and the site keeps serving the last good export.
4. Deploy: `railway up`. The first warehouse was uploaded with `railway volume files upload`, so the backfill did not need to run again.
