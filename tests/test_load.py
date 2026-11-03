import csv
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path
from unittest.mock import patch

from difficult_run_pipeline.load import (
    build_observation_version_row,
    read_observation_version_rows,
    load_observation_versions,
)

class BuildObservationVersionRowTests(unittest.TestCase):
    def test_processed_row_is_mapped_to_warehouse_schema(self):
        processed_row = {
            "monitoring_location_id": "USGS-01645704",
            "time_series_id": "test-series-1",
            "time": "2023-02-01T00:00:00+00:00",
            "parameter_code": "00060",
            "statistic_id": "00011",
            "value": "8.58",
            "unit_of_measure": "ft^3/s",
            "approval_status": "Approved",
            "qualifier": "",
            "last_modified": "2025-08-26T13:55:26+00:00",
            "source_file": "streamflow.json",
        }

        result = build_observation_version_row(
            processed_row,
            load_batch_id="test-batch",
            loaded_at_utc="2026-11-03T12:00:00+00:00",
        )

        self.assertEqual(result["source_system"], "USGS")
        self.assertEqual(
            result["station_key"],
            "USGS:USGS-01645704",
        )
        self.assertEqual(result["parameter_key"], "USGS:00060")
        self.assertEqual(result["value_numeric"], "8.58")
        self.assertIsNone(result["qualifier"])
        self.assertEqual(result["load_batch_id"], "test-batch")

    def test_processed_csv_is_prepared_as_warehouse_rows(self):
        processed_row = {
            "monitoring_location_id": "USGS-01645704",
            "time_series_id": "test-series-1",
            "time": "2023-02-01T00:00:00+00:00",
            "parameter_code": "00060",
            "statistic_id": "00011",
            "value": "8.58",
            "unit_of_measure": "ft^3/s",
            "approval_status": "Approved",
            "qualifier": "",
            "last_modified": "2025-08-26T13:55:26+00:00",
            "source_file": "streamflow.json",
        }

        with tempfile.TemporaryDirectory() as directory:
            csv_path = Path(directory) / "measurements.csv"

            with csv_path.open("w", newline="") as file:
                writer = csv.DictWriter(
                    file,
                    fieldnames=list(processed_row),
                )
                writer.writeheader()
                writer.writerow(processed_row)

            rows = read_observation_version_rows(
                csv_path,
                load_batch_id="test-batch",
                loaded_at_utc="2026-11-03T12:00:00+00:00",
            )

        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["value_numeric"], "8.58")
        self.assertEqual(rows[0]["load_batch_id"], "test-batch")

    def test_bigquery_load_appends_prepared_rows(self):
        class FakeLoadJob:
            output_rows = 1

            def __init__(self):
                self.result_called = False

            def result(self):
                self.result_called = True

        class FakeClient:
            def __init__(self):
                self.rows = None
                self.table_id = None
                self.job_config = None
                self.load_job = FakeLoadJob()

            def load_table_from_json(
                self,
                rows,
                table_id,
                job_config,
            ):
                self.rows = rows
                self.table_id = table_id
                self.job_config = job_config
                return self.load_job

        fake_client = FakeClient()
        prepared_rows = [{"source_system": "USGS"}]

        with patch(
            "difficult_run_pipeline.load."
            "read_observation_version_rows",
            return_value=prepared_rows,
        ):
            result = load_observation_versions(
                csv_path="measurements.csv",
                project_id="test-project",
                load_batch_id="test-batch",
                client=fake_client,
            )

        self.assertEqual(
            fake_client.table_id,
            "test-project.difficult_run.observation_versions",
        )
        self.assertEqual(fake_client.rows, prepared_rows)
        self.assertTrue(fake_client.load_job.result_called)
        self.assertEqual(result["output_rows"], 1)


if __name__ == "__main__":
    unittest.main()
