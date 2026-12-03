-- Coins we track: on Solana plus at least one other chain and in the top 1000 by market cap,
-- plus every Sunrise listing with an origin chain (Solana-native launches are left out).
with latest_markets as (
    select *
    from {{ ref('stg_coins__markets') }}
    where snapshot_date = (select max(snapshot_date) from {{ ref('stg_coins__markets') }})
),

chains as (
    select
        coingecko_id,
        count(distinct network_id) as network_count,
        max(case when network_id = 'solana' then 1 else 0 end) as on_solana
    from {{ ref('int_token_chain_addresses') }}
    group by coingecko_id
),

sunrise as (
    select coingecko_id, listing_date, origin_chain, bridge_route
    from {{ ref('sunrise_listings') }}
    where coalesce(coingecko_id, '') <> '' and origin_chain <> 'Solana'
)

select
    c.coingecko_id,
    m.market_cap_rank,
    c.network_count,
    s.coingecko_id is not null as is_sunrise_listing,
    s.listing_date as sunrise_listing_date,
    s.origin_chain as sunrise_origin_chain,
    s.bridge_route as sunrise_bridge_route
from chains as c
left join latest_markets as m on m.coingecko_id = c.coingecko_id
left join sunrise as s on s.coingecko_id = c.coingecko_id
where s.coingecko_id is not null
   or (c.on_solana = 1 and c.network_count >= 2 and m.market_cap_rank <= 1000)
