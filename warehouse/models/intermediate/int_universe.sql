-- Tokens we track: every token, on any chain or none, of a stock or ETF that has at least one Solana token
-- and whose tokens span at least two chains. Grouping comes from CoinGecko (/rwas), so Binance's SpaceX
-- bStock (BNB Chain only) counts with SpaceX xStock (Solana and others).
-- in_history_set marks the tokens whose pool candle history we pull (top 1000 by market cap); the daily
-- 24h snapshot covers the whole universe.
with latest_markets as (
    select *
    from {{ ref('stg_coins__markets') }}
    where snapshot_date = (select max(snapshot_date) from {{ ref('stg_coins__markets') }})
),

chains as (
    select coingecko_id, count(distinct network_id) as network_count
    from {{ ref('int_token_chain_addresses') }}
    group by coingecko_id
),

tracked_stocks as (
    select s.rwa_id
    from {{ ref('int_stock_underlying') }} as s
    inner join {{ ref('int_token_chain_addresses') }} as a on a.coingecko_id = s.coingecko_id
    group by s.rwa_id
    having max(case when a.network_id = 'solana' then 1 else 0 end) = 1
       and count(distinct a.network_id) >= 2
)

select
    s.coingecko_id,
    s.rwa_id,
    k.market_cap_rank,
    coalesce(c.network_count, 0) as network_count,
    coalesce(k.market_cap_rank <= 1000, false) as in_history_set
from {{ ref('int_stock_underlying') }} as s
inner join tracked_stocks as t on t.rwa_id = s.rwa_id
left join chains as c on c.coingecko_id = s.coingecko_id
left join latest_markets as k on k.coingecko_id = s.coingecko_id
