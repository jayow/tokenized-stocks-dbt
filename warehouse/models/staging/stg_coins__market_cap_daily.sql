-- Daily market cap per coin since launch (CoinGecko /coins/{id}/market_chart, interval=daily).
-- A point stamped 00:00 UTC on day D is the market cap at that moment; it is kept as day D. The live "now"
-- point is dropped. Zero points (before a coin had a supply) are dropped.
with points as (
    select
        request_key as coingecko_id,
        unnest(json_extract(payload, '$.market_caps[*]')) as v
    from {{ source('raw', 'coin_market_chart') }}
),

typed as (
    select
        coingecko_id,
        epoch_ms(cast(v ->> 0 as bigint)) as point_ts,
        cast(v ->> 1 as double) as market_cap_usd
    from points
)

select
    coingecko_id,
    cast(point_ts as date) as day,
    market_cap_usd
from typed
where point_ts = date_trunc('day', point_ts) and market_cap_usd > 0
qualify row_number() over (partition by coingecko_id, cast(point_ts as date) order by point_ts) = 1
