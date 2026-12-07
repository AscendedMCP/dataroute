"""Offline tests for the Snowflake-to-GitHub snapshot exporter."""

from datetime import date
from decimal import Decimal
import gzip
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location(
    "snowflake_backup", ROOT / "pipelines" / "snowflake_backup.py"
)
backup = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(backup)


class FakeCursor:
    def __init__(self):
        self.description = None
        self.rows = []
        self.closed = False

    def execute(self, sql, params=None):
        if "INFORMATION_SCHEMA.TABLES" in sql:
            self.rows = [("ALL_SGL_FILES", "CUSTOMER"), ("ALL_SGL_FILES", "TRAILERS")]
        elif "INFORMATION_SCHEMA.VIEWS" in sql:
            self.rows = [("ALL_SGL_FILES", "CUSTOMER_VIEW")]
        elif "GET_DDL('TABLE'" in sql:
            self.rows = [("CREATE TABLE CUSTOMER (...)" if "CUSTOMER" in params[0] else "CREATE TABLE TRAILERS (...)",)]
        elif "GET_DDL('VIEW'" in sql:
            self.rows = [("CREATE VIEW CUSTOMER_VIEW AS SELECT 1",)]
        elif "SELECT * FROM" in sql and "CUSTOMER" in sql:
            self.description = [(name,) for name in ("CUSTOMER_ID", "CUSTOMER_NAME", "CREDIT_TERMS_DAYS", "CONTRACT_START_DATE")]
            self.rows = [("C001", "Classroom Example", Decimal("30"), date(2026, 1, 31))]
        elif "SELECT * FROM" in sql and "TRAILERS" in sql:
            self.description = [("TRAILER_ID", "")]
            self.rows = []
        else:
            raise AssertionError(f"Unexpected SQL: {sql}")
        return self

    def fetchall(self):
        return self.rows

    def fetchmany(self, size):
        rows, self.rows = self.rows[:size], self.rows[size:]
        return rows

    def close(self):
        self.closed = True


class FakeConnection:
    def __init__(self):
        self.fake_cursor = FakeCursor()
        self.closed = False

    def cursor(self):
        return self.fake_cursor

    def close(self):
        self.closed = True


class SnowflakeBackupTests(unittest.TestCase):
    def test_identifier_and_filename_escaping(self):
        self.assertEqual(backup.quote_identifier('odd"name'), '"odd""name"')
        self.assertNotIn("/", backup.safe_filename("schema/table"))
        self.assertNotIn("..", backup.safe_filename(".."))

    def test_json_conversion_preserves_common_snowflake_types(self):
        self.assertEqual(backup.json_value(Decimal("12.50")), {
            "$snowflake_type": "NUMBER", "value": "12.50"
        })
        self.assertEqual(backup.json_value(date(2026, 1, 31)), {
            "$snowflake_type": "DATE", "value": "2026-01-31"
        })

    def test_snapshot_archives_tables_rows_views_and_manifest(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            connection = FakeConnection()
            root = Path(temp_dir)
            snapshot = backup.create_snapshot(connection, "DB_C1_G3", root, "run-42-1")

            self.assertTrue(connection.closed)
            manifest = json.loads((snapshot / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["database"], "DB_C1_G3")
            self.assertEqual([item["name"] for item in manifest["tables"]], ["CUSTOMER", "TRAILERS"])
            self.assertEqual(manifest["tables"][0]["row_count"], 1)
            self.assertEqual(manifest["tables"][1]["row_count"], 0)
            self.assertEqual(manifest["views"][0]["name"], "CUSTOMER_VIEW")

            record_file = snapshot / manifest["tables"][0]["data_file"]
            with gzip.open(record_file, "rt", encoding="utf-8") as compressed:
                row = json.loads(compressed.readline())
            self.assertEqual(row["CUSTOMER_ID"], "C001")
            self.assertEqual(row["CREDIT_TERMS_DAYS"]["value"], "30")
            self.assertEqual(row["CONTRACT_START_DATE"]["value"], "2026-01-31")

    def test_snapshot_rejects_path_traversal_id(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            with self.assertRaises(ValueError):
                backup.create_snapshot(FakeConnection(), "DB_C1_G3", Path(temp_dir), "../latest")


if __name__ == "__main__":
    unittest.main()
