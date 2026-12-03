-- Which coins belong to which CoinGecko category, from the latest snapshot of each category.
with pages as (
    select
        cast(split_part(request_key, ':', 1) as date) as snapshot_date,
        params ->> 'category' as category_id,
        unnest(json_extract(payload, '$[*]')) as m
    from {{ source('raw', 'category_markets') }}
),

latest as (
    select category_id, max(snapshot_date) as snapshot_date
    from pages
    group by category_id
)

select distinct
    p.category_id,
    p.m ->> 'id' as coingecko_id,
    p.m ->> 'name' as coin_name,
    p.m ->> 'symbol' as symbol
from pages as p
inner join latest as l on l.category_id = p.category_id and l.snapshot_date = p.snapshot_date
