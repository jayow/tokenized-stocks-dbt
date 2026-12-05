-- Latest 300 trades per pool (GeckoTerminal pool trades), latest fetch per pool only.
with pages as (
    select
        params ->> 'network' as network_id,
        params ->> 'pool' as pool_address,
        fetched_at,
        unnest(json_extract(payload, '$.data[*]')) as t
    from {{ source('raw', 'pool_trades') }}
)

select
    network_id,
    pool_address,
    t -> 'attributes' ->> 'tx_hash' as tx_hash,
    cast(t -> 'attributes' ->> 'block_timestamp' as timestamp) as traded_at,
    t -> 'attributes' ->> 'kind' as kind,
    cast(t -> 'attributes' ->> 'volume_in_usd' as double) as volume_usd,
    coalesce(cast(t -> 'attributes' ->> 'is_anomalous' as boolean), false) as is_anomalous,
    fetched_at
from pages
qualify row_number() over (partition by network_id, pool_address, t ->> 'id' order by fetched_at desc) = 1
