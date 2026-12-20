-- ==============================================
-- SAFETY INCIDENTS CLEANING PIPELINE
-- Output: DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS_CLEANED
-- Original SAFETY_INCIDENTS table is never modified.
-- SAFETY_INCIDENTS_EXCLUDED stores records excluded from SAFETY_INCIDENTS_CLEANED
-- ==============================================


CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS_CLEANED AS

WITH NORMALIZED AS (
    SELECT
        NULLIF(UPPER(TRIM(INCIDENT_ID)), '') AS INCIDENT_ID,
        NULLIF(UPPER(TRIM(TRIP_ID)), '') AS TRIP_ID,
        NULLIF(UPPER(TRIM(TRUCK_ID)), '') AS TRUCK_ID,
        NULLIF(UPPER(TRIM(DRIVER_ID)), '') AS DRIVER_ID,
        INCIDENT_DATE,
        NULLIF(TRIM(INCIDENT_TYPE), '') AS INCIDENT_TYPE,
        NULLIF(TRIM(LOCATION_CITY), '') AS LOCATION_CITY,
        NULLIF(UPPER(TRIM(LOCATION_STATE)), '') AS LOCATION_STATE,
        AT_FAULT_FLAG,
        INJURY_FLAG,
        VEHICLE_DAMAGE_COST,
        CARGO_DAMAGE_COST,
        CLAIM_AMOUNT,
        PREVENTABLE_FLAG,
        NULLIF(TRIM(DESCRIPTION), '') AS DESCRIPTION

    FROM DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS
),

RANKED AS (
    SELECT
        n.*,

        COUNT(*) OVER (
            PARTITION BY INCIDENT_ID
        ) AS INCIDENT_ID_COUNT,

        ROW_NUMBER() OVER (
            PARTITION BY INCIDENT_ID
            ORDER BY
                IFF(TRIP_ID IS NOT NULL, 1, 0) +
                IFF(TRUCK_ID IS NOT NULL, 1, 0) +
                IFF(DRIVER_ID IS NOT NULL, 1, 0) +
                IFF(INCIDENT_DATE IS NOT NULL, 1, 0) +
                IFF(INCIDENT_TYPE IS NOT NULL, 1, 0) +
                IFF(LOCATION_CITY IS NOT NULL, 1, 0) +
                IFF(CLAIM_AMOUNT IS NOT NULL, 1, 0)
                DESC,

                HASH(
                    INCIDENT_ID,
                    TRIP_ID,
                    TRUCK_ID,
                    DRIVER_ID,
                    INCIDENT_DATE,
                    INCIDENT_TYPE,
                    LOCATION_CITY,
                    LOCATION_STATE,
                    AT_FAULT_FLAG,
                    INJURY_FLAG,
                    VEHICLE_DAMAGE_COST,
                    CARGO_DAMAGE_COST,
                    CLAIM_AMOUNT,
                    PREVENTABLE_FLAG,
                    DESCRIPTION
                )
        ) AS ID_RANK

    FROM NORMALIZED n
)

SELECT
    INCIDENT_ID,
    TRIP_ID,
    TRUCK_ID,
    DRIVER_ID,
    INCIDENT_DATE,
    INCIDENT_TYPE,
    LOCATION_CITY,
    LOCATION_STATE,
    AT_FAULT_FLAG,
    INJURY_FLAG,
    VEHICLE_DAMAGE_COST,
    CARGO_DAMAGE_COST,
    CLAIM_AMOUNT,
    PREVENTABLE_FLAG,
    DESCRIPTION,

    ARRAY_CONSTRUCT_COMPACT(

        IFF(TRIP_ID IS NULL,
            'MISSING_TRIP_ID', NULL),

        IFF(TRUCK_ID IS NULL,
            'MISSING_TRUCK_ID', NULL),

        IFF(DRIVER_ID IS NULL,
            'MISSING_DRIVER_ID', NULL),

        IFF(INCIDENT_DATE IS NULL,
            'MISSING_INCIDENT_DATE', NULL),

        IFF(INCIDENT_DATE > CURRENT_TIMESTAMP(),
            'FUTURE_INCIDENT_DATE', NULL),

        IFF(INCIDENT_TYPE IS NULL,
            'MISSING_INCIDENT_TYPE', NULL),

        IFF(INCIDENT_TYPE IS NOT NULL
            AND INCIDENT_TYPE NOT IN ('Accident', 'Moving Violation', 'DOT Violation',
                                      'Equipment Damage', 'Customer Complaint'),
            'INVALID_INCIDENT_TYPE', NULL),

        IFF(LOCATION_CITY IS NULL,
            'MISSING_LOCATION_CITY', NULL),

        IFF(LOCATION_STATE IS NULL,
            'MISSING_LOCATION_STATE', NULL),

        IFF(LENGTH(LOCATION_STATE) <> 2,
            'INVALID_STATE_CODE', NULL),

        IFF(VEHICLE_DAMAGE_COST < 0,
            'NEGATIVE_VEHICLE_DAMAGE_COST', NULL),

        IFF(CARGO_DAMAGE_COST < 0,
            'NEGATIVE_CARGO_DAMAGE_COST', NULL),

        IFF(CLAIM_AMOUNT < 0,
            'NEGATIVE_CLAIM_AMOUNT', NULL),

        IFF(ABS(CLAIM_AMOUNT - (VEHICLE_DAMAGE_COST + CARGO_DAMAGE_COST)) > 0.01,
            'CLAIM_AMOUNT_MISMATCH', NULL),

        IFF(INCIDENT_ID_COUNT > 1,
            'DUPLICATE_INCIDENT_ID', NULL)

    ) AS DATA_QUALITY_FLAGS

FROM RANKED

WHERE ID_RANK = 1
  AND INCIDENT_ID IS NOT NULL;



-- Create a separate table (SAFETY_INCIDENTS_EXCLUDED) to store records excluded from SAFETY_INCIDENTS_CLEANED

CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS_EXCLUDED AS

WITH NORMALIZED AS (
    SELECT
        NULLIF(UPPER(TRIM(INCIDENT_ID)), '') AS INCIDENT_ID,
        NULLIF(UPPER(TRIM(TRIP_ID)), '') AS TRIP_ID,
        NULLIF(UPPER(TRIM(TRUCK_ID)), '') AS TRUCK_ID,
        NULLIF(UPPER(TRIM(DRIVER_ID)), '') AS DRIVER_ID,
        INCIDENT_DATE,
        NULLIF(TRIM(INCIDENT_TYPE), '') AS INCIDENT_TYPE,
        NULLIF(TRIM(LOCATION_CITY), '') AS LOCATION_CITY,
        NULLIF(UPPER(TRIM(LOCATION_STATE)), '') AS LOCATION_STATE,
        AT_FAULT_FLAG,
        INJURY_FLAG,
        VEHICLE_DAMAGE_COST,
        CARGO_DAMAGE_COST,
        CLAIM_AMOUNT,
        PREVENTABLE_FLAG,
        NULLIF(TRIM(DESCRIPTION), '') AS DESCRIPTION

    FROM DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS
),

RANKED AS (
    SELECT
        n.*,

        COUNT(*) OVER (
            PARTITION BY INCIDENT_ID
        ) AS INCIDENT_ID_COUNT,

        ROW_NUMBER() OVER (
            PARTITION BY INCIDENT_ID
            ORDER BY
                IFF(TRIP_ID IS NOT NULL, 1, 0) +
                IFF(TRUCK_ID IS NOT NULL, 1, 0) +
                IFF(DRIVER_ID IS NOT NULL, 1, 0) +
                IFF(INCIDENT_DATE IS NOT NULL, 1, 0) +
                IFF(INCIDENT_TYPE IS NOT NULL, 1, 0) +
                IFF(LOCATION_CITY IS NOT NULL, 1, 0) +
                IFF(CLAIM_AMOUNT IS NOT NULL, 1, 0)
                DESC,

                HASH(
                    INCIDENT_ID,
                    TRIP_ID,
                    TRUCK_ID,
                    DRIVER_ID,
                    INCIDENT_DATE,
                    INCIDENT_TYPE,
                    LOCATION_CITY,
                    LOCATION_STATE,
                    AT_FAULT_FLAG,
                    INJURY_FLAG,
                    VEHICLE_DAMAGE_COST,
                    CARGO_DAMAGE_COST,
                    CLAIM_AMOUNT,
                    PREVENTABLE_FLAG,
                    DESCRIPTION
                )
        ) AS ID_RANK

    FROM NORMALIZED n
)

SELECT
    *,
    CASE
        WHEN INCIDENT_ID IS NULL
            THEN 'MISSING_INCIDENT_ID'
        WHEN ID_RANK > 1
            THEN 'DUPLICATE_INCIDENT_ID'
    END AS EXCLUSION_REASON

FROM RANKED

WHERE INCIDENT_ID IS NULL
   OR ID_RANK > 1;



-- Check the cleaning results

SELECT
    (SELECT COUNT(*) FROM DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS)          AS ORIGINAL_ROWS,
    COUNT(*)                                                                AS CLEANED_ROWS,
    (SELECT COUNT(*) FROM DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS_EXCLUDED) AS EXCLUDED_ROWS,
    COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0)                            AS ROWS_WITH_QUALITY_FLAGS,
    COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) = 0)                            AS ROWS_WITH_NO_QUALITY_FLAGS,
    COUNT_IF(TRUCK_ID IS NULL)                                              AS NULL_TRUCK_IDS,
    COUNT_IF(DRIVER_ID IS NULL)                                             AS NULL_DRIVER_IDS
FROM DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS_CLEANED;
