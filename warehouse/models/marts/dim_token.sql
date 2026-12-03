-- One row per tracked coin.
-- Names come from the coins list, falling back to markets for coins with no contract address (native coins).
with names as (
    select coingecko_id, max(symbol) as symbol, max(coin_name) as coin_name
    from (
        select coingecko_id, symbol, coin_name from {{ ref('stg_coins__platforms') }}
        union all
        select coingecko_id, symbol, coin_name from {{ ref('stg_coins__markets') }}
    )
    group by coingecko_id
),

networks as (
    select coingecko_id, string_agg(distinct network_id, ',' order by network_id) as networks
    from {{ ref('int_token_chain_addresses') }}
    group by coingecko_id
)

select
    u.coingecko_id,
    n.symbol,
    n.coin_name,
    u.market_cap_rank,
    g.token_group,
    u.is_sunrise_listing,
    u.sunrise_listing_date,
    u.sunrise_origin_chain,
    u.sunrise_bridge_route,
    w.networks
from {{ ref('int_universe') }} as u
left join names as n on n.coingecko_id = u.coingecko_id
left join networks as w on w.coingecko_id = u.coingecko_id
left join {{ ref('int_token_group') }} as g on g.coingecko_id = u.coingecko_id
