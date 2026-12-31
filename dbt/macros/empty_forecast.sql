{#
  macros/empty_forecast.sql
  Everything the "will it run out of bikes?" forecast needs in more than one
  place. Training and live scoring call the same macros, so a feature can never
  mean one thing when the model learns and another when it predicts.
#}


{# Bikes at this station about `minutes` ago. Polls arrive every 14.9-15.1
   minutes, so it accepts any reading within 7.5 minutes of the target. #}
{% macro bikes_ago(minutes) %}
LAST_VALUE(num_bikes_available) OVER (
    PARTITION BY station_id ORDER BY UNIX_SECONDS(ingested_at_utc)
    RANGE BETWEEN {{ minutes * 60 + 450 }} PRECEDING AND {{ minutes * 60 - 450 }} PRECEDING
)
{% endmacro %}


{# Past and next-hour columns for every reading of `relation`, which must have
   station_id, ingested_at_utc, ingested_at_cdmx, num_bikes_available and
   total_operational_capacity. #}
{% macro readings_with_outcome(relation) %}
SELECT
    *,
    -- Known only when the next hour was really observed and the system was open.
    readings_next_hour >= 3
        AND seconds_observed >= 3000
        AND TIME(ingested_at_cdmx) >= TIME '{{ var("service_open_time") }}'
        AND TIME(ingested_at_cdmx) <= TIME '{{ var("forecast_last_time") }}'  AS has_outcome,
    IF(min_bikes_next_hour = 0, 1, 0)                                         AS ran_out,
    num_bikes_available - min_bikes_next_hour                                 AS bikes_lost
FROM (
    SELECT
        *,
        EXTRACT(HOUR FROM ingested_at_cdmx)                                   AS local_hour,
        IF(EXTRACT(DAYOFWEEK FROM ingested_at_cdmx) IN (1, 7), 'weekend', 'weekday') AS day_type,
        LEAST(num_bikes_available, 15)                                        AS bikes_bucket,
        {{ bikes_ago(15) }} AS bikes_15,
        {{ bikes_ago(30) }} AS bikes_30,
        {{ bikes_ago(45) }} AS bikes_45,
        {{ bikes_ago(60) }} AS bikes_60,
        -- 62 minutes: the fourth poll lands a few seconds after the hour.
        MIN(num_bikes_available) OVER next_hour                               AS min_bikes_next_hour,
        COUNT(*) OVER next_hour                                               AS readings_next_hour,
        MAX(UNIX_SECONDS(ingested_at_utc)) OVER next_hour - UNIX_SECONDS(ingested_at_utc) AS seconds_observed
    FROM {{ relation }}
    WINDOW next_hour AS (
        PARTITION BY station_id ORDER BY UNIX_SECONDS(ingested_at_utc)
        RANGE BETWEEN 1 FOLLOWING AND 3720 FOLLOWING
    )
)
{% endmacro %}


{# Average pulled towards the overall value when there are few observations.
   20 readings of history weigh as much as the prior. #}
{% macro smoothed(total, n, prior) %}
SAFE_DIVIDE(COALESCE({{ total }}, 0) + 20 * {{ prior }}, COALESCE({{ n }}, 0) + 20)
{% endmacro %}


{% macro logit(p) %}
LN(({{ p }}) / (1 - ({{ p }})))
{% endmacro %}


{# Feature name -> SQL. The model learns one coefficient per entry. To add a
   feature, add it here and run the training workflow. #}
{% macro forecast_features() %}
    {% set station_rate = smoothed('station_run_outs', 'station_n', 'overall_rate') %}
    {% set station_loss = smoothed('station_bikes_lost', 'station_n', 'overall_loss') %}
    {% set moves = 'COALESCE(ABS(num_bikes_available - bikes_15), 0) + COALESCE(ABS(bikes_15 - bikes_30), 0)'
                 ~ ' + COALESCE(ABS(bikes_30 - bikes_45), 0) + COALESCE(ABS(bikes_45 - bikes_60), 0)' %}
    {{ return({
        'f_log_bikes':          'LN(num_bikes_available)',
        'f_inverse_bikes':      '1 / num_bikes_available',
        'f_fill':               'SAFE_DIVIDE(num_bikes_available, total_operational_capacity)',
        'f_change_15':          'GREATEST(LEAST(num_bikes_available - COALESCE(bikes_15, num_bikes_available), 6), -6)',
        'f_change_30':          'GREATEST(LEAST(num_bikes_available - COALESCE(bikes_30, num_bikes_available), 8), -8)',
        'f_change_60':          'GREATEST(LEAST(num_bikes_available - COALESCE(bikes_60, num_bikes_available), 10), -10)',
        'f_was_empty':          'IF(0 IN (bikes_15, bikes_30, bikes_45, bikes_60), 1, 0)',
        'f_moves':              'LN(1 + ' ~ moves ~ ')',
        'f_moves_per_bike':     'LN(1 + ' ~ moves ~ ') / num_bikes_available',
        'f_station_hour_rate':  logit(station_rate),
        'f_station_hour_loss':  station_loss,
        'f_loss_per_bike':      '(' ~ station_loss ~ ') / num_bikes_available',
        'f_bikes_hour_rate':    logit('bucket_rate'),
        'f_pressure':           'LN((COALESCE(recent_run_outs, 0) + 50) / (COALESCE(recent_expected, 0) + 50))',
    }) }}
{% endmacro %}
