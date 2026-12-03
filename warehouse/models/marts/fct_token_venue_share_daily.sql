-- Where each coin trades on DEXes, per day: Solana vs every other chain, from daily pool candles.
-- DEX only. CEX volume has no daily history per coin in the API, so it lives in fct_token_venue_24h.
-- coingecko_total_volume_usd is CoinGecko's own total (listed markets only), kept as context, never split.
with dex as (
    select
        coingecko_id,
        day,
        sum(case when network_id = 'solana' then dex_volume_usd else 0 end) as solana_dex_volume_usd,
        sum(case when network_id <> 'solana' then dex_volume_usd else 0 end) as other_dex_volume_usd
    from {{ ref('fct_token_chain_volume_daily') }}
    where day < cast(timezone('UTC', now()) as date)  -- today's candle is still open
    group by coingecko_id, day
)

select
    d.coingecko_id,
    d.day,
    d.solana_dex_volume_usd,
    d.other_dex_volume_usd,
    d.solana_dex_volume_usd + d.other_dex_volume_usd as dex_volume_usd,
    d.solana_dex_volume_usd / nullif(d.solana_dex_volume_usd + d.other_dex_volume_usd, 0) as solana_share_of_dex,
    d.other_dex_volume_usd / nullif(d.solana_dex_volume_usd + d.other_dex_volume_usd, 0) as other_dex_share_of_dex,
    m.total_volume_usd as coingecko_total_volume_usd
from dex as d
inner join {{ ref('int_universe') }} as u on u.coingecko_id = d.coingecko_id
left join {{ ref('stg_coins__market_chart') }} as m on m.coingecko_id = d.coingecko_id and m.day = d.day
