"""Offline checks for the CUSTOMER Snowflake input pipeline.

These checks verify the SQL's shape and exercise a small Python reference model
of the screenshot-derived rules. They do not execute statements in Snowflake.
"""

from datetime import datetime
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
SQL_PATH = ROOT / "pipelines" / "customer_input_pipeline.sql"
CUSTOMER_TYPES = {"Dedicated", "Contract", "Spot"}
FREIGHT_TYPES = {
    "General", "Retail", "Consumer Goods", "Food/Beverage",
    "Electronics", "Automotive",
}
ACCOUNT_STATUSES = {"Inactive", "Active"}


def normalized(value):
    if value is None:
        return None
    value = str(value).strip()
    return value or None


def valid_integer(value):
    value = normalized(value)
    return value is None or (
        re.fullmatch(r"[+-]?[0-9]+", value) is not None
        and len(value.lstrip("+-")) <= 38
    )


def valid_iso_date(value):
    value = normalized(value)
    if value is None:
        return True
    try:
        return datetime.strptime(value, "%Y-%m-%d").strftime("%Y-%m-%d") == value
    except ValueError:
        return False


def rejection_reason(row, existing_ids=(), batch_counts=None):
    batch_counts = batch_counts or {}
    customer_id = normalized(row.get("CUSTOMER_ID"))
    customer_type = normalized(row.get("CUSTOMER_TYPE"))
    freight_type = normalized(row.get("PRIMARY_FREIGHT_TYPE"))
    account_status = normalized(row.get("ACCOUNT_STATUS"))

    if customer_id is None:
        return "CUSTOMER_ID is required"
    if len(customer_id) > 9:
        return "CUSTOMER_ID exceeds 9 characters"
    if not valid_integer(row.get("CREDIT_TERMS_DAYS")):
        return "CREDIT_TERMS_DAYS must be a whole number"
    if not valid_integer(row.get("ANNUAL_REVENUE_POTENTIAL")):
        return "ANNUAL_REVENUE_POTENTIAL must be a whole number"
    if not valid_iso_date(row.get("CONTRACT_START_DATE")):
        return "CONTRACT_START_DATE must use YYYY-MM-DD"
    if customer_type is not None and customer_type not in CUSTOMER_TYPES:
        return "CUSTOMER_TYPE must be Dedicated, Contract, or Spot"
    if freight_type is not None and freight_type not in FREIGHT_TYPES:
        return "PRIMARY_FREIGHT_TYPE is outside the allowed list"
    if account_status is not None and account_status not in ACCOUNT_STATUSES:
        return "ACCOUNT_STATUS must be Inactive or Active"
    if batch_counts.get(customer_id, 1) > 1:
        return "duplicate CUSTOMER_ID in this batch"
    if customer_id in existing_ids:
        return "CUSTOMER_ID already exists in target"
    return None


class PipelineSqlStructureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sql = SQL_PATH.read_text(encoding="utf-8")

    def test_has_stage_reject_report_and_append_statement(self):
        sql_without_line_comments = re.sub(r"(?m)^\s*--.*(?:\n|$)", "", self.sql)
        statements = [part.strip() for part in sql_without_line_comments.split(";") if part.strip()]
        self.assertEqual(len(statements), 3)
        self.assertIn("CREATE TEMPORARY TABLE CUSTOMER_INPUT_STAGE", statements[0])
        self.assertTrue(statements[1].startswith("WITH normalized AS"))
        self.assertIn("SELECT * FROM checked", statements[1])
        self.assertTrue(statements[2].startswith("INSERT INTO DB_C1_G3.ALL_SGL_FILES.CUSTOMER"))

    def test_sql_carries_all_schema_enums_and_duplicate_guards(self):
        for value in ("Dedicated", "Contract", "Spot", "General", "Retail",
                      "Consumer Goods", "Food/Beverage", "Electronics",
                      "Automotive", "Inactive", "Active"):
            self.assertIn(f"'{value}'", self.sql)
        self.assertIn("BATCH_ID_COUNT = 1", self.sql)
        self.assertIn("NOT EXISTS", self.sql)
        self.assertIn("TRY_TO_DATE", self.sql)

    def test_no_destructive_target_operations(self):
        for verb in ("DROP TABLE", "TRUNCATE TABLE", "DELETE FROM", "UPDATE "):
            self.assertNotIn(verb, self.sql.upper())


class ScreenshotRuleReferenceTests(unittest.TestCase):
    def test_accepts_valid_row_and_optional_nulls(self):
        row = {
            "CUSTOMER_ID": " C123 ", "CUSTOMER_NAME": "Acme",
            "CUSTOMER_TYPE": "Contract", "CREDIT_TERMS_DAYS": "30",
            "PRIMARY_FREIGHT_TYPE": "Food/Beverage", "ACCOUNT_STATUS": "Active",
            "CONTRACT_START_DATE": "2026-01-31",
            "ANNUAL_REVENUE_POTENTIAL": "100000",
        }
        self.assertIsNone(rejection_reason(row))
        self.assertIsNone(rejection_reason({"CUSTOMER_ID": "C124"}))

    def test_rejects_required_length_enum_number_date_and_duplicates(self):
        cases = [
            ({}, "CUSTOMER_ID is required"),
            ({"CUSTOMER_ID": "1234567890"}, "CUSTOMER_ID exceeds 9 characters"),
            ({"CUSTOMER_ID": "C1", "CUSTOMER_TYPE": "Gold"},
             "CUSTOMER_TYPE must be Dedicated, Contract, or Spot"),
            ({"CUSTOMER_ID": "C2", "CREDIT_TERMS_DAYS": "1.5"},
             "CREDIT_TERMS_DAYS must be a whole number"),
            ({"CUSTOMER_ID": "C3", "CONTRACT_START_DATE": "31-01-2026"},
             "CONTRACT_START_DATE must use YYYY-MM-DD"),
            ({"CUSTOMER_ID": "C4"}, "duplicate CUSTOMER_ID in this batch"),
            ({"CUSTOMER_ID": "C5"}, "CUSTOMER_ID already exists in target"),
        ]
        for row, expected in cases:
            with self.subTest(expected=expected):
                counts = {"C4": 2}
                existing = {"C5"}
                self.assertEqual(rejection_reason(row, existing, counts), expected)

    def test_blank_optional_fields_and_signed_integers_are_valid(self):
        self.assertIsNone(rejection_reason({
            "CUSTOMER_ID": "C6", "CUSTOMER_TYPE": " ",
            "CREDIT_TERMS_DAYS": "-5", "ANNUAL_REVENUE_POTENTIAL": "+12",
            "CONTRACT_START_DATE": " ",
        }))

    def test_rejects_invalid_freight_status_and_revenue(self):
        cases = [
            ({"CUSTOMER_ID": "C7", "PRIMARY_FREIGHT_TYPE": "Express"},
             "PRIMARY_FREIGHT_TYPE is outside the allowed list"),
            ({"CUSTOMER_ID": "C8", "ACCOUNT_STATUS": "Pending"},
             "ACCOUNT_STATUS must be Inactive or Active"),
            ({"CUSTOMER_ID": "C9", "ANNUAL_REVENUE_POTENTIAL": "12.5"},
             "ANNUAL_REVENUE_POTENTIAL must be a whole number"),
        ]
        for row, expected in cases:
            with self.subTest(expected=expected):
                self.assertEqual(rejection_reason(row), expected)

    def test_accepts_nine_character_id_and_38_digit_integer(self):
        self.assertIsNone(rejection_reason({
            "CUSTOMER_ID": "123456789",
            "CREDIT_TERMS_DAYS": "9" * 38,
            "ANNUAL_REVENUE_POTENTIAL": "0" * 38,
        }))


if __name__ == "__main__":
    unittest.main()
