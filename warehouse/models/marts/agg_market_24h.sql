-- All tracked stocks together (tokens and assets count only those that traded), per daily 24h snapshot: Solana DEX vs other chains' DEX vs CEX.
with summed as (
    select
        f.snapshot_date,
        max(f.window_end_at) as window_end_at,
        sum(f.solana_dex_volume_usd) as solana_dex_volume_usd,
        sum(f.other_dex_volume_usd) as other_dex_volume_usd,
        sum(f.cex_volume_usd) as cex_volume_usd,
        count(*) filter (where f.solana_dex_volume_usd + f.other_dex_volume_usd + f.cex_volume_usd > 0) as tokens,
        count(distinct d.asset_id) filter (where f.solana_dex_volume_usd + f.other_dex_volume_usd + f.cex_volume_usd > 0) as assets
    from {{ ref('fct_token_venue_24h') }} as f
    inner join {{ ref('dim_token') }} as d using (coingecko_id)
    group by f.snapshot_date
)

select
    *,
    solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd as total_volume_usd,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd, 0) as solana_share,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd, 0) as solana_share_of_dex
from summed
