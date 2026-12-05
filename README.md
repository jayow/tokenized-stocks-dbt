# Where Tokenized Stocks Trade

A daily dashboard of where every tokenized stock and ETF trades, split into three buckets: Solana DEXes, every other chain's DEXes and CEX order books, with every issuer's token for a stock counted together. SpaceX, for example, is one row covering Binance's bStock, xStocks, Ondo, Robinhood, Coinbase, Backpack and others.

Live: https://web-production-b4ac6e71.up.railway.app · Data model: [/docs](https://web-production-b4ac6e71.up.railway.app/docs)

Built by [Hanyon Analytics](https://hanyon.app) with CoinGecko and GeckoTerminal data, as a dbt portfolio project.

## Why

Tokenized stock dashboards either show onchain data only, or one blended volume number per stock. The question this one answers is the split: for each stock, how much trades on CEXes (and which ones), how much on DEXes (and on which chains), and which issuer's token carries it.

What makes it different:
1. CEX volume is measured from centralized tickers, exchange by exchange, never derived from a total.
2. Every issuer's token of the same stock is counted together, using CoinGecko's own grouping (`/rwas`).
3. Issuers and chains are ranked head to head across all stocks.
4. CEX ±2% order book depth and DEX pool reserves sit side by side per stock.
5. The headline is the whole market and its three buckets. Stocks with and without a Solana token can still be filtered, so "Not on Solana yet" is a measured number, not a guess.

## Findings (snapshot of 3 Dec 2026)

On 4 Dec the whole market was added as a comparison: stocks with a Solana token did $1.68B of the whole market's $1.72B (97.4%, 477 of 599 stocks). The 122 stocks with no Solana token did $44M, led by Binance's BNC ($22M) and QNT ($11M) bStocks.


1. **$1.22B traded in 24h across 379 stocks and ETFs (1,084 tokens).** CEXes did 59% ($721M), DEXes 41% ($502M). Solana DEXes did $160M: 13.1% of all volume, 32% of DEX volume.
2. **One issuer is 41% of the market.** Binance's bStocks did $497M with 0% on Solana. Then Coinbase $190M, Ondo $140M, xStocks $139M (49% on Solana), Robinhood $101M, Backpack $91M (100% on Solana), Reality $63M.
3. **Base leads DEX volume, Solana is close behind.** Base 37.8% of DEX volume across 77 stocks, Solana 31.9% across 182, Robinhood chain 20.0%, BNB Chain 8.9%.
4. **Solana DEXes out-trade every CEX combined on 28 of 379 stocks.** Anthropic is the biggest: $148M in 24h across 10 issuers' tokens, $58M of it on Solana DEXes, mostly Backpack's ANT.
5. **SpaceX trades through 14 issuers' tokens.** $96M in 24h: Solana DEXes 37%, other chains' DEXes 29%, CEXes 34% (Binance alone 52% of the CEX part). Solana holds $5.7M of its pool reserves, against $1.3M of ±2% depth on Binance.

## How it works

```
CoinGecko API ──> Python extract + load ──> DuckDB raw.*  (untouched JSON, idempotent loads)
                                             │
                               dbt-duckdb    ├─> staging       stg_*   one per source
                                             ├─> intermediate  int_*   stock grouping, universe
                                             └─> marts         fct_* / dim_* / agg_*
                                                               │
                                 export.py ──> static JSON ──> web/index.html (no framework)
```

1. **Extract and load (Python, `pipeline/`).** Each API response is saved untouched with its request key, params and fetch time. Re-running a day replaces that day. Python decides what to call from dbt models (the universe comes from `int_universe`), but holds no business logic.
2. **Transform and test (dbt, `warehouse/`).** Staging views unpack the JSON; intermediate models build the stock grouping and the universe; marts hold the facts the site reads. Generic tests cover keys, accepted values, non negative volume and shares that sum to one, plus source freshness.
3. **Serve (Railway).** One service runs the daily pipeline at 00:20 UTC, writes the JSON and the dbt docs to a volume, and serves the site. If a step fails, the site keeps the last good export.

Full design, decisions and limits: [DESIGN.md](DESIGN.md).

## Decisions worth reading

1. **CEX is never total minus DEX.** CoinGecko's total volume only counts listed tickers and misses some DEX pools, so subtracting GeckoTerminal DEX volume from it does not give a CEX figure. CEX comes from centralized tickers only, which exist only as a 24h snapshot, so the pipeline saves one every day.
2. **Grouping by the real stock uses CoinGecko's `/rwas` endpoints**, not name matching. Two legal entity names get readable labels (BTech Holdings is bStocks, Robinhood Assets (Jersey) is Robinhood); their volumes match the token brands exactly. Two additions: a pre-IPO group is folded into the listed stock when both exist (Anthropic, SpaceX), and token addresses that issuers publish but CoinGecko lacks come from the issuers' own lists (`seeds/issuer_token_addresses.csv`: 3,026 addresses from 10 issuers, including Backpack's ANT and xStocks on Monad; see [audit/](audit/README.md)). Their volume is still GeckoTerminal's, by token address; tokens CoinGecko has not listed at all have no CEX figure.
3. **Raw volume, no wash filter.** Some exchanges are known for inflated volume. The data is shown as reported, and the limit is stated.
4. **The whole market is the headline, Solana is one of three buckets.** Every stock and ETF in `/rwas` is tracked. An earlier version led with "stocks that have a Solana token", but those were 98% of the market (5 Dec) while only 9.4% of volume traded on Solana DEXes, so it overstated Solana. The site now leads with the whole market split into Solana DEX, other chains' DEX and CEX; the board can still filter to stocks with or without a Solana token.
5. **Depth and reserves are not converted into each other.** Turning pool reserves into a ±2% depth needs a model, which would be an estimate.

## Run it

```bash
make setup      # venv + dependencies
cp .env.example .env   # add COINGECKO_API_KEY
make backfill   # first run, pages pool history back to creation
make daily      # extract, dbt build + tests, export
make serve      # site at http://localhost:8080
make docs       # dbt docs with the lineage graph
```

Stack: Python 3.12, DuckDB, dbt Core with dbt-duckdb, Railway.

Data provided by [CoinGecko](https://www.coingecko.com/en/api) and [GeckoTerminal](https://www.geckoterminal.com/).
