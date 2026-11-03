import csv
import json
import tempfile
import unittest
from pathlib import Path

from difficult_run_pipeline.transform import (
    transform_raw_file,
    transform_raw_folder,
)


def make_response(time="2026-09-01T00:00:00+00:00", value=12.5):
    """Create a small response shaped like USGS GeoJSON."""
    return {
        "type": "FeatureCollection",
        "features": [
            {
                "type": "Feature",
                "properties": {
                    "monitoring_location_id": "USGS-01645704",
                    "time_series_id": "test-series-1",
                    "time": time,
                    "parameter_code": "00060",
                    "statistic_id": "00011",
                    "value": value,
                    "unit_of_measure": "ft^3/s",
                    "approval_status": "Approved",
                    "qualifier": None,
                    "last_modified": "2026-09-11T13:06:13+00:00",
                },
            }
        ],
    }


def write_json(folder, filename, response):
    """Write a sample API response into a temporary folder."""
    path = folder / filename

    with path.open("w") as file:
        json.dump(response, file)

    return path


class TransformRawFileTests(unittest.TestCase):
    def test_raw_file_is_flattened_into_rows(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            json_path = write_json(
                folder,
                "streamflow_sample.json",
                make_response(),
            )

            rows = transform_raw_file(json_path)

            self.assertEqual(len(rows), 1)
            self.assertEqual(
                rows[0]["monitoring_location_id"],
                "USGS-01645704",
            )
            self.assertEqual(rows[0]["time_series_id"], "test-series-1")
            self.assertEqual(rows[0]["parameter_code"], "00060")
            self.assertEqual(rows[0]["value"], 12.5)
            self.assertEqual(
                rows[0]["source_file"],
                "streamflow_sample.json",
            )

    def test_response_with_no_features_returns_no_rows(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            json_path = write_json(
                folder,
                "empty_sample.json",
                {"type": "FeatureCollection", "features": []},
            )

            rows = transform_raw_file(json_path)

            self.assertEqual(rows, [])


class TransformRawFolderTests(unittest.TestCase):
    def test_folder_is_combined_into_valid_csv(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            raw_folder = folder / "raw"
            raw_folder.mkdir()
            output_path = folder / "processed" / "measurements.csv"

            write_json(
                raw_folder,
                "first.json",
                make_response(time="2026-09-01T00:00:00+00:00"),
            )
            write_json(
                raw_folder,
                "second.json",
                make_response(time="2026-09-01T00:15:00+00:00"),
            )

            saved_path, row_count = transform_raw_folder(
                raw_folder=raw_folder,
                output_path=output_path,
            )

            self.assertEqual(saved_path, output_path)
            self.assertEqual(row_count, 2)
            self.assertTrue(output_path.exists())

            with output_path.open(newline="") as file:
                rows = list(csv.DictReader(file))

            self.assertEqual(len(rows), 2)
            self.assertEqual(rows[0]["time_series_id"], "test-series-1")
            self.assertEqual(rows[0]["value"], "12.5")

    def test_invalid_transformed_data_raises_error(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            raw_folder = folder / "raw"
            raw_folder.mkdir()
            output_path = folder / "measurements.csv"

            write_json(
                raw_folder,
                "invalid.json",
                make_response(value="not-a-number"),
            )

            with self.assertRaisesRegex(
                ValueError,
                "Validation failed",
            ):
                transform_raw_folder(
                    raw_folder=raw_folder,
                    output_path=output_path,
                )


if __name__ == "__main__":
    unittest.main()
