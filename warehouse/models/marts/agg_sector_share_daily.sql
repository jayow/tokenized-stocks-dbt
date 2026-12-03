-- Solana's share of trading per sector per day.
-- Sectors are the token groups, plus 'Sunrise listings' (cuts across groups) and 'All'.
with daily as (
    select f.*, d.token_group, d.is_sunrise_listing
    from {{ ref('fct_token_venue_share_daily') }} as f
    inner join {{ ref('dim_token') }} as d using (coingecko_id)
),

by_sector as (
    select token_group as sector, day, solana_dex_volume_usd, other_dex_volume_usd, cex_and_other_volume_usd, total_volume_usd from daily
    union all
    select 'Sunrise listings', day, solana_dex_volume_usd, other_dex_volume_usd, cex_and_other_volume_usd, total_volume_usd from daily where is_sunrise_listing
    union all
    select 'All', day, solana_dex_volume_usd, other_dex_volume_usd, cex_and_other_volume_usd, total_volume_usd from daily
),

summed as (
    select
        sector,
        day,
        sum(solana_dex_volume_usd) as solana_dex_volume_usd,
        sum(other_dex_volume_usd) as other_dex_volume_usd,
        sum(cex_and_other_volume_usd) as cex_and_other_volume_usd,
        sum(total_volume_usd) as total_volume_usd,
        count(*) as tokens_with_volume
    from by_sector
    group by sector, day
)

select
    sector,
    day,
    solana_dex_volume_usd,
    other_dex_volume_usd,
    cex_and_other_volume_usd,
    total_volume_usd,
    tokens_with_volume,
    solana_dex_volume_usd / nullif(total_volume_usd, 0) as solana_share_of_total,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd, 0) as solana_share_of_dex
from summed
