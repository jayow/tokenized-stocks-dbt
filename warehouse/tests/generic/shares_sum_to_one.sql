{# Fails when the given share columns do not add up to 1 on rows where they are set. #}
{% test shares_sum_to_one(model, columns) %}
select *
from {{ model }}
where {{ columns | join(' is not null and ') }} is not null
  and abs({{ columns | join(' + ') }} - 1) > 0.000001
{% endtest %}
