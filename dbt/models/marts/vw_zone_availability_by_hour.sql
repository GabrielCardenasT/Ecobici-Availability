{{
    config(
        materialized = 'view',
        description  = 'Typical availability per zone and hour of day. Feeds the "Patrones por hora" page of the dashboard.'
    )
}}

/*
  vw_zone_availability_by_hour.sql
  Answers: "At what hours does each zone run out of bikes?"

  This view used to be created by hand in the BigQuery console. Sandbox
  deletes every object 60 days after creation, so one day it vanished and
  took a dashboard page with it. As a dbt model it is recreated on every run
  and is covered by tests.

  Column names are the ones the dashboard already uses.
  It reads mart_hourly_baseline, not the raw table, so it adds no scan of
  the 28-day history.
*/

SELECT
    zone                                                                    AS zona,
    hour_of_day                                                             AS hora_cdmx,
    ROUND(SAFE_DIVIDE(SUM(baseline_availability_pct * snapshots_used), SUM(snapshots_used)), 4) AS avg_availability,
    ROUND(SAFE_DIVIDE(SUM(avg_bikes_per_station * snapshots_used), SUM(snapshots_used)), 2)     AS avg_bikes,
    SUM(critical_station_readings)                                          AS critical_events,
    SUM(snapshots_used)                                                     AS total_snapshots
FROM {{ ref('mart_hourly_baseline') }}
WHERE zone != 'All zones'
GROUP BY zona, hora_cdmx
