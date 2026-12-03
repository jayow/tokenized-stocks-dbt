-- The real stock (or ETF) behind each tokenized stock token, from CoinGecko's own grouping (/rwas).
-- One row per token. A token listed under two RWA ids keeps the stock entry over the ETF one.
-- Two additions to CoinGecko's grouping:
--   1. A pre-IPO RWA id whose listed stock also exists (anthropic-pre-ipo, spacex-pre-ipo) is folded into
--      that stock, so every token of the same company counts together.
--   2. Issuer token addresses CoinGecko lacks come from the seed issuer_token_addresses (each issuer's own
--      published list, audit of 3 Dec 2026). An address that belongs to a CoinGecko coin on another chain is
--      attached to that coin; the rest get an 'unlisted-' id. Volume still comes from GeckoTerminal by address.
with rwas as (
    select
        coingecko_id,
        rwa_id,
        rwa_symbol,
        rwa_name,
        asset_type,
        case issuer_name
            -- display labels for legal entity names; issuer volumes match the token brands exactly
            when 'BTech Holdings Limited' then 'bStocks (Binance)'
            when 'Robinhood Assets (Jersey) Limited' then 'Robinhood'
            else issuer_name
        end as issuer
    from {{ ref('stg_rwas__tokens') }}
    where asset_type in ('stock', 'etf')
),

stocks as (
    select rwa_id, max(rwa_symbol) as rwa_symbol, max(rwa_name) as rwa_name, max(asset_type) as asset_type
    from rwas
    group by rwa_id
),

tokens as (
    select coingecko_id, rwa_id, issuer, asset_type from rwas
    union all
    select distinct token_id, rwa_id, issuer, 'stock' from {{ ref('issuer_token_addresses') }}
    where token_id like 'unlisted-%'
),

folded as (
    select
        t.coingecko_id,
        case when t.rwa_id like '%-pre-ipo' and b.rwa_id is not null then b.rwa_id else t.rwa_id end as rwa_id,
        t.issuer,
        t.asset_type
    from tokens as t
    left join stocks as b on b.rwa_id = regexp_replace(t.rwa_id, '-pre-ipo$', '')
)

select
    f.coingecko_id,
    f.rwa_id,
    s.rwa_symbol as underlying_ticker,
    s.rwa_name as underlying_name,
    coalesce(s.asset_type, f.asset_type) as asset_type,
    f.issuer
from folded as f
inner join stocks as s on s.rwa_id = f.rwa_id
qualify row_number() over (partition by f.coingecko_id order by f.asset_type desc, f.rwa_id) = 1
