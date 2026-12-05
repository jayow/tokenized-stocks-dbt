-- Pools whose daily history we pull. A pool is tracked once it ranks in the top 10 by 24h volume
-- or top 5 by liquidity for its coin and network on any snapshot day, and it stays tracked,
-- so a pool that later fades keeps its history. Since 5 Dec 2026 every real pool (int_pool_tokens) with over
-- $1,000 of 24h volume on any snapshot day is tracked too, for every stock, so DEX history covers the whole market.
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
),

ranked as (
    select coingecko_id, network_id, pool_address, pool_name, dex_id, pool_created_at, snapshot_date
    from pools
    where volume_rank <= 10 or liquidity_rank <= 5
),

real_pools as (
    select r.coingecko_id, r.network_id, r.pool_address, r.pool_name, r.dex_id, p.pool_created_at, r.snapshot_date
    from {{ ref('int_pool_tokens') }} as r
    left join {{ ref('stg_onchain__token_pools') }} as p
        on p.network_id = r.network_id and p.pool_address = r.pool_address and p.snapshot_date = r.snapshot_date
    where r.is_real and not r.is_broken and r.volume_24h_usd > 1000
),

both_sets as (
    select * from ranked
    union all
    select * from real_pools
)

select
    coingecko_id,
    network_id,
    pool_address,
    max(pool_name) as pool_name,
    max(dex_id) as dex_id,
    min(pool_created_at) as pool_created_at,
    min(snapshot_date) as first_tracked_date
from both_sets
group by coingecko_id, network_id, pool_address
