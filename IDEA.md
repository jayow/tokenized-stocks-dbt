# Liquidity Migration Map

Track: Analytics, Data & Media (Long Tail hackathon). Status: idea, picked 2 Dec 2026.

## One line

For tokens that live on several chains, show which chain is winning their trading and liquidity over time, and which tokens are moving to Solana.

## Why it fits

1. Needs cross chain data joined with Solana onchain data, which CoinGecko has and Dune analysts can't easily get.
2. Pro Solana story: "which tokens are moving to Solana, and from where".
3. Useful for projects deciding where to deploy liquidity, and traders picking the deepest venue.
4. Volume history can be rebuilt from pool OHLCV (back to 2021 on Analyst).

## Data path

1. `/coins/{id}` platforms: contract address per chain.
2. `/onchain/networks/{network}/tokens/{address}/pools`: pools, liquidity, volume per chain.
3. `/onchain/networks/{network}/pools/{address}/ohlcv/day`: volume history per pool.
4. `/coins/megafilter` or categories: pick the universe of multichain tokens.
5. Daily snapshots of liquidity from day one (no liquidity history in the API).

## First probe (2 Dec, free public API, no key)

1. RENDER: Ethereum liq $672k, vol24h $59k (pool since 2021). Solana liq $581k, vol24h $83k (pool since Feb 2024). Solana already does more volume with less liquidity.
2. Free API hit rate limit (429) after a few calls. Full test needs the Analyst key.

## Key test (2 Dec, Analyst key, ~290 calls used)

1. Key works: 500 RPM, 500k monthly calls.
2. `/coins/list?include_platform=true` (1 call): 21,104 coins; 7,029 have a Solana address; 1,908 of those also live on another chain. Many are bridged long tail (TON, Mantle, Ink, X Layer).
3. Top 1,000 by market cap: 155 coins are on Solana plus another chain with onchain data.
4. `/onchain/networks` gives `coingecko_asset_platform_id`, so platform to network mapping is automatic (200 networks mapped). Saved in data/platform_to_network.json.
5. Solana share of DEX volume (24h, top 20 pools per chain), sample: RENDER 58%, INJ 52%, USDY 60%, USD1 40%, PYUSD 18%, EURC 16%, USDC 7%, USDT 6%, LINK 1%, AAVE 1%, ENA 0.5%.
6. Pool daily OHLCV pages back with before_timestamp: RENDER ETH pool to at least Nov 2022 (stopped at 8 pages). 6 months per call.
7. RENDER monthly volume, top pool only: Solana beats Ethereum every month Jun to Nov 2026 (Oct: $10.0M vs $4.2M).

Caveats found:
1. `reserve_in_usd` is the whole pool (both sides), so liquidity share is inflated for tokens paired with big assets (USDC showed 97% Solana liquidity). Use volume as the main metric; treat liquidity as approximate or halve two sided pools.
2. Some coins (BUIDL, USTB, JAAA, USYC) have no DEX pools at all; filter them out.
3. Volume history must be summed over each chain's top pools; one call per pool per 6 months.

## Competitor check (2 Dec)

1. Sunrise (sunrise.xyz, app.sunrise.xyz): markets list and token pages show Solana-only stats (mcap, liquidity, 24h volume, holders, Solana pairs). No origin chain or CEX comparison.
2. Blockworks Sunrise analytics (blockworks.com/analytics/sunrise): Solana-side supply, volume, liquidity, holders for ~250 Sunrise tokens; Solana vs CEX chart for HYPE only.
3. Sunrise hackathon "Migration Readiness Analyzer": forward looking score (should a token migrate), not tracking.
4. Gap: per token share across Solana vs origin chain vs CEX, over time since listing day, ranked.
5. Mapping fix: docs.sunrise.xyz/resources/listed-assets.md lists official Solana mint, origin chain, bridge route and listing date. CoinGecko coins/list lacks Solana addresses for many of these (HYPE, MON, SUI). Sunrise API also has a List tokens endpoint.

## CoinGecko RWA coverage gap (3 Dec)

1. Backpack Securities is a CoinGecko RWA issuer (backpack-securities-ecosystem) with 78 tokens.
2. Sunrise lists 94 Backpack stocks; 27 are missing from CoinGecko, incl. ANT (top Sunrise listing, ~$50M 24h), MSFT, NFLX, TSM, BLK, ARM, ABNB, CRWV, IONQ, RIOT, IREN.
3. No Backpack token appears in /coins/list/new (window 11 Nov to 2 Dec), so recent listings look pending.
4. CoinGecko Anthropic RWA 24h volume $78.9M excludes Backpack ANT (~$30M on Solana).
5. Our tool fills this by joining Sunrise mints with GeckoTerminal pool data. Mention kindly in the submission feedback field.

## Open questions

1. Platform name to onchain network id mapping (ethereum to eth, binance-smart-chain to bsc, etc).
2. Only top 20 pools per token per page; check paging.
3. How many coins have a Solana address plus at least one other chain.
