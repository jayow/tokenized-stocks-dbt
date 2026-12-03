-- Pools that hold a tracked token, one row per snapshot day, queried token and pool.
with pages as (
    select
        cast(split_part(request_key, ':', 1) as date) as snapshot_date,
        params ->> 'network' as network_id,
        params ->> 'token' as token_address,
        fetched_at,
        unnest(json_extract(payload, '$.data[*]')) as p
    from {{ source('raw', 'token_pools') }}
)

select
    snapshot_date,
    network_id,
    token_address,
    p -> 'attributes' ->> 'address' as pool_address,
    p -> 'attributes' ->> 'name' as pool_name,
    p -> 'relationships' -> 'dex' -> 'data' ->> 'id' as dex_id,
    p -> 'relationships' -> 'base_token' -> 'data' ->> 'id' as base_token_id,
    p -> 'relationships' -> 'quote_token' -> 'data' ->> 'id' as quote_token_id,
    cast(p -> 'attributes' ->> 'pool_created_at' as timestamp) as pool_created_at,
    cast(p -> 'attributes' ->> 'reserve_in_usd' as double) as reserve_usd,
    cast(p -> 'attributes' -> 'volume_usd' ->> 'h24' as double) as volume_24h_usd,
    fetched_at
from pages
qualify row_number() over (
    partition by snapshot_date, network_id, token_address, p -> 'attributes' ->> 'address'
    order by fetched_at desc
) = 1
