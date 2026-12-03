-- CoinGecko's own grouping of tokenized stocks: one row per (stock or ETF, token).
-- Every issuer's token of the same stock shares one rwa_id (SpaceX: bStocks, xStocks, Ondo, Robinhood, ...).
with latest as (
    select payload
    from {{ source('raw', 'rwa_tokens') }}
    qualify row_number() over (partition by request_key order by fetched_at desc) = 1
)

select
    payload ->> 'id' as rwa_id,
    payload ->> 'name' as rwa_name,
    upper(payload ->> 'symbol') as rwa_symbol,
    payload ->> 'asset_type' as asset_type,
    t ->> 'id' as coingecko_id,
    t ->> 'symbol' as token_symbol,
    t ->> 'name' as token_name,
    t -> 'issuer_details' ->> 'id' as issuer_id,
    t -> 'issuer_details' ->> 'name' as issuer_name
from latest, unnest(json_extract(payload, '$.tokens[*]')) as u(t)
