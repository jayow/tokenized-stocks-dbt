# Where Tokenized Stocks Trade

A daily dashboard of where tokenized stocks actually trade: CEX order books, Solana DEXes and every other chain's DEXes, with every issuer's token for a stock counted together. SpaceX, for example, is one row covering Binance's bStock, xStocks, Ondo, Robinhood, Coinbase, Backpack and others.

Live: https://web-production-b4ac6e71.up.railway.app · Data model: [/docs](https://web-production-b4ac6e71.up.railway.app/docs)

Built by [Hanyon Analytics](https://hanyon.app) with CoinGecko and GeckoTerminal data, as a dbt portfolio project.

## Why

Tokenized stock dashboards either show onchain data only, or one blended volume number per stock. The question this one answers is the split: for each stock, how much trades on CEXes (and which ones), how much on DEXes (and on which chains), and which issuer's token carries it.

What makes it different:
1. CEX volume is measured from centralized tickers, exchange by exchange, never derived from a total.
2. Every issuer's token of the same stock is counted together, using CoinGecko's own grouping (`/rwas`).
3. Issuers and chains are ranked head to head across all stocks.
4. CEX ±2% order book depth and DEX pool reserves sit side by side per stock.

## Findings (snapshot of 3 Dec 2026)

1. **$1.17B traded in 24h across 372 stocks and ETFs (1,055 tokens).** CEXes did 62% ($721M), DEXes 38% ($444M). Solana DEXes did $102M: 8.8% of all volume, 23% of DEX volume.
2. **One issuer is 43% of the market.** Binance's bStocks did $497M with 0% on Solana. Then Coinbase $190M, Ondo $140M, xStocks $139M (49% on Solana), Robinhood $101M, Reality $63M, Backpack $34M (100% on Solana).
3. **Base leads DEX volume, Solana covers the most stocks.** Base 42.7% of DEX volume across 77 stocks, Solana 23.0% across 167, Robinhood chain 22.6%, BNB Chain 10.0%.
4. **Solana DEXes out-trade every CEX combined on 20 of 372 stocks.** Solana is the top DEX chain for 49 of 359 stocks with DEX volume.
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
2. **Grouping by the real stock uses CoinGecko's `/rwas` endpoints**, not name matching. Two legal entity names get readable labels (BTech Holdings is bStocks, Robinhood Assets (Jersey) is Robinhood); their volumes match the token brands exactly.
3. **Raw volume, no wash filter.** Some exchanges are known for inflated volume. The data is shown as reported, and the limit is stated.
4. **Depth and reserves are not converted into each other.** Turning pool reserves into a ±2% depth needs a model, which would be an estimate.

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
