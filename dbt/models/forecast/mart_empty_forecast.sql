{{
    config(
        materialized = 'table',
        partition_by = {'field': 'forecast_at_utc', 'data_type': 'timestamp', 'granularity': 'day'},
        description  = 'Probability that each station with bikes runs out of them in the next 60 minutes.'
    )
}}

/*
  mart_empty_forecast.sql
  Answers: "Which stations have bikes now and will not in an hour?"

  Logistic regression, scored in plain SQL: multiply each feature by its
  coefficient, add them up, turn the sum into a probability. Python only learns
  the coefficients, once a day (forecasting/train.py).

  The system closes at 00:30, so the last forecast of the day is made at
  forecast_last_time. After that this table keeps it until 05:00.
*/

WITH

-- Four hours are enough: one for the lags, two for the pressure signal.
recent AS (

    SELECT
        station_id, name, neighborhood_cluster, lat, lon,
        ingested_at_utc, ingested_at_cdmx,
        num_bikes_available, total_operational_capacity
    FROM {{ ref('int_neighborhood_clusters') }}
    WHERE TIME(ingested_at_cdmx) >= TIME '{{ var("service_open_time") }}'
      AND TIME(ingested_at_cdmx) <= TIME '{{ var("forecast_last_time") }}'
    QUALIFY ingested_at_utc >= TIMESTAMP_SUB(MAX(ingested_at_utc) OVER (), INTERVAL 4 HOUR)

),

readings AS (
    SELECT *, MAX(ingested_at_utc) OVER () AS last_poll
    FROM ({{ readings_with_outcome('recent') }})
),

overall AS (
    SELECT ANY_VALUE(overall_rate) AS overall_rate, ANY_VALUE(overall_loss) AS overall_loss
    FROM {{ ref('ml_station_hour_history') }}
),

pressure AS (

    SELECT SUM(r.ran_out) AS recent_run_outs, SUM(COALESCE(b.bucket_rate, o.overall_rate)) AS recent_expected
    FROM readings r
    CROSS JOIN overall o
    LEFT JOIN {{ ref('ml_bikes_hour_history') }} b USING (bikes_bucket, local_hour, day_type)
    WHERE r.has_outcome
      AND r.num_bikes_available > 0
      AND TIMESTAMP_DIFF(r.last_poll, r.ingested_at_utc, SECOND) BETWEEN 3720 AND 7500

),

features AS (

    SELECT
        *,
        {%- for name, expression in forecast_features().items() %}
        CAST({{ expression }} AS FLOAT64) AS {{ name }}{{ "," if not loop.last }}
        {%- endfor %}
    FROM (
        SELECT
            r.*,
            o.overall_rate, o.overall_loss,
            s.station_n, s.station_run_outs, s.station_bikes_lost,
            COALESCE(b.bucket_rate, o.overall_rate) AS bucket_rate,
            p.recent_run_outs, p.recent_expected
        FROM readings r
        CROSS JOIN overall o
        CROSS JOIN pressure p
        LEFT JOIN {{ ref('ml_station_hour_history') }} s USING (station_id, local_hour, day_type)
        LEFT JOIN {{ ref('ml_bikes_hour_history') }}   b USING (bikes_bucket, local_hour, day_type)
        WHERE r.ingested_at_utc = r.last_poll
          AND r.num_bikes_available > 0
    )

),

coefficients AS (

    SELECT
        ANY_VALUE(trained_at) AS model_trained_at,
        SUM(IF(feature = 'intercept', coefficient, 0)) AS c_intercept,
        {%- for name in forecast_features() %}
        -- No coefficient = NULL score, which a test catches. Never a silent 0.
        MAX(IF(feature = '{{ name }}', coefficient, NULL)) AS c_{{ name }}{{ "," if not loop.last }}
        {%- endfor %}
    FROM {{ source('ecobici_ml', 'ml_forecast_coefficients') }}

),

scored AS (

    SELECT
        *,
        1 / (1 + EXP(-(
            c_intercept
            {%- for name in forecast_features() %}
            + c_{{ name }} * {{ name }}
            {%- endfor %}
        ))) AS probability_empty,
        CAST(ROUND(total_operational_capacity * {{ var('target_fill_pct') }}) AS INT64) AS target_bikes
    FROM features
    CROSS JOIN coefficients

)

SELECT
    station_id,
    name,
    neighborhood_cluster,
    lat,
    lon,
    CONCAT(CAST(lat AS STRING), ',', CAST(lon AS STRING))  AS lat_lon,
    ingested_at_utc                                        AS forecast_at_utc,
    ingested_at_cdmx                                       AS forecast_at_cdmx,
    num_bikes_available,
    total_operational_capacity,
    ROUND(probability_empty, 4)                            AS probability_empty,
    -- Dashboard label, in Spanish for its users in Mexico City.
    CASE
        WHEN probability_empty >= 0.6 THEN 'Muy alto'
        WHEN probability_empty >= {{ var('forecast_alert_probability') }} THEN 'Alto'
        WHEN probability_empty >= 0.2 THEN 'Medio'
        ELSE 'Bajo'
    END                                                    AS risk_level,
    probability_empty >= {{ var('forecast_alert_probability') }} AS is_forecast_alert,
    IF(num_bikes_available < target_bikes,
       CONCAT('Llevar ', CAST(target_bikes - num_bikes_available AS STRING), ' bicis'),
       'Vigilar')                                          AS suggested_action,
    model_trained_at
FROM scored
