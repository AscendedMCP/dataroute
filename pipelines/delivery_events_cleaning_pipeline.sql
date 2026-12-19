-- ==============================================
-- DELIVERY EVENTS CLEANING PIPELINE
-- Output: DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS_CLEANED
-- Original DELIVERY_EVENTS table is never modified.
-- DELIVERY_EVENTS_EXCLUDED stores records excluded from DELIVERY_EVENTS_CLEANED
-- ==============================================


CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS_CLEANED AS

WITH NORMALIZED AS (
    SELECT
        NULLIF(UPPER(TRIM(EVENT_ID)), '') AS EVENT_ID,
        NULLIF(UPPER(TRIM(LOAD_ID)), '') AS LOAD_ID,
        NULLIF(UPPER(TRIM(TRIP_ID)), '') AS TRIP_ID,

        CASE UPPER(TRIM(EVENT_TYPE))
            WHEN 'PICKUP' THEN 'Pickup'
            WHEN 'DELIVERY' THEN 'Delivery'
            ELSE NULLIF(TRIM(EVENT_TYPE), '')
        END AS EVENT_TYPE,

        NULLIF(UPPER(TRIM(FACILITY_ID)), '') AS FACILITY_ID,
        SCHEDULED_DATETIME,
        ACTUAL_DATETIME,
        DETENTION_MINUTES,
        ON_TIME_FLAG,
        NULLIF(TRIM(LOCATION_CITY), '') AS LOCATION_CITY,
        NULLIF(UPPER(TRIM(LOCATION_STATE)), '') AS LOCATION_STATE,

        -- Keep original event type to identify invalid values
        EVENT_TYPE AS SRC_EVENT_TYPE

    FROM DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS
),

RANKED AS (
    SELECT
        n.*,

        COUNT(*) OVER (
            PARTITION BY EVENT_ID
        ) AS EVENT_ID_COUNT,

        -- Actual pickup time of the load, used to check delivery sequence
        MIN(IFF(EVENT_TYPE = 'Pickup', ACTUAL_DATETIME, NULL)) OVER (
            PARTITION BY LOAD_ID
        ) AS LOAD_PICKUP_ACTUAL,

        ROW_NUMBER() OVER (
            PARTITION BY EVENT_ID
            ORDER BY
                IFF(LOAD_ID IS NOT NULL, 1, 0) +
                IFF(TRIP_ID IS NOT NULL, 1, 0) +
                IFF(EVENT_TYPE IS NOT NULL, 1, 0) +
                IFF(FACILITY_ID IS NOT NULL, 1, 0) +
                IFF(SCHEDULED_DATETIME IS NOT NULL, 1, 0) +
                IFF(ACTUAL_DATETIME IS NOT NULL, 1, 0) +
                IFF(DETENTION_MINUTES IS NOT NULL, 1, 0) +
                IFF(ON_TIME_FLAG IS NOT NULL, 1, 0) +
                IFF(LOCATION_CITY IS NOT NULL, 1, 0) +
                IFF(LOCATION_STATE IS NOT NULL, 1, 0)
                DESC,

                HASH(
                    EVENT_ID,
                    LOAD_ID,
                    TRIP_ID,
                    EVENT_TYPE,
                    FACILITY_ID,
                    SCHEDULED_DATETIME,
                    ACTUAL_DATETIME,
                    DETENTION_MINUTES,
                    ON_TIME_FLAG,
                    LOCATION_CITY,
                    LOCATION_STATE
                )
        ) AS ID_RANK

    FROM NORMALIZED n
),

-- Foreign keys are informational in Snowflake (not enforced),
-- so orphaned references are checked explicitly
REF_CHECKED AS (
    SELECT
        r.*,
        (l.LOAD_ID IS NULL)     AS LOAD_NOT_FOUND,
        (t.TRIP_ID IS NULL)     AS TRIP_NOT_FOUND,
        (f.FACILITY_ID IS NULL) AS FACILITY_NOT_FOUND

    FROM RANKED r

    LEFT JOIN (
        SELECT DISTINCT UPPER(TRIM(LOAD_ID)) AS LOAD_ID
        FROM DB_C1_G3.ALL_SGL_FILES.LOADS
    ) l ON r.LOAD_ID = l.LOAD_ID

    LEFT JOIN (
        SELECT DISTINCT UPPER(TRIM(TRIP_ID)) AS TRIP_ID
        FROM DB_C1_G3.ALL_SGL_FILES.TRIPS
    ) t ON r.TRIP_ID = t.TRIP_ID

    LEFT JOIN (
        SELECT DISTINCT UPPER(TRIM(FACILITY_ID)) AS FACILITY_ID
        FROM DB_C1_G3.ALL_SGL_FILES.FACILITIES
    ) f ON r.FACILITY_ID = f.FACILITY_ID
)

SELECT
    EVENT_ID,
    LOAD_ID,
    TRIP_ID,
    EVENT_TYPE,
    FACILITY_ID,
    SCHEDULED_DATETIME,
    ACTUAL_DATETIME,
    DETENTION_MINUTES,
    ON_TIME_FLAG,
    LOCATION_CITY,
    LOCATION_STATE,

    ARRAY_CONSTRUCT_COMPACT(

        IFF(EVENT_ID IS NULL,
            'MISSING_EVENT_ID', NULL),

        IFF(LOAD_ID IS NULL,
            'MISSING_LOAD_ID', NULL),

        IFF(TRIP_ID IS NULL,
            'MISSING_TRIP_ID', NULL),

        IFF(FACILITY_ID IS NULL,
            'MISSING_FACILITY_ID', NULL),

        IFF(EVENT_TYPE IS NULL,
            'MISSING_EVENT_TYPE', NULL),

        IFF(
            SRC_EVENT_TYPE IS NOT NULL
            AND TRIM(SRC_EVENT_TYPE) <> ''
            AND EVENT_TYPE NOT IN ('Pickup', 'Delivery'),
            'INVALID_EVENT_TYPE',
            NULL
        ),

        IFF(SCHEDULED_DATETIME IS NULL,
            'MISSING_SCHEDULED_DATETIME', NULL),

        IFF(ACTUAL_DATETIME IS NULL,
            'MISSING_ACTUAL_DATETIME', NULL),

        IFF(DETENTION_MINUTES IS NULL,
            'MISSING_DETENTION_MINUTES', NULL),

        IFF(ON_TIME_FLAG IS NULL,
            'MISSING_ON_TIME_FLAG', NULL),

        IFF(LOCATION_CITY IS NULL,
            'MISSING_LOCATION_CITY', NULL),

        IFF(LOCATION_STATE IS NULL,
            'MISSING_LOCATION_STATE', NULL),

        IFF(ACTUAL_DATETIME > CURRENT_TIMESTAMP(),
            'FUTURE_ACTUAL_DATETIME', NULL),

        IFF(DETENTION_MINUTES < 0,
            'NEGATIVE_DETENTION_MINUTES', NULL),

        -- Expect a 2-letter state code
        IFF(
            LOCATION_STATE IS NOT NULL
            AND NOT REGEXP_LIKE(LOCATION_STATE, '^[A-Z]{2}$'),
            'INVALID_LOCATION_STATE',
            NULL
        ),

        -- ON_TIME_FLAG follows a 120-minute grace window:
        -- on time = ACTUAL_DATETIME is no more than 120 minutes after SCHEDULED_DATETIME
        IFF(
            ON_TIME_FLAG = TRUE
            AND ACTUAL_DATETIME IS NOT NULL
            AND SCHEDULED_DATETIME IS NOT NULL
            AND DATEDIFF('minute', SCHEDULED_DATETIME, ACTUAL_DATETIME) > 120,
            'ON_TIME_FLAG_MISMATCH',
            NULL
        ),

        IFF(
            ON_TIME_FLAG = FALSE
            AND ACTUAL_DATETIME IS NOT NULL
            AND SCHEDULED_DATETIME IS NOT NULL
            AND DATEDIFF('minute', SCHEDULED_DATETIME, ACTUAL_DATETIME) <= 120,
            'LATE_FLAG_MISMATCH',
            NULL
        ),

        -- A delivery cannot happen before its load was picked up
        IFF(
            EVENT_TYPE = 'Delivery'
            AND ACTUAL_DATETIME IS NOT NULL
            AND LOAD_PICKUP_ACTUAL IS NOT NULL
            AND ACTUAL_DATETIME < LOAD_PICKUP_ACTUAL,
            'DELIVERY_BEFORE_PICKUP',
            NULL
        ),

        IFF(LOAD_ID IS NOT NULL AND LOAD_NOT_FOUND,
            'ORPHAN_LOAD_ID', NULL),

        IFF(TRIP_ID IS NOT NULL AND TRIP_NOT_FOUND,
            'ORPHAN_TRIP_ID', NULL),

        IFF(FACILITY_ID IS NOT NULL AND FACILITY_NOT_FOUND,
            'ORPHAN_FACILITY_ID', NULL),

        IFF(EVENT_ID_COUNT > 1,
            'DUPLICATE_EVENT_ID', NULL)

    ) AS DATA_QUALITY_FLAGS

FROM REF_CHECKED

WHERE ID_RANK = 1
  AND EVENT_ID IS NOT NULL;



-- Create a separate table (DELIVERY_EVENTS_EXCLUDED) to store records excluded from DELIVERY_EVENTS_CLEANED

CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS_EXCLUDED AS

WITH NORMALIZED AS (
    SELECT
        NULLIF(UPPER(TRIM(EVENT_ID)), '') AS EVENT_ID,
        NULLIF(UPPER(TRIM(LOAD_ID)), '') AS LOAD_ID,
        NULLIF(UPPER(TRIM(TRIP_ID)), '') AS TRIP_ID,

        CASE UPPER(TRIM(EVENT_TYPE))
            WHEN 'PICKUP' THEN 'Pickup'
            WHEN 'DELIVERY' THEN 'Delivery'
            ELSE NULLIF(TRIM(EVENT_TYPE), '')
        END AS EVENT_TYPE,

        NULLIF(UPPER(TRIM(FACILITY_ID)), '') AS FACILITY_ID,
        SCHEDULED_DATETIME,
        ACTUAL_DATETIME,
        DETENTION_MINUTES,
        ON_TIME_FLAG,
        NULLIF(TRIM(LOCATION_CITY), '') AS LOCATION_CITY,
        NULLIF(UPPER(TRIM(LOCATION_STATE)), '') AS LOCATION_STATE,

        EVENT_TYPE AS SRC_EVENT_TYPE

    FROM DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS
),

RANKED AS (
    SELECT
        n.*,

        COUNT(*) OVER (
            PARTITION BY EVENT_ID
        ) AS EVENT_ID_COUNT,

        ROW_NUMBER() OVER (
            PARTITION BY EVENT_ID
            ORDER BY
                IFF(LOAD_ID IS NOT NULL, 1, 0) +
                IFF(TRIP_ID IS NOT NULL, 1, 0) +
                IFF(EVENT_TYPE IS NOT NULL, 1, 0) +
                IFF(FACILITY_ID IS NOT NULL, 1, 0) +
                IFF(SCHEDULED_DATETIME IS NOT NULL, 1, 0) +
                IFF(ACTUAL_DATETIME IS NOT NULL, 1, 0) +
                IFF(DETENTION_MINUTES IS NOT NULL, 1, 0) +
                IFF(ON_TIME_FLAG IS NOT NULL, 1, 0) +
                IFF(LOCATION_CITY IS NOT NULL, 1, 0) +
                IFF(LOCATION_STATE IS NOT NULL, 1, 0)
                DESC,

                HASH(
                    EVENT_ID,
                    LOAD_ID,
                    TRIP_ID,
                    EVENT_TYPE,
                    FACILITY_ID,
                    SCHEDULED_DATETIME,
                    ACTUAL_DATETIME,
                    DETENTION_MINUTES,
                    ON_TIME_FLAG,
                    LOCATION_CITY,
                    LOCATION_STATE
                )
        ) AS ID_RANK

    FROM NORMALIZED n
)

SELECT
    *,
    CASE
        WHEN EVENT_ID IS NULL
            THEN 'MISSING_EVENT_ID'
        WHEN ID_RANK > 1
            THEN 'DUPLICATE_EVENT_ID'
    END AS EXCLUSION_REASON

FROM RANKED

WHERE EVENT_ID IS NULL
   OR ID_RANK > 1;



-- Check the cleaning results

SELECT
    COUNT(*) AS CLEANED_ROWS,

    COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0)
        AS ROWS_WITH_QUALITY_FLAGS,

    COUNT_IF(EVENT_ID IS NULL)
        AS NULL_EVENT_IDS,

    COUNT_IF(EVENT_TYPE IS NULL)
        AS NULL_EVENT_TYPE,

    COUNT_IF(
        ARRAY_SIZE(DATA_QUALITY_FLAGS) = 0
    ) AS ROWS_WITH_NO_QUALITY_FLAGS

FROM DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS_CLEANED;


-- Breakdown of each data quality flag
SELECT
    f.VALUE::STRING AS DATA_QUALITY_FLAG,
    COUNT(*) AS FLAGGED_ROWS
FROM DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS_CLEANED,
     LATERAL FLATTEN(INPUT => DATA_QUALITY_FLAGS) f
GROUP BY 1
ORDER BY FLAGGED_ROWS DESC;


-- View records that are flagged (have problems but are still included in DELIVERY_EVENTS_CLEANED)
SELECT *
FROM DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS_CLEANED
WHERE ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0;


-- Check excluded records
SELECT *
FROM DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS_EXCLUDED;

-- Count excluded records
SELECT
    COUNT(*) AS TOTAL_EXCLUDED_ROWS
FROM DB_C1_G3.ALL_SGL_FILES.DELIVERY_EVENTS_EXCLUDED;
