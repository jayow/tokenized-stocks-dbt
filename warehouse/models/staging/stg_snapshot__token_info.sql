-- One row per snapshot day, network and token address: GeckoTerminal's rolling 24h volume across all pools.
-- Batch calls return a list in data, single-token fallback calls return one object.
with src as (
    select
        cast(split_part(request_key, ':', 1) as date) as snapshot_date,
        params ->> 'network' as network_id,
        fetched_at,
        request_key,
        payload
    from {{ source('raw', 'onchain_token_info') }}
),

tokens as (
    select snapshot_date, network_id, fetched_at, unnest(json_extract(payload, '$.data[*]')) as d
    from src where request_key like '%:multi:%'
    union all
    select snapshot_date, network_id, fetched_at, payload -> 'data' as d
    from src where request_key not like '%:multi:%'
)

select
    snapshot_date,
    network_id,
    d -> 'attributes' ->> 'address' as token_address,
    d -> 'attributes' ->> 'symbol' as symbol,
    cast(d -> 'attributes' -> 'volume_usd' ->> 'h24' as double) as volume_24h_usd,
    cast(d -> 'attributes' ->> 'total_reserve_in_usd' as double) as reserve_usd,
    try_cast(d -> 'attributes' ->> 'fdv_usd' as double) as fdv_usd,
    try_cast(d -> 'attributes' ->> 'market_cap_usd' as double) as market_cap_usd,
    fetched_at
from tokens
qualify row_number() over (
    partition by snapshot_date, network_id, d -> 'attributes' ->> 'address' order by fetched_at desc
) = 1
