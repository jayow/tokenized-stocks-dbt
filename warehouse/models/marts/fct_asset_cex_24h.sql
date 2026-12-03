-- CEX volume and 2% depth per asset and exchange, every wrapper together.
select
    m.asset_id,
    c.snapshot_date,
    c.exchange_id,
    max(c.exchange_name) as exchange_name,
    sum(c.volume_usd) as volume_usd,
    sum(c.depth_2pct_usd) as depth_2pct_usd,
    sum(c.markets) as markets
from {{ ref('fct_token_cex_24h') }} as c
inner join {{ ref('int_asset_map') }} as m using (coingecko_id)
group by m.asset_id, c.snapshot_date, c.exchange_id
