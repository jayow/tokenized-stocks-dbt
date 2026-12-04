-- Tokenized stocks together (tokens and assets count only those that traded), per daily 24h snapshot:
-- Solana DEX vs other chains' DEX vs CEX. Two scopes: 'solana' is every stock with a token on Solana (the
-- site's scope), 'all' is every stock in CoinGecko's grouping, so Solana can be compared with the whole market.
with tokens as (
    select f.*, d.asset_id, a.on_solana
    from {{ ref('fct_token_venue_24h') }} as f
    inner join {{ ref('dim_token') }} as d using (coingecko_id)
    inner join {{ ref('dim_asset') }} as a using (asset_id)
),

scoped as (
    select 'all' as scope, * from tokens
    union all
    select 'solana' as scope, * from tokens where on_solana
),

summed as (
    select
        scope,
        snapshot_date,
        max(window_end_at) as window_end_at,
        sum(solana_dex_volume_usd) as solana_dex_volume_usd,
        sum(other_dex_volume_usd) as other_dex_volume_usd,
        sum(cex_volume_usd) as cex_volume_usd,
        count(*) filter (where solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd > 0) as tokens,
        count(distinct asset_id) filter (where solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd > 0) as assets
    from scoped
    group by scope, snapshot_date
)

select
    *,
    solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd as total_volume_usd,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd, 0) as solana_share,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd, 0) as solana_share_of_dex
from summed
