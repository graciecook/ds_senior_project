"""Export recent observations for the dashboard's current-conditions page.

Reads the most recent days of ``fact_observation_current`` and writes two
files for the Observable dashboard:

* ``latest_series.csv``: one row per source and 15-minute step (rain summed,
  everything else averaged).
* ``latest_meta.json``: when the export ran, the window it covers, the
  freshness of every configured source (including any with no recent data),
  and a summary of the whole warehouse: how many readings it holds and how
  many pipeline runs it has logged.
"""

import argparse
import csv
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import google.auth
from google.cloud import bigquery

from difficult_run_pipeline.config import USGS_SOURCES
from difficult_run_pipeline.pipeline_health import export_pipeline_health


RAIN_PARAMETER_KEY = "USGS:00045"

SERIES_QUERY = """
SELECT
  station_key,
  parameter_key,
  TIMESTAMP_SECONDS(DIV(UNIX_SECONDS(observed_at_utc), 900) * 900) AS t,
  IF(
    parameter_key = '{rain_key}',
    SUM(CAST(value_numeric AS FLOAT64)),
    AVG(CAST(value_numeric AS FLOAT64))
  ) AS value
FROM `{project_id}.{dataset_id}.fact_observation_current`
WHERE observed_at_utc >= @window_start
  AND value_numeric IS NOT NULL
GROUP BY station_key, parameter_key, t
ORDER BY station_key, parameter_key, t
"""

FRESHNESS_QUERY = """
SELECT
  station_key,
  parameter_key,
  MAX(observed_at_utc) AS last_observation_utc,
  COUNT(*) AS observation_count,
  COUNTIF(LOWER(approval_status) LIKE 'provisional%') AS provisional_count
FROM `{project_id}.{dataset_id}.fact_observation_current`
WHERE observed_at_utc >= @window_start
GROUP BY station_key, parameter_key
"""


WAREHOUSE_QUERY = """
WITH observations AS (
  SELECT
    COUNT(*) AS readings,
    MIN(observed_at_utc) AS first_observation_utc
  FROM `{project_id}.{dataset_id}.fact_observation_current`
),
runs AS (
  SELECT
    COUNT(*) AS pipeline_runs,
    COUNTIF(status = 'SUCCEEDED') AS successful_runs,
    MAX(IF(status = 'SUCCEEDED', finished_at_utc, NULL))
      AS last_successful_run_utc
  FROM `{project_id}.{dataset_id}.etl_run`
)
SELECT * FROM observations CROSS JOIN runs
"""


def summarize_warehouse(row):
    """Warehouse totals with timestamps as ISO text for the JSON file."""
    return {
        key: value.isoformat() if isinstance(value, datetime) else value
        for key, value in row.items()
    }


def source_keys(source):
    """Warehouse station and parameter keys for a configured source."""
    return (
        f"USGS:{source['location_id']}",
        f"USGS:{source['parameter_code']}",
    )


def summarize_freshness(freshness_rows, extracted_at, sources=USGS_SOURCES):
    """Report every configured source, flagging ones that are stale or missing.

    A source is ``stale`` when its newest reading is more than three hours
    older than the extraction time, and ``missing`` when the window has none.
    """
    by_key = {
        (row["station_key"], row["parameter_key"]): row
        for row in freshness_rows
    }
    report = []

    for source in sources:
        station_key, parameter_key = source_keys(source)
        row = by_key.get((station_key, parameter_key))

        if row is None:
            report.append(
                {
                    "station_key": station_key,
                    "parameter_key": parameter_key,
                    "source_name": source["name"],
                    "status": "missing",
                    "last_observation_utc": None,
                    "hours_since_last": None,
                    "observation_count": 0,
                    "provisional_share": None,
                }
            )
            continue

        last = row["last_observation_utc"]
        hours = (extracted_at - last).total_seconds() / 3600
        count = row["observation_count"]
        report.append(
            {
                "station_key": station_key,
                "parameter_key": parameter_key,
                "source_name": source["name"],
                "status": "stale" if hours > 3 else "current",
                "last_observation_utc": last.isoformat(),
                "hours_since_last": round(hours, 2),
                "observation_count": count,
                "provisional_share": (
                    round(row["provisional_count"] / count, 3)
                    if count
                    else None
                ),
            }
        )

    return report


def export_latest_conditions(
    project_id,
    output_dir,
    days=10,
    dataset_id="difficult_run",
    client=None,
    now=None,
):
    """Query the recent window and write the series and metadata files."""
    extracted_at = now or datetime.now(timezone.utc)
    window_start = extracted_at - timedelta(days=days)

    if client is None:
        credentials, _ = google.auth.default(quota_project_id=project_id)
        client = bigquery.Client(project=project_id, credentials=credentials)

    job_config = bigquery.QueryJobConfig(
        query_parameters=[
            bigquery.ScalarQueryParameter(
                "window_start",
                "TIMESTAMP",
                window_start,
            )
        ]
    )
    names = {"project_id": project_id, "dataset_id": dataset_id}
    series = client.query(
        SERIES_QUERY.format(rain_key=RAIN_PARAMETER_KEY, **names),
        job_config=job_config,
    ).result()
    freshness_rows = [
        dict(row.items())
        for row in client.query(
            FRESHNESS_QUERY.format(**names),
            job_config=job_config,
        ).result()
    ]

    warehouse_rows = [
        dict(row.items())
        for row in client.query(WAREHOUSE_QUERY.format(**names)).result()
    ]

    output_dir = Path(output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    series_path = output_dir / "latest_series.csv"
    row_count = 0

    with series_path.open("w", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(["station_key", "parameter_key", "t", "value"])
        for row in series:
            values = dict(row.items())
            writer.writerow(
                [
                    values["station_key"],
                    values["parameter_key"],
                    values["t"].strftime("%Y-%m-%dT%H:%M:%SZ"),
                    f"{values['value']:.4g}",
                ]
            )
            row_count += 1

    freshness = summarize_freshness(freshness_rows, extracted_at)
    meta = {
        "extracted_at_utc": extracted_at.isoformat(),
        "window_start_utc": window_start.isoformat(),
        "series_rows": row_count,
        "sources": freshness,
        "warehouse": (
            summarize_warehouse(warehouse_rows[0]) if warehouse_rows else None
        ),
    }
    meta_path = output_dir / "latest_meta.json"
    meta_path.write_text(json.dumps(meta, indent=2) + "\n")

    return {
        "series_path": series_path,
        "meta_path": meta_path,
        "series_rows": row_count,
        "stale_or_missing": [
            s["source_name"] for s in freshness if s["status"] != "current"
        ],
    }


def main():
    """Read command-line arguments and write the latest-conditions files."""
    parser = argparse.ArgumentParser(
        description=(
            "Export recent Difficult Run observations for the dashboard's "
            "current-conditions page."
        )
    )
    parser.add_argument("--bigquery-project-id", required=True)
    parser.add_argument(
        "--output-dir",
        default="observable_dashboard/src/data/live",
        help="Folder that receives latest_series.csv and latest_meta.json.",
    )
    parser.add_argument(
        "--days",
        type=int,
        default=10,
        help="How many days back from now to export (default 10).",
    )
    arguments = parser.parse_args()

    result = export_latest_conditions(
        project_id=arguments.bigquery_project_id,
        output_dir=arguments.output_dir,
        days=arguments.days,
    )
    print(
        f"Wrote {result['series_rows']} rows to {result['series_path']} "
        f"and source freshness to {result['meta_path']}."
    )
    if result["stale_or_missing"]:
        print(
            "Stale or missing sources: "
            + ", ".join(result["stale_or_missing"])
        )
    # The Data health page's run log and corrections come from the same refresh.
    health = export_pipeline_health(
        project_id=arguments.bigquery_project_id,
        output_dir=arguments.output_dir,
    )
    print(f"Wrote pipeline health ({health['runs']} runs) to {health['path']}.")


if __name__ == "__main__":
    main()
