# Coverage audit, 3 Dec 2026

Question: does CoinGecko's `/rwas` grouping hold every tokenized stock token that trades? Each issuer's own
published token list was compared, address by address, with CoinGecko's coin platforms. Tokens CoinGecko lacks
were then priced on GeckoTerminal (24h volume across all pools).

| Issuer | Official source | Addresses | Missing from CoinGecko | Their 24h DEX volume |
|---|---|---|---|---|
| Backpack Securities | sunrise.xyz/markets | 94 | 27 | $56.6M (ANT $55.6M) → **added** (seed) |
| xStocks | xstocks.fi products data | 1,520 | 683 | $4k |
| bStocks (Binance) | Binance public coin config API | 122 | 3 | $942 |
| Coinbase | api.coinbase.com/v1/tokenized-stocks | 478 | 229 (242 never minted) | $0 |
| Robinhood (Robinhood Chain) | api.robinhood.com/rhj/assets | 205 | 2 | $0 |
| Ondo Global Markets | docs.ondo.finance address CSV | 1,472 | 2 | $0 |
| Dinari | app.dinari.com market API | 8,437 | 7,351 | $0 |
| Securitize | stocks.securitize.io | 51 | 43 | $0 |
| EQX | Hyperliquid spotMeta (deployer eqx) | 24 | 0 | |
| PreStocks | prestocks.com/products | 15 | 7 | $1.13M, all private companies with no listed stock (Zipline, Higgsfield, ...) |
| Reality | realityfinance.xyz API | 3,787 | 1,517 | $0 |
| Anchored | docs.anchored.finance | 480 | 1 | $0 |
| ST0x | github.com/S01-Issuer/st0x.deploy | 768 | 747 | $39k ($22k maps to a tracked stock) |
| Stove (DEX share tokens) | proto.stove.finance API | 2,796 | 2,445 | $0 |
| Tessera | tessera.pe app | 3 | 0 | |

## Second pass: every chain, every issuer

xStocks were first compared on Solana only. On all 12 chains in its list, CoinGecko lacks 9,158 xStocks addresses;
the ones with volume are on Monad ($2.1M: NVDAx, TSLAx, QQQx, EWYx), TON and X Layer.

Added to `warehouse/seeds/issuer_token_addresses.csv`: every official address GeckoTerminal tracks whose stock maps to
a CoinGecko RWA id (3,001 rows from 9 issuers, plus the 25 Backpack tokens). When the same address belongs to a
CoinGecko coin on another chain it is attached to that coin, so ticker data is kept.

Wrappers (added in a third pass): wrapped xStocks (ERC-4626, `asset()`) and Few Wrapped tokens (`token()`) were found by
GeckoTerminal search on 11 chains, and each one's underlying was read onchain. 109 wrap a tracked stock token and were added:
88 wrapped xStocks ($17.4M on 3 Dec, led by wANTx on Monad and X Layer), 10 Few Wrapped Ondo, 11 Few Wrapped bStocks.
115 lookalikes whose `asset()` call reverts (about $3 of volume) and Few Wrapped crypto tokens were left out.

Still not counted (about $1.16M a day, under 0.1% of volume):
1. PreStocks private companies with no listed stock (Zipline, Higgsfield: $1.13M).
2. ST0x tokens with no CoinGecko stock to map to ($17k) and a few xStocks non-US names ($6k).
3. Lookalike tokens at addresses no issuer publishes (left out on purpose).

Universe (4 Dec): the tracked set used to need a Solana token and tokens on 2+ chains. The 2+ chains rule dropped
7 Solana-only stocks ($0.31M on 4 Dec: Neuralink, Kalshi, Polymarket, Anduril, Oura, two Backpack names), so it was
removed. Every stock and ETF in `/rwas` is now tracked; stocks with no Solana token ($44M, 122 stocks on 4 Dec) are the
whole market comparison, not part of the Solana scope. Zipline and Higgsfield (PreStocks, $1.13M) have no `/rwas` entry,
so they stay out until CoinGecko groups them.

Also folded: CoinGecko's separate pre-IPO groups into the listed stock (Anthropic, SpaceX).

Not checked: Robinhood's ~2,000 older Arbitrum tokens (no official list; needs an explorer API key),
Republic (site blocks automated reads), OpenStock (site not found), Securitize's SECZ on Avalanche.

Files: `coverage_2026-12-03.csv` (Backpack and xStocks, first pass), `issuers_missing_2026-12-03.csv`
(every other missing token that GeckoTerminal knows, with its volume and reserves).
