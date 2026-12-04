-- Each tracked token's asset: the real stock it belongs to (asset_id = CoinGecko RWA id, e.g. 'spacex').
select
    u.coingecko_id,
    s.rwa_id as asset_id,
    s.underlying_ticker,
    s.underlying_name,
    s.asset_type,
    s.issuer,
    u.stock_on_solana
from {{ ref('int_universe') }} as u
inner join {{ ref('int_stock_underlying') }} as s on s.coingecko_id = u.coingecko_id
