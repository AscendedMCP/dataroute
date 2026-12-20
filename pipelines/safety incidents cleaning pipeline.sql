-- ==============================================
-- SAFETY INCIDENTS CLEANING PIPELINE
-- Output: DB_C1_G3.ALL_SGL_FILES.SAFETY_INCIDENTS_CLEANED
-- Original SAFETY_INCIDENTS table is never modified.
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

        IFF(LENGTH(LOCATION_STATE)
