import unittest

from difficult_run_pipeline.tracking import (
    build_run_record,
    load_run_record,
)


class BuildRunRecordTests(unittest.TestCase):
    def test_successful_run_record_contains_counts_and_batch(self):
        record = build_run_record(
            requested_start_date="2023-02-01",
            requested_end_date="2023-03-01",
            status="SUCCEEDED",
            source_count=20,
            file_count=20,
            extracted_row_count=75068,
            transformed_row_count=75068,
            loaded_row_count=75068,
            started_at_utc="2026-11-10T12:00:00+00:00",
            finished_at_utc="2026-11-10T12:05:00+00:00",
            output_file="data/processed/february.csv",
            load_batch_id="usgs_2023-02-01_to_2023-03-01",
            run_id="test-run-id",
        )

        self.assertEqual(record["run_id"], "test-run-id")
        self.assertEqual(record["status"], "SUCCEEDED")
        self.assertEqual(record["source_count"], 20)
        self.assertEqual(record["loaded_row_count"], 75068)
        self.assertIsNone(record["error_message"])

    def test_failed_run_record_preserves_error_message(self):
        record = build_run_record(
            requested_start_date="2023-02-01",
            requested_end_date="2023-03-01",
            status="FAILED",
            source_count=20,
            file_count=8,
            extracted_row_count=12000,
            transformed_row_count=0,
            loaded_row_count=0,
            started_at_utc="2026-11-10T12:00:00+00:00",
            error_message="USGS request failed",
            run_id="failed-run-id",
        )

        self.assertEqual(record["status"], "FAILED")
        self.assertEqual(record["file_count"], 8)
        self.assertEqual(record["error_message"], "USGS request failed")

    def test_unknown_status_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "Invalid run status"):
            build_run_record(
                requested_start_date="2023-02-01",
                requested_end_date="2023-03-01",
                status="RUNNING",
                source_count=20,
                file_count=0,
                extracted_row_count=0,
                transformed_row_count=0,
                loaded_row_count=0,
                started_at_utc="2026-11-10T12:00:00+00:00",
            )

    def test_run_record_is_appended_to_bigquery(self):
        class FakeLoadJob:
            output_rows = 1

            def __init__(self):
                self.result_called = False

            def result(self):
                self.result_called = True

        class FakeClient:
            def __init__(self):
                self.created_table = None
                self.rows = None
                self.table_id = None
                self.job_config = None
                self.load_job = FakeLoadJob()

            def create_table(self, table, exists_ok):
                self.created_table = table
                self.exists_ok = exists_ok
                return table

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

        record = build_run_record(
            requested_start_date="2023-02-01",
            requested_end_date="2023-03-01",
            status="SUCCEEDED",
            source_count=20,
            file_count=20,
            extracted_row_count=75068,
            transformed_row_count=75068,
            loaded_row_count=75068,
            started_at_utc="2026-11-10T12:00:00+00:00",
            run_id="test-run-id",
        )
        fake_client = FakeClient()

        result = load_run_record(
            record,
            project_id="test-project",
            client=fake_client,
        )

        self.assertEqual(
            fake_client.table_id,
            "test-project.difficult_run.etl_run",
        )
        self.assertEqual(fake_client.rows, [record])
        self.assertTrue(fake_client.exists_ok)
        self.assertTrue(fake_client.load_job.result_called)
        self.assertEqual(result["output_rows"], 1)


if __name__ == "__main__":
    unittest.main()
