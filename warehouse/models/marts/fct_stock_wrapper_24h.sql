-- Each token's 24h split, with its issuer and stock, to show whose token trades where.
select
    d.asset_id,
    f.coingecko_id,
    f.snapshot_date,
    d.issuer,
    d.symbol,
    d.coin_name,
    d.networks,
    f.solana_dex_volume_usd,
    f.other_dex_volume_usd,
    f.cex_volume_usd,
    f.total_volume_usd
from {{ ref('fct_token_venue_24h') }} as f
inner join {{ ref('dim_token') }} as d using (coingecko_id)
