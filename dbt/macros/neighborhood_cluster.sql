{#
  neighborhood_cluster(lat, lon)
  Maps a coordinate to one of ten CDMX operational zones using bounding boxes.
  The first matching box wins, so order matters where boxes touch.

  Checked against the station_information feed on 2026-12-28: all 677
  stations land in a zone. tests/assert_zone_coverage.sql warns if ECOBICI
  expands beyond these boxes and more than 2% of stations become 'Otra Zona'.

  Used by int_neighborhood_clusters and mart_hourly_baseline so both always
  agree on which station belongs to which zone.
#}
{% macro neighborhood_cluster(lat, lon) %}
    {%- set zones = [
        ('Roma / Condesa',         19.400, 19.430, -99.190, -99.155),
        ('Reforma / Polanco',      19.420, 19.445, -99.220, -99.160),
        ('Centro Histórico',       19.425, 19.445, -99.145, -99.120),
        ('Doctores / Narvarte',    19.390, 19.420, -99.170, -99.140),
        ('Reforma / Polanco',      19.400, 19.420, -99.220, -99.190),
        ('Juárez / Buenavista',    19.420, 19.465, -99.160, -99.145),
        ('Obrera / Álamos',        19.400, 19.425, -99.145, -99.120),
        ('Anáhuac / Azcapotzalco', 19.445, 19.480, -99.220, -99.160),
        ('Del Valle / Nápoles',    19.372, 19.400, -99.200, -99.130),
        ('Portales / Mixcoac',     19.357, 19.372, -99.200, -99.130),
        ('Coyoacán / San Ángel',   19.330, 19.357, -99.200, -99.130),
    ] %}
    CASE
        {%- for name, lat_min, lat_max, lon_min, lon_max in zones %}
        WHEN {{ lat }} BETWEEN {{ lat_min }} AND {{ lat_max }}
         AND {{ lon }} BETWEEN {{ lon_min }} AND {{ lon_max }}
            THEN '{{ name }}'
        {%- endfor %}
        ELSE 'Otra Zona'
    END
{% endmacro %}
