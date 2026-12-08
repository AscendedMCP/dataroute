"""Offline structure and schema-rule checks for the per-table SQL templates."""

import json
from datetime import datetime
from decimal import Decimal, InvalidOperation
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
PIPELINES = ROOT / "pipelines"
SPECS = json.loads((PIPELINES / "input_pipeline_specs.json").read_text(encoding="utf-8"))
TABLES = sorted(table for table in SPECS if table != "CUSTOMER")


def sample_value(column, spec):
    name = column["name"]
    for check in spec["checks"]:
        if check["column"] == name:
            if check["kind"] == "enum":
                return check["values"][0]
            if check.get("min") is not None:
                return str(check["min"])
    kind = column["type"]
    if kind == "VARCHAR":
        return "KEY1" if name in spec["primary_key"] else "Text"
    if kind == "NUMBER":
        return "0"
    if kind == "DATE":
        return "2026-01-31"
    if kind == "TIMESTAMP_NTZ":
        return "2026-01-31 12:30:00"
    if kind == "BOOLEAN":
        return "TRUE"
    raise AssertionError(kind)


def valid_row(spec):
    return {
        column["name"]: sample_value(column, spec)
        for column in spec["columns"]
        if not column["nullable"]
    }


def reference_rejection(table, row, existing=(), batch=()):
    spec = SPECS[table]
    values = {}
    for column in spec["columns"]:
        name, kind = column["name"], column["type"]
        raw = row.get(name)
        text = "" if raw is None else str(raw).strip()
        if not text:
            if not column["nullable"]:
                return f"{name} is required"
            values[name] = None
            continue
        if kind == "VARCHAR":
            if len(str(raw)) > column["length"]:
                return f"{name} exceeds {column['length']} characters"
            values[name] = text if column.get("normalize") else str(raw)
        elif kind == "NUMBER":
            p, scale = column["precision"], column["scale"]
            frac = f"([.][0-9]{{1,{scale}}})?" if scale else ""
            if not re.fullmatch(rf"[+-]?[0-9]+{frac}", text):
                return f"{name} must fit NUMBER({p},{scale}) without rounding"
            try:
                number = Decimal(text)
            except InvalidOperation:
                return f"{name} must fit NUMBER({p},{scale}) without rounding"
            if abs(number) >= Decimal(10) ** (p - scale):
                return f"{name} must fit NUMBER({p},{scale}) without rounding"
            values[name] = number
        elif kind == "DATE":
            try:
                parsed = datetime.strptime(text, "%Y-%m-%d")
            except ValueError:
                return f"{name} must use YYYY-MM-DD"
            if parsed.strftime("%Y-%m-%d") != text:
                return f"{name} must use YYYY-MM-DD"
            values[name] = parsed.date()
        elif kind == "TIMESTAMP_NTZ":
            scale = column["scale"]
            frac = f"([.][0-9]{{1,{scale}}})?" if scale else ""
            if not re.fullmatch(rf"[0-9]{{4}}-[0-9]{{2}}-[0-9]{{2}}[ T][0-9]{{2}}:[0-9]{{2}}:[0-9]{{2}}{frac}", text):
                return f"{name} must be a timezone-free ISO timestamp"
            try:
                datetime.fromisoformat(text.replace("T", " "))
            except ValueError:
                return f"{name} must be a timezone-free ISO timestamp"
            values[name] = text
        elif kind == "BOOLEAN":
            if text.upper() not in {"TRUE", "FALSE"}:
                return f"{name} must be TRUE or FALSE"
            values[name] = text.upper() == "TRUE"

    for check in spec["checks"]:
        value = values[check["column"]]
        if value is None:
            continue
        name = check["column"]
        if check["kind"] == "enum":
            if value not in check["values"]:
                return f"{name} must be one of: {', '.join(check['values'])}"
        elif check.get("min") is not None and value < Decimal(check["min"]):
            return f"{name} must be at least {check['min']}" if check.get("max") is None else f"{name} must be between {check['min']} and {check['max']}"
        elif check.get("max") is not None and value > Decimal(check["max"]):
            return f"{name} must be at most {check['max']}" if check.get("min") is None else f"{name} must be between {check['min']} and {check['max']}"

    if spec["primary_key"]:
        key = tuple(values[name] for name in spec["primary_key"])
        def comparable_key(candidate):
            result = []
            for key_name in spec["primary_key"]:
                key_column = next(c for c in spec["columns"] if c["name"] == key_name)
                raw_key = candidate.get(key_name)
                if raw_key is None:
                    result.append(None)
                elif key_column["type"] == "DATE":
                    result.append(datetime.strptime(str(raw_key).strip(), "%Y-%m-%d").date())
                elif key_column["type"] == "VARCHAR" and key_column.get("normalize"):
                    result.append(str(raw_key).strip())
                else:
                    result.append(raw_key)
            return tuple(result)

        if key in [comparable_key(candidate) for candidate in batch]:
            return "duplicate primary key in this batch"
        if key in [comparable_key(candidate) for candidate in existing]:
            return "primary key already exists in target"
    return None


class GeneratedPipelineStructureTests(unittest.TestCase):
    def test_every_non_customer_table_has_a_separate_pipeline(self):
        files = {f"{table.lower()}_input_pipeline.sql" for table in TABLES}
        existing = {path.name for path in PIPELINES.glob("*_input_pipeline.sql")}
        self.assertEqual(existing, files | {"customer_input_pipeline.sql"})

    def test_each_pipeline_has_stage_reject_report_and_append(self):
        for table in TABLES:
            with self.subTest(table=table):
                sql = (PIPELINES / f"{table.lower()}_input_pipeline.sql").read_text(encoding="utf-8")
                self.assertIn(f"CREATE TEMPORARY TABLE {table}_INPUT_STAGE", sql)
                self.assertIn("SELECT * FROM checked", sql)
                self.assertIn("WHERE REJECTION_REASON IS NOT NULL", sql)
                self.assertIn(f"INSERT INTO DB_C1_G3.ALL_SGL_FILES.{table}", sql)
                self.assertIn("WHERE n.REJECTION_REASON IS NULL", sql)
                for verb in ("CREATE OR REPLACE", "DROP TABLE", "TRUNCATE TABLE", "DELETE FROM", "UPDATE "):
                    self.assertNotIn(verb, sql.upper())

    def test_schema_types_nullability_and_constraints_are_represented(self):
        for table in TABLES:
            with self.subTest(table=table):
                spec = SPECS[table]
                sql = (PIPELINES / f"{table.lower()}_input_pipeline.sql").read_text(encoding="utf-8")
                for column in spec["columns"]:
                    name = column["name"]
                    self.assertIn(f"{name} VARCHAR", sql)
                    if not column["nullable"]:
                        self.assertIn(f"'{name} is required'", sql)
                    if column["type"] == "NUMBER":
                        self.assertIn(
                            f"{name} must fit NUMBER({column['precision']},{column['scale']}) without rounding",
                            sql,
                        )
                    if column["type"] == "DATE":
                        self.assertIn(f"{name} must use YYYY-MM-DD", sql)
                    if column["type"] == "TIMESTAMP_NTZ":
                        self.assertIn(f"{name} must be a timezone-free ISO timestamp", sql)
                    if column["type"] == "BOOLEAN":
                        self.assertIn(f"{name} must be TRUE or FALSE", sql)
                    if column["type"] == "VARCHAR" and column["length"] < 16777216:
                        self.assertIn(f"{name} exceeds {column['length']} characters", sql)
                for check in spec["checks"]:
                    if check["kind"] == "enum":
                        for value in check["values"]:
                            self.assertIn("'" + value.replace("'", "''") + "'", sql)
                    else:
                        if check.get("min") is not None:
                            self.assertIn(check["min"], sql)
                        if check.get("max") is not None:
                            self.assertIn(check["max"], sql)

    def test_primary_key_tables_have_batch_and_target_duplicate_guards(self):
        for table in TABLES:
            spec = SPECS[table]
            sql = (PIPELINES / f"{table.lower()}_input_pipeline.sql").read_text(encoding="utf-8")
            if spec["primary_key"]:
                self.assertIn("BATCH_KEY_COUNT > 1", sql)
                self.assertIn("primary key already exists in target", sql)
                self.assertIn("EXISTS (SELECT 1", sql)
            else:
                self.assertNotIn("BATCH_KEY_COUNT", sql)
                self.assertNotIn("primary key already exists in target", sql)

    def test_trailers_uses_live_vin_schema(self):
        trailer = SPECS["TRAILERS"]
        vin = next(column for column in trailer["columns"] if column["name"] == "VIN")
        self.assertEqual((vin["type"], vin["length"]), ("VARCHAR", 18))
        sql = (PIPELINES / "trailers_input_pipeline.sql").read_text(encoding="utf-8")
        self.assertIn("VIN exceeds 18 characters", sql)
        self.assertNotIn("TRY_TO_DECIMAL(TRIM(s.VIN)", sql)


class SchemaReferenceValidationTests(unittest.TestCase):
    def test_minimal_rows_meet_each_tables_declared_required_fields(self):
        for table in TABLES:
            with self.subTest(table=table):
                self.assertIsNone(reference_rejection(table, valid_row(SPECS[table])))

    def test_each_required_column_rejects_blank_input(self):
        for table in TABLES:
            spec = SPECS[table]
            for column in spec["columns"]:
                if column["nullable"]:
                    continue
                with self.subTest(table=table, column=column["name"]):
                    row = valid_row(spec)
                    row[column["name"]] = "  "
                    self.assertEqual(
                        reference_rejection(table, row),
                        f"{column['name']} is required",
                    )

    def test_each_declared_check_constraint_rejects_an_invalid_value(self):
        for table in TABLES:
            spec = SPECS[table]
            for check in spec["checks"]:
                with self.subTest(table=table, check=check):
                    row = valid_row(spec)
                    if check["kind"] == "enum":
                        row[check["column"]] = "INVALID_ENUM"
                    elif check.get("min") is not None:
                        row[check["column"]] = str(Decimal(check["min"]) - 1)
                    else:
                        row[check["column"]] = str(Decimal(check["max"]) + 1)
                    self.assertIn(
                        check["column"], reference_rejection(table, row)
                    )

    def test_invalid_values_are_rejected_for_each_typed_column(self):
        invalid_values = {
            "NUMBER": "not-a-number",
            "DATE": "31/01/2026",
            "TIMESTAMP_NTZ": "not-a-timestamp",
            "BOOLEAN": "maybe",
        }
        for table in TABLES:
            spec = SPECS[table]
            for column in spec["columns"]:
                if column["type"] not in invalid_values:
                    continue
                with self.subTest(table=table, column=column["name"]):
                    row = valid_row(spec)
                    row[column["name"]] = invalid_values[column["type"]]
                    if column["type"] == "NUMBER":
                        expected = f"{column['name']} must fit NUMBER({column['precision']},{column['scale']}) without rounding"
                    elif column["type"] == "DATE":
                        expected = f"{column['name']} must use YYYY-MM-DD"
                    elif column["type"] == "TIMESTAMP_NTZ":
                        expected = f"{column['name']} must be a timezone-free ISO timestamp"
                    else:
                        expected = f"{column['name']} must be TRUE or FALSE"
                    self.assertEqual(reference_rejection(table, row), expected)

    def test_primary_key_tables_reject_batch_and_target_duplicates(self):
        for table in TABLES:
            spec = SPECS[table]
            if not spec["primary_key"]:
                continue
            with self.subTest(table=table):
                row = valid_row(spec)
                self.assertEqual(
                    reference_rejection(table, row, batch=[row]),
                    "duplicate primary key in this batch",
                )
                self.assertEqual(
                    reference_rejection(table, row, existing=[row]),
                    "primary key already exists in target",
                )


if __name__ == "__main__":
    unittest.main()
