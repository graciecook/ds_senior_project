import csv
import tempfile
import unittest
from pathlib import Path

from difficult_run_pipeline.validate import validate_measurements


HEADERS = [
    "monitoring_location_id",
    "time",
    "parameter_code",
    "statistic_id",
    "value",
    "unit_of_measure",
    "approval_status",
    "qualifier",
    "last_modified",
    "source_file",
]


def write_rows(rows):
    directory = tempfile.TemporaryDirectory()
    path = Path(directory.name) / "measurements.csv"
    with path.open("w", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=HEADERS)
        writer.writeheader()
        writer.writerows(rows)
    return directory, path


def valid_row(time="2026-09-01T00:00:00+00:00"):
    return {
        "monitoring_location_id": "USGS-01645704",
        "time": time,
        "parameter_code": "00060",
        "statistic_id": "00011",
        "value": "12.5",
        "unit_of_measure": "ft^3/s",
        "approval_status": "Provisional",
        "qualifier": "",
        "last_modified": "2026-09-11T13:06:13+00:00",
        "source_file": "sample.json",
    }


class ValidateMeasurementsTests(unittest.TestCase):
    def test_valid_rows_pass(self):
        directory, path = write_rows([valid_row()])
        self.addCleanup(directory.cleanup)
        self.assertEqual(validate_measurements(path), [])

    def test_duplicate_measurement_is_reported(self):
        row = valid_row()
        directory, path = write_rows([row, row.copy()])
        self.addCleanup(directory.cleanup)
        errors = validate_measurements(path)
        self.assertTrue(any("duplicate measurement" in error for error in errors))

    def test_invalid_value_is_reported(self):
        row = valid_row()
        row["value"] = "not-a-number"
        directory, path = write_rows([row])
        self.addCleanup(directory.cleanup)
        errors = validate_measurements(path)
        self.assertTrue(any("value is not numeric" in error for error in errors))

    def test_invalid_status_is_reported(self):
        row = valid_row()
        row["approval_status"] = "Unknown"
        directory, path = write_rows([row])
        self.addCleanup(directory.cleanup)
        errors = validate_measurements(path)
        self.assertTrue(any("unexpected approval_status" in error for error in errors))


if __name__ == "__main__":
    unittest.main()
