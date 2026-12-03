-- All tracked stocks together per day, from daily pool candles: Solana DEX vs other chains' DEX. DEX only.
-- History layer: built for a later history view, not shown on the site yet.
with summed as (
    select
        day,
        sum(solana_dex_volume_usd) as solana_dex_volume_usd,
        sum(other_dex_volume_usd) as other_dex_volume_usd,
        count(*) as tokens_with_volume
    from {{ ref('fct_token_venue_share_daily') }}
    group by day
)

select
    *,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd, 0) as solana_share_of_dex
from summed
