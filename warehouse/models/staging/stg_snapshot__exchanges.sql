-- One row per exchange, latest fetch. is_centralized decides which tickers count as CEX.
select
    request_key as exchange_id,
    payload ->> 'name' as exchange_name,
    cast(payload ->> 'centralized' as boolean) as is_centralized,
    payload ->> 'country' as country,
    cast(payload ->> 'trust_score' as integer) as trust_score,
    fetched_at
from {{ source('raw', 'exchanges') }}
qualify row_number() over (partition by request_key order by fetched_at desc) = 1
