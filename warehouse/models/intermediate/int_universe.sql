-- Coins we track: tokenized stocks only. Every wrapper, on any chain or none, of a stock that has at
-- least one Solana wrapper and trades on at least two chains across all its wrappers (int_stock_underlying).
-- So Binance's SpaceX bStock (BNB Chain only) counts with SpaceX xStock (Solana and others).
-- Crypto, stablecoins, other RWA and Sunrise listings were dropped on 3 Dec 2026 to keep the site on one story.
-- in_history_set marks the coins whose pool candle history we pull (top 1000 by market cap); the daily
-- 24h snapshot covers the whole universe.
with latest_markets as (
    select *
    from {{ ref('stg_coins__markets') }}
    where snapshot_date = (select max(snapshot_date) from {{ ref('stg_coins__markets') }})
),

chains as (
    select
        coingecko_id,
        count(distinct network_id) as network_count
    from {{ ref('int_token_chain_addresses') }}
    group by coingecko_id
),

stock_underlyings as (
    select s.underlying_ticker
    from {{ ref('int_stock_underlying') }} as s
    inner join {{ ref('int_token_chain_addresses') }} as a on a.coingecko_id = s.coingecko_id
    group by s.underlying_ticker
    having max(case when a.network_id = 'solana' then 1 else 0 end) = 1
       and count(distinct a.network_id) >= 2
),

stock_wrappers as (
    select s.coingecko_id
    from {{ ref('int_stock_underlying') }} as s
    inner join stock_underlyings as u on u.underlying_ticker = s.underlying_ticker
),

members as (
    select coingecko_id from stock_wrappers
)

select
    m.coingecko_id,
    k.market_cap_rank,
    coalesce(c.network_count, 0) as network_count,
    false as is_sunrise_listing,
    cast(null as date) as sunrise_listing_date,
    cast(null as varchar) as sunrise_origin_chain,
    cast(null as varchar) as sunrise_bridge_route,
    coalesce(k.market_cap_rank <= 1000, false) as in_history_set
from members as m
left join chains as c on c.coingecko_id = m.coingecko_id
left join latest_markets as k on k.coingecko_id = m.coingecko_id
