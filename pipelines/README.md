# Snowflake input pipelines (Sprint 2)

Each table has a separate SQL template. The `*_input_pipeline.sql` files use a
temporary staging table, a rejection report, and a separate final `INSERT` so
invalid rows are excluded from the target. Only run the final `INSERT` after
reviewing the rejection report.

The per-table templates were generated from `input_pipeline_specs.json`, a
metadata snapshot of the DDL supplied for `DB_C1_G3.ALL_SGL_FILES`. The generator
is `generate_input_pipelines.py`.

Templates generated from that schema snapshot:

- `delivery_events_input_pipeline.sql`
- `drivers_input_pipeline.sql`
- `drivers_monthly_metrics_input_pipeline.sql`
- `facilities_input_pipeline.sql`
- `fuel_purchases_input_pipeline.sql`
- `loads_input_pipeline.sql`
- `maintenance_records_input_pipeline.sql`
- `routes_input_pipeline.sql`
- `safety_incidents_input_pipeline.sql`
- `trailers_input_pipeline.sql`
- `trips_input_pipeline.sql`
- `trucks_input_pipeline.sql`
- `truck_utilization_metrics_input_pipeline.sql`

Every file stages raw values as `VARCHAR`, converts values with safe `TRY_`
functions, reports one primary rejection reason per row, and appends only rows
that pass validation. It does not replace, truncate, update, or delete a target.

The templates enforce declared `NOT NULL`, column length/type, `CHECK`, and
primary-key rules from the schema snapshot. Tables without a declared primary
key have no inferred duplicate key rule, and the DDL contains no foreign-key
constraints to validate. The templates therefore do not guess relationships or
other business rules. Primary-key duplicate checks compare the batch with the
current target, so coordinate concurrent loaders that may submit the same key.

Input formatting assumptions: dates use `YYYY-MM-DD`; timestamps use a
timezone-free ISO form `YYYY-MM-DD HH:MM:SS` with up to the column's fractional
precision (a `T` separator is also accepted); booleans use `TRUE` or `FALSE`;
numeric strings use a sign plus digits and an optional decimal point, with no
thousands separators or rounding beyond the declared scale. Blank/whitespace
values become `NULL`. Primary-key and enum text is trimmed; other nonblank text
preserves its original whitespace.

The templates have local structural tests only. They have not been executed in
Snowflake against a test table. The pasted DDL includes `CREATE OR REPLACE`
statements, but those statements are schema input only and are not included in
or run by the input templates.

## Data cleaning pipelines

The cleaning pipelines read the source tables and rebuild separate `*_CLEANED`
tables without changing their source tables. `CUSTOMER_CLEANED` and
`FUEL_PURCHASES_CLEANED` preserve SQL NULL values and record applicable issues
in `DATA_QUALITY_FLAGS`. Invalid CUSTOMER enum values become NULL and are
flagged. `FUEL_PURCHASES` `TOTAL_COST` is calculated to two decimal places
only when the source total is null and both gallons and price are present.

The LOADS and TRAILERS pipelines store missing values as `unknown` and invalid
values as `invalid`. All data columns in `LOADS_CLEANED` and
`TRAILERS_CLEANED` are VARCHAR so valid numbers and dates are stored as text
alongside these sentinels. Their existing missing, invalid, and duplicate checks
remain in `DATA_QUALITY_FLAGS`. Run the profile, rebuild, and verification
sections in order, and review flags after each rebuild.

- [customer_cleaning_pipeline.sql](customer_cleaning_pipeline.sql) creates
  `CUSTOMER_CLEANED`, excludes missing or overlength customer IDs, and retains
  the most complete row when duplicate IDs are present.
- [fuel_purchases_cleaning_pipeline.sql](fuel_purchases_cleaning_pipeline.sql)
  creates `FUEL_PURCHASES_CLEANED` and preserves every source row because the
  source DDL declares no primary key.
- [loads_cleaning_pipeline.sql](loads_cleaning_pipeline.sql) creates
  `LOADS_CLEANED`, stores missing and invalid values as `unknown` and
  `invalid`, and keeps the most complete row per load ID.
- [trailers_cleaning_pipeline.sql](trailers_cleaning_pipeline.sql) creates
  `TRAILERS_CLEANED`, stores missing and invalid values as `unknown` and
  `invalid`, and retains duplicate number and VIN quality flags.

`CUSTOMER_CLEANED` and `FUEL_PURCHASES_CLEANED` preserve source numeric and
date types. `LOADS_CLEANED` and `TRAILERS_CLEANED` use VARCHAR data columns to
hold the literal sentinels. Re-running a pipeline's `CREATE OR REPLACE TABLE`
refreshes its cleaned output from the current source, so do not store
hand-edited values in those output tables.

## CUSTOMER

The SQL template in [customer_input_pipeline.sql](customer_input_pipeline.sql) stages incoming rows in a session-scoped temporary table, reports rejected rows, and provides a separate final `INSERT` that appends eligible rows to `DB_C1_G3.ALL_SGL_FILES.CUSTOMER`.

## Schema extracted from the screenshots

| Column | Type | Nullability / rule |
|---|---|---|
| `CUSTOMER_ID` | `VARCHAR(9)` | Required; primary key |
| `CUSTOMER_NAME` | `VARCHAR` | Nullable |
| `CUSTOMER_TYPE` | `VARCHAR` | Nullable; `Dedicated`, `Contract`, or `Spot` |
| `CREDIT_TERMS_DAYS` | `NUMBER(38,0)` | Nullable |
| `PRIMARY_FREIGHT_TYPE` | `VARCHAR` | Nullable; `General`, `Retail`, `Consumer Goods`, `Food/Beverage`, `Electronics`, or `Automotive` |
| `ACCOUNT_STATUS` | `VARCHAR` | Nullable; `Inactive` or `Active` |
| `CONTRACT_START_DATE` | `DATE` | Nullable |
| `ANNUAL_REVENUE_POTENTIAL` | `NUMBER(38,0)` | Nullable |

The displayed DDL also showed checks on the three enumerated fields and `PRIMARY KEY (CUSTOMER_ID)`. Empty/whitespace values are treated as null for IDs, enums, and numeric/date input; IDs and enum values are trimmed before validation and insertion. The script expects dates as `YYYY-MM-DD` and integer text for the two `NUMBER(38,0)` fields. It does not invent nonnegative minimums because none were visible in the schema.

The repository root README contains an earlier `CUSTOMER` example with alternate column names (`CUST_ID`, `CUST_NAME`, `CUST_TYPE`, and `ACC_STATUS`). This pipeline uses the names from the live Snowflake screenshots and targets the fully qualified table shown in the task.

## Run sequence

1. Run the temporary staging table statement in your Snowflake session.
2. Load the incoming batch into `CUSTOMER_INPUT_STAGE` using your team’s approved upload method.
3. Run the reject report and review its reasons.
4. Run the final `INSERT` only when the batch is ready. It excludes rows with missing/long IDs, malformed fields, invalid enum values, repeated IDs in the batch, or IDs already in the target.

The script does not create, replace, truncate, update, or delete the target table. Only the final `INSERT` appends to it. Keep the same Snowflake session between staging, review, and insertion because the stage is temporary.

## Local checks

From the repository root, run `python -m unittest discover -s tests`. These offline checks verify the SQL statement structure and exercise a small Python reference model against valid and invalid examples. They do not execute Snowflake SQL; a Snowflake session is still needed for an integration run.

## Assumptions and limits

- The screenshots show the `CUSTOMER` DDL and column metadata, but do not establish the incoming file format or its source. The script therefore leaves batch loading to the existing approved method.
- It reports the first matching rejection reason for each row. To show multiple reasons per row, the reject query can be expanded.
- The target primary key may not prevent duplicates by itself in Snowflake. The template checks target and batch IDs before insertion; coordinate concurrent loaders for this table so two batches cannot race on the same new ID.
- The screenshot DDL result text was small; verify the allowed freight type strings against the live DDL before production use.



### FACILITIES

- [facilities_cleaning_pipeline.sql](facilities_cleaning_pipeline.sql) profiles the source and rebuilds `FACILITIES_CLEANED` without changing `FACILITIES`. Missing values are stored as `unknown`, invalid values as `invalid`, and all cleaned data columns are `VARCHAR` so sentinels can coexist with valid values.
- It keeps the most complete row for duplicate facility IDs and records duplicate IDs plus missing or invalid fields in `DATA_QUALITY_FLAGS`. It validates the observed facility types and operating-hour values, US state abbreviations, latitude/longitude bounds, and dock-door counts from 0 to 500.
- The observed facility profile had 50 rows; after rebuilding, 50 rows remained and none had quality flags. Re-run the profile, rebuild, and verification sections when the source changes.
