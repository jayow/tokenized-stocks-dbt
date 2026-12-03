-- GeckoTerminal network ids with their CoinGecko asset platform id.
with rows_ as (
    select unnest(json_extract(payload, '$.data[*]')) as n
    from {{ source('raw', 'onchain_networks') }}
)

select distinct
    n ->> 'id' as network_id,
    n -> 'attributes' ->> 'name' as network_name,
    nullif(n -> 'attributes' ->> 'coingecko_asset_platform_id', '') as platform_id
from rows_
