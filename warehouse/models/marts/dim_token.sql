-- One row per tracked token (one issuer's version of one stock).
-- Names come from the coins list, falling back to markets for tokens with no contract address.
with names as (
    select coingecko_id, max(symbol) as symbol, max(coin_name) as coin_name
    from (
        select coingecko_id, symbol, coin_name from {{ ref('stg_coins__platforms') }}
        union all
        select coingecko_id, symbol, coin_name from {{ ref('stg_coins__markets') }}
        union all
        select distinct t.token_id, t.symbol, s.underlying_name || ' (' || t.issuer || ', not on CoinGecko yet)'
        from {{ ref('issuer_token_addresses') }} as t
        inner join {{ ref('int_stock_underlying') }} as s on s.coingecko_id = t.token_id
        where t.token_id like 'unlisted-%'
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
    m.asset_id,
    m.issuer,
    m.asset_type,
    u.market_cap_rank,
    w.networks
from {{ ref('int_universe') }} as u
inner join {{ ref('int_asset_map') }} as m on m.coingecko_id = u.coingecko_id
left join names as n on n.coingecko_id = u.coingecko_id
left join networks as w on w.coingecko_id = u.coingecko_id
