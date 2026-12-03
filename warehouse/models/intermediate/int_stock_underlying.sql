-- Which real stock (or ETF, or private company) each tokenized stock wrapper tracks.
-- CoinGecko has no underlying field, so it is read from the wrapper's name and symbol:
--   1. The issuer is found from the name (xStocks, Ondo, bStocks, Coinbase, Robinhood, Reality, ...).
--   2. Each issuer adds a fixed mark to the stock ticker (NVDAx, NVDAon, NVDAb, NVDAc, rNVDA), which is removed.
--   3. Issuers with no ticker in the symbol (PreStocks, Tessera, Republic, ...) are matched by company name
--      to the ticker most other issuers use for that name; with no match, the name itself is the key.
-- Hand-checked exceptions go in the seed stock_underlying_overrides.csv.
-- Leveraged and inverse ETFs have their own tickers (SOXL, SNXX), so they stay separate from the stock.
with stocks as (
    select coingecko_id, max(coin_name) as coin_name, lower(max(symbol)) as symbol
    from {{ ref('stg_coins__category_members') }} as m
    inner join {{ ref('token_group_categories') }} as g on g.category_id = m.category_id
    where g.token_group = 'Tokenized stocks'
    group by coingecko_id
),

issuer as (
    select
        *,
        case
            when coin_name like '%xStock%' then 'xStocks'
            when coin_name like '%(Ondo Tokenized%' then 'Ondo'
            when coin_name like '%(bStocks%' then 'bStocks'
            when coin_name like '%(Coinbase Tokenized%' then 'Coinbase'
            when coin_name like '%Robinhood Token%' then 'Robinhood'
            when coin_name like '%(Reality)%' or coingecko_id like '%reality%' then 'Reality'
            when coin_name like '%(Backpack Securities)%' then 'Backpack'
            when coin_name like '%(Securitize Tokenized%' then 'Securitize'
            when coin_name like '%(Dinari Tokenized%' then 'Dinari'
            when coin_name like '%(EQX Tokenized%' then 'EQX'
            when coin_name like '% aStock' then 'aStock'
            when coin_name like '%(Anchored Tokenized%' then 'Anchored'
            when coin_name like 'Backed %' or coin_name like 'Wrapped Backed %' then 'Backed'
            when coin_name like '%ST0x%' then 'ST0x'
            when coin_name like '%PreStocks%' then 'PreStocks'
            when coin_name like '%Pre-IPO%' then 'Pre-IPO'
            else 'Other'
        end as issuer
    from stocks
),

parsed as (
    select
        *,
        case issuer
            when 'xStocks' then regexp_replace(symbol, 'x$', '')
            when 'Ondo' then regexp_replace(symbol, 'on$', '')
            when 'bStocks' then regexp_replace(symbol, 'b$', '')
            when 'Coinbase' then regexp_replace(symbol, 'c$', '')
            when 'Reality' then regexp_replace(symbol, '^r', '')
            when 'EQX' then regexp_replace(symbol, '^eq', '')
            when 'aStock' then regexp_replace(symbol, '^a', '')
            when 'Anchored' then regexp_replace(symbol, '^a', '')
            when 'Backed' then regexp_replace(symbol, '^w?b', '')
            when 'ST0x' then regexp_replace(symbol, '^wt', '')
            when 'Robinhood' then symbol
            when 'Backpack' then symbol
            when 'Securitize' then symbol
            when 'Dinari' then symbol
        end as symbol_ticker,
        -- Company name without the issuer label, for display.
        trim(regexp_replace(coin_name, '\s*(\(.*\)|xStock.*|•.*|PreStocks.*|aStock.*|ST0x.*|Tokenized (Stock|Shares).*)$', '')) as display_name,
        -- Same, lower case and without legal suffixes, for matching across issuers.
        trim(regexp_replace(regexp_replace(regexp_replace(lower(coin_name),
            '\s*(\(.*\)|xstock.*|•.*|prestocks.*|astock.*|st0x.*|tokenized (stock|shares).*)$', ''),
            '[,.]', '', 'g'),
            '(\s+(inc|corp|corporation|pbc|plc|ltd|co|group|holdings|platforms|class [abc]))+$', '')) as name_key
    from issuer
),

name_to_ticker as (
    select name_key, arg_max(symbol_ticker, n) as ticker
    from (
        select name_key, symbol_ticker, count(*) as n
        from parsed
        where symbol_ticker is not null and name_key <> ''
        group by name_key, symbol_ticker
    )
    group by name_key
)

select
    p.coingecko_id,
    p.coin_name,
    p.symbol,
    p.issuer,
    p.display_name,
    upper(coalesce(o.underlying_ticker, p.symbol_ticker, t.ticker, p.name_key)) as underlying_ticker,
    case when o.coingecko_id is not null then 'override'
         when p.symbol_ticker is not null then 'symbol'
         when t.ticker is not null then 'name_match'
         else 'name' end as mapping_source
from parsed as p
left join name_to_ticker as t on t.name_key = p.name_key
left join {{ ref('stock_underlying_overrides') }} as o on o.coingecko_id = p.coingecko_id
