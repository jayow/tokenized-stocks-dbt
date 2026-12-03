-- DEX volume per asset and network, every wrapper together, with share and rank.
with agg as (
    select m.asset_id, c.snapshot_date, c.network_id, max(c.network_name) as network_name, sum(c.dex_volume_usd) as dex_volume_usd
    from {{ ref('fct_token_chain_24h') }} as c
    inner join {{ ref('int_asset_map') }} as m using (coingecko_id)
    group by m.asset_id, c.snapshot_date, c.network_id
)

select
    *,
    dex_volume_usd / sum(dex_volume_usd) over (partition by asset_id, snapshot_date) as share_of_dex,
    row_number() over (partition by asset_id, snapshot_date order by dex_volume_usd desc, network_id) as network_rank
from agg
