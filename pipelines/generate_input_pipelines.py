"""Generate per-table Snowflake intake templates from the schema snapshot."""

from __future__ import annotations

import json
from pathlib import Path


ROOT = Path(__file__).resolve().parent
SPECS = ROOT / "input_pipeline_specs.json"
TARGET_SCHEMA = "DB_C1_G3.ALL_SGL_FILES"


def quote_sql(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def sql_type(column: dict) -> str:
    kind = column["type"]
    if kind == "VARCHAR":
        return f"VARCHAR({column['length']})"
    if kind == "NUMBER":
        return f"NUMBER({column['precision']},{column['scale']})"
    if kind == "TIMESTAMP_NTZ":
        return f"TIMESTAMP_NTZ({column['scale']})"
    return kind


def parsed_expr(column: dict, source_alias: str = "s") -> str:
    name = column["name"]
    raw = f"{source_alias}.{name}"
    blank_to_null = f"NULLIF(TRIM({raw}), '')"
    kind = column["type"]
    if kind == "VARCHAR":
        return f"NULLIF(TRIM({raw}), '')" if column.get("normalize") else (
            f"CASE WHEN {blank_to_null} IS NULL THEN NULL ELSE {raw} END"
        )
    if kind == "NUMBER":
        p, scale = column["precision"], column["scale"]
        return f"TRY_TO_DECIMAL({blank_to_null}, {p}, {scale})"
    if kind == "DATE":
        return f"TRY_TO_DATE({blank_to_null}, 'YYYY-MM-DD')"
    if kind == "TIMESTAMP_NTZ":
        return f"TRY_TO_TIMESTAMP_NTZ(REPLACE({blank_to_null}, 'T', ' '))"
    if kind == "BOOLEAN":
        return f"TRY_TO_BOOLEAN(UPPER({blank_to_null}))"
    raise ValueError(f"unsupported type {kind} on {name}")


def blank_expr(column: dict, alias: str = "n") -> str:
    raw = f"{alias}.{column['name']}_RAW"
    return f"({raw} IS NULL OR NULLIF(TRIM({raw}), '') IS NULL)"


def type_valid_expr(column: dict, alias: str = "n") -> str:
    name, kind = column["name"], column["type"]
    raw = f"{alias}.{name}_RAW"
    blank = blank_expr(column, alias)
    if kind == "VARCHAR":
        return "TRUE"
    if kind == "NUMBER":
        scale = column["scale"]
        fractional = f"([.][0-9]{{1,{scale}}})?" if scale else ""
        pattern = f"^[+-]?[0-9]+{fractional}$"
        cast = f"TRY_TO_DECIMAL(TRIM({raw}), {column['precision']}, {scale})"
        return f"({blank} OR (REGEXP_LIKE(TRIM({raw}), {quote_sql(pattern)}) AND {cast} IS NOT NULL))"
    if kind == "DATE":
        pattern = "^[0-9]{4}-[0-9]{2}-[0-9]{2}$"
        cast = f"TRY_TO_DATE(TRIM({raw}), 'YYYY-MM-DD')"
        return f"({blank} OR (REGEXP_LIKE(TRIM({raw}), {quote_sql(pattern)}) AND {cast} IS NOT NULL))"
    if kind == "TIMESTAMP_NTZ":
        scale = column["scale"]
        fractional = f"([.][0-9]{{1,{scale}}})?" if scale else ""
        pattern = f"^[0-9]{{4}}-[0-9]{{2}}-[0-9]{{2}}[ T][0-9]{{2}}:[0-9]{{2}}:[0-9]{{2}}{fractional}$"
        cast = f"TRY_TO_TIMESTAMP_NTZ(REPLACE(TRIM({raw}), 'T', ' '))"
        return f"({blank} OR (REGEXP_LIKE(TRIM({raw}), {quote_sql(pattern)}) AND {cast} IS NOT NULL))"
    if kind == "BOOLEAN":
        return f"({blank} OR UPPER(TRIM({raw})) IN ('TRUE', 'FALSE'))"
    raise ValueError(f"unsupported type {kind} on {name}")


def invalid_type_message(column: dict) -> str:
    kind = column["type"]
    if kind == "NUMBER":
        p, scale = column["precision"], column["scale"]
        precision_text = f"NUMBER({p},{scale})"
        return f"{column['name']} must fit {precision_text} without rounding"
    if kind == "DATE":
        return f"{column['name']} must use YYYY-MM-DD"
    if kind == "TIMESTAMP_NTZ":
        return f"{column['name']} must be a timezone-free ISO timestamp"
    if kind == "BOOLEAN":
        return f"{column['name']} must be TRUE or FALSE"
    return f"{column['name']} has an invalid value"


def check_condition(check: dict, alias: str = "n") -> str:
    col = f"{alias}.{check['column']}"
    if check["kind"] == "enum":
        values = ", ".join(quote_sql(value) for value in check["values"])
        return f"({col} IS NOT NULL AND {col} NOT IN ({values}))"
    clauses = []
    if check.get("min") is not None:
        clauses.append(f"{col} < {check['min']}")
    if check.get("max") is not None:
        clauses.append(f"{col} > {check['max']}")
    return f"({col} IS NOT NULL AND ({' OR '.join(clauses)}))"


def raw_blank_for_column(name: str) -> str:
    raw = f"n.{name}_RAW"
    return f"({raw} IS NULL OR NULLIF(TRIM({raw}), '') IS NULL)"


def rejection_cases(table: str, spec: dict) -> list[str]:
    cases = []
    for col in spec["columns"]:
        name = col["name"]
        raw_blank = blank_expr(col)
        if not col["nullable"]:
            cases.append(f"WHEN n.{name} IS NULL AND {raw_blank} THEN {quote_sql(name + ' is required')}")
        if col["type"] != "VARCHAR":
            valid = type_valid_expr(col)
            cases.append(f"WHEN NOT {valid} THEN {quote_sql(invalid_type_message(col))}")
        if col["type"] == "VARCHAR" and col["length"] < 16777216:
            cases.append(
                f"WHEN NOT {raw_blank_for_column(name)} AND LENGTH(n.{name}_RAW) > {col['length']} "
                f"THEN {quote_sql(name + ' exceeds ' + str(col['length']) + ' characters')}"
            )
    for check in spec["checks"]:
        col = check["column"]
        if check["kind"] == "enum":
            allowed = ", ".join(check["values"])
            message = f"{col} must be one of: {allowed}"
        elif check.get("min") is not None and check.get("max") is not None:
            message = f"{col} must be between {check['min']} and {check['max']}"
        elif check.get("min") is not None:
            message = f"{col} must be at least {check['min']}"
        else:
            message = f"{col} must be at most {check['max']}"
        cases.append(f"WHEN {check_condition(check)} THEN {quote_sql(message)}")
    if spec["primary_key"]:
        cases.append(f"WHEN n.BATCH_KEY_COUNT > 1 THEN {quote_sql('duplicate primary key in this batch')}")
        join = " AND ".join(f"t.{key} = n.{key}" for key in spec["primary_key"])
        cases.append(
            f"WHEN EXISTS (SELECT 1 FROM {TARGET_SCHEMA}.{table} t WHERE {join}) "
            f"THEN {quote_sql('primary key already exists in target')}"
        )
    return cases


def ctes(table: str, spec: dict) -> str:
    selects = []
    for col in spec["columns"]:
        name = col["name"]
        selects.append(f"        s.{name} AS {name}_RAW")
        selects.append(f"        {parsed_expr(col)} AS {name}")
    if spec["primary_key"]:
        keys = ", ".join(f"NULLIF(TRIM(s.{key}), '')" for key in spec["primary_key"])
        selects.append(f"        COUNT(*) OVER (PARTITION BY {keys}) AS BATCH_KEY_COUNT")
    normalized = "normalized AS (\n    SELECT\n" + ",\n".join(selects) + "\n    FROM " + table + "_INPUT_STAGE s\n)"
    cases = rejection_cases(table, spec)
    case_sql = "\n".join("            " + line for line in cases)
    checked = (
        "checked AS (\n    SELECT n.*,\n        CASE\n"
        + case_sql
        + "\n            ELSE NULL\n        END AS REJECTION_REASON\n    FROM normalized n\n)"
    )
    return normalized + ",\n" + checked


def generate_sql(table: str, spec: dict) -> str:
    columns = [col["name"] for col in spec["columns"]]
    stage = ",\n".join(f"    {name} VARCHAR" for name in columns)
    col_list = ", ".join(columns)
    select_cols = ",\n       ".join(f"n.{name}" for name in columns)
    target = f"{TARGET_SCHEMA}.{table}"
    lines = [
        f"-- Table input pipeline for {target}.",
        "-- Generated from the Snowflake schema metadata snapshot.",
        "-- Safe by default: creates only a session-scoped temporary staging table.",
        "-- Review the reject report before running the final append statement.",
        "",
        "-- 1) Load one batch here using the team's approved upload method.",
        f"CREATE TEMPORARY TABLE {table}_INPUT_STAGE (\n{stage}\n);",
        "",
        "-- 2) Inspect rejected rows. Blank optional fields are treated as NULL.",
        "WITH " + ctes(table, spec),
        "SELECT * FROM checked\nWHERE REJECTION_REASON IS NOT NULL\nORDER BY " + (spec["primary_key"][0] if spec["primary_key"] else columns[0]) + ";",
        "",
        "-- 3) Append eligible rows only after reviewing the reject report.",
        f"INSERT INTO {target}\n    ({col_list})\nWITH " + ctes(table, spec),
        "SELECT " + select_cols + "\nFROM checked n\nWHERE n.REJECTION_REASON IS NULL;",
        "",
    ]
    return "\n".join(lines)


def main() -> None:
    schemas = json.loads(SPECS.read_text(encoding="utf-8"))
    generated = []
    for table, spec in sorted(schemas.items()):
        if table == "CUSTOMER":
            continue
        path = ROOT / f"{table.lower()}_input_pipeline.sql"
        path.write_text(generate_sql(table, spec), encoding="utf-8", newline="\n")
        generated.append(path.name)
    print(f"Generated {len(generated)} pipelines")
    print("\n".join(generated))


if __name__ == "__main__":
    main()
