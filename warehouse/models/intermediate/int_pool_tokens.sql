-- Every pool that holds a tracked token, one row per snapshot day, pool and tracked token in it (a pool of two
-- stock tokens, like QQQ / SPY, gives one row for each). is_real marks a market a holder could actually sell
-- into: the other token is a stablecoin or native coin (seed quote_assets) or another tracked stock token.
-- Pools against anything else, mostly memecoins launched against a stock token, are not real.
-- is_broken marks a pool whose reported reserves exceed twice the stock token's fully diluted value, which
-- cannot happen (one SLVon pool reported $3e38). Reserves count only when is_real and not is_broken.
with pools as (
    select
        snapshot_date,
        network_id,
        pool_address,
        any_value(pool_name) as pool_name,
        any_value(dex_id) as dex_id,
        max(reserve_usd) as reserve_usd,
        max(volume_24h_usd) as volume_24h_usd,
        lower(substr(any_value(base_token_id), length(network_id) + 2)) as base_address,
        lower(substr(any_value(quote_token_id), length(network_id) + 2)) as quote_address
    from {{ ref('stg_onchain__token_pools') }}
    group by snapshot_date, network_id, pool_address
),

sides as (
    select *, base_address as token_address, quote_address as other_address from pools
    union all
    select *, quote_address as token_address, base_address as other_address from pools
),

tracked as (
    select distinct a.coingecko_id, a.network_id, lower(a.token_address) as token_address
    from {{ ref('int_token_chain_addresses') }} as a
    inner join {{ ref('int_universe') }} as u on u.coingecko_id = a.coingecko_id
),

quotes as (
    select distinct n.network_id, lower(p.token_address) as token_address
    from {{ ref('stg_coins__platforms') }} as p
    inner join {{ ref('stg_onchain__networks') }} as n on n.platform_id = p.platform_id
    inner join {{ ref('quote_assets') }} as q on q.coingecko_id = p.coingecko_id
),

caps as (
    select snapshot_date, network_id, lower(token_address) as token_address,
        greatest(coalesce(fdv_usd, 0), coalesce(market_cap_usd, 0)) as cap_usd
    from {{ ref('stg_snapshot__token_info') }}
)

select
    s.snapshot_date,
    s.network_id,
    s.pool_address,
    any_value(s.pool_name) as pool_name,
    any_value(s.dex_id) as dex_id,
    t.coingecko_id,
    max(s.reserve_usd) as reserve_usd,
    max(s.volume_24h_usd) as volume_24h_usd,
    bool_or(s.token_address = s.base_address) as is_base,
    bool_or(q.token_address is not null or o.token_address is not null) as is_real,
    coalesce(bool_or(c.cap_usd > 0 and s.reserve_usd > 2 * c.cap_usd), false) as is_broken
from sides as s
inner join tracked as t on t.network_id = s.network_id and t.token_address = s.token_address
left join quotes as q on q.network_id = s.network_id and q.token_address = s.other_address
left join tracked as o on o.network_id = s.network_id and o.token_address = s.other_address
left join caps as c on c.snapshot_date = s.snapshot_date and c.network_id = s.network_id and c.token_address = s.token_address
group by s.snapshot_date, s.network_id, s.pool_address, t.coingecko_id
