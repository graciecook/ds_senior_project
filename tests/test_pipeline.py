import unittest
from pathlib import Path
from unittest.mock import call, patch

from difficult_run_pipeline.pipeline import run_pipeline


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


if __name__ == "__main__":
    unittest.main()
