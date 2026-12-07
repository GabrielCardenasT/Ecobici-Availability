{{
    config(
        materialized = 'table',
        description  = 'KPIs per zone per snapshot, with 24h-earlier values and the hourly baseline. Lets the dashboard zone filter drive the KPI tiles.'
    )
}}

/*
  mart_zone_kpis.sql
  Answers: "How is THIS zone doing right now, vs yesterday and vs normal?"

  Grain: one row per snapshot (ingested_at_utc) x neighborhood_cluster.

  Additive by design: counts and the bike / capacity totals sum across
  zones, so a dashboard with no zone selected adds the rows back up to the
  whole system. Ratios are NOT summed: the BI layer recomputes
  availability as SUM(total_bikes_available) / SUM(total_operational_capacity)
  (and the same for the *_24h_ago pair), which stays correct for any
  combination of selected zones.

  The column is called neighborhood_cluster (not "zone") on purpose: Looker
  Studio filter controls cross-filter every data source that has a field
  with the same name, so one Zone control filters the map, the alerts and
  these KPI tiles together.
*/

WITH

per_zone AS (

    SELECT
        ingested_at_utc,
        DATETIME(ingested_at_utc, 'America/Mexico_City')            AS ingested_at_cdmx,
        neighborhood_cluster,
        COUNT(DISTINCT station_id)                                  AS stations_reporting,
        SUM(num_bikes_available)                                    AS total_bikes_available,
        SUM(total_operational_capacity)                             AS total_operational_capacity,
        COUNTIF(num_bikes_available = 0)                            AS empty_stations,
        COUNTIF(num_docks_available = 0)                            AS full_stations,
        COUNTIF(is_critically_low_bikes OR is_critically_low_docks) AS stations_to_rebalance
    FROM {{ ref('int_neighborhood_clusters') }}
    GROUP BY ingested_at_utc, neighborhood_cluster

),

-- Same ±15 min window as mart_system_kpis, but per zone.
with_yesterday AS (

    SELECT
        *,
        LAST_VALUE(total_bikes_available)      OVER day_ago AS total_bikes_available_24h_ago,
        LAST_VALUE(total_operational_capacity) OVER day_ago AS total_operational_capacity_24h_ago,
        LAST_VALUE(empty_stations)             OVER day_ago AS empty_stations_24h_ago,
        LAST_VALUE(full_stations)              OVER day_ago AS full_stations_24h_ago,
        LAST_VALUE(stations_to_rebalance)      OVER day_ago AS stations_to_rebalance_24h_ago
    FROM per_zone
    WINDOW day_ago AS (
        PARTITION BY neighborhood_cluster
        ORDER BY UNIX_SECONDS(ingested_at_utc)
        RANGE BETWEEN 87300 PRECEDING AND 85500 PRECEDING
    )

)

SELECT
    y.*,
    ROUND(SAFE_DIVIDE(y.total_bikes_available, y.total_operational_capacity), 4) AS availability_pct,
    b.baseline_availability_pct,
    b.baseline_p25,
    b.baseline_p75,
    y.ingested_at_utc = MAX(y.ingested_at_utc) OVER ()                           AS is_latest_snapshot
FROM with_yesterday y
LEFT JOIN {{ ref('mart_hourly_baseline') }} b
    ON  b.zone        = y.neighborhood_cluster
    AND b.day_type    = IF(EXTRACT(DAYOFWEEK FROM y.ingested_at_cdmx) IN (1, 7), 'weekend', 'weekday')
    AND b.hour_of_day = EXTRACT(HOUR FROM y.ingested_at_cdmx)
