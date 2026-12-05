-- How far apart different issuers' tokens of the same stock trade, by US market session, last 28 full UTC days.
-- For each stock and hour with at least two issuers' tokens trading over $500 in that hour, the gap is the
-- highest hourly price over the lowest, minus one. Tokens whose 28-day median price is more than 20% from the
-- stock's typical token price are left out (a different unit, such as a fraction of a share). Some gap is by
-- design: tokens that reinvest dividends drift from those that do not.
with win as (
    select
        cast(max(snapshot_date) as timestamp) as end_at,
        cast(max(snapshot_date) as timestamp) - interval 28 day as start_at
    from {{ ref('int_pool_tokens') }}
),

tp as (
    select m.asset_id, p.coingecko_id, p.hour_at, p.price_usd
    from {{ ref('fct_token_price_hourly') }} as p
    inner join {{ ref('int_asset_map') }} as m on m.coingecko_id = p.coingecko_id
    cross join win as w
    where p.hour_at >= w.start_at and p.hour_at < w.end_at and p.volume_usd >= 500
),

token_med as (
    select asset_id, coingecko_id, median(price_usd) as med from tp group by asset_id, coingecko_id
),

asset_med as (
    select asset_id, median(med) as med from token_med group by asset_id
),

kept as (
    select t.asset_id, t.coingecko_id
    from token_med as t
    inner join asset_med as a on a.asset_id = t.asset_id
    where abs(t.med / a.med - 1) <= 0.2
),

hourly as (
    select tp.asset_id, tp.hour_at, count(*) as tokens, max(tp.price_usd) / min(tp.price_usd) - 1 as gap
    from tp
    inner join kept as k on k.asset_id = tp.asset_id and k.coingecko_id = tp.coingecko_id
    group by tp.asset_id, tp.hour_at
    having count(*) >= 2
),

per_asset as (
    select h.asset_id, s.session, median(h.gap) as median_gap, count(*) as hours, max(h.tokens) as tokens
    from hourly as h
    inner join {{ ref('int_us_market_hours') }} as s on s.hour_at = h.hour_at
    group by h.asset_id, s.session
)

select 'asset' as level, asset_id as key, session, median_gap, hours, tokens, 1 as assets
from per_asset
union all
select 'market' as level, 'all' as key, session, median(median_gap) as median_gap, sum(hours) as hours,
    max(tokens) as tokens, count(*) as assets
from per_asset
where hours >= 10
group by session
