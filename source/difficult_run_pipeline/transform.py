import csv
import json
from pathlib import Path
from difficult_run_pipeline.validate import validate_measurements


# Columns for the cleaned measurement table.
OUTPUT_COLUMNS = [
    "monitoring_location_id",
    "time_series_id",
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


def transform_raw_file(json_path):
    """Flatten one USGS GeoJSON response into measurement rows."""

    # Read one original API response from the raw layer.
    with json_path.open("r") as file:
        response = json.load(file)

    rows = []

    # USGS stores observations inside the GeoJSON features list.
    for feature in response.get("features", []):
        properties = feature.get("properties", {})

        # Keep the useful measurement fields and add the source filename.
        rows.append(
            {
                "monitoring_location_id": properties.get("monitoring_location_id"),
                "time_series_id": properties.get("time_series_id"),
                "time": properties.get("time"),
                "parameter_code": properties.get("parameter_code"),
                "statistic_id": properties.get("statistic_id"),
                "value": properties.get("value"),
                "unit_of_measure": properties.get("unit_of_measure"),
                "approval_status": properties.get("approval_status"),
                "qualifier": properties.get("qualifier"),
                "last_modified": properties.get("last_modified"),
                "source_file": json_path.name,
            }
        )

    return rows


def transform_raw_folder(
    raw_folder="data/raw/usgs",
    output_path="data/processed/sample_measurements.csv",
    json_files=None,
):
    """Transform selected USGS JSON files into one CSV table."""

    output_file = Path(output_path)
    output_file.parent.mkdir(parents=True, exist_ok=True)

    if json_files is None:
        # Preserve the existing behavior for direct/sample use.
        json_files = Path(raw_folder).glob("*.json")

    rows = []
    for json_file in sorted(Path(path) for path in json_files):
        rows.extend(transform_raw_file(json_file))

    with output_file.open("w", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=OUTPUT_COLUMNS)
        writer.writeheader()
        writer.writerows(rows)

    errors = validate_measurements(output_file)
    if errors:
        error_summary = "\n".join(f"- {error}" for error in errors[:20])
        raise ValueError(
            f"Validation failed with {len(errors)} error(s):\n{error_summary}"
        )

    return output_file, len(rows)