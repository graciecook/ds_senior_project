import csv
import tempfile
import unittest
from datetime import date
from pathlib import Path

from difficult_run_pipeline.warehouse_audit import (
    query_parameters,
    run_warehouse_audit,
    write_rows_csv,
)


class WarehouseAuditTests(unittest.TestCase):
    def test_query_parameters_use_requested_dates(self):
        parameters = query_parameters(
            date(2023, 2, 1),
            date(2026, 11, 11),
        )

        self.assertEqual(parameters[0].name, "start_date")
        self.assertEqual(parameters[0].value, date(2023, 2, 1))
        self.assertEqual(parameters[1].name, "end_date")
        self.assertEqual(parameters[1].value, date(2026, 11, 11))

    def test_write_rows_csv_preserves_columns_and_values(self):
        rows = [
            {
                "source_time_series_id": "series-1",
                "observation_count": 100,
            }
        ]

        with tempfile.TemporaryDirectory() as directory:
            output_file = write_rows_csv(
                rows,
                Path(directory) / "coverage.csv",
            )

            with output_file.open(newline="") as file:
                written_rows = list(csv.DictReader(file))

        self.assertEqual(written_rows[0]["source_time_series_id"], "series-1")
        self.assertEqual(written_rows[0]["observation_count"], "100")

    def test_write_rows_csv_rejects_empty_results(self):
        with self.assertRaisesRegex(ValueError, "returned no rows"):
            write_rows_csv([], "unused.csv")

    def test_audit_rejects_empty_or_reversed_range(self):
        with self.assertRaisesRegex(ValueError, "must be after"):
            run_warehouse_audit(
                start_date=date(2023, 2, 1),
                end_date=date(2023, 2, 1),
                project_id="test-project",
                client=object(),
            )


if __name__ == "__main__":
    unittest.main()
