-- One row per token, daily snapshot and venue bucket (solana_dex, other_dex, cex), with three measures:
--   volume_usd     24h volume (fct_token_venue_24h)
--   liquidity_usd  DEX: reserves in real pools (int_pool_tokens, is_real and not is_broken);
--                  CEX: ±2% order book depth, both sides (fct_token_cex_24h). Different measures, never converted.
--   holders        latest weekly holder count on or before the snapshot, summed over the token's addresses
--                  on Solana or on other chains. No holders for CEX.
with buckets as (
    select unnest(['solana_dex', 'other_dex', 'cex']) as bucket
),

volume as (
    select coingecko_id, snapshot_date, b.bucket,
        case b.bucket when 'solana_dex' then solana_dex_volume_usd when 'other_dex' then other_dex_volume_usd
            else cex_volume_usd end as volume_usd
    from {{ ref('fct_token_venue_24h') }}, buckets as b
),

reserves as (
    select coingecko_id, snapshot_date,
        case when network_id = 'solana' then 'solana_dex' else 'other_dex' end as bucket,
        sum(reserve_usd) as liquidity_usd,
        count(*) as real_pools
    from {{ ref('int_pool_tokens') }}
    where is_real and not is_broken
    group by all
),

depth as (
    select coingecko_id, snapshot_date, 'cex' as bucket, sum(depth_2pct_usd) as liquidity_usd
    from {{ ref('fct_token_cex_24h') }}
    group by all
),

holders_latest as (
    select coingecko_id, snapshot_date, bucket, sum(holders) as holders
    from (
        select v.coingecko_id, v.snapshot_date, h.network_id, h.holders,
            case when h.network_id = 'solana' then 'solana_dex' else 'other_dex' end as bucket
        from (select distinct coingecko_id, snapshot_date from {{ ref('fct_token_venue_24h') }}) as v
        inner join {{ ref('fct_token_holders_weekly') }} as h
            on h.coingecko_id = v.coingecko_id and h.week <= v.snapshot_date
        qualify row_number() over (partition by v.coingecko_id, v.snapshot_date, h.network_id order by h.week desc) = 1
    )
    group by all
)

select
    v.snapshot_date,
    v.coingecko_id,
    v.bucket,
    v.volume_usd,
    coalesce(r.liquidity_usd, d.liquidity_usd, 0) as liquidity_usd,
    r.real_pools,
    h.holders
from volume as v
left join reserves as r using (coingecko_id, snapshot_date, bucket)
left join depth as d using (coingecko_id, snapshot_date, bucket)
left join holders_latest as h using (coingecko_id, snapshot_date, bucket)
