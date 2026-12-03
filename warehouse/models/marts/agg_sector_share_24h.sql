-- Solana DEX vs other chains' DEX vs CEX per sector, for each daily 24h snapshot.
-- Sectors are the token groups, plus 'Sunrise listings' (cuts across groups) and 'All'.
with snap as (
    -- Groups come from the asset (every stock wrapper counts as a stock); Sunrise from the token itself.
    select f.*, a.asset_id, a.token_group, d.is_sunrise_listing
    from {{ ref('fct_token_venue_24h') }} as f
    inner join {{ ref('int_asset_map') }} as m using (coingecko_id)
    inner join {{ ref('dim_asset') }} as a using (asset_id)
    inner join {{ ref('dim_token') }} as d on d.coingecko_id = f.coingecko_id
),

by_sector as (
    select token_group as sector, asset_id, snapshot_date, window_end_at, solana_dex_volume_usd, other_dex_volume_usd, cex_volume_usd from snap
    union all
    select 'Sunrise listings', asset_id, snapshot_date, window_end_at, solana_dex_volume_usd, other_dex_volume_usd, cex_volume_usd from snap where is_sunrise_listing
    union all
    select 'All', asset_id, snapshot_date, window_end_at, solana_dex_volume_usd, other_dex_volume_usd, cex_volume_usd from snap
),

summed as (
    select
        sector,
        snapshot_date,
        max(window_end_at) as window_end_at,
        sum(solana_dex_volume_usd) as solana_dex_volume_usd,
        sum(other_dex_volume_usd) as other_dex_volume_usd,
        sum(cex_volume_usd) as cex_volume_usd,
        count(*) as tokens,
        count(distinct asset_id) as assets
    from by_sector
    group by sector, snapshot_date
)

select
    *,
    solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd as total_volume_usd,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd, 0) as solana_share,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd, 0) as solana_share_of_dex
from summed
