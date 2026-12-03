-- One row per coin and chain where the coin has a contract address.
with coins as (
    select unnest(json_extract(payload, '$[*]')) as coin
    from {{ source('raw', 'coins_list') }}
    where request_key = 'latest'
),

platforms as (
    select
        coin ->> 'id' as coingecko_id,
        lower(coin ->> 'symbol') as symbol,
        coin ->> 'name' as coin_name,
        coin -> 'platforms' as platforms,
        unnest(json_keys(coin -> 'platforms')) as platform_id
    from coins
)

select
    coingecko_id,
    symbol,
    coin_name,
    platform_id,
    json_extract_string(platforms, '$."' || platform_id || '"') as token_address
from platforms
where platform_id <> ''
  and coalesce(json_extract_string(platforms, '$."' || platform_id || '"'), '') <> ''
