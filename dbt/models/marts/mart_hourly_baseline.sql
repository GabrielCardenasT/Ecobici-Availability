{{
    config(
        materialized = 'table',
        tags         = ['daily'],
        description  = 'Typical (baseline) availability per zone, day type and hour of day, learned from the last baseline_days of raw history.'
    )
}}

/*
  mart_hourly_baseline.sql
  Answers: "What availability is NORMAL for this zone at this hour?"

  A flat "period average" line hides the daily cycle: 25% at 19:00 can be
  perfectly normal for Reforma / Polanco (everyone rode home) and alarming
  for Centro Histórico. Comparing against the same hour on similar days is
  the honest benchmark.

  Grain: one row per zone x day_type x hour_of_day.
    zone      : each operational zone, plus 'All zones'
    day_type  : 'weekday' | 'weekend' (commuting patterns differ)

  Why read the raw source and not staging?
    Staging keeps only lookback_days (2) to stay cheap for the velocity
    windows. A baseline needs weeks of history, so this model applies the
    same filters as staging (installed + renting, service hours) directly
    on raw over baseline_days. Today is excluded so the live values are
    never part of their own benchmark. That also means it only changes once a
    day, so the daily job builds it: every 15 minutes it cost about 230 GB of
    scans a month for the same answer.

  Method: availability is capacity-weighted per snapshot
  (SUM bikes / SUM capacity), then summarised across snapshots with the
  mean and the 25th/75th percentiles (the "normal band").
*/

WITH

raw_rows AS (

    SELECT
        ingested_at_utc,
        DATETIME(ingested_at_utc, 'America/Mexico_City')            AS ingested_at_cdmx,
        {{ neighborhood_cluster('lat', 'lon') }}                    AS zone,
        num_bikes_available,
        total_operational_capacity,
        is_critically_low_bikes
    FROM {{ source('ecobici_raw', 'station_snapshots') }}
    -- Satisfies require_partition_filter on the raw table
    WHERE ingested_at_utc >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL {{ var('baseline_days') }} DAY)
      AND DATE(ingested_at_utc, 'America/Mexico_City') < CURRENT_DATE('America/Mexico_City')
      AND is_installed = TRUE
      AND is_renting   = TRUE

),

in_service AS (

    SELECT *
    FROM raw_rows
    WHERE NOT (
        TIME(ingested_at_cdmx) >= TIME '{{ var("service_close_time") }}'
        AND TIME(ingested_at_cdmx) < TIME '{{ var("service_open_time") }}'
    )

),

-- One availability value per snapshot per zone, plus the whole system.
per_snapshot AS (

    SELECT
        ingested_at_utc,
        ANY_VALUE(ingested_at_cdmx)                                AS ingested_at_cdmx,
        zone,
        SAFE_DIVIDE(SUM(num_bikes_available), SUM(total_operational_capacity)) AS availability_pct,
        AVG(num_bikes_available)                                   AS bikes_per_station,
        COUNTIF(is_critically_low_bikes)                           AS critical_stations
    FROM in_service
    GROUP BY ingested_at_utc, zone

    UNION ALL

    SELECT
        ingested_at_utc,
        ANY_VALUE(ingested_at_cdmx),
        'All zones',
        SAFE_DIVIDE(SUM(num_bikes_available), SUM(total_operational_capacity)),
        AVG(num_bikes_available),
        COUNTIF(is_critically_low_bikes)
    FROM in_service
    GROUP BY ingested_at_utc

),

labelled AS (

    SELECT
        zone,
        -- BigQuery DAYOFWEEK: 1 = Sunday, 7 = Saturday
        IF(EXTRACT(DAYOFWEEK FROM ingested_at_cdmx) IN (1, 7), 'weekend', 'weekday') AS day_type,
        EXTRACT(HOUR FROM ingested_at_cdmx)                                         AS hour_of_day,
        DATE(ingested_at_cdmx)                                                      AS service_date,
        availability_pct,
        bikes_per_station,
        critical_stations
    FROM per_snapshot
    WHERE availability_pct IS NOT NULL

)

SELECT
    zone,
    day_type,
    hour_of_day,
    ROUND(AVG(availability_pct), 4)                                  AS baseline_availability_pct,
    ROUND(APPROX_QUANTILES(availability_pct, 4)[OFFSET(1)], 4)       AS baseline_p25,
    ROUND(APPROX_QUANTILES(availability_pct, 4)[OFFSET(3)], 4)       AS baseline_p75,
    ROUND(AVG(bikes_per_station), 2)                                 AS avg_bikes_per_station,
    SUM(critical_stations)                                           AS critical_station_readings,
    COUNT(*)                                                         AS snapshots_used,
    COUNT(DISTINCT service_date)                                     AS days_used
FROM labelled
GROUP BY zone, day_type, hour_of_day
