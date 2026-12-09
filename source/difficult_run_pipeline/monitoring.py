"""Post-load checks for scheduled Difficult Run pipeline runs."""

from datetime import date

import google.auth
from google.cloud import bigquery

from difficult_run_pipeline.config import USGS_SOURCES


RECENT_WINDOW_QUERY = """
SELECT
  COUNT(*) AS observation_count,
  COUNT(
    DISTINCT CONCAT(station_key, '|', parameter_key)
  ) AS source_count,
  MIN(observed_at_utc) AS first_observation_utc,
  MAX(observed_at_utc) AS last_observation_utc
FROM `{project_id}.{dataset_id}.fact_observation_current`
WHERE observed_at_utc >= TIMESTAMP(@start_date)
  AND observed_at_utc < TIMESTAMP(@end_date)
"""


def check_recent_window(
    start_date,
    end_date,
    project_id,
    dataset_id="difficult_run",
    expected_source_count=None,
    client=None,
):
    """Confirm a scheduled window contains all configured sources."""
    period_start = date.fromisoformat(start_date)
    period_end = date.fromisoformat(end_date)

    if period_end <= period_start:
        raise ValueError("end_date must be after start_date")

    if expected_source_count is None:
        expected_source_count = len(USGS_SOURCES)

    if client is None:
        credentials, _ = google.auth.default(
            quota_project_id=project_id,
        )
        client = bigquery.Client(
            project=project_id,
            credentials=credentials,
        )

    query = RECENT_WINDOW_QUERY.format(
        project_id=project_id,
        dataset_id=dataset_id,
    )
    job_config = bigquery.QueryJobConfig(
        query_parameters=[
            bigquery.ScalarQueryParameter(
                "start_date",
                "DATE",
                period_start,
            ),
            bigquery.ScalarQueryParameter(
                "end_date",
                "DATE",
                period_end,
            ),
        ]
    )
    row = next(iter(client.query(query, job_config=job_config).result()))
    result = dict(row.items())

    if result["observation_count"] == 0:
        raise ValueError(
            f"No current observations found from {start_date} to {end_date}"
        )

    if result["source_count"] < expected_source_count:
        raise ValueError(
            "Recent window contains "
            f"{result['source_count']} of {expected_source_count} "
            "configured station-parameter sources"
        )

    return {
        "start_date": start_date,
        "end_date": end_date,
        **result,
    }
