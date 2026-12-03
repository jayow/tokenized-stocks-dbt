-- One row per snapshot day, coin and market (exchange + pair), from /coins/{id}/tickers.
-- volume_usd is the market's rolling 24h volume at fetch time, as CoinGecko reports it.
with pages as (
    select
        cast(split_part(request_key, ':', 1) as date) as snapshot_date,
        params ->> 'coin' as coingecko_id,
        fetched_at,
        unnest(json_extract(payload, '$.tickers[*]')) as t
    from {{ source('raw', 'coin_tickers') }}
)

select
    snapshot_date,
    coingecko_id,
    fetched_at,
    t -> 'market' ->> 'identifier' as exchange_id,
    t -> 'market' ->> 'name' as exchange_name,
    t ->> 'base' as base,
    t ->> 'target' as target,
    t ->> 'coin_id' as base_coin_id,
    t ->> 'target_coin_id' as target_coin_id,
    cast(t -> 'converted_volume' ->> 'usd' as double) as volume_usd,
    cast(t ->> 'is_stale' as boolean) as is_stale,
    cast(t ->> 'is_anomaly' as boolean) as is_anomaly,
    t ->> 'trust_score' as trust_score,
    cast(t ->> 'bid_ask_spread_percentage' as double) as bid_ask_spread_pct,
    cast(t ->> 'cost_to_move_up_usd' as double) as depth_up_2pct_usd,
    cast(t ->> 'cost_to_move_down_usd' as double) as depth_down_2pct_usd,
    cast(t ->> 'last_traded_at' as timestamp) as last_traded_at
from pages
qualify row_number() over (
    partition by snapshot_date, coingecko_id, t -> 'market' ->> 'identifier', t ->> 'base', t ->> 'target'
    order by fetched_at desc, cast(t -> 'converted_volume' ->> 'usd' as double) desc
) = 1
