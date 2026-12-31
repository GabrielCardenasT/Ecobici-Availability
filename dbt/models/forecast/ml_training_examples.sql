{{
    config(
        materialized = 'view',
        tags         = ['daily'],
        description  = 'Features and outcome for every reading with bikes. The last forecast_holdout_days are kept apart to measure the model.'
    )
}}

/*
  ml_training_examples.sql
  Two rules keep the evaluation honest:
    1. Holdout days never feed the history used to score them.
    2. A training row never sees its own day in its history. Otherwise the
       feature would already contain the answer.
*/

WITH

readings AS (

    SELECT
        *,
        service_date >= DATE_SUB(CURRENT_DATE('America/Mexico_City'), INTERVAL {{ var('forecast_holdout_days') }} DAY) AS is_holdout
    FROM {{ ref('ml_readings') }}
    WHERE has_outcome AND num_bikes_available > 0

),

overall AS (
    SELECT AVG(ran_out) AS overall_rate, AVG(bikes_lost) AS overall_loss
    FROM readings
    WHERE NOT is_holdout
),

station_day AS (
    SELECT station_id, local_hour, day_type, service_date,
           COUNT(*) AS n, SUM(ran_out) AS run_outs, SUM(bikes_lost) AS lost
    FROM readings
    WHERE NOT is_holdout
    GROUP BY station_id, local_hour, day_type, service_date
),

station_all AS (
    SELECT station_id, local_hour, day_type, SUM(n) AS n, SUM(run_outs) AS run_outs, SUM(lost) AS lost
    FROM station_day
    GROUP BY station_id, local_hour, day_type
),

bucket_day AS (
    SELECT bikes_bucket, local_hour, day_type, service_date, COUNT(*) AS n, SUM(ran_out) AS run_outs
    FROM readings
    WHERE NOT is_holdout
    GROUP BY bikes_bucket, local_hour, day_type, service_date
),

bucket_all AS (
    SELECT bikes_bucket, local_hour, day_type, SUM(n) AS n, SUM(run_outs) AS run_outs
    FROM bucket_day
    GROUP BY bikes_bucket, local_hour, day_type
),

with_history AS (

    SELECT
        r.*,
        o.overall_rate,
        o.overall_loss,
        COALESCE(sa.n, 0)        - COALESCE(sd.n, 0)        AS station_n,
        COALESCE(sa.run_outs, 0) - COALESCE(sd.run_outs, 0) AS station_run_outs,
        COALESCE(sa.lost, 0)     - COALESCE(sd.lost, 0)     AS station_bikes_lost,
        {{ smoothed(
            '(COALESCE(ba.run_outs, 0) - COALESCE(bd.run_outs, 0))',
            '(COALESCE(ba.n, 0) - COALESCE(bd.n, 0))',
            'o.overall_rate'
        ) }}                                                AS bucket_rate
    FROM readings r
    CROSS JOIN overall o
    LEFT JOIN station_all sa USING (station_id, local_hour, day_type)
    LEFT JOIN station_day sd USING (station_id, local_hour, day_type, service_date)
    LEFT JOIN bucket_all  ba USING (bikes_bucket, local_hour, day_type)
    LEFT JOIN bucket_day  bd USING (bikes_bucket, local_hour, day_type, service_date)

),

-- Is today busier or quieter than usual? Compares the run-outs of the last two
-- hours with the ones history expected. Holidays are why this exists.
pressure AS (

    SELECT
        ingested_at_utc,
        SUM(run_outs) OVER recent AS recent_run_outs,
        SUM(expected) OVER recent AS recent_expected
    FROM (
        SELECT ingested_at_utc, SUM(ran_out) AS run_outs, SUM(bucket_rate) AS expected
        FROM with_history
        GROUP BY ingested_at_utc
    )
    -- Outcomes already known at prediction time: at least 62 minutes old.
    WINDOW recent AS (
        ORDER BY UNIX_SECONDS(ingested_at_utc)
        RANGE BETWEEN 7500 PRECEDING AND 3720 PRECEDING
    )

)

SELECT
    station_id,
    ingested_at_utc,
    service_date,
    is_holdout,
    ran_out,
    num_bikes_available,
    total_operational_capacity,
    bucket_rate,
    -- What the 'Por vaciarse' alert looks at: minutes left at the current pace.
    IF(bikes_15 > num_bikes_available,
       15 * num_bikes_available / (bikes_15 - num_bikes_available), NULL) AS minutes_left_at_current_pace,
    {%- for name, expression in forecast_features().items() %}
    CAST({{ expression }} AS FLOAT64) AS {{ name }}{{ "," if not loop.last }}
    {%- endfor %}
FROM with_history
LEFT JOIN pressure USING (ingested_at_utc)
