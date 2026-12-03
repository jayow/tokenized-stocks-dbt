-- DEX volume of all tracked tokenized stocks per chain and daily 24h snapshot, with share of DEX volume and rank.
with summed as (
    select
        network_id,
        snapshot_date,
        max(network_name) as network_name,
        sum(dex_volume_usd) as dex_volume_usd,
        count(distinct asset_id) as stocks_traded
    from {{ ref('fct_asset_chain_24h') }}
    group by network_id, snapshot_date
)

select
    *,
    dex_volume_usd / sum(dex_volume_usd) over (partition by snapshot_date) as share_of_dex,
    row_number() over (partition by snapshot_date order by dex_volume_usd desc, network_id) as network_rank
from summed
