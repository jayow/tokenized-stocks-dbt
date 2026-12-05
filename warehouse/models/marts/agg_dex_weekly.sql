-- Weekly DEX volume of tokenized stocks since 2025, by chain and by issuer, from daily pool candles of real
-- pools (stablecoin, native coin or stock token on the other side). Weeks start Monday (UTC) and only full
-- weeks before the latest pool snapshot are kept. A pool counts once per chain and once per issuer.
-- Coverage: pools seen in the daily pool snapshots since 3 Dec 2026, so pools that closed before then are
-- missing and older weeks are a floor, not a total. CEX volume has no history in the API.
with snap as (
    select max(snapshot_date) as snapshot_date from {{ ref('int_pool_tokens') }}
),

pool_issuers as (
    select distinct p.network_id, p.pool_address, d.issuer
    from {{ ref('int_pool_tokens') }} as p
    inner join {{ ref('dim_token') }} as d on d.coingecko_id = p.coingecko_id
    where p.is_real and not p.is_broken
),

real_pools as (
    select distinct network_id, pool_address from pool_issuers
),

daily as (
    select o.network_id, o.pool_address, cast(date_trunc('week', o.day) as date) as week, o.volume_usd
    from {{ ref('stg_onchain__pool_ohlcv_day') }} as o
    inner join real_pools as r on r.network_id = o.network_id and r.pool_address = o.pool_address
    cross join snap as s
    where o.day >= date '2025-01-06'
      and cast(date_trunc('week', o.day) as date) + interval 7 day <= s.snapshot_date
      and o.volume_usd > 0
),

by_chain as (
    select week, 'chain' as level, network_id as key, sum(volume_usd) as volume_usd,
        count(distinct pool_address) as pools
    from daily
    group by week, network_id
),

by_issuer as (
    select d.week, 'issuer' as level, i.issuer as key, sum(d.volume_usd) as volume_usd,
        count(distinct d.network_id || ':' || d.pool_address) as pools
    from daily as d
    inner join pool_issuers as i on i.network_id = d.network_id and i.pool_address = d.pool_address
    group by d.week, i.issuer
)

select * from by_chain
union all
select * from by_issuer
