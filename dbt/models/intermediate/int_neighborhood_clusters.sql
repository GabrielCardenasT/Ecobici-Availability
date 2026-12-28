{{
    config(
        materialized = 'table',
        description  = 'Assigns each station to a CDMX neighborhood cluster using coordinate-based bounding boxes. Joins to int_station_velocity to produce cluster-level aggregations.'
    )
}}

/*
  int_neighborhood_clusters.sql
  ──────────────────────────────
  Assigns every station to a CDMX operational zone and flags whether it is
  currently a source (draining) or a sink (filling).

  Why bounding boxes instead of a seed CSV?
    A CSV needs an update for every new station. With coordinates, a new
    station inside a known zone is classified automatically.

  Why not ST_WITHIN with real polygons?
    Official colonia boundaries would be more precise at the edges. For
    zone-level KPIs, boxes are simpler to read, review and test.

  The boxes live in macros/neighborhood_cluster.sql.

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
