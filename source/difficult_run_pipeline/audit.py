"""Audit historical availability for configured USGS time series."""

import os

import requests
from dotenv import load_dotenv

from difficult_run_pipeline.config import USGS_SOURCES

import csv
from pathlib import Path

from collections import Counter
from datetime import datetime


load_dotenv()

USGS_TIME_SERIES_METADATA_URL = (
    "https://api.waterdata.usgs.gov/ogcapi/v1/"
    "collections/time-series-metadata/items"
)

USGS_CONTINUOUS_URL = (
    "https://api.waterdata.usgs.gov/ogcapi/v0/collections/"
    "continuous/items"
)


def fetch_time_series_metadata(monitoring_location_id, parameter_code):
    """Return metadata records for one station-and-parameter combination."""

    api_key = os.getenv("USGS_API_KEY")
    if not api_key:
        raise ValueError("USGS_API_KEY was not found in .env")

    response = requests.get(
        USGS_TIME_SERIES_METADATA_URL,
        params={
            "monitoring_location_id": monitoring_location_id,
            "parameter_code": parameter_code,
            "limit": 100,
            "f": "json",
        },
        headers={"X-Api-Key": api_key},
        timeout=30,
    )
    response.raise_for_status()

    return response.json().get("features", [])

def fetch_series_observations(time_series_id, start_date, end_date):
    """Fetch all observations for one time series and date range."""
    api_key = os.getenv("USGS_API_KEY")
    headers = {"X-Api-Key": api_key} if api_key else {}

    params = {
        "time_series_id": time_series_id,
        "datetime": f"{start_date}/{end_date}",
        "limit": 10_000,
        "f": "json",
    }

    observations = []
    next_url = USGS_CONTINUOUS_URL

    while next_url:
        response = requests.get(
            next_url,
            headers=headers,
            params=params,
            timeout=60,
        )
        response.raise_for_status()
        data = response.json()

        observations.extend(data.get("features", []))

        next_url = next(
            (
                link["href"]
                for link in data.get("links", [])
                if link.get("rel") == "next"
            ),
            None,
        )

        # The next-page URL already contains its query parameters.
        params = None

    return observations

def summarize_observation_gaps(observations):
    """Summarize missing intervals in a collection of observations."""
    timestamps = sorted(
        datetime.fromisoformat(
            feature["properties"]["time"].replace("Z", "+00:00")
        )
        for feature in observations
    )

    if len(timestamps) < 2:
        raise ValueError("At least two observations are required")

    intervals = [
        (current - previous).total_seconds()
        for previous, current in zip(timestamps, timestamps[1:])
        if current > previous
    ]

    expected_seconds = Counter(intervals).most_common(1)[0][0]
    gaps = [
        interval
        for interval in intervals
        if interval > expected_seconds
    ]

    missing_observations = sum(
        round(interval / expected_seconds) - 1
        for interval in gaps
    )

    return {
        "first_observation": timestamps[0].isoformat(),
        "last_observation": timestamps[-1].isoformat(),
        "expected_interval_minutes": expected_seconds / 60,
        "gap_count": len(gaps),
        "estimated_missing_observations": missing_observations,
        "largest_gap_minutes": max(gaps, default=0) / 60,
    }

def select_continuous_time_series(features):
    """Keep continuous point-observation time series."""

    return [
        feature
        for feature in features
        if (
            feature.get("properties", {}).get(
                "computation_period_identifier"
            )
            == "Points"
        )
    ]

def build_availability_rows(source, features):
    """Convert continuous metadata records into audit-table rows."""

    rows = []

    for feature in select_continuous_time_series(features):
        properties = feature.get("properties", {})

        rows.append(
            {
                "source_name": source["name"],
                "monitoring_location_id": source["location_id"],
                "station_name": source["station_name"],
                "parameter_code": source["parameter_code"],
                "parameter_name": source["parameter_name"],
                "time_series_id": properties.get("id"),
                "statistic_id": properties.get("statistic_id"),
                "begin": properties.get("begin"),
                "end": properties.get("end"),
                "unit_of_measure": properties.get("unit_of_measure"),
                "primary": properties.get("primary"),
                "data_gap_interval": properties.get("data_gap_interval"),
                "computation_identifier": properties.get("computation_identifier"),
                "computation_period_identifier": properties.get("computation_period_identifier"),
                "web_description": properties.get("web_description"),
                "last_modified": properties.get("last_modified"),
            }
        )

    return rows

def audit_configured_sources(sources=None):
    """Retrieve availability metadata for all configured USGS sources."""

    if sources is None:
        sources = USGS_SOURCES

    rows = []

    for source in sources:
        features = fetch_time_series_metadata(
            source["location_id"],
            source["parameter_code"],
        )
        source_rows = build_availability_rows(source, features)
        rows.extend(source_rows)

        print(
            f"{source['name']}: "
            f"{len(source_rows)} continuous series found"
        )

    return rows

def write_availability_csv(
    rows,
    output_path="data/audit/usgs_source_availability.csv",
):
    """Write availability audit rows to a CSV file."""

    if not rows:
        raise ValueError("No availability rows were provided")

    output_file = Path(output_path)
    output_file.parent.mkdir(parents=True, exist_ok=True)

    with output_file.open("w", newline="") as file:
        writer = csv.DictWriter(
            file,
            fieldnames=list(rows[0].keys()),
            lineterminator="\n",
        )
        writer.writeheader()
        writer.writerows(rows)

    return output_file

def read_series_available_during(
    start_date,
    end_date,
    input_path="data/audit/usgs_source_availability.csv",
):
    """Read audit rows for time series active during a date range."""
    period_start = datetime.fromisoformat(
        start_date.replace("Z", "+00:00")
    )
    period_end = datetime.fromisoformat(
        end_date.replace("Z", "+00:00")
    )

    with Path(input_path).open(newline="") as file:
        rows = list(csv.DictReader(file))

    return [
        row
        for row in rows
        if (
            datetime.fromisoformat(row["begin"]) <= period_end
            and datetime.fromisoformat(row["end"]) >= period_start
        )
    ]

def audit_series_for_period(start_date, end_date):
    """Run a gap audit for every time series active during a period."""
    series_rows = read_series_available_during(start_date, end_date)
    results = []

    for row in series_rows:
        print(f"Checking {row['source_name']}...")

        observations = fetch_series_observations(
            row["time_series_id"],
            start_date,
            end_date,
        )

        if len(observations) >= 2:
            summary = summarize_observation_gaps(observations)
        else:
            summary = {
                "first_observation": None,
                "last_observation": None,
                "expected_interval_minutes": None,
                "gap_count": None,
                "estimated_missing_observations": None,
                "largest_gap_minutes": None,
            }

        results.append(
            {
                "source_name": row["source_name"],
                "time_series_id": row["time_series_id"],
                "observation_count": len(observations),
                **summary,
            }
        )

    return results

def write_gap_audit_csv(
    results,
    output_path="data/audit/usgs_gap_audit_2023_02.csv",
):
    """Write gap-audit results to a CSV file."""
    if not results:
        raise ValueError("No gap-audit results were provided")

    output_file = Path(output_path)
    output_file.parent.mkdir(parents=True, exist_ok=True)

    with output_file.open("w", newline="") as file:
        writer = csv.DictWriter(
            file,
            fieldnames=list(results[0].keys()),
            lineterminator="\n",
        )
        writer.writeheader()
        writer.writerows(results)

    return output_file

if __name__ == "__main__":
    results = audit_series_for_period(
        start_date="2023-02-01T00:00:00Z",
        end_date="2023-03-01T00:00:00Z",
    )

    output_file = write_gap_audit_csv(results)
    print(f"\nGap-audit CSV written to: {output_file}")

    print("\nFebruary 2023 gap-audit results:")

    for result in results:
        print(
            f"{result['source_name']}: "
            f"{result['observation_count']} observations, "
            f"{result['gap_count']} gaps, "
            f"{result['estimated_missing_observations']} missing"
        )
