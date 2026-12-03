-- DEX volume per coin and network over the last 30 days, with each network's share and rank.
with anchor as (
    select max(day) as last_day from {{ ref('fct_token_venue_share_daily') }}
),

agg as (
    select f.coingecko_id, f.network_id, sum(f.dex_volume_usd) as dex_volume_30d
    from {{ ref('fct_token_chain_volume_daily') }} as f
    cross join anchor as a
    where f.day > a.last_day - 30 and f.day <= a.last_day
    group by f.coingecko_id, f.network_id
)

select
    agg.coingecko_id,
    agg.network_id,
    n.network_name,
    agg.dex_volume_30d,
    agg.dex_volume_30d / sum(agg.dex_volume_30d) over (partition by agg.coingecko_id) as share_of_dex_30d,
    row_number() over (partition by agg.coingecko_id order by agg.dex_volume_30d desc) as network_rank
from agg
left join {{ ref('stg_onchain__networks') }} as n on n.network_id = agg.network_id
