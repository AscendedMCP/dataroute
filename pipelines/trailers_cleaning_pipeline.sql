-- Repeatable trailers quality check and cleaning pipeline
-- Source: DB_C1_G3.ALL_SGL_FILES.TRAILERS (180 source rows)
-- Review the diagnostic counts first. Re-running replaces only TRAILERS_CLEANED.
-- Missing values are stored as 'unknown'; invalid values are stored as 'invalid'.
-- Data columns are VARCHAR to support these sentinels alongside valid values.

WITH src AS (
    SELECT * FROM DB_C1_G3.ALL_SGL_FILES.TRAILERS
),
ranked AS (
    SELECT s.*,
           ROW_NUMBER() OVER (PARTITION BY UPPER(TRIM(TRAILER_ID)) ORDER BY TRAILER_ID) AS id_rank,
           COUNT(*) OVER (PARTITION BY TRAILER_NUMBER) AS trailer_number_count,
           COUNT(*) OVER (PARTITION BY UPPER(TRIM(VIN))) AS vin_count
    FROM src s
)
SELECT
    COUNT(*) AS source_rows,
    COUNT_IF(TRAILER_ID IS NULL OR TRIM(TRAILER_ID) = '') AS null_or_blank_trailer_id,
    COUNT_IF(TRAILER_NUMBER IS NULL) AS null_trailer_number,
    COUNT_IF(TRAILER_TYPE IS NULL OR TRIM(TRAILER_TYPE) = '') AS null_or_blank_trailer_type,
    COUNT_IF(LENGTH_FEET IS NULL) AS null_length_feet,
    COUNT_IF(MODEL_YEAR IS NULL) AS null_model_year,
    COUNT_IF(VIN IS NULL OR TRIM(VIN) = '') AS null_or_blank_vin,
    COUNT_IF(ACQUISITION_DATE IS NULL) AS null_acquisition_date,
    COUNT_IF(STATUS IS NULL OR TRIM(STATUS) = '') AS null_or_blank_status,
    COUNT_IF(CURRENT_LOCATION IS NULL OR TRIM(CURRENT_LOCATION) = '') AS null_or_blank_current_location,
    COUNT_IF(id_rank > 1) AS duplicate_trailer_id_rows,
    COUNT_IF(trailer_number IS NOT NULL AND trailer_number_count > 1) AS duplicate_trailer_number_rows,
    COUNT_IF(VIN IS NOT NULL AND vin_count > 1) AS duplicate_vin_rows,
    COUNT_IF(TRAILER_ID IS NOT NULL AND NOT REGEXP_LIKE(UPPER(TRIM(TRAILER_ID)), '^TRL[0-9]{5}$')) AS invalid_trailer_id_format,
    COUNT_IF(TRAILER_NUMBER IS NOT NULL AND TRAILER_NUMBER <= 0) AS invalid_trailer_number,
    COUNT_IF(TRAILER_TYPE IS NOT NULL AND UPPER(TRIM(TRAILER_TYPE)) NOT IN ('DRY VAN','REFRIGERATED')) AS invalid_trailer_type,
    COUNT_IF(LENGTH_FEET IS NOT NULL AND (LENGTH_FEET <= 0 OR LENGTH_FEET > 100)) AS invalid_length_feet,
    COUNT_IF(MODEL_YEAR IS NOT NULL AND (MODEL_YEAR < 1950 OR MODEL_YEAR > YEAR(CURRENT_DATE()))) AS invalid_model_year,
    COUNT_IF(VIN IS NOT NULL AND NOT REGEXP_LIKE(UPPER(TRIM(VIN)), '^[A-Z0-9]{18}$')) AS invalid_vin_format,
    COUNT_IF(ACQUISITION_DATE > CURRENT_DATE()) AS future_acquisition_date,
    COUNT_IF(STATUS IS NOT NULL AND UPPER(TRIM(STATUS)) NOT IN ('ACTIVE','INACTIVE','MAINTENANCE','RETIRED')) AS invalid_status
FROM ranked;

CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.TRAILERS_CLEANED AS
WITH normalized AS (
    SELECT
        NULLIF(UPPER(TRIM(TRAILER_ID)), '') AS TRAILER_ID,
        TRAILER_NUMBER,
        CASE UPPER(TRIM(TRAILER_TYPE))
            WHEN 'DRY VAN' THEN 'Dry Van'
            WHEN 'REFRIGERATED' THEN 'Refrigerated'
        END AS TRAILER_TYPE,
        CASE WHEN LENGTH_FEET BETWEEN 1 AND 100 THEN LENGTH_FEET END AS LENGTH_FEET,
        CASE WHEN MODEL_YEAR BETWEEN 1950 AND YEAR(CURRENT_DATE()) THEN MODEL_YEAR END AS MODEL_YEAR,
        CASE WHEN REGEXP_LIKE(UPPER(TRIM(VIN)), '^[A-Z0-9]{18}$') THEN UPPER(TRIM(VIN)) END AS VIN,
        CASE WHEN ACQUISITION_DATE <= CURRENT_DATE() THEN ACQUISITION_DATE END AS ACQUISITION_DATE,
        CASE UPPER(TRIM(STATUS))
            WHEN 'ACTIVE' THEN 'Active'
            WHEN 'INACTIVE' THEN 'Inactive'
            WHEN 'MAINTENANCE' THEN 'Maintenance'
            WHEN 'RETIRED' THEN 'Retired'
        END AS STATUS,
        NULLIF(INITCAP(TRIM(CURRENT_LOCATION)), '') AS CURRENT_LOCATION,
        TRAILER_ID AS source_trailer_id,
        TRAILER_NUMBER AS source_trailer_number,
        TRAILER_TYPE AS source_trailer_type,
        LENGTH_FEET AS source_length_feet,
        MODEL_YEAR AS source_model_year,
        VIN AS source_vin,
        ACQUISITION_DATE AS source_acquisition_date,
        STATUS AS source_status,
        CURRENT_LOCATION AS source_current_location
    FROM DB_C1_G3.ALL_SGL_FILES.TRAILERS
), scored AS (
    SELECT n.*,
        COUNT(*) OVER (PARTITION BY TRAILER_ID) AS id_count,
        COUNT(*) OVER (PARTITION BY source_trailer_number) AS trailer_number_count,
        COUNT(*) OVER (PARTITION BY UPPER(TRIM(source_vin))) AS vin_count,
        ROW_NUMBER() OVER (
            PARTITION BY CASE WHEN TRAILER_ID IS NULL THEN '__MISSING__' || TO_VARCHAR(HASH(source_trailer_id,source_trailer_number,source_trailer_type,source_length_feet,source_model_year,source_vin,source_acquisition_date,source_status,source_current_location)) ELSE TRAILER_ID END
            ORDER BY IFF(VIN IS NOT NULL, 1, 0) + IFF(ACQUISITION_DATE IS NOT NULL, 1, 0) DESC,
                     source_trailer_id
        ) AS id_rank
    FROM normalized n
), cleaned AS (
    SELECT
        CASE WHEN s.source_trailer_id IS NULL OR TRIM(s.source_trailer_id)='' THEN 'unknown'
             WHEN NOT REGEXP_LIKE(UPPER(TRIM(s.source_trailer_id)), '^TRL[0-9]{5}$') THEN 'invalid'
             ELSE s.TRAILER_ID END AS TRAILER_ID,
        CASE WHEN s.source_trailer_number IS NULL THEN 'unknown'
             WHEN s.source_trailer_number <= 0 THEN 'invalid'
             ELSE TO_VARCHAR(s.source_trailer_number) END AS TRAILER_NUMBER,
        CASE WHEN s.source_trailer_type IS NULL OR TRIM(s.source_trailer_type)='' THEN 'unknown'
             WHEN s.TRAILER_TYPE IS NULL THEN 'invalid' ELSE s.TRAILER_TYPE END AS TRAILER_TYPE,
        CASE WHEN s.source_length_feet IS NULL THEN 'unknown'
             WHEN s.LENGTH_FEET IS NULL THEN 'invalid' ELSE TO_VARCHAR(s.LENGTH_FEET) END AS LENGTH_FEET,
        CASE WHEN s.source_model_year IS NULL THEN 'unknown'
             WHEN s.MODEL_YEAR IS NULL THEN 'invalid' ELSE TO_VARCHAR(s.MODEL_YEAR) END AS MODEL_YEAR,
        CASE WHEN s.source_vin IS NULL OR TRIM(s.source_vin)='' THEN 'unknown'
             WHEN s.VIN IS NULL THEN 'invalid' ELSE s.VIN END AS VIN,
        CASE WHEN s.source_acquisition_date IS NULL THEN 'unknown'
             WHEN s.source_acquisition_date>CURRENT_DATE() THEN 'invalid'
             ELSE TO_VARCHAR(s.ACQUISITION_DATE,'YYYY-MM-DD') END AS ACQUISITION_DATE,
        CASE WHEN s.source_status IS NULL OR TRIM(s.source_status)='' THEN 'unknown'
             WHEN s.STATUS IS NULL THEN 'invalid' ELSE s.STATUS END AS STATUS,
        CASE WHEN s.source_current_location IS NULL OR TRIM(s.source_current_location)='' THEN 'unknown'
             ELSE s.CURRENT_LOCATION END AS CURRENT_LOCATION,
        ARRAY_CONSTRUCT_COMPACT(
            IFF(s.source_trailer_id IS NULL OR TRIM(s.source_trailer_id)='', 'MISSING_TRAILER_ID', NULL),
            IFF(s.source_trailer_id IS NOT NULL AND TRIM(s.source_trailer_id)<>'' AND NOT REGEXP_LIKE(UPPER(TRIM(s.source_trailer_id)), '^TRL[0-9]{5}$'), 'INVALID_TRAILER_ID', NULL),
            IFF(s.source_trailer_number IS NULL, 'MISSING_TRAILER_NUMBER', NULL),
            IFF(s.source_trailer_number IS NOT NULL AND s.source_trailer_number<=0, 'INVALID_TRAILER_NUMBER', NULL),
            IFF(s.source_trailer_type IS NULL OR TRIM(s.source_trailer_type)='', 'MISSING_TRAILER_TYPE', NULL),
            IFF(s.source_trailer_type IS NOT NULL AND TRIM(s.source_trailer_type)<>'' AND s.TRAILER_TYPE IS NULL, 'INVALID_TRAILER_TYPE', NULL),
            IFF(s.source_length_feet IS NULL, 'MISSING_LENGTH_FEET', NULL),
            IFF(s.source_length_feet IS NOT NULL AND s.LENGTH_FEET IS NULL, 'INVALID_LENGTH_FEET', NULL),
            IFF(s.source_model_year IS NULL, 'MISSING_MODEL_YEAR', NULL),
            IFF(s.source_model_year IS NOT NULL AND s.MODEL_YEAR IS NULL, 'INVALID_MODEL_YEAR', NULL),
            IFF(s.source_vin IS NULL OR TRIM(s.source_vin)='', 'MISSING_VIN', NULL),
            IFF(s.source_vin IS NOT NULL AND TRIM(s.source_vin)<>'' AND s.VIN IS NULL, 'INVALID_VIN_FORMAT', NULL),
            IFF(s.source_acquisition_date IS NULL, 'MISSING_ACQUISITION_DATE', NULL),
            IFF(s.source_acquisition_date>CURRENT_DATE(), 'FUTURE_ACQUISITION_DATE', NULL),
            IFF(s.source_status IS NULL OR TRIM(s.source_status)='', 'MISSING_STATUS', NULL),
            IFF(s.source_status IS NOT NULL AND TRIM(s.source_status)<>'' AND s.STATUS IS NULL, 'INVALID_STATUS', NULL),
            IFF(s.source_current_location IS NULL OR TRIM(s.source_current_location)='', 'MISSING_CURRENT_LOCATION', NULL),
            IFF(s.trailer_number_count>1, 'DUPLICATE_TRAILER_NUMBER', NULL),
            IFF(s.vin_count>1 AND s.source_vin IS NOT NULL, 'DUPLICATE_VIN', NULL)
        ) AS DATA_QUALITY_FLAGS
    FROM scored s
    WHERE s.id_rank=1
)
SELECT * FROM cleaned;

-- Post-run verification: check row counts, quality flags, and sentinel values.
SELECT COUNT(*) AS cleaned_rows,
       COUNT_IF(ARRAY_SIZE(DATA_QUALITY_FLAGS) > 0) AS rows_with_quality_flags,
       COUNT_IF(TRAILER_ID='unknown') AS unknown_trailer_id,
       COUNT_IF(TRAILER_ID='invalid') AS invalid_trailer_id,
       COUNT_IF(TRAILER_NUMBER='unknown') AS unknown_trailer_number,
       COUNT_IF(TRAILER_NUMBER='invalid') AS invalid_trailer_number,
       COUNT_IF(TRAILER_TYPE='unknown') AS unknown_trailer_type,
       COUNT_IF(TRAILER_TYPE='invalid') AS invalid_trailer_type,
       COUNT_IF(LENGTH_FEET='unknown') AS unknown_length_feet,
       COUNT_IF(LENGTH_FEET='invalid') AS invalid_length_feet,
       COUNT_IF(MODEL_YEAR='unknown') AS unknown_model_year,
       COUNT_IF(MODEL_YEAR='invalid') AS invalid_model_year,
       COUNT_IF(VIN='unknown') AS unknown_vin,
       COUNT_IF(VIN='invalid') AS invalid_vin,
       COUNT_IF(ACQUISITION_DATE='unknown') AS unknown_acquisition_date,
       COUNT_IF(ACQUISITION_DATE='invalid') AS invalid_acquisition_date,
       COUNT_IF(STATUS='unknown') AS unknown_status,
       COUNT_IF(STATUS='invalid') AS invalid_status,
       COUNT_IF(CURRENT_LOCATION='unknown') AS unknown_current_location,
       COUNT_IF(CURRENT_LOCATION='invalid') AS invalid_current_location
FROM DB_C1_G3.ALL_SGL_FILES.TRAILERS_CLEANED;
