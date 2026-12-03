-- Per coin: venue split over the last 30 days, the 30 days before that, and the last 90 days,
-- anchored on the latest day in the data. This is what the leaderboard and movers list read.
with anchor as (
    select max(day) as last_day from {{ ref('fct_token_venue_share_daily') }}
),

windowed as (
    select
        f.*,
        case
            when f.day > a.last_day - 30 then 'last_30d'
            when f.day > a.last_day - 60 then 'prior_30d'
        end as window_30,
        f.day > a.last_day - 90 as in_last_90d
    from {{ ref('fct_token_venue_share_daily') }} as f
    cross join anchor as a
),

agg as (
    select
        coingecko_id,
        sum(case when window_30 = 'last_30d' then solana_dex_volume_usd else 0 end) as solana_dex_30d,
        sum(case when window_30 = 'last_30d' then other_dex_volume_usd else 0 end) as other_dex_30d,
        sum(case when window_30 = 'last_30d' then cex_and_other_volume_usd else 0 end) as cex_and_other_30d,
        sum(case when window_30 = 'last_30d' then total_volume_usd else 0 end) as total_30d,
        sum(case when window_30 = 'prior_30d' then solana_dex_volume_usd else 0 end) as solana_dex_prior_30d,
        sum(case when window_30 = 'prior_30d' then other_dex_volume_usd else 0 end) as other_dex_prior_30d,
        sum(case when window_30 = 'prior_30d' then total_volume_usd else 0 end) as total_prior_30d,
        sum(case when in_last_90d then solana_dex_volume_usd else 0 end) as solana_dex_90d,
        sum(case when in_last_90d then other_dex_volume_usd else 0 end) as other_dex_90d,
        sum(case when in_last_90d then total_volume_usd else 0 end) as total_90d
    from windowed
    group by coingecko_id
)

select
    agg.*,
    solana_dex_30d / nullif(solana_dex_30d + other_dex_30d, 0) as solana_share_of_dex_30d,
    solana_dex_prior_30d / nullif(solana_dex_prior_30d + other_dex_prior_30d, 0) as solana_share_of_dex_prior_30d,
    solana_dex_30d / nullif(solana_dex_30d + other_dex_30d, 0)
        - solana_dex_prior_30d / nullif(solana_dex_prior_30d + other_dex_prior_30d, 0) as solana_share_of_dex_change,
    solana_dex_30d / nullif(total_30d, 0) as solana_share_of_total_30d,
    solana_dex_prior_30d / nullif(total_prior_30d, 0) as solana_share_of_total_prior_30d,
    solana_dex_30d / nullif(total_30d, 0) - solana_dex_prior_30d / nullif(total_prior_30d, 0) as solana_share_of_total_change,
    cex_and_other_30d / nullif(total_30d, 0) as cex_and_other_share_30d,
    solana_dex_90d / nullif(solana_dex_90d + other_dex_90d, 0) as solana_share_of_dex_90d,
    (select last_day from anchor) as as_of_day
from agg
