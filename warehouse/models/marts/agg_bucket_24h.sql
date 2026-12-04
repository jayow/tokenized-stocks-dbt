-- Volume, liquidity and holders per venue bucket, rolled up per daily snapshot at four levels: the whole
-- market, each sector, each issuer and each stock (asset). Two scopes: 'solana' (stocks with a Solana token,
-- the site's scope) and 'all' (whole market).
-- DEX liquidity counts each real pool once per group, so a pool of two stock tokens (QQQ / SPY) is not
-- double counted in the market or sector total. CEX liquidity is ±2% depth summed over tokens and exchanges.
-- Holders are summed token holder accounts: a wallet holding two tokens of one stock counts twice.
with dims as (
    select t.coingecko_id, t.asset_id, t.issuer, a.sector, a.on_solana
    from {{ ref('dim_token') }} as t
    inner join {{ ref('dim_asset') }} as a using (asset_id)
),

tokens as (
    select f.*, d.asset_id, d.issuer, d.sector, d.on_solana
    from {{ ref('fct_token_bucket_24h') }} as f
    inner join dims as d using (coingecko_id)
),

-- Two separate unnests (a single select would zip them instead of crossing them).
token_levels as (
    select s.*, unnest([{'level': 'market', 'key': 'all'}, {'level': 'sector', 'key': s.sector},
                        {'level': 'issuer', 'key': s.issuer}, {'level': 'asset', 'key': s.asset_id}]) as lk
    from (select t.*, unnest(case when t.on_solana then ['all', 'solana'] else ['all'] end) as scope from tokens as t) as s
),

token_agg as (
    select
        snapshot_date, scope, lk.level as level, lk.key as key, bucket,
        sum(volume_usd) as volume_usd,
        sum(liquidity_usd) filter (where bucket = 'cex') as cex_depth_usd,
        sum(holders) as holders,
        count(*) filter (where volume_usd > 0) as tokens_traded,
        count(distinct asset_id) filter (where volume_usd > 0) as assets_traded
    from token_levels
    group by all
),

pools as (
    select p.snapshot_date, p.network_id, p.pool_address, p.reserve_usd,
        case when p.network_id = 'solana' then 'solana_dex' else 'other_dex' end as bucket,
        d.asset_id, d.issuer, d.sector, d.on_solana
    from {{ ref('int_pool_tokens') }} as p
    inner join dims as d using (coingecko_id)
    where p.is_real and not p.is_broken
),

pool_levels as (
    select distinct snapshot_date, scope, lk.level as level, lk.key as key, bucket, network_id, pool_address, reserve_usd
    from (
        select s.*, unnest([{'level': 'market', 'key': 'all'}, {'level': 'sector', 'key': s.sector},
                            {'level': 'issuer', 'key': s.issuer}, {'level': 'asset', 'key': s.asset_id}]) as lk
        from (select p.*, unnest(case when p.on_solana then ['all', 'solana'] else ['all'] end) as scope from pools as p) as s
    )
),

pool_agg as (
    select snapshot_date, scope, level, key, bucket, sum(reserve_usd) as reserve_usd, count(*) as real_pools
    from pool_levels
    group by all
)

select
    t.snapshot_date,
    t.scope,
    t.level,
    t.key,
    t.bucket,
    t.volume_usd,
    case when t.bucket = 'cex' then coalesce(t.cex_depth_usd, 0) else coalesce(p.reserve_usd, 0) end as liquidity_usd,
    case when t.bucket = 'cex' then '±2% depth' else 'real pool reserves' end as liquidity_measure,
    p.real_pools,
    t.holders,
    t.tokens_traded,
    t.assets_traded
from token_agg as t
left join pool_agg as p using (snapshot_date, scope, level, key, bucket)
