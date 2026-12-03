-- Where each coin trades, per day: Solana DEX, other chain DEX, and CEX plus untracked venues.
-- CEX and other = total volume across all venues minus tracked DEX volume, so it is derived.
-- When tracked DEX volume exceeds the reported total (data timing differences), CEX and other
-- is set to 0, the total becomes the DEX sum, and the row is flagged.
with dex as (
    select
        coingecko_id,
        day,
        sum(case when network_id = 'solana' then dex_volume_usd else 0 end) as solana_dex_volume_usd,
        sum(case when network_id <> 'solana' then dex_volume_usd else 0 end) as other_dex_volume_usd
    from {{ ref('fct_token_chain_volume_daily') }}
    group by coingecko_id, day
),

joined as (
    select
        m.coingecko_id,
        m.day,
        coalesce(d.solana_dex_volume_usd, 0) as solana_dex_volume_usd,
        coalesce(d.other_dex_volume_usd, 0) as other_dex_volume_usd,
        m.total_volume_usd as reported_total_volume_usd
    from {{ ref('stg_coins__market_chart') }} as m
    inner join {{ ref('int_universe') }} as u on u.coingecko_id = m.coingecko_id
    left join dex as d on d.coingecko_id = m.coingecko_id and d.day = m.day
    where m.total_volume_usd > 0
),

with_cex as (
    select
        *,
        greatest(reported_total_volume_usd - solana_dex_volume_usd - other_dex_volume_usd, 0) as cex_and_other_volume_usd
    from joined
),

totals as (
    select
        *,
        solana_dex_volume_usd + other_dex_volume_usd + cex_and_other_volume_usd as total_volume_usd
    from with_cex
)

select
    coingecko_id,
    day,
    solana_dex_volume_usd,
    other_dex_volume_usd,
    cex_and_other_volume_usd,
    total_volume_usd,
    solana_dex_volume_usd / total_volume_usd as solana_share,
    other_dex_volume_usd / total_volume_usd as other_dex_share,
    cex_and_other_volume_usd / total_volume_usd as cex_and_other_share,
    reported_total_volume_usd < solana_dex_volume_usd + other_dex_volume_usd as dex_exceeds_reported_total
from totals
