import unittest
from pathlib import Path
from unittest.mock import call, patch

from datetime import datetime, timezone

from difficult_run_pipeline.pipeline import recent_window, run_pipeline


SOURCES = [
    {
        "name": "streamflow_01645704",
        "location_id": "USGS-01645704",
        "parameter_code": "00060",
    },
    {
        "name": "rainfall_385536077204401",
        "location_id": "USGS-385536077204401",
        "parameter_code": "00045",
    },
]


class PipelineTests(unittest.TestCase):
    @patch("difficult_run_pipeline.pipeline.transform_raw_folder")
    @patch("difficult_run_pipeline.pipeline.extract_usgs_data")
    @patch("difficult_run_pipeline.pipeline.USGS_SOURCES", SOURCES)
    def test_pipeline_extracts_each_source_then_transforms(
        self, mock_extract, mock_transform
    ):
        mock_extract.side_effect = [
            ([Path("streamflow_page_001.json"), Path("streamflow_page_002.json")], 1001),
            ([Path("rainfall_page_001.json")], 12),
        ]
        mock_transform.return_value = (Path("measurements.csv"), 12)

        result = run_pipeline("2026-09-01", "2026-09-02")

        self.assertEqual(
            mock_extract.call_args_list,
            [
                call(
                    monitoring_location_id="USGS-01645704",
                    parameter_code="00060",
                    start_date="2026-09-01",
                    end_date="2026-09-02",
                    output_name="streamflow_01645704_2026-09-01_to_2026-09-02",
                ),
                call(
                    monitoring_location_id="USGS-385536077204401",
                    parameter_code="00045",
                    start_date="2026-09-01",
                    end_date="2026-09-02",
                    output_name="rainfall_385536077204401_2026-09-01_to_2026-09-02",
                ),
            ],
        )
        mock_transform.assert_called_once_with(
            output_path=Path(
                "data/processed/"
                "usgs_measurements_2026-09-01_to_2026-09-02.csv"
            ),
            json_files=[
                Path("streamflow_page_001.json"),
                Path("streamflow_page_002.json"),
                Path("rainfall_page_001.json"),
            ],
        )
        self.assertEqual(result, (Path("measurements.csv"), 12))

    @patch("difficult_run_pipeline.pipeline.load_run_record")
    @patch("difficult_run_pipeline.pipeline.load_observation_versions")
    @patch("difficult_run_pipeline.pipeline.transform_raw_folder")
    @patch("difficult_run_pipeline.pipeline.extract_usgs_data")
    @patch("difficult_run_pipeline.pipeline.USGS_SOURCES", SOURCES)
    def test_bigquery_run_is_loaded_and_tracked(
        self,
        mock_extract,
        mock_transform,
        mock_load_observations,
        mock_load_run,
    ):
        mock_extract.side_effect = [
            ([Path("streamflow.json")], 10),
            ([Path("rainfall.json")], 2),
        ]
        mock_transform.return_value = (Path("measurements.csv"), 12)
        mock_load_observations.return_value = {
            "table_id": "test-project.difficult_run.observation_versions",
            "output_rows": 12,
        }
        mock_load_run.return_value = {
            "table_id": "test-project.difficult_run.etl_run",
            "output_rows": 1,
        }

        run_pipeline(
            "2023-02-01",
            "2023-02-02",
            bigquery_project_id="test-project",
        )

        run_record = mock_load_run.call_args.args[0]
        self.assertEqual(run_record["status"], "SUCCEEDED")
        self.assertEqual(run_record["file_count"], 2)
        self.assertEqual(run_record["extracted_row_count"], 12)
        self.assertEqual(run_record["transformed_row_count"], 12)
        self.assertEqual(run_record["loaded_row_count"], 12)
        self.assertEqual(
            mock_load_observations.call_args.kwargs["load_batch_id"],
            run_record["load_batch_id"],
        )

    @patch("difficult_run_pipeline.pipeline.load_run_record")
    @patch("difficult_run_pipeline.pipeline.extract_usgs_data")
    @patch("difficult_run_pipeline.pipeline.USGS_SOURCES", SOURCES)
    def test_bigquery_failure_is_tracked(
        self,
        mock_extract,
        mock_load_run,
    ):
        mock_extract.side_effect = RuntimeError("USGS request failed")

        with self.assertRaisesRegex(RuntimeError, "USGS request failed"):
            run_pipeline(
                "2023-02-01",
                "2023-02-02",
                bigquery_project_id="test-project",
            )

        run_record = mock_load_run.call_args.args[0]
        self.assertEqual(run_record["status"], "FAILED")
        self.assertEqual(run_record["file_count"], 0)
        self.assertEqual(run_record["extracted_row_count"], 0)
        self.assertIn("USGS request failed", run_record["error_message"])

    @patch("difficult_run_pipeline.pipeline.transform_raw_folder")
    @patch("difficult_run_pipeline.pipeline.extract_usgs_data")
    @patch("difficult_run_pipeline.pipeline.USGS_SOURCES", SOURCES)
    def test_extraction_error_stops_pipeline(
        self, mock_extract, mock_transform
    ):
        mock_extract.side_effect = RuntimeError("USGS request failed")

        with self.assertRaisesRegex(RuntimeError, "USGS request failed"):
            run_pipeline("2026-09-01", "2026-09-02")

        mock_transform.assert_not_called()

    @patch("difficult_run_pipeline.pipeline.load_run_record")
    @patch("difficult_run_pipeline.pipeline.load_observation_versions")
    @patch("difficult_run_pipeline.pipeline.transform_raw_folder")
    @patch("difficult_run_pipeline.pipeline.extract_usgs_data")
    @patch("difficult_run_pipeline.pipeline.USGS_SOURCES", SOURCES)
    def test_parameter_filter_runs_only_matching_sources(
        self,
        mock_extract,
        mock_transform,
        mock_load_observations,
        mock_load_run,
    ):
        mock_extract.return_value = ([Path("streamflow.json")], 10)
        mock_transform.return_value = (Path("streamflow.csv"), 10)
        mock_load_observations.return_value = {
            "table_id": "test-project.difficult_run.observation_versions",
            "output_rows": 10,
        }
        mock_load_run.return_value = {
            "table_id": "test-project.difficult_run.etl_run",
            "output_rows": 1,
        }

        run_pipeline(
            "2023-02-01",
            "2023-03-01",
            bigquery_project_id="test-project",
            parameter_codes=["00060"],
        )

        mock_extract.assert_called_once()
        self.assertEqual(
            mock_extract.call_args.kwargs["parameter_code"],
            "00060",
        )
        # A filtered run must not overwrite the full processed file.
        self.assertEqual(
            mock_transform.call_args.kwargs["output_path"],
            Path(
                "data/processed/"
                "usgs_measurements_2023-02-01_to_2023-03-01_00060.csv"
            ),
        )
        run_record = mock_load_run.call_args.args[0]
        self.assertEqual(run_record["source_count"], 1)
        self.assertIn("_00060_", run_record["load_batch_id"])

    @patch("difficult_run_pipeline.pipeline.extract_usgs_data")
    @patch("difficult_run_pipeline.pipeline.USGS_SOURCES", SOURCES)
    def test_unknown_parameter_code_is_rejected(self, mock_extract):
        with self.assertRaisesRegex(ValueError, "not configured"):
            run_pipeline(
                "2023-02-01",
                "2023-03-01",
                parameter_codes=["99999"],
            )

        mock_extract.assert_not_called()


class RecentWindowTests(unittest.TestCase):
    def test_window_includes_the_run_day_so_far(self):
        run_time = datetime(2026, 12, 4, 12, 0, tzinfo=timezone.utc)

        self.assertEqual(
            recent_window(run_time, lookback_days=3),
            ("2026-12-01", "2026-12-05"),
        )

    def test_window_crosses_month_and_year_boundaries(self):
        run_time = datetime(2027, 1, 1, 12, 0, tzinfo=timezone.utc)

        self.assertEqual(
            recent_window(run_time, lookback_days=3),
            ("2026-12-29", "2027-01-02"),
        )


if __name__ == "__main__":
    unittest.main()
