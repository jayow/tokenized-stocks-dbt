-- DEX volume per coin, network and daily snapshot: GeckoTerminal 24h volume across all pools,
-- and pool reserves, with each network's share of the coin's DEX volume and its rank.
with addresses as (
    select distinct a.coingecko_id, a.network_id, lower(a.token_address) as token_address
    from {{ ref('int_token_chain_addresses') }} as a
    inner join {{ ref('int_universe') }} as u on u.coingecko_id = a.coingecko_id
),

agg as (
    select a.coingecko_id, t.snapshot_date, t.network_id, sum(t.volume_24h_usd) as dex_volume_usd,
        sum(t.reserve_usd) as reserve_usd
    from {{ ref('stg_snapshot__token_info') }} as t
    inner join addresses as a on a.network_id = t.network_id and a.token_address = lower(t.token_address)
    group by a.coingecko_id, t.snapshot_date, t.network_id
    having sum(t.volume_24h_usd) > 0 or sum(t.reserve_usd) > 0
)

select
    agg.coingecko_id,
    agg.snapshot_date,
    agg.network_id,
    n.network_name,
    agg.dex_volume_usd,
    agg.reserve_usd,
    agg.dex_volume_usd / nullif(sum(agg.dex_volume_usd) over (partition by agg.coingecko_id, agg.snapshot_date), 0) as share_of_dex,
    row_number() over (partition by agg.coingecko_id, agg.snapshot_date order by agg.dex_volume_usd desc) as network_rank
from agg
left join {{ ref('stg_onchain__networks') }} as n on n.network_id = agg.network_id
