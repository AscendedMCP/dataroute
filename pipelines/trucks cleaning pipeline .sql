-- ==============================================
-- TRUCKS CLEANING PIPELINE
-- Output: DB_C1_G3.ALL_SGL_FILES.TRUCKS_CLEANED
-- Original TRUCKS table is never modified.
-- ==============================================


CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.TRUCKS_CLEANED AS

WITH NORMALIZED AS (
    SELECT
        NULLIF(UPPER(TRIM(TRUCK_ID)), '') AS TRUCK_ID,
        UNIT_NUMBER,
        NULLIF(TRIM(MAKE), '') AS MAKE,
        MODEL_YEAR,
        NULLIF(UPPER(TRIM(VIN)), '') AS VIN,
        ACQUISITION_DATE,
        ACQUISITION_MILEAGE,
        NULLIF(TRIM(FUEL_TYPE), '') AS FUEL_TYPE,
        TANK_CAPACITY_GALLONS,

        CASE UPPER(TRIM(STATUS))
            WHEN 'ACTIVE' THEN 'Active'
            WHEN 'MAINTENANCE' THEN 'Maintenance'
            WHEN 'INACTIVE' THEN 'Inactive'
            ELSE NULLIF(TRIM(STATUS), '')
        END AS STATUS,

        NULLIF(TRIM(HOME_TERMINAL), '') AS HOME_TERMINAL

    FROM DB_C1_G3.ALL_SGL_FILES.TRUCKS
),

RANKED AS (
    SELECT
        n.*,

        COUNT(*) OVER (
            PARTITION BY TRUCK_ID
        ) AS TRUCK_ID_COUNT,

        COUNT(*) OVER (
            PARTITION BY VIN
        ) AS VIN_COUNT,

        ROW_NUMBER() OVER (
            PARTITION BY TRUCK_ID
            ORDER BY
                IFF(UNIT_NUMBER IS NOT NULL, 1, 0) +
                IFF(MAKE IS NOT NULL, 1, 0) +
                IFF(MODEL_YEAR IS NOT NULL, 1, 0) +
                IFF(VIN IS NOT NULL, 1, 0) +
                IFF(ACQUISITION_DATE IS NOT NULL, 1, 0) +
                IFF(STATUS IS NOT NULL, 1, 0) +
                IFF(HOME_TERMINAL IS NOT NULL, 1, 0)
                DESC,

                HASH(
                    TRUCK_ID,
                    UNIT_NUMBER,
                    MAKE,
                    MODEL_YEAR,
                    VIN,
                    ACQUISITION_DATE,
                    ACQUISITION_MILEAGE,
                    FUEL_TYPE,
                    TANK_CAPACITY_GALLONS,
                    STATUS,
                    HOME_TERMINAL
                )
        ) AS ID_RANK

    FROM NORMALIZED n
)

SELECT
    TRUCK_ID,
    UNIT_NUMBER,
    MAKE,
    MODEL_YEAR,
    VIN,
    ACQUISITION_DATE,
    ACQUISITION_MILEAGE,
    FUEL_TYPE,
    TANK_CAPACITY_GALLONS,
    STATUS,
    HOME_TERMINAL,

    ARRAY_CONSTRUCT_COMPACT(

        IFF(UNIT_NUMBER IS NULL,
            'MISSING_UNIT_NUMBER', NULL),

        IFF(MAKE IS NULL,
            'MISSING_MAKE', NULL),

        IFF(MODEL_YEAR IS NULL,
            'MISSING_MODEL_YEAR', NULL),

        IFF(VIN IS NULL,
            'MISSING_VIN', NULL),

        IFF(VIN_COUNT > 1 AND VIN IS NOT NULL,
            'DUPLICATE_VIN', NULL),

        IFF(ACQUISITION_DATE IS NULL,
            'MISSING_ACQUISITION_DATE', NULL),

        IFF(ACQUISITION_DATE > CURRENT_DATE(),
            'FUTURE_ACQUISITION_DATE', NULL),

        IFF(YEAR(ACQUISITION_DATE) < MODEL_YEAR - 1,
            'ACQUIRED_BEFORE_MODEL_YEAR', NULL),

        IFF(ACQUISITION_MILEAGE < 0,
            'NEGATIVE_ACQUISITION_MILEAGE', NULL),

        IFF(FUEL_TYPE IS NULL,
            'MISSING_FUEL_TYPE', NULL),

        IFF(TANK_CAPACITY_GALLONS IS NULL OR TANK_CAPACITY_GALLONS <= 0,
            'INVALID_TANK_CAPACITY', NULL),

        IFF(STATUS IS NULL,
            'MISSING_STATUS', NULL),

        IFF(STATUS IS NOT NULL
            AND STATUS NOT IN ('Active', 'Maintenance', 'Inactive'),
            'INVALID_STATUS', NULL),

        IFF(HOME_TERMINAL IS NULL,
            'MISSING_HOME_TERMINAL', NULL),

        IFF(TRUCK_ID_COUNT > 1,
            'DUPLICATE_TRUCK_ID', NULL)

    ) AS DATA_QUALITY_FLAGS

FROM RANKED

WHERE ID_RANK = 1
  AND TRUCK_ID IS NOT NULL;



-- View records that are flagged (have problems but are still included in TRUCKS_CLEANED)
SELECT *
FROM DB_C1_G3.ALL_SGL_FILES.TRUCKS_CLEANED
WHERE ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0;



-- Check the cleaning results
SELECT
    (SELECT COUNT(*) FROM DB_C1_G3.ALL_SGL_FILES.TRUCKS) AS ORIGINAL_ROWS,
    COUNT(*)                                             AS CLEANED_ROWS,
    COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0)         AS ROWS_WITH_QUALITY_FLAGS,
    COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) = 0)         AS ROWS_WITH_NO_QUALITY_FLAGS
FROM DB_C1_G3.ALL_SGL_FILES.TRUCKS_CLEANED;