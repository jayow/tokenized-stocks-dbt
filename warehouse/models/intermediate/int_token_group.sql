-- One group per tracked coin. Hand-checked overrides win; otherwise a coin in several categories
-- takes the highest priority group (stocks, then stablecoins, then other RWA); coins in none are Crypto.
with ranked as (
    select
        m.coingecko_id,
        g.token_group,
        row_number() over (partition by m.coingecko_id order by g.priority, g.token_group) as rn
    from {{ ref('stg_coins__category_members') }} as m
    inner join {{ ref('token_group_categories') }} as g on g.category_id = m.category_id
)

select
    u.coingecko_id,
    coalesce(o.token_group, r.token_group, 'Crypto') as token_group,
    case when o.coingecko_id is not null then 'override' when r.coingecko_id is not null then 'coingecko_category' else 'default' end as group_source
from {{ ref('int_universe') }} as u
left join ranked as r on r.coingecko_id = u.coingecko_id and r.rn = 1
left join {{ ref('token_group_overrides') }} as o on o.coingecko_id = u.coingecko_id
