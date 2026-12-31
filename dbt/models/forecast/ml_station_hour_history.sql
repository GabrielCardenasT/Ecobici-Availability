{{
    config(
        materialized = 'table',
        tags         = ['daily'],
        description  = 'How often each station ran out within an hour, by hour of day and day type. Input of the live forecast.'
    )
}}

SELECT
    station_id,
    local_hour,
    day_type,
    COUNT(*)                              AS station_n,
    SUM(ran_out)                          AS station_run_outs,
    SUM(bikes_lost)                       AS station_bikes_lost,
    -- System-wide values, used when a station has little or no history.
    ANY_VALUE(overall_rate)               AS overall_rate,
    ANY_VALUE(overall_loss)               AS overall_loss
FROM (
    SELECT *, AVG(ran_out) OVER () AS overall_rate, AVG(bikes_lost) OVER () AS overall_loss
    FROM {{ ref('ml_readings') }}
    WHERE has_outcome AND num_bikes_available > 0
)
GROUP BY station_id, local_hour, day_type
