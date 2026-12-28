{{ config(severity = 'warn') }}

-- Zones are bounding boxes. If ECOBICI opens stations outside them, they fall
-- into 'Otra Zona' and zone-level analysis quietly loses meaning. Before the
-- boxes were extended, about half of the system was in that bucket.
-- Returns a row (warning) when more than 2% of stations have no zone.

SELECT
    COUNTIF(neighborhood_cluster = 'Otra Zona')  AS stations_without_zone,
    COUNT(*)                                     AS stations
FROM {{ ref('mart_latest_snapshot') }}
HAVING SAFE_DIVIDE(stations_without_zone, stations) > 0.02
