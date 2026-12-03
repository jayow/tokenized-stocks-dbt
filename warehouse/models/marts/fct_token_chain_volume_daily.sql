-- DEX volume per coin, network and day, summed over tracked pools.
select
    t.coingecko_id,
    t.network_id,
    o.day,
    sum(o.volume_usd) as dex_volume_usd,
    count(distinct t.pool_address) as pools_with_volume
from {{ ref('int_tracked_pools') }} as t
inner join {{ ref('stg_onchain__pool_ohlcv_day') }} as o
    on o.network_id = t.network_id and o.pool_address = t.pool_address
where o.volume_usd > 0
group by t.coingecko_id, t.network_id, o.day
