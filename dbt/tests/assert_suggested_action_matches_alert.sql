-- A crew must never be told the opposite of what the station needs:
-- 'Faltan bicis' always means bring bikes, 'Faltan lugares' always means remove.
-- Passing test = zero rows.

SELECT alert_id, alert_type, num_bikes_available, total_operational_capacity, suggested_action
FROM {{ ref('mart_rebalancing_alerts') }}
WHERE (alert_type = 'BIKE_SHORTAGE' AND NOT REGEXP_CONTAINS(suggested_action, r'^Llevar [1-9]'))
   OR (alert_type = 'DOCK_OVERFLOW' AND NOT REGEXP_CONTAINS(suggested_action, r'^Retirar [1-9]'))
