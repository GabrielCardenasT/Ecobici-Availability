{#
  macros/day_type.sql
  One definition of "what kind of day is it?" for every model that compares a
  day with similar days (the hourly baseline, the KPIs and the forecast).
#}


{# Mandatory days off in Mexico: Ley Federal del Trabajo, article 74. Written as
   rules and not as a list of dates, so nobody has to update it every January.
   Election day is missing because it always falls on a Sunday. #}
{% macro is_public_holiday(date_expr) %}
(
    FORMAT_DATE('%m-%d', {{ date_expr }}) IN ('01-01', '05-01', '09-16', '12-25')
    -- First Monday of February, third Monday of March and November.
    OR (EXTRACT(DAYOFWEEK FROM {{ date_expr }}) = 2 AND (
           (EXTRACT(MONTH FROM {{ date_expr }}) = 2         AND EXTRACT(DAY FROM {{ date_expr }}) <= 7)
        OR (EXTRACT(MONTH FROM {{ date_expr }}) IN (3, 11)  AND EXTRACT(DAY FROM {{ date_expr }}) BETWEEN 15 AND 21)
    ))
    -- Change of president, every six years: 2024, 2030...
    OR (FORMAT_DATE('%m-%d', {{ date_expr }}) = '10-01' AND MOD(EXTRACT(YEAR FROM {{ date_expr }}) - 2024, 6) = 0)
)
{% endmacro %}


{# 'weekend' means "a day without commuters": Saturday, Sunday, a public holiday,
   or 24 and 31 December. Those two are not official, but replaying them showed
   that they behave like a day off. The other working days of the Christmas
   holidays do not: treating them as a weekend made the forecast worse. #}
{% macro day_type(datetime_expr) %}
IF(EXTRACT(DAYOFWEEK FROM {{ datetime_expr }}) IN (1, 7)
   OR FORMAT_DATE('%m-%d', DATE({{ datetime_expr }})) IN ('12-24', '12-31')
   OR {{ is_public_holiday('DATE(' ~ datetime_expr ~ ')') }}, 'weekend', 'weekday')
{% endmacro %}
