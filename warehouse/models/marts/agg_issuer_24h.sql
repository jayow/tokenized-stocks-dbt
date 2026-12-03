-- Which issuer's tokenized stocks trade where: every wrapper of one issuer (xStocks, Ondo, bStocks, ...)
-- summed per daily 24h snapshot, split into Solana DEX, other chains' DEX and CEX.
with summed as (
    select
        issuer,
        snapshot_date,
        sum(solana_dex_volume_usd) as solana_dex_volume_usd,
        sum(other_dex_volume_usd) as other_dex_volume_usd,
        sum(cex_volume_usd) as cex_volume_usd,
        count(distinct asset_id) filter (where total_volume_usd > 0) as stocks_traded,
        count(*) filter (where total_volume_usd > 0) as wrappers_traded
    from {{ ref('fct_stock_wrapper_24h') }}
    group by issuer, snapshot_date
)

select
    *,
    solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd as total_volume_usd,
    solana_dex_volume_usd / nullif(solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd, 0) as solana_share,
    (solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd)
        / sum(solana_dex_volume_usd + other_dex_volume_usd + cex_volume_usd) over (partition by snapshot_date) as share_of_all
from summed
