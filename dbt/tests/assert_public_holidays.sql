{{ config(tags = ['daily']) }}

-- The holiday rules must give exactly the official days of two known years
-- (2024 had the 1 October of a presidential change). Passing test = zero rows.
-- It reads no table, so it costs nothing.

WITH expected AS (
    SELECT day FROM UNNEST([
        DATE '2024-01-01', DATE '2024-02-05', DATE '2024-03-18', DATE '2024-05-01',
        DATE '2024-09-16', DATE '2024-10-01', DATE '2024-11-18', DATE '2024-12-25',
        DATE '2027-01-01', DATE '2027-02-01', DATE '2027-03-15', DATE '2027-05-01',
        DATE '2027-09-16', DATE '2027-11-15', DATE '2027-12-25'
    ]) AS day
),

calculated AS (
    SELECT day
    FROM UNNEST(ARRAY_CONCAT(
        GENERATE_DATE_ARRAY(DATE '2024-01-01', DATE '2024-12-31'),
        GENERATE_DATE_ARRAY(DATE '2027-01-01', DATE '2027-12-31')
    )) AS day
    WHERE {{ is_public_holiday('day') }}
)

SELECT COALESCE(e.day, c.day) AS day, e.day IS NULL AS should_not_be_a_holiday
FROM expected e
FULL OUTER JOIN calculated c ON e.day = c.day
WHERE e.day IS NULL OR c.day IS NULL
