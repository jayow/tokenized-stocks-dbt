-- Total 24h volume across all venues (CEX + DEX), daily.
-- A point stamped 00:00 UTC on day D is the rolling 24h volume ending then, so it belongs to day D - 1.
-- Points not at midnight (the live "now" point) are partial and dropped.
with points as (
    select
        request_key as coingecko_id,
        fetched_at,
        unnest(json_extract(payload, '$.total_volumes[*]')) as v
    from {{ source('raw', 'coin_market_chart') }}
),

typed as (
    select
        coingecko_id,
        epoch_ms(cast(v ->> 0 as bigint)) as point_ts,
        cast(v ->> 1 as double) as total_volume_usd
    from points
)

select
    coingecko_id,
    cast(point_ts as date) - 1 as day,
    total_volume_usd
from typed
where point_ts = date_trunc('day', point_ts)
qualify row_number() over (partition by coingecko_id, cast(point_ts as date) order by point_ts) = 1
