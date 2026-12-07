{{
    config(
        materialized = 'table',
        description  = 'Assigns each station to a CDMX neighborhood cluster using coordinate-based bounding boxes. Joins to int_station_velocity to produce cluster-level aggregations.'
    )
}}

/*
  int_neighborhood_clusters.sql
  ──────────────────────────────
  Maps every station to one of five CDMX operational zones using lat/lon
  bounding boxes derived from the actual ECOBICI service area.

  Why bounding boxes instead of a seed CSV?
    The station → neighborhood mapping could be a seeds/neighborhoods.csv file,
    but that would require re-seeding whenever ECOBICI opens a new station.
    Coordinate-based assignment is self-updating — any new station automatically
    falls into the right cluster based on its lat/lon.

  Why not PostGIS / ST_Within?
    BigQuery supports GEOGRAPHY functions (ST_WITHIN, ST_CONTAINS) but they
    require polygon definitions. For five rectangular zones, BETWEEN clauses
    are simpler, faster, and don't require geography type casting.

  Bounding box reference (WGS84):
    Determined from the real station_information feed data:
    - Roma/Condesa:    lat [19.40–19.43], lon [-99.19–99.16]
    - Reforma/Polanco: lat [19.42–19.44], lon [-99.22–99.16]
    - Centro Histórico: lat [19.42–19.44], lon [-99.14–99.12]
    - Doctores/Narvarte: lat [19.39–19.42], lon [-99.17–99.14]
    - Tlatelolco/Tepito: lat [19.44–19.46], lon [-99.14–99.12]
    Stations outside all five boxes → "Otra Zona"

  Output: one row per station per snapshot (same grain as int_station_velocity).
*/

WITH

velocity AS (

    SELECT * FROM {{ ref('int_station_velocity') }}

),

with_cluster AS (

    SELECT
        *,

        -- ── Neighborhood cluster assignment ───────────────────────────────────
        -- Rule lives in macros/neighborhood_cluster.sql so every model that
        -- needs a zone (here and in mart_hourly_baseline) uses the same boxes.
        {{ neighborhood_cluster('lat', 'lon') }} AS neighborhood_cluster,

        -- ── Station role classification ────────────────────────────────────────
        -- Is this station currently acting as a SOURCE (draining) or SINK (filling)?
        -- Used in mart_cluster_health to summarize directional flow per zone.
        CASE
            WHEN depletion_velocity_per_min <= -0.1 THEN 'source'   -- actively losing bikes
            WHEN depletion_velocity_per_min >=  0.1 THEN 'sink'     -- actively gaining bikes
            ELSE 'neutral'
        END AS station_role

    FROM velocity

)

SELECT * FROM with_cluster
