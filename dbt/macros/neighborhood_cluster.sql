{#
  neighborhood_cluster(lat, lon)
  Maps a coordinate to one of the CDMX operational zones using bounding
  boxes (see int_neighborhood_clusters.sql for how they were derived).
  Order matters: the first matching box wins where boxes touch.
  Used by int_neighborhood_clusters and mart_hourly_baseline so both
  always agree on which station belongs to which zone.
#}
{% macro neighborhood_cluster(lat, lon) %}
    CASE
        -- Roma Norte / Condesa (residential drain source during morning rush)
        WHEN {{ lat }} BETWEEN 19.400 AND 19.430
         AND {{ lon }} BETWEEN -99.190 AND -99.155
            THEN 'Roma / Condesa'
        -- Reforma / Polanco (corporate arrival zone)
        WHEN {{ lat }} BETWEEN 19.420 AND 19.445
         AND {{ lon }} BETWEEN -99.220 AND -99.160
            THEN 'Reforma / Polanco'
        -- Centro Histórico (mixed use: tourist + government)
        WHEN {{ lat }} BETWEEN 19.425 AND 19.445
         AND {{ lon }} BETWEEN -99.145 AND -99.120
            THEN 'Centro Histórico'
        -- Doctores / Narvarte (residential south, secondary drain)
        WHEN {{ lat }} BETWEEN 19.390 AND 19.420
         AND {{ lon }} BETWEEN -99.170 AND -99.140
            THEN 'Doctores / Narvarte'
        -- Tlatelolco / Tepito (north residential)
        WHEN {{ lat }} BETWEEN 19.440 AND 19.465
         AND {{ lon }} BETWEEN -99.145 AND -99.120
            THEN 'Tlatelolco / Tepito'
        -- Stations outside defined clusters (e.g. Satélite expansions)
        ELSE 'Otra Zona'
    END
{% endmacro %}
