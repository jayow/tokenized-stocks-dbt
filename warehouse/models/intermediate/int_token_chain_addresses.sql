-- Every (coin, onchain network, token address) we can query on GeckoTerminal: CoinGecko platforms, plus
-- issuer tokens CoinGecko has not listed yet (seed unlisted_issuer_tokens).
select distinct p.coingecko_id, n.network_id, p.token_address
from {{ ref('stg_coins__platforms') }} as p
inner join {{ ref('stg_onchain__networks') }} as n on n.platform_id = p.platform_id
union
select token_id, network_id, token_address
from {{ ref('unlisted_issuer_tokens') }}
