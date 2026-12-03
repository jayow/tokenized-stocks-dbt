-- fct_token_venue_24h summed per asset: for a stock, every wrapper on every chain and exchange together.
with summed as (
    select
        m.asset_id,
        f.snapshot_date,
        max(f.window_end_at) as window_end_at,
        sum(f.solana_dex_volume_usd) as solana_dex_volume_usd,
        sum(f.other_dex_volume_usd) as other_dex_volume_usd,
        sum(f.cex_volume_usd) as cex_volume_usd,
        count(*) as wrappers_traded
    from {{ ref('fct_token_venue_24h') }} as f
    inner join {{ ref('int_asset_map') }} as m using (coingecko_id)
    group by m.asset_id, f.snapshot_date
),

exchanges as (
    select m.asset_id, c.snapshot_date, count(distinct c.exchange_id) as cex_exchanges
    from {{ ref('fct_token_cex_24h') }} as c
    inner join {{ ref('int_asset_map') }} as m using (coingecko_id)
    where c.volume_usd > 0
    group by m.asset_id, c.snapshot_date
)

select
    s.*,
    coalesce(e.cex_exchanges, 0) as cex_exchanges,
    s.solana_dex_volume_usd + s.other_dex_volume_usd + s.cex_volume_usd as total_volume_usd,
    s.solana_dex_volume_usd / nullif(s.solana_dex_volume_usd + s.other_dex_volume_usd + s.cex_volume_usd, 0) as solana_share,
    s.other_dex_volume_usd / nullif(s.solana_dex_volume_usd + s.other_dex_volume_usd + s.cex_volume_usd, 0) as other_dex_share,
    s.cex_volume_usd / nullif(s.solana_dex_volume_usd + s.other_dex_volume_usd + s.cex_volume_usd, 0) as cex_share,
    s.solana_dex_volume_usd / nullif(s.solana_dex_volume_usd + s.other_dex_volume_usd, 0) as solana_share_of_dex
from summed as s
left join exchanges as e on e.asset_id = s.asset_id and e.snapshot_date = s.snapshot_date
