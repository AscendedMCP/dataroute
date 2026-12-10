# dataroute
Scrum Team 3 Product Storage for scripts and stuff idk

## Snowflake backups

The optional database snapshot exporter is described in [pipelines/SNOWFLAKE_BACKUP.md](pipelines/SNOWFLAKE_BACKUP.md). It is a template with placeholder credentials and stays dormant until the Snowflake access issue is resolved, GitHub Actions secrets are configured, and `SNOWFLAKE_BACKUP_ENABLED` is set to `true`.

## Snowflake input pipelines

Per-table validation and append templates for `DB_C1_G3.ALL_SGL_FILES` are documented in [pipelines/README.md](pipelines/README.md). Each table has its own `*_input_pipeline.sql` file.


# create customer table
CREATE OR REPLACE TABLE customer (
    cust_id char(9) PRIMARY KEY,
    cust_name varchar,
    cust_type VARCHAR,
    credit_terms_days int,
    primary_freight_type varchar,
    acc_status varchar,
    contract_start_date date,
    annual_revenue_potential int,
    CHECK (cust_type IN ('Dedicated', 'Contract', 'Spot')),
    CHECK (primary_freight_type IN ('General', 'Retail', 'Consumer Goods', 'Food/Beverage', 'Electronics', 'Automotive')),
    CHECK (acc_status IN ('Inactive', 'Active'))
);

#create trailers table
create or replace table trailers (
    trailer_id char(8) PRIMARY KEY,
    trailer_number int,
    trailer_type varchar,
    length_feet int,
    model_year int,
    vin int,
    acquisition_date date,
    status varchar,
    current_location varchar,
    check (trailer_number BETWEEN 1000 AND 9999),
    check (trailer_type IN ('Dry Van', 'Refrigerated')),
    check (model_year between  2010 and 2030),
    check (status IN ('Active', 'Inactive'))
)
