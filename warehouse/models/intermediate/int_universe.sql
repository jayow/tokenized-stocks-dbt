-- Tokens we track: every token, on any chain or none, of every stock or ETF in CoinGecko's /rwas grouping.
-- The site's scope is stocks with a Solana token (stock_on_solana); the rest are tracked so Solana can be
-- compared with the whole market. Grouping comes from CoinGecko, so Binance's SpaceX bStock (BNB Chain
-- only) counts with SpaceX xStock (Solana and others) and the stock is on Solana.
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

solana_stocks as (
    select distinct s.rwa_id
    from {{ ref('int_stock_underlying') }} as s
    inner join {{ ref('int_token_chain_addresses') }} as a on a.coingecko_id = s.coingecko_id
    where a.network_id = 'solana'
)

select
    s.coingecko_id,
    s.rwa_id,
    k.market_cap_rank,
    coalesce(c.network_count, 0) as network_count,
    t.rwa_id is not null as stock_on_solana,
    coalesce(k.market_cap_rank <= 1000, false) as in_history_set
from {{ ref('int_stock_underlying') }} as s
left join solana_stocks as t on t.rwa_id = s.rwa_id
left join chains as c on c.coingecko_id = s.coingecko_id
left join latest_markets as k on k.coingecko_id = s.coingecko_id
