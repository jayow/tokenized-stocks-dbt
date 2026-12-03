-- Top 1000 coins by market cap, one row per coin per snapshot day.
with pages as (
    select
        cast(split_part(request_key, ':', 1) as date) as snapshot_date,
        fetched_at,
        unnest(json_extract(payload, '$[*]')) as m
    from {{ source('raw', 'coins_markets') }}
)

select
    snapshot_date,
    m ->> 'id' as coingecko_id,
    lower(m ->> 'symbol') as symbol,
    m ->> 'name' as coin_name,
    cast(m ->> 'market_cap_rank' as integer) as market_cap_rank,
    cast(m ->> 'market_cap' as double) as market_cap_usd,
    cast(m ->> 'total_volume' as double) as total_volume_24h_usd,
    fetched_at
from pages
qualify row_number() over (partition by snapshot_date, m ->> 'id' order by fetched_at desc) = 1
