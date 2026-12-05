-- Which (day, network, token) pool lists were fetched, including tokens whose list came back empty.
-- Reserve changes compare only tokens fetched on both days, so a token missing from one run is not a drop.
select distinct
    cast(split_part(request_key, ':', 1) as date) as snapshot_date,
    params ->> 'network' as network_id,
    lower(params ->> 'token') as token_address
from {{ source('raw', 'token_pools') }}
