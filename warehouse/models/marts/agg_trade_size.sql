-- Trade size mix on real pools, from each pool's latest 300 trades (GeckoTerminal pool trades; anomalous
-- trades dropped). For busy pools 300 trades cover less than an hour, so this is a recent sample per pool, not a
-- 24h total: every pool weighs the same number of trades. A pool holding two stock tokens counts once.
with pools as (
    select distinct
        network_id,
        pool_address,
        case when network_id = 'solana' then 'solana_dex' else 'other_dex' end as bucket
    from {{ ref('int_pool_tokens') }}
    where is_real and not is_broken
),

t as (
    select
        p.bucket,
        x.network_id,
        x.pool_address,
        x.volume_usd,
        case
            when x.volume_usd < 100 then 1
            when x.volume_usd < 1000 then 2
            when x.volume_usd < 10000 then 3
            when x.volume_usd < 100000 then 4
            else 5
        end as band
    from {{ ref('stg_onchain__pool_trades') }} as x
    inner join pools as p on p.network_id = x.network_id and p.pool_address = x.pool_address
    where not x.is_anomalous and x.volume_usd > 0
),

both_buckets as (
    select bucket, network_id, pool_address, volume_usd, band from t
    union all
    select 'all_dex' as bucket, network_id, pool_address, volume_usd, band from t
)

select
    bucket,
    band,
    case band when 1 then 'Under $100' when 2 then '$100 to $1K' when 3 then '$1K to $10K'
        when 4 then '$10K to $100K' else '$100K and up' end as band_label,
    count(*) as trades,
    sum(volume_usd) as volume_usd,
    count(distinct network_id || ':' || pool_address) as pools
from both_buckets
group by bucket, band
