-- Pools whose daily history we pull. A pool is tracked once it ranks in the top 10 by 24h volume
-- or top 5 by liquidity for its coin and network on any snapshot day, and it stays tracked,
-- so a pool that later fades keeps its history.
with pools as (
    select
        a.coingecko_id,
        p.network_id,
        p.pool_address,
        p.pool_name,
        p.dex_id,
        p.pool_created_at,
        p.snapshot_date,
        row_number() over (
            partition by a.coingecko_id, p.network_id, p.snapshot_date order by p.volume_24h_usd desc nulls last
        ) as volume_rank,
        row_number() over (
            partition by a.coingecko_id, p.network_id, p.snapshot_date order by p.reserve_usd desc nulls last
        ) as liquidity_rank
    from {{ ref('stg_onchain__token_pools') }} as p
    inner join {{ ref('int_token_chain_addresses') }} as a
        on a.network_id = p.network_id and a.token_address = p.token_address
    inner join {{ ref('int_universe') }} as u on u.coingecko_id = a.coingecko_id and u.in_history_set
)

select
    coingecko_id,
    network_id,
    pool_address,
    max(pool_name) as pool_name,
    max(dex_id) as dex_id,
    min(pool_created_at) as pool_created_at,
    min(snapshot_date) as first_tracked_date
from pools
where volume_rank <= 10 or liquidity_rank <= 5
group by coingecko_id, network_id, pool_address
