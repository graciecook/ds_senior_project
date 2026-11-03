"""Validation checks for cleaned USGS measurement data."""

import csv
from datetime import datetime
from pathlib import Path


REQUIRED_COLUMNS = {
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
}

VALID_APPROVAL_STATUSES = {"Approved", "Provisional"}


def _parse_timestamp(value, field_name, row_number, errors):
    """Parse an ISO timestamp and append a useful error when it is invalid."""
    if not value:
        errors.append(f"Row {row_number}: {field_name} is empty")
        return None

    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        errors.append(f"Row {row_number}: invalid {field_name} '{value}'")
        return None


def validate_measurements(csv_path):
    """Return a list of validation errors for a cleaned measurement CSV."""
    csv_path = Path(csv_path)

    with csv_path.open(newline="") as file:
        reader = csv.DictReader(file)
        actual_columns = set(reader.fieldnames or [])
        errors = []

        missing_columns = REQUIRED_COLUMNS - actual_columns
        if missing_columns:
            errors.append(f"Missing columns: {sorted(missing_columns)}")
            return errors

        seen_measurements = set()
        series_times = {}

        for row_number, row in enumerate(reader, start=2):
            required_values = (
                "monitoring_location_id",
                "time",
                "parameter_code",
                "value",
                "unit_of_measure",
            )
            for field_name in required_values:
                if not row.get(field_name, "").strip():
                    errors.append(f"Row {row_number}: {field_name} is empty")

            timestamp = _parse_timestamp(row.get("time", ""), "time", row_number, errors)
            _parse_timestamp(
                row.get("last_modified", ""),
                "last_modified",
                row_number,
                errors,
            )

            try:
                float(row.get("value", ""))
            except (TypeError, ValueError):
                errors.append(f"Row {row_number}: value is not numeric")

            if row.get("approval_status") not in VALID_APPROVAL_STATUSES:
                errors.append(
                    f"Row {row_number}: unexpected approval_status "
                    f"'{row.get('approval_status')}'"
                )

            measurement_key = (
                row.get("monitoring_location_id"),
                row.get("time"),
                row.get("parameter_code"),
                row.get("statistic_id"),
            )
            if measurement_key in seen_measurements:
                errors.append(f"Row {row_number}: duplicate measurement {measurement_key}")
            seen_measurements.add(measurement_key)

            if timestamp is not None:
                series_key = (
                    row.get("monitoring_location_id"),
                    row.get("parameter_code"),
                    row.get("statistic_id"),
                )
                series_times.setdefault(series_key, []).append(timestamp)

        for series_key, timestamps in series_times.items():
            if timestamps != sorted(timestamps):
                errors.append(f"Series is not time-ordered: {series_key}")

    return errors


if __name__ == "__main__":
    errors = validate_measurements("data/processed/sample_measurements.csv")

    if errors:
        print(f"Validation failed with {len(errors)} error(s).")
        for error in errors[:20]:
            print(f"- {error}")
        raise SystemExit(1)

    print("Validation passed.")
