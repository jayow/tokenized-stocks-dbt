-- Each tokenized stock wrapper's 24h split, to show which issuer's token trades where.
select
    m.asset_id,
    f.coingecko_id,
    f.snapshot_date,
    m.issuer,
    d.symbol,
    d.coin_name,
    d.networks,
    f.solana_dex_volume_usd,
    f.other_dex_volume_usd,
    f.cex_volume_usd,
    f.total_volume_usd
from {{ ref('fct_token_venue_24h') }} as f
inner join {{ ref('int_asset_map') }} as m using (coingecko_id)
inner join {{ ref('dim_token') }} as d using (coingecko_id)
where m.underlying_ticker is not null
