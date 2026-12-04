-- Weekly holder count per token address since launch, from GeckoTerminal's holders chart (one point per week,
-- stamped Monday 00:00 UTC). Latest fetch per token wins.
with latest as (
    select params ->> 'network' as network_id, lower(params ->> 'token') as token_address, fetched_at, payload
    from {{ source('raw', 'token_holders_chart') }}
    qualify row_number() over (partition by request_key order by fetched_at desc) = 1
)

select
    network_id,
    token_address,
    cast(cast(pt ->> 0 as timestamp) as date) as week,
    cast(pt ->> 1 as bigint) as holders,
    fetched_at
from latest, unnest(json_extract(payload, '$.data.attributes.token_holders_list[*]')) as u(pt)
