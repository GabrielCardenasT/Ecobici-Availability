{{
    config(
        materialized = 'table',
        tags         = ['daily'],
        description  = 'Per day: what the live forecast said against what really happened.'
    )
}}

/*
  mart_forecast_accuracy.sql
  Answers: "Can I trust the forecast?"

  Uses the forecasts saved at the moment they were made (forecast_log), not a
  replay with today's model, so nobody can grade it with hindsight.
*/

SELECT
    r.service_date,
    COUNT(*)                                                                 AS forecasts,
    SUM(r.ran_out)                                                           AS stations_that_ran_out,
    ROUND(AVG(f.probability_empty), 4)                                       AS average_forecast,
    ROUND(AVG(r.ran_out), 4)                                                 AS actual_rate,
    COUNTIF(f.is_forecast_alert)                                             AS alerts,
    COUNTIF(f.is_forecast_alert AND r.ran_out = 1)                           AS alerts_correct,
    ROUND(SAFE_DIVIDE(COUNTIF(f.is_forecast_alert AND r.ran_out = 1),
                      COUNTIF(f.is_forecast_alert)), 4)                      AS alert_precision,
    ROUND(SAFE_DIVIDE(COUNTIF(f.is_forecast_alert AND r.ran_out = 1),
                      SUM(r.ran_out)), 4)                                    AS alert_recall
FROM (
    -- A re-run of the pipeline can save the same forecast twice.
    SELECT DISTINCT station_id, forecast_at_utc, probability_empty, is_forecast_alert
    FROM {{ source('ecobici_raw', 'forecast_log') }}
    WHERE forecast_at_utc >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL {{ var('forecast_history_days') }} DAY)
) f
INNER JOIN {{ ref('ml_readings') }} r
    ON  r.station_id      = f.station_id
    AND r.ingested_at_utc = f.forecast_at_utc
WHERE r.has_outcome
GROUP BY r.service_date
