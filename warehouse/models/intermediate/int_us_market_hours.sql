-- Every UTC hour since 2025 with its US stock market session, in New York time: 'open' is 9am to 4pm on
-- trading days (the 9am hour includes the half hour before the 9:30 open), 'closed' is the rest of a trading
-- day, 'weekend' is Saturday, Sunday and full-day exchange holidays (seed us_market_holidays).
with hours_utc as (
    select unnest(generate_series(
        timestamp '2025-01-01 00:00:00',
        cast(current_date as timestamp) + interval 1 day,
        interval 1 hour
    )) as hour_at
),

hours_ny as (
    select hour_at, (hour_at at time zone 'UTC') at time zone 'America/New_York' as ny_at
    from hours_utc
)

select
    h.hour_at,
    h.ny_at,
    case
        when isodow(h.ny_at) in (6, 7) or hol.day is not null then 'weekend'
        when hour(h.ny_at) between 9 and 15 then 'open'
        else 'closed'
    end as session
from hours_ny as h
left join {{ ref('us_market_holidays') }} as hol on hol.day = cast(h.ny_at as date)
