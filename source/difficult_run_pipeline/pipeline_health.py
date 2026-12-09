"""Export pipeline and data-health facts for the dashboard's Data health page.

Writes ``pipeline_health.json`` with:

* ``runs``: every logged pipeline run (dates, status, row counts, a short,
  scrubbed error message).
* ``sources``: for each configured feed, how many readings the warehouse
  holds, how many were loaded more than once, how many USGS later revised
  (value or approval status), and how many are approved or provisional.
* ``qualifiers``: the most common USGS qualifier codes on current readings.
* ``coverage``: for the last 30 days, how many of each day's 96 fifteen-minute
  slots each feed filled.
"""

import argparse
import json
import re
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

import google.auth
from google.cloud import bigquery

from difficult_run_pipeline.config import USGS_SOURCES


RUNS_QUERY = """
-- runs
SELECT
  run_id,
  requested_start_date,
  requested_end_date,
  started_at_utc,
  finished_at_utc,
  status,
  source_count,
  extracted_row_count,
  loaded_row_count,
  error_message
FROM `{project_id}.{dataset_id}.etl_run`
ORDER BY started_at_utc
"""

VERSIONS_QUERY = """
-- versions
WITH per_reading AS (
  SELECT
    station_key,
    parameter_key,
    COUNT(*) AS versions,
    COUNT(DISTINCT CAST(value_numeric AS STRING)) AS distinct_values,
    COUNT(DISTINCT IFNULL(approval_status, '')) AS distinct_statuses
  FROM `{project_id}.{dataset_id}.observation_versions`
  GROUP BY source_system, source_time_series_id, observed_at_utc, station_key, parameter_key
)
SELECT
  station_key,
  parameter_key,
  COUNT(*) AS readings,
  SUM(versions) AS versions,
  COUNTIF(versions > 1) AS reloaded,
  COUNTIF(distinct_values > 1) AS value_revised,
  COUNTIF(distinct_statuses > 1) AS status_changed
FROM per_reading
GROUP BY station_key, parameter_key
"""

QUALITY_QUERY = """
-- quality
SELECT
  station_key,
  parameter_key,
  COUNTIF(LOWER(approval_status) LIKE 'approved%') AS approved,
  COUNTIF(LOWER(approval_status) LIKE 'provisional%') AS provisional,
  COUNTIF(qualifier IS NOT NULL AND TRIM(qualifier) != '') AS qualified,
  MIN(observed_at_utc) AS first_observation_utc,
  MAX(observed_at_utc) AS last_observation_utc
FROM `{project_id}.{dataset_id}.fact_observation_current`
GROUP BY station_key, parameter_key
"""

QUALIFIERS_QUERY = """
-- qualifiers
SELECT qualifier, COUNT(*) AS readings
FROM `{project_id}.{dataset_id}.fact_observation_current`
WHERE qualifier IS NOT NULL AND TRIM(qualifier) != ''
GROUP BY qualifier
ORDER BY readings DESC
LIMIT 10
"""

COVERAGE_QUERY = """
-- coverage
SELECT
  station_key,
  parameter_key,
  DATE(observed_at_utc, 'America/New_York') AS day,
  COUNT(DISTINCT DIV(UNIX_SECONDS(observed_at_utc), 900)) AS slots
FROM `{project_id}.{dataset_id}.fact_observation_current`
WHERE observed_at_utc >= TIMESTAMP_SUB(@as_of, INTERVAL 30 DAY)
GROUP BY station_key, parameter_key, day
ORDER BY station_key, parameter_key, day
"""

SECRET_PATTERN = re.compile(r"((?:api[_-]?key|token|key)=)[^&\s]+", re.IGNORECASE)


def scrub_error(message, limit=240):
    """Shorten an error message and blank anything that looks like a key."""
    if not message:
        return None
    cleaned = SECRET_PATTERN.sub(r"\1REDACTED", str(message))
    return cleaned if len(cleaned) <= limit else cleaned[: limit - 1] + "…"


def to_json_value(value):
    """Dates and timestamps as ISO text; everything else unchanged."""
    if isinstance(value, (datetime, date)):
        return value.isoformat()
    return value


def rows_of(client, query, job_config=None):
    return [
        {key: to_json_value(value) for key, value in row.items()}
        for row in client.query(query, job_config=job_config).result()
    ]


def merge_sources(version_rows, quality_rows, sources=USGS_SOURCES):
    """One entry per configured feed, in configuration order."""
    versions = {(r["station_key"], r["parameter_key"]): r for r in version_rows}
    quality = {(r["station_key"], r["parameter_key"]): r for r in quality_rows}
    merged = []
    for source in sources:
        key = (f"USGS:{source['location_id']}", f"USGS:{source['parameter_code']}")
        entry = {
            "station_key": key[0],
            "parameter_key": key[1],
            "source_name": source["name"],
        }
        for part in (versions.get(key, {}), quality.get(key, {})):
            entry.update({k: v for k, v in part.items() if k not in ("station_key", "parameter_key")})
        merged.append(entry)
    return merged


def export_pipeline_health(project_id, output_dir, dataset_id="difficult_run", client=None, now=None):
    """Query the warehouse and write pipeline_health.json."""
    as_of = now or datetime.now(timezone.utc)
    if client is None:
        credentials, _ = google.auth.default(quota_project_id=project_id)
        client = bigquery.Client(project=project_id, credentials=credentials)

    names = {"project_id": project_id, "dataset_id": dataset_id}
    runs = rows_of(client, RUNS_QUERY.format(**names))
    for run in runs:
        run["error_message"] = scrub_error(run.get("error_message"))
    coverage_config = bigquery.QueryJobConfig(
        query_parameters=[bigquery.ScalarQueryParameter("as_of", "TIMESTAMP", as_of)]
    )
    health = {
        "extracted_at_utc": as_of.isoformat(),
        "runs": runs,
        "sources": merge_sources(
            rows_of(client, VERSIONS_QUERY.format(**names)),
            rows_of(client, QUALITY_QUERY.format(**names)),
        ),
        "qualifiers": rows_of(client, QUALIFIERS_QUERY.format(**names)),
        "coverage": rows_of(client, COVERAGE_QUERY.format(**names), coverage_config),
    }

    output_dir = Path(output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    path = output_dir / "pipeline_health.json"
    path.write_text(json.dumps(health, indent=1) + "\n")
    return {"path": path, "runs": len(runs), "sources": len(health["sources"])}


def main():
    parser = argparse.ArgumentParser(
        description="Export pipeline and data-health facts for the dashboard."
    )
    parser.add_argument("--bigquery-project-id", required=True)
    parser.add_argument("--output-dir", default="observable_dashboard/src/data/live")
    arguments = parser.parse_args()
    result = export_pipeline_health(arguments.bigquery_project_id, arguments.output_dir)
    print(f"Wrote {result['runs']} runs and {result['sources']} feeds to {result['path']}.")


if __name__ == "__main__":
    main()
