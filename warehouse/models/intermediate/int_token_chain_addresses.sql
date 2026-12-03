-- Every (coin, onchain network, token address) we can query on GeckoTerminal.
-- CoinGecko platforms give most addresses; seeds add official Sunrise Solana mints and
-- origin chain addresses CoinGecko lacks (for example wrapped native gas tokens).
with from_coingecko as (
    select p.coingecko_id, n.network_id, p.token_address, 'coingecko' as address_source
    from {{ ref('stg_coins__platforms') }} as p
    inner join {{ ref('stg_onchain__networks') }} as n on n.platform_id = p.platform_id
),

from_sunrise as (
    select coingecko_id, 'solana' as network_id, solana_mint as token_address, 'sunrise' as address_source
    from {{ ref('sunrise_listings') }}
    where coalesce(coingecko_id, '') <> ''
),

from_overrides as (
    select coingecko_id, network_id, token_address, 'override' as address_source
    from {{ ref('origin_address_overrides') }}
),

unioned as (
    select * from from_coingecko
    union all select * from from_sunrise
    union all select * from from_overrides
)

select coingecko_id, network_id, token_address, min(address_source) as address_source
from unioned
group by coingecko_id, network_id, token_address
