{{
    config(
        materialized = 'table',
        tags         = ['daily'],
        description  = 'Share of stations that ran out within an hour, by bikes left, hour of day and day type. Input of the live forecast and its benchmark.'
    )
}}

SELECT
    bikes_bucket,
    local_hour,
    day_type,
    {{ smoothed('SUM(ran_out)', 'COUNT(*)', 'ANY_VALUE(overall_rate)') }} AS bucket_rate
FROM (
    SELECT *, AVG(ran_out) OVER () AS overall_rate
    FROM {{ ref('ml_readings') }}
    WHERE has_outcome AND num_bikes_available > 0
)
GROUP BY bikes_bucket, local_hour, day_type
