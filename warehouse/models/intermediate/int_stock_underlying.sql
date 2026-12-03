-- The real stock (or ETF) behind each tokenized stock token, from CoinGecko's own grouping (/rwas).
-- One row per token. A token listed under two RWA ids keeps the stock entry over the ETF one.
select
    coingecko_id,
    rwa_id,
    rwa_symbol as underlying_ticker,
    rwa_name as underlying_name,
    asset_type,
    issuer_name as issuer
from {{ ref('stg_rwas__tokens') }}
where asset_type in ('stock', 'etf')
qualify row_number() over (partition by coingecko_id order by asset_type desc, rwa_id) = 1
