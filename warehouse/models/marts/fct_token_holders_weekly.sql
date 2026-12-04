-- Weekly holder count per tracked token and network since launch, from GeckoTerminal's holders chart.
select a.coingecko_id, h.network_id, h.week, sum(h.holders) as holders
from {{ ref('stg_onchain__holders_weekly') }} as h
inner join (
    select distinct a.coingecko_id, a.network_id, lower(a.token_address) as token_address
    from {{ ref('int_token_chain_addresses') }} as a
    inner join {{ ref('int_universe') }} as u on u.coingecko_id = a.coingecko_id
) as a on a.network_id = h.network_id and a.token_address = h.token_address
group by a.coingecko_id, h.network_id, h.week
