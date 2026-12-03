-- Solana's share of trading per sector per day, plus a 7 day rolling version.
-- Sectors are the token groups, plus 'Sunrise listings' (cuts across groups) and 'All'.
-- A day spine fills days where a sector had no rows with zeros, so the 7 day window is always 7 days.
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
),

spine as (
    select s.sector, d.day
    from (select sector, min(day) as first_day from summed group by sector) as s
    inner join (select distinct day from summed) as d on d.day >= s.first_day
),

filled as (
    select
        sp.sector,
        sp.day,
        coalesce(m.solana_dex_volume_usd, 0) as solana_dex_volume_usd,
        coalesce(m.other_dex_volume_usd, 0) as other_dex_volume_usd,
        coalesce(m.cex_and_other_volume_usd, 0) as cex_and_other_volume_usd,
        coalesce(m.total_volume_usd, 0) as total_volume_usd,
        coalesce(m.tokens_with_volume, 0) as tokens_with_volume
    from spine as sp
    left join summed as m on m.sector = sp.sector and m.day = sp.day
),

rolling as (
    select
        *,
        sum(solana_dex_volume_usd) over w as solana_dex_7d,
        sum(other_dex_volume_usd) over w as other_dex_7d,
        sum(total_volume_usd) over w as total_7d
    from filled
    window w as (partition by sector order by day rows between 6 preceding and current row)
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
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd, 0) as solana_share_of_dex,
    solana_dex_7d / nullif(total_7d, 0) as solana_share_of_total_7d,
    solana_dex_7d / nullif(solana_dex_7d + other_dex_7d, 0) as solana_share_of_dex_7d
from rolling
