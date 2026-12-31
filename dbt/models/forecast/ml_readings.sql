{{
    config(
        materialized = 'view',
        tags         = ['daily'],
        description  = 'One row per station and poll of the last forecast_history_days, with what happened in the following hour.'
    )
}}

/*
  ml_readings.sql
  Answers: "In the past, which readings were followed by an empty station?"

  Reads raw, not staging, because staging only keeps lookback_days. Today is
  excluded: its last hour has no outcome yet.

  A view, like ml_training_examples: Sandbox has 10 GB of storage and these
  rows are read once a day, so storing them is not worth it.
*/

WITH

readings AS (

    SELECT
        station_id,
        ingested_at_utc,
        DATETIME(ingested_at_utc, 'America/Mexico_City') AS ingested_at_cdmx,
        num_bikes_available,
        total_operational_capacity
    FROM {{ source('ecobici_raw', 'station_snapshots') }}
    WHERE ingested_at_utc >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL {{ var('forecast_history_days') + 1 }} DAY)
      AND DATE(ingested_at_utc, 'America/Mexico_City') >= DATE_SUB(CURRENT_DATE('America/Mexico_City'), INTERVAL {{ var('forecast_history_days') }} DAY)
      AND DATE(ingested_at_utc, 'America/Mexico_City') < CURRENT_DATE('America/Mexico_City')
      AND is_installed = TRUE
      AND is_renting   = TRUE

),

in_service AS (

    SELECT *
    FROM readings
    WHERE NOT (
        TIME(ingested_at_cdmx) >= TIME '{{ var("service_close_time") }}'
        AND TIME(ingested_at_cdmx) < TIME '{{ var("service_open_time") }}'
    )

)

SELECT
    *,
    DATE(ingested_at_cdmx) AS service_date
FROM ({{ readings_with_outcome('in_service') }})
