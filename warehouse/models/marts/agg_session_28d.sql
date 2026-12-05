-- Real-pool DEX volume by US stock market session, over the 28 full UTC days before the latest pool snapshot.
-- Sessions use New York time: 'open' is 9am to 4pm on trading days (the 9am hourly candle includes the half
-- hour before the 9:30 open), 'closed' is the rest of a trading day, 'weekend' is Saturday, Sunday and full-day
-- exchange holidays. Hourly candles only exist for real pools with over $1,000 of 24h volume (about 99.9% of
-- real-pool volume). volume_per_hour divides by calendar hours, so sessions of different length compare fairly.
-- A pool holding two stock tokens counts once in each total.
with win as (
    select
        max(snapshot_date) as snapshot_date,
        cast(max(snapshot_date) as timestamp) as end_at,
        cast(max(snapshot_date) as timestamp) - interval 28 day as start_at
    from {{ ref('int_pool_tokens') }}
),

hours_utc as (
    select unnest(generate_series(start_at, end_at - interval 1 hour, interval 1 hour)) as hour_at
    from win
),

hours_ny as (
    select hour_at, (hour_at at time zone 'UTC') at time zone 'America/New_York' as ny_at
    from hours_utc
),

hours as (
    select
        h.hour_at,
        case
            when isodow(h.ny_at) in (6, 7) or hol.day is not null then 'weekend'
            when hour(h.ny_at) between 9 and 15 then 'open'
            else 'closed'
        end as session
    from hours_ny as h
    left join {{ ref('us_market_holidays') }} as hol on hol.day = cast(h.ny_at as date)
),

session_hours as (
    select session, count(*) as hours from hours group by session
),

pool_assets as (
    select distinct p.network_id, p.pool_address, m.asset_id, d.on_solana
    from {{ ref('int_pool_tokens') }} as p
    inner join {{ ref('int_asset_map') }} as m on m.coingecko_id = p.coingecko_id
    inner join {{ ref('dim_asset') }} as d on d.asset_id = m.asset_id
    where p.is_real and not p.is_broken
),

pools as (
    select network_id, pool_address, bool_or(on_solana) as on_solana
    from pool_assets
    group by network_id, pool_address
),

vol as (
    select
        v.network_id,
        v.pool_address,
        case when v.network_id = 'solana' then 'solana_dex' else 'other_dex' end as bucket,
        h.session,
        v.volume_usd
    from {{ ref('stg_onchain__pool_ohlcv_hour') }} as v
    inner join hours as h on h.hour_at = v.hour_at
),

market as (
    select
        s.scope,
        'market' as level,
        'all' as key,
        v.bucket,
        v.session,
        sum(v.volume_usd) as volume_usd,
        count(distinct v.network_id || ':' || v.pool_address) as pools
    from vol as v
    inner join pools as p on p.network_id = v.network_id and p.pool_address = v.pool_address
    cross join (values ('all'), ('solana')) as s (scope)
    where s.scope = 'all' or p.on_solana
    group by s.scope, v.bucket, v.session
),

asset as (
    select
        'all' as scope,
        'asset' as level,
        a.asset_id as key,
        v.bucket,
        v.session,
        sum(v.volume_usd) as volume_usd,
        count(distinct v.network_id || ':' || v.pool_address) as pools
    from vol as v
    inner join pool_assets as a on a.network_id = v.network_id and a.pool_address = v.pool_address
    group by a.asset_id, v.bucket, v.session
),

levels as (
    select * from market
    union all
    select * from asset
)

select
    w.snapshot_date,
    w.start_at as window_start,
    w.end_at as window_end,
    l.scope,
    l.level,
    l.key,
    l.bucket,
    l.session,
    l.volume_usd,
    l.pools,
    sh.hours,
    l.volume_usd / sh.hours as volume_per_hour
from levels as l
inner join session_hours as sh on sh.session = l.session
cross join win as w
