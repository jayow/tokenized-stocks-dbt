-- Real-pool reserves per stock and chain bucket, each pool snapshot day against the one before. Only tokens
-- whose pool list was fetched on both days are compared, so a token missing from one run never shows as a
-- drop. Reserves also move with the token's price (part of a pool is the stock token itself), so a fall of a
-- few percent can be price alone; a large fall means money left the pools.
with days as (
    select snapshot_date, lag(snapshot_date) over (order by snapshot_date) as prev_date
    from (select distinct snapshot_date from {{ ref('int_pool_tokens') }})
),

fetched as (
    select distinct f.snapshot_date, a.coingecko_id, f.network_id
    from {{ ref('stg_onchain__token_pool_fetches') }} as f
    inner join {{ ref('int_token_chain_addresses') }} as a
        on a.network_id = f.network_id and lower(a.token_address) = f.token_address
),

both_days as (
    select d.snapshot_date, d.prev_date, f1.coingecko_id, f1.network_id
    from days as d
    inner join fetched as f1 on f1.snapshot_date = d.snapshot_date
    inner join fetched as f0
        on f0.snapshot_date = d.prev_date and f0.coingecko_id = f1.coingecko_id and f0.network_id = f1.network_id
),

pool_rows as (
    select distinct b.snapshot_date, 'after' as side, m.asset_id, p.network_id, p.pool_address, p.reserve_usd
    from both_days as b
    inner join {{ ref('int_pool_tokens') }} as p
        on p.snapshot_date = b.snapshot_date and p.coingecko_id = b.coingecko_id and p.network_id = b.network_id
    inner join {{ ref('int_asset_map') }} as m on m.coingecko_id = b.coingecko_id
    where p.is_real and not p.is_broken
    union
    select distinct b.snapshot_date, 'before' as side, m.asset_id, p.network_id, p.pool_address, p.reserve_usd
    from both_days as b
    inner join {{ ref('int_pool_tokens') }} as p
        on p.snapshot_date = b.prev_date and p.coingecko_id = b.coingecko_id and p.network_id = b.network_id
    inner join {{ ref('int_asset_map') }} as m on m.coingecko_id = b.coingecko_id
    where p.is_real and not p.is_broken
),

sums as (
    select
        snapshot_date,
        asset_id,
        case when network_id = 'solana' then 'solana_dex' else 'other_dex' end as bucket,
        coalesce(sum(reserve_usd) filter (where side = 'before'), 0) as reserve_before_usd,
        coalesce(sum(reserve_usd) filter (where side = 'after'), 0) as reserve_after_usd,
        count(*) filter (where side = 'before') as pools_before,
        count(*) filter (where side = 'after') as pools_after
    from pool_rows
    group by snapshot_date, asset_id, case when network_id = 'solana' then 'solana_dex' else 'other_dex' end
)

select
    s.snapshot_date,
    d.prev_date,
    s.asset_id,
    s.bucket,
    s.reserve_before_usd,
    s.reserve_after_usd,
    s.reserve_after_usd - s.reserve_before_usd as change_usd,
    case when s.reserve_before_usd > 0 then s.reserve_after_usd / s.reserve_before_usd - 1 end as change_pct,
    s.pools_before,
    s.pools_after
from sums as s
inner join days as d on d.snapshot_date = s.snapshot_date
