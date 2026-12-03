-- One row per asset: a stock (all its wrappers together) or a single coin.
with tokens as (
    select d.*, m.asset_id, m.underlying_ticker, m.issuer, m.display_name
    from {{ ref('dim_token') }} as d
    inner join {{ ref('int_asset_map') }} as m using (coingecko_id)
),

networks as (
    select m.asset_id, string_agg(distinct a.network_id, ',' order by a.network_id) as networks
    from {{ ref('int_asset_map') }} as m
    inner join {{ ref('int_token_chain_addresses') }} as a using (coingecko_id)
    group by m.asset_id
)

select
    t.asset_id,
    coalesce(max(t.underlying_ticker), max(t.symbol)) as symbol,
    coalesce(mode(t.display_name), max(t.coin_name)) as coin_name,
    -- A stock is a stock even if one wrapper sits in another CoinGecko category.
    case when max(t.underlying_ticker) is not null then 'Tokenized stocks' else max(t.token_group) end as token_group,
    min(t.market_cap_rank) as market_cap_rank,
    bool_or(t.is_sunrise_listing) as is_sunrise_listing,
    min(t.sunrise_listing_date) as sunrise_listing_date,
    max(t.sunrise_origin_chain) as sunrise_origin_chain,
    max(t.sunrise_bridge_route) as sunrise_bridge_route,
    max(n.networks) as networks,
    count(*) as wrappers,
    string_agg(distinct t.issuer, ', ' order by t.issuer) as issuers
from tokens as t
left join networks as n on n.asset_id = t.asset_id
group by t.asset_id
