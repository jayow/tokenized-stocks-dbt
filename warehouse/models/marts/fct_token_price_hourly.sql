-- Hourly USD price per token, from the hourly candles of real pools where the token is the base token
-- (GeckoTerminal candles price the base token). Volume-weighted across a token's pools and chains.
with base_pools as (
    select distinct network_id, pool_address, coingecko_id
    from {{ ref('int_pool_tokens') }}
    where is_real and not is_broken and is_base
)

select
    b.coingecko_id,
    h.hour_at,
    sum(h.close_price * h.volume_usd) / sum(h.volume_usd) as price_usd,
    sum(h.volume_usd) as volume_usd
from {{ ref('stg_onchain__pool_ohlcv_hour') }} as h
inner join base_pools as b on b.network_id = h.network_id and b.pool_address = h.pool_address
where h.volume_usd > 0 and h.close_price > 0
group by b.coingecko_id, h.hour_at
