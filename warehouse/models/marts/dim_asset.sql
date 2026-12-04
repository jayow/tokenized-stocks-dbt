-- One row per stock or ETF, with every issuer's token counted together.
with networks as (
    select m.asset_id, string_agg(distinct a.network_id, ',' order by a.network_id) as networks
    from {{ ref('int_asset_map') }} as m
    inner join {{ ref('int_token_chain_addresses') }} as a using (coingecko_id)
    group by m.asset_id
)

select
    m.asset_id,
    max(m.underlying_ticker) as symbol,
    max(m.underlying_name) as coin_name,
    max(m.asset_type) as asset_type,
    -- sector from CoinGecko's own types: a pre-IPO RWA group with no listed stock, an ETF, or a stock
    case when m.asset_id like '%-pre-ipo' then 'Pre-IPO' when max(m.asset_type) = 'etf' then 'ETF' else 'Stock' end as sector,
    max(n.networks) as networks,
    count(*) as wrappers,
    string_agg(distinct m.issuer, ', ' order by m.issuer) as issuers,
    -- the site's scope: the stock has at least one token on Solana, from any issuer
    bool_or(m.stock_on_solana) as on_solana
from {{ ref('int_asset_map') }} as m
left join networks as n on n.asset_id = m.asset_id
group by m.asset_id
