-- Daily candles per pool. Pages overlap, so the most recent fetch wins for each day.
-- ohlcv_list rows are [unix_seconds, open, high, low, close, volume_usd]; the timestamp is the UTC day start.
with pages as (
    select
        params ->> 'network' as network_id,
        params ->> 'pool' as pool_address,
        fetched_at,
        unnest(json_extract(payload, '$.data.attributes.ohlcv_list[*]')) as c
    from {{ source('raw', 'pool_ohlcv_day') }}
)

select
    network_id,
    pool_address,
    cast(epoch_ms(cast(c ->> 0 as bigint) * 1000) as date) as day,
    cast(c ->> 4 as double) as close_price,
    cast(c ->> 5 as double) as volume_usd,
    fetched_at
from pages
qualify row_number() over (
    partition by network_id, pool_address, cast(epoch_ms(cast(c ->> 0 as bigint) * 1000) as date)
    order by fetched_at desc
) = 1
