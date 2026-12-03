-- Coins we track.
--   Tokenized stocks: every wrapper, on any chain or none, of a stock that has at least one Solana wrapper
--     and trades on at least two chains across all its wrappers (int_stock_underlying). So Binance's
--     SpaceX bStock (BNB Chain only) counts with SpaceX xStock (Solana and others).
--   Everything else: every coin on Solana plus at least one other chain, any market cap.
--   Plus every Sunrise listing with an origin chain (Solana-native launches are left out).
-- in_history_set marks the coins whose pool candle history we pull (top 1000 by market cap and
-- Sunrise listings). Pulling candles for every pool of every coin would exceed the API budget;
-- the daily 24h snapshot covers the whole universe.
with latest_markets as (
    select *
    from {{ ref('stg_coins__markets') }}
    where snapshot_date = (select max(snapshot_date) from {{ ref('stg_coins__markets') }})
),

chains as (
    select
        coingecko_id,
        count(distinct network_id) as network_count,
        max(case when network_id = 'solana' then 1 else 0 end) as on_solana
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

sunrise as (
    select coingecko_id, listing_date, origin_chain, bridge_route
    from {{ ref('sunrise_listings') }}
    where coalesce(coingecko_id, '') <> '' and origin_chain <> 'Solana'
),

members as (
    select coingecko_id from stock_wrappers
    union
    select c.coingecko_id
    from chains as c
    where c.on_solana = 1 and c.network_count >= 2
      and c.coingecko_id not in (select coingecko_id from {{ ref('int_stock_underlying') }})
    union
    select coingecko_id from sunrise
)

select
    m.coingecko_id,
    k.market_cap_rank,
    coalesce(c.network_count, 0) as network_count,
    s.coingecko_id is not null as is_sunrise_listing,
    s.listing_date as sunrise_listing_date,
    s.origin_chain as sunrise_origin_chain,
    s.bridge_route as sunrise_bridge_route,
    s.coingecko_id is not null or coalesce(k.market_cap_rank <= 1000, false) as in_history_set
from members as m
left join chains as c on c.coingecko_id = m.coingecko_id
left join latest_markets as k on k.coingecko_id = m.coingecko_id
left join sunrise as s on s.coingecko_id = m.coingecko_id
