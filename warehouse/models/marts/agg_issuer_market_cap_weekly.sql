-- Market cap of every issuer's tokens since launch, weekly (CoinGecko market_chart, one coin = one issuer's
-- token across all its chains). Each coin's value is its last daily point in the week; weeks start Monday.
-- Coins CoinGecko has not listed have no market cap history and are not counted.
with weekly_coin as (
    select
        coingecko_id,
        cast(date_trunc('week', day) as date) as week,
        arg_max(market_cap_usd, day) as market_cap_usd
    from {{ ref('stg_coins__market_cap_daily') }}
    where day >= date '2025-01-06'
    group by coingecko_id, cast(date_trunc('week', day) as date)
)

select
    w.week,
    d.issuer,
    sum(w.market_cap_usd) as market_cap_usd,
    count(*) as coins
from weekly_coin as w
inner join {{ ref('dim_token') }} as d on d.coingecko_id = w.coingecko_id
group by w.week, d.issuer
