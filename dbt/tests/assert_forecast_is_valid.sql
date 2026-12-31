-- The forecast must cover each station once, only while it has bikes, with a
-- probability between 0 and 1. A NULL means the model and the features do not
-- match: run the training workflow. Passing test = zero rows.

SELECT
    station_id,
    COUNT(*)                    AS copies,
    MIN(probability_empty)      AS lowest,
    MAX(probability_empty)      AS highest,
    MIN(num_bikes_available)    AS bikes
FROM {{ ref('mart_empty_forecast') }}
GROUP BY station_id
HAVING copies > 1 OR lowest IS NULL OR lowest < 0 OR highest > 1 OR bikes < 1
