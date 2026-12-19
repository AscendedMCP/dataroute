-- ==============================================
-- DRIVERS CLEANING PIPELINE
-- Output: DB_C1_G3.ALL_SGL_FILES.DRIVERS_CLEANED
-- Original DRIVERS table is never modified.
-- DRIVERS_EXCLUDED stores records excluded from DRIVERS_CLEANED
-- ==============================================


CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.DRIVERS_CLEANED AS

WITH NORMALIZED AS (
    SELECT
        NULLIF(UPPER(TRIM(DRIVER_ID)), '') AS DRIVER_ID,
        NULLIF(TRIM(FIRST_NAME), '') AS FIRST_NAME,
        NULLIF(TRIM(LAST_NAME), '') AS LAST_NAME,
        HIRE_DATE,
        TERMINATION_DATE,
        NULLIF(TRIM(LICENSE_NUMBER), '') AS LICENSE_NUMBER,
        NULLIF(UPPER(TRIM(LICENSE_STATE)), '') AS LICENSE_STATE,
        DATE_OF_BIRTH,
        NULLIF(TRIM(HOME_TERMINAL), '') AS HOME_TERMINAL,

        CASE UPPER(TRIM(EMPLOYMENT_STATUS))
            WHEN 'ACTIVE' THEN 'Active'
            WHEN 'TERMINATED' THEN 'Terminated'
            ELSE NULLIF(TRIM(EMPLOYMENT_STATUS), '')
        END AS EMPLOYMENT_STATUS,

        NULLIF(UPPER(TRIM(CDL_CLASS)), '') AS CDL_CLASS,
        YEARS_EXPERIENCE,

        -- Keep original status to identify invalid values
        EMPLOYMENT_STATUS AS SRC_EMPLOYMENT_STATUS

    FROM DB_C1_G3.ALL_SGL_FILES.DRIVERS
),

RANKED AS (
    SELECT
        n.*,

        COUNT(*) OVER (
            PARTITION BY DRIVER_ID
        ) AS DRIVER_ID_COUNT,

        ROW_NUMBER() OVER (
            PARTITION BY DRIVER_ID
            ORDER BY
                IFF(FIRST_NAME IS NOT NULL, 1, 0) +
                IFF(LAST_NAME IS NOT NULL, 1, 0) +
                IFF(HIRE_DATE IS NOT NULL, 1, 0) +
                IFF(LICENSE_NUMBER IS NOT NULL, 1, 0) +
                IFF(DATE_OF_BIRTH IS NOT NULL, 1, 0) +
                IFF(EMPLOYMENT_STATUS IS NOT NULL, 1, 0) +
                IFF(YEARS_EXPERIENCE IS NOT NULL, 1, 0)
                DESC,

                HASH(
                    DRIVER_ID,
                    FIRST_NAME,
                    LAST_NAME,
                    HIRE_DATE,
                    TERMINATION_DATE,
                    LICENSE_NUMBER,
                    LICENSE_STATE,
                    DATE_OF_BIRTH,
                    HOME_TERMINAL,
                    EMPLOYMENT_STATUS,
                    CDL_CLASS,
                    YEARS_EXPERIENCE
                )
        ) AS ID_RANK

    FROM NORMALIZED n
)

SELECT
    DRIVER_ID,
    FIRST_NAME,
    LAST_NAME,
    HIRE_DATE,
    TERMINATION_DATE,
    LICENSE_NUMBER,
    LICENSE_STATE,
    DATE_OF_BIRTH,
    HOME_TERMINAL,
    EMPLOYMENT_STATUS,
    CDL_CLASS,
    YEARS_EXPERIENCE,

    ARRAY_CONSTRUCT_COMPACT(

        IFF(DRIVER_ID IS NULL,
            'MISSING_DRIVER_ID', NULL),

        IFF(FIRST_NAME IS NULL,
            'MISSING_FIRST_NAME', NULL),

        IFF(LAST_NAME IS NULL,
            'MISSING_LAST_NAME', NULL),

        IFF(HIRE_DATE IS NULL,
            'MISSING_HIRE_DATE', NULL),

        IFF(LICENSE_NUMBER IS NULL,
            'MISSING_LICENSE_NUMBER', NULL),

        IFF(EMPLOYMENT_STATUS IS NULL,
            'MISSING_EMPLOYMENT_STATUS', NULL),

        IFF(
            SRC_EMPLOYMENT_STATUS IS NOT NULL
            AND TRIM(SRC_EMPLOYMENT_STATUS) <> ''
            AND EMPLOYMENT_STATUS NOT IN ('Active', 'Terminated'),
            'INVALID_EMPLOYMENT_STATUS',
            NULL
        ),

        IFF(HIRE_DATE > CURRENT_DATE(),
            'FUTURE_HIRE_DATE', NULL),

        IFF(DATE_OF_BIRTH > CURRENT_DATE(),
            'FUTURE_DATE_OF_BIRTH', NULL),

        IFF(
            TERMINATION_DATE IS NOT NULL
            AND HIRE_DATE IS NOT NULL
            AND TERMINATION_DATE < HIRE_DATE,
            'TERMINATION_BEFORE_HIRE_DATE',
            NULL
        ),

        IFF(YEARS_EXPERIENCE < 0,
            'NEGATIVE_YEARS_EXPERIENCE', NULL),

        IFF(DRIVER_ID_COUNT > 1,
            'DUPLICATE_DRIVER_ID', NULL)

    ) AS DATA_QUALITY_FLAGS

FROM RANKED

WHERE ID_RANK = 1
  AND DRIVER_ID IS NOT NULL;



-- Create a separate table (DRIVERS_EXCLUDED) to store records excluded from DRIVERS_CLEANED

CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.DRIVERS_EXCLUDED AS

WITH NORMALIZED AS (
    SELECT
        NULLIF(UPPER(TRIM(DRIVER_ID)), '') AS DRIVER_ID,
        NULLIF(TRIM(FIRST_NAME), '') AS FIRST_NAME,
        NULLIF(TRIM(LAST_NAME), '') AS LAST_NAME,
        HIRE_DATE,
        TERMINATION_DATE,
        NULLIF(TRIM(LICENSE_NUMBER), '') AS LICENSE_NUMBER,
        NULLIF(UPPER(TRIM(LICENSE_STATE)), '') AS LICENSE_STATE,
        DATE_OF_BIRTH,
        NULLIF(TRIM(HOME_TERMINAL), '') AS HOME_TERMINAL,

        CASE UPPER(TRIM(EMPLOYMENT_STATUS))
            WHEN 'ACTIVE' THEN 'Active'
            WHEN 'TERMINATED' THEN 'Terminated'
            ELSE NULLIF(TRIM(EMPLOYMENT_STATUS), '')
        END AS EMPLOYMENT_STATUS,

        NULLIF(UPPER(TRIM(CDL_CLASS)), '') AS CDL_CLASS,
        YEARS_EXPERIENCE,

        EMPLOYMENT_STATUS AS SRC_EMPLOYMENT_STATUS

    FROM DB_C1_G3.ALL_SGL_FILES.DRIVERS
),

RANKED AS (
    SELECT
        n.*,

        COUNT(*) OVER (
            PARTITION BY DRIVER_ID
        ) AS DRIVER_ID_COUNT,

        ROW_NUMBER() OVER (
            PARTITION BY DRIVER_ID
            ORDER BY
                IFF(FIRST_NAME IS NOT NULL, 1, 0) +
                IFF(LAST_NAME IS NOT NULL, 1, 0) +
                IFF(HIRE_DATE IS NOT NULL, 1, 0) +
                IFF(LICENSE_NUMBER IS NOT NULL, 1, 0) +
                IFF(DATE_OF_BIRTH IS NOT NULL, 1, 0) +
                IFF(EMPLOYMENT_STATUS IS NOT NULL, 1, 0) +
                IFF(YEARS_EXPERIENCE IS NOT NULL, 1, 0)
                DESC,

                HASH(
                    DRIVER_ID,
                    FIRST_NAME,
                    LAST_NAME,
                    HIRE_DATE,
                    TERMINATION_DATE,
                    LICENSE_NUMBER,
                    LICENSE_STATE,
                    DATE_OF_BIRTH,
                    HOME_TERMINAL,
                    EMPLOYMENT_STATUS,
                    CDL_CLASS,
                    YEARS_EXPERIENCE
                )
        ) AS ID_RANK

    FROM NORMALIZED n
)

SELECT
    *,
    CASE
        WHEN DRIVER_ID IS NULL
            THEN 'MISSING_DRIVER_ID'
        WHEN ID_RANK > 1
            THEN 'DUPLICATE_DRIVER_ID'
    END AS EXCLUSION_REASON

FROM RANKED

WHERE DRIVER_ID IS NULL
   OR ID_RANK > 1;



-- Check the cleaning results

SELECT
    COUNT(*) AS CLEANED_ROWS,

    COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0)
        AS ROWS_WITH_QUALITY_FLAGS,

    COUNT_IF(DRIVER_ID IS NULL)
        AS NULL_DRIVER_IDS,

    COUNT_IF(EMPLOYMENT_STATUS IS NULL)
        AS NULL_EMPLOYMENT_STATUS,

    COUNT_IF(
        ARRAY_SIZE(DATA_QUALITY_FLAGS) = 0
    ) AS ROWS_WITH_NO_QUALITY_FLAGS

FROM DB_C1_G3.ALL_SGL_FILES.DRIVERS_CLEANED;


-- View records that are flagged (have problems but are still included in DRIVERS_CLEANED)
SELECT *
FROM DB_C1_G3.ALL_SGL_FILES.DRIVERS_CLEANED
WHERE ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0;


-- Check excluded records
SELECT *
FROM DB_C1_G3.ALL_SGL_FILES.DRIVERS_EXCLUDED;

-- Count excluded records
SELECT
    COUNT(*) AS TOTAL_EXCLUDED_ROWS
FROM DB_C1_G3.ALL_SGL_FILES.DRIVERS_EXCLUDED;