-- Each tracked coin's asset: the page's unit of analysis. A tokenized stock wrapper belongs to its
-- underlying stock (asset_id 'stock-spcx' for every SpaceX wrapper); any other coin is its own asset.
select
    u.coingecko_id,
    case when s.coingecko_id is not null then 'stock-' || lower(s.underlying_ticker) else u.coingecko_id end as asset_id,
    s.underlying_ticker,
    s.issuer,
    s.display_name
from {{ ref('int_universe') }} as u
left join {{ ref('int_stock_underlying') }} as s on s.coingecko_id = u.coingecko_id
