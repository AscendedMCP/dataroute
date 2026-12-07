# CUSTOMER input pipeline (Sprint 2)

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

