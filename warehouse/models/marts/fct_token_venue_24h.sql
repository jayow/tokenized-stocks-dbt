-- Where each coin traded in the 24h before each daily snapshot: Solana DEX, other chains' DEX and CEX.
-- Every part is measured, none is derived:
--   DEX: GeckoTerminal rolling 24h volume across all pools of the token's addresses on each network.
--   CEX: CoinGecko tickers on centralized exchanges, without stale or anomaly tickers.
-- The API keeps no history for these, so history starts with the first snapshot (3 Dec 2026).
with addresses as (
    select distinct a.coingecko_id, a.network_id, lower(a.token_address) as token_address
    from {{ ref('int_token_chain_addresses') }} as a
    inner join {{ ref('int_universe') }} as u on u.coingecko_id = a.coingecko_id
),

dex as (
    select
        a.coingecko_id,
        t.snapshot_date,
        max(t.fetched_at) as dex_fetched_at,
        sum(case when t.network_id = 'solana' then t.volume_24h_usd else 0 end) as solana_dex_volume_usd,
        sum(case when t.network_id <> 'solana' then t.volume_24h_usd else 0 end) as other_dex_volume_usd
    from {{ ref('stg_snapshot__token_info') }} as t
    inner join addresses as a on a.network_id = t.network_id and a.token_address = lower(t.token_address)
    group by a.coingecko_id, t.snapshot_date
),

cex as (
    select
        k.coingecko_id,
        k.snapshot_date,
        max(k.fetched_at) as cex_fetched_at,
        sum(coalesce(k.volume_usd, 0)) as cex_volume_usd,
        count(distinct k.exchange_id) as cex_exchanges
    from {{ ref('stg_snapshot__tickers') }} as k
    inner join {{ ref('stg_snapshot__exchanges') }} as e on e.exchange_id = k.exchange_id
    inner join {{ ref('int_universe') }} as u on u.coingecko_id = k.coingecko_id
    where e.is_centralized and not k.is_stale and not k.is_anomaly
    group by k.coingecko_id, k.snapshot_date
),

joined as (
    select
        coalesce(d.coingecko_id, c.coingecko_id) as coingecko_id,
        coalesce(d.snapshot_date, c.snapshot_date) as snapshot_date,
        coalesce(d.solana_dex_volume_usd, 0) as solana_dex_volume_usd,
        coalesce(d.other_dex_volume_usd, 0) as other_dex_volume_usd,
        coalesce(c.cex_volume_usd, 0) as cex_volume_usd,
        coalesce(c.cex_exchanges, 0) as cex_exchanges,
        greatest(d.dex_fetched_at, c.cex_fetched_at) as window_end_at
    from dex as d
    full outer join cex as c on c.coingecko_id = d.coingecko_id and c.snapshot_date = d.snapshot_date
)

select
    *,
    solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd as total_volume_usd,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd, 0) as solana_share,
    other_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd, 0) as other_dex_share,
    cex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd, 0) as cex_share,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd, 0) as solana_share_of_dex
from joined
