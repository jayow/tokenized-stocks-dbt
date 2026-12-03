-- CEX volume per coin and exchange in the 24h before each snapshot, with 2% order book depth.
-- Same filter as fct_token_venue_24h: centralized exchanges, no stale or anomaly tickers.
select
    k.coingecko_id,
    k.snapshot_date,
    k.exchange_id,
    max(e.exchange_name) as exchange_name,
    sum(coalesce(k.volume_usd, 0)) as volume_usd,
    sum(coalesce(k.depth_up_2pct_usd, 0) + coalesce(k.depth_down_2pct_usd, 0)) as depth_2pct_usd,
    count(*) as markets
from {{ ref('stg_snapshot__tickers') }} as k
inner join {{ ref('stg_snapshot__exchanges') }} as e on e.exchange_id = k.exchange_id
inner join {{ ref('int_universe') }} as u on u.coingecko_id = k.coingecko_id
where e.is_centralized and not k.is_stale and not k.is_anomaly
group by k.coingecko_id, k.snapshot_date, k.exchange_id
