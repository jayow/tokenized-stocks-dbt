-- Top 10 holders per token, one row per weekly snapshot, token and rank (GeckoTerminal top_holders).
-- Holders include pools and issuer custody wallets; the API gives no labels for most.
with pages as (
    select
        cast(split_part(request_key, ':', 1) as date) as snapshot_date,
        params ->> 'network' as network_id,
        lower(params ->> 'token') as token_address,
        unnest(json_extract(payload, '$.data.attributes.holders[*]')) as h
    from {{ source('raw', 'token_top_holders') }}
)

select
    snapshot_date,
    network_id,
    token_address,
    cast(h ->> 'rank' as integer) as holder_rank,
    h ->> 'address' as holder_address,
    h ->> 'label' as holder_label,
    cast(h ->> 'percentage' as double) / 100 as share_of_supply,
    cast(h ->> 'value' as double) as value_usd
from pages
qualify row_number() over (partition by snapshot_date, network_id, token_address, cast(h ->> 'rank' as integer)) = 1
