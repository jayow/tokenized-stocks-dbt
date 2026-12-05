-- How concentrated each token is: share of supply held by its largest wallet and its 10 largest, from the
-- latest weekly top holders snapshot. Top wallets include DEX pools and issuer custody, which the API mostly
-- does not label, so a high share is not always one investor.
-- balances_stale: the API's top 10 balances add up to more than the token's supply. Checked on chain
-- (googlb on BNB Chain, 5 Dec 2026): supply matched, the API's holder balances were out of date.
with latest as (
    select *
    from {{ ref('stg_onchain__top_holders') }}
    qualify dense_rank() over (partition by network_id, token_address order by snapshot_date desc) = 1
),

per_token as (
    select
        snapshot_date,
        network_id,
        token_address,
        max(share_of_supply) filter (where holder_rank = 1) as top1_share,
        sum(share_of_supply) filter (where holder_rank <= 10) as top10_share,
        sum(value_usd) filter (where holder_rank <= 10) as top10_value_usd
    from latest
    group by snapshot_date, network_id, token_address
),

holders as (
    select network_id, token_address, arg_max(holders, week) as holders
    from {{ ref('stg_onchain__holders_weekly') }}
    group by network_id, token_address
),

tokens as (
    select network_id, lower(token_address) as token_address, min(coingecko_id) as coingecko_id
    from {{ ref('int_token_chain_addresses') }}
    group by network_id, lower(token_address)
)

select
    p.snapshot_date,
    p.network_id,
    p.token_address,
    t.coingecko_id,
    d.symbol,
    d.asset_id,
    d.issuer,
    h.holders,
    p.top1_share,
    p.top10_share,
    p.top10_value_usd,
    p.top10_share > 1 as balances_stale
from per_token as p
inner join tokens as t on t.network_id = p.network_id and t.token_address = p.token_address
inner join {{ ref('dim_token') }} as d on d.coingecko_id = t.coingecko_id
left join holders as h on h.network_id = p.network_id and h.token_address = p.token_address
