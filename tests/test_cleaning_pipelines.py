"""Offline structure checks for the CUSTOMER and FUEL_PURCHASES cleaners."""

from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
PIPELINES = ROOT / "pipelines"


class CleaningPipelineTests(unittest.TestCase):
    def read_pipeline(self, name):
        return (PIPELINES / name).read_text(encoding="utf-8")

    def test_customer_cleaner_keeps_nulls_and_flags_missing_values(self):
        sql = self.read_pipeline("customer_cleaning_pipeline.sql")
        upper = sql.upper()
        self.assertIn("CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.CUSTOMER_CLEANED", upper)
        self.assertIn("FROM DB_C1_G3.ALL_SGL_FILES.CUSTOMER", upper)
        self.assertIn("CUSTOMER_NAME,", upper)
        self.assertIn("MISSING_CUSTOMER_NAME", upper)
        self.assertIn("MISSING_CREDIT_TERMS_DAYS", upper)
        self.assertIn("MISSING_CONTRACT_START_DATE", upper)
        self.assertIn("DUPLICATE_CUSTOMER_ID", upper)
        self.assertIn("LENGTH(CUSTOMER_ID) <= 9", upper)
        for verb in ("UPDATE DB_C1_G3.ALL_SGL_FILES.CUSTOMER", "DELETE FROM DB_C1_G3.ALL_SGL_FILES.CUSTOMER",
                     "TRUNCATE TABLE DB_C1_G3.ALL_SGL_FILES.CUSTOMER"):
            self.assertNotIn(verb, upper)

    def test_fuel_cleaner_preserves_rows_and_only_imputes_total_cost(self):
        sql = self.read_pipeline("fuel_purchases_cleaning_pipeline.sql")
        upper = sql.upper()
        self.assertIn("CREATE OR REPLACE TABLE DB_C1_G3.ALL_SGL_FILES.FUEL_PURCHASES_CLEANED", upper)
        self.assertIn("CLEAN_TOTAL_COST AS TOTAL_COST", upper)
        self.assertIn("TOTAL_COST_WAS_IMPUTED", upper)
        self.assertIn("CAST(ROUND(GALLONS * PRICE_PER_GALLON, 2) AS NUMBER(38,2))", upper)
        self.assertNotIn("'MISSING'", upper)
        self.assertIn("MISSING_PURCHASE_DATE", upper)
        self.assertIn("MISSING_GALLONS", upper)
        self.assertIn("FROM DB_C1_G3.ALL_SGL_FILES.FUEL_PURCHASES", upper)
        self.assertNotIn("ROW_NUMBER() OVER", upper)
        for verb in ("UPDATE DB_C1_G3.ALL_SGL_FILES.FUEL_PURCHASES",
                     "DELETE FROM DB_C1_G3.ALL_SGL_FILES.FUEL_PURCHASES",
                     "TRUNCATE TABLE DB_C1_G3.ALL_SGL_FILES.FUEL_PURCHASES"):
            self.assertNotIn(verb, upper)


if __name__ == "__main__":
    unittest.main()
