{% test shares_sum_to_one(model) %}
select *
from {{ model }}
where abs(solana_share + other_dex_share + cex_and_other_share - 1) > 0.000001
{% endtest %}
