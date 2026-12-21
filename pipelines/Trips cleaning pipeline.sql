-- ==============================================
-- TRIPS CLEANING PIPELINE
-- Output: DB_C1_G3.ALL_SGL_FILES.TRIPS_CLEANED
-- Original TRIPS table is never modified.
-- ==============================================


CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.TRIPS_CLEANED AS

WITH NORMALIZED AS (
    SELECT
        NULLIF(UPPER(TRIM(TRIP_ID)), '') AS TRIP_ID,
        NULLIF(UPPER(TRIM(LOAD_ID)), '') AS LOAD_ID,
        NULLIF(UPPER(TRIM(DRIVER_ID)), '') AS DRIVER_ID,
        NULLIF(UPPER(TRIM(TRUCK_ID)), '') AS TRUCK_ID,
        NULLIF(UPPER(TRIM(TRAILER_ID)), '') AS TRAILER_ID,
        DISPATCH_DATE,
        ACTUAL_DISTANCE_MILES,
        ACTUAL_DURATION_HOURS,
        FUEL_GALLONS_USED,
        AVERAGE_MPG,
        IDLE_TIME_HOURS,

        CASE UPPER(TRIM(TRIP_STATUS))
            WHEN 'COMPLETED' THEN 'Completed'
            ELSE NULLIF(TRIM(TRIP_STATUS), '')
        END AS TRIP_STATUS

    FROM DB_C1_G3.ALL_SGL_FILES.TRIPS
),

RANKED AS (
    SELECT
        n.*,

        COUNT(*) OVER (
            PARTITION BY TRIP_ID
        ) AS TRIP_ID_COUNT,

        ROW_NUMBER() OVER (
            PARTITION BY TRIP_ID
            ORDER BY
                IFF(LOAD_ID IS NOT NULL, 1, 0) +
                IFF(DRIVER_ID IS NOT NULL, 1, 0) +
                IFF(TRUCK_ID IS NOT NULL, 1, 0) +
                IFF(TRAILER_ID IS NOT NULL, 1, 0) +
                IFF(DISPATCH_DATE IS NOT NULL, 1, 0) +
                IFF(ACTUAL_DISTANCE_MILES IS NOT NULL, 1, 0) +
                IFF(FUEL_GALLONS_USED IS NOT NULL, 1, 0) +
                IFF(TRIP_STATUS IS NOT NULL, 1, 0)
                DESC,

                HASH(
                    TRIP_ID,
                    LOAD_ID,
                    DRIVER_ID,
                    TRUCK_ID,
                    TRAILER_ID,
                    DISPATCH_DATE,
                    ACTUAL_DISTANCE_MILES,
                    ACTUAL_DURATION_HOURS,
                    FUEL_GALLONS_USED,
                    AVERAGE_MPG,
                    IDLE_TIME_HOURS,
                    TRIP_STATUS
                )
        ) AS ID_RANK

    FROM NORMALIZED n
)

SELECT
    TRIP_ID,
    LOAD_ID,
    DRIVER_ID,
    TRUCK_ID,
    TRAILER_ID,
    DISPATCH_DATE,
    ACTUAL_DISTANCE_MILES,
    ACTUAL_DURATION_HOURS,
    FUEL_GALLONS_USED,
    AVERAGE_MPG,
    IDLE_TIME_HOURS,
    TRIP_STATUS,

    ARRAY_CONSTRUCT_COMPACT(

        IFF(LOAD_ID IS NULL,
            'MISSING_LOAD_ID', NULL),

        IFF(DRIVER_ID IS NULL,
            'MISSING_DRIVER_ID', NULL),

        IFF(TRUCK_ID IS NULL,
            'MISSING_TRUCK_ID', NULL),

        IFF(TRAILER_ID IS NULL,
            'MISSING_TRAILER_ID', NULL),

        IFF(DISPATCH_DATE IS NULL,
            'MISSING_DISPATCH_DATE', NULL),

        IFF(DISPATCH_DATE > CURRENT_DATE(),
            'FUTURE_DISPATCH_DATE', NULL),

        IFF(ACTUAL_DISTANCE_MILES <= 0,
            'INVALID_DISTANCE', NULL),

        IFF(ACTUAL_DURATION_HOURS <= 0,
            'INVALID_DURATION', NULL),

        IFF(FUEL_GALLONS_USED <= 0,
            'INVALID_FUEL_USED', NULL),

        IFF(AVERAGE_MPG <= 0,
            'INVALID_AVERAGE_MPG', NULL),

        IFF(IDLE_TIME_HOURS < 0,
            'NEGATIVE_IDLE_TIME', NULL),

        IFF(IDLE_TIME_HOURS > ACTUAL_DURATION_HOURS,
            'IDLE_TIME_EXCEEDS_DURATION', NULL),

        IFF(TRIP_STATUS IS NULL,
            'MISSING_TRIP_STATUS', NULL),

        IFF(TRIP_ID_COUNT > 1,
            'DUPLICATE_TRIP_ID', NULL)

    ) AS DATA_QUALITY_FLAGS

FROM RANKED

WHERE ID_RANK = 1
  AND TRIP_ID IS NOT NULL;



-- View records that are flagged (have problems but are still included in TRIPS_CLEANED)
SELECT *
FROM DB_C1_G3.ALL_SGL_FILES.TRIPS_CLEANED
WHERE ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0;



-- Check the cleaning results
SELECT
    (SELECT COUNT(*) FROM DB_C1_G3.ALL_SGL_FILES.TRIPS) AS ORIGINAL_ROWS,
    COUNT(*)                                            AS CLEANED_ROWS,
    COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0)        AS ROWS_WITH_QUALITY_FLAGS,
    COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) = 0)        AS ROWS_WITH_NO_QUALITY_FLAGS,
    COUNT_IF(DRIVER_ID IS NULL)                         AS NULL_DRIVER_IDS,
    COUNT_IF(TRUCK_ID IS NULL)                          AS NULL_TRUCK_IDS,
    COUNT_IF(TRAILER_ID IS NULL)                        AS NULL_TRAILER_IDS
FROM DB_C1_G3.ALL_SGL_FILES.TRIPS_CLEANED;
