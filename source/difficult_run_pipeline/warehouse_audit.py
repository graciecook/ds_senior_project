"""Audit coverage and gaps in the analysis-facing BigQuery dataset."""

import argparse
import csv
from datetime import date
from pathlib import Path

import google.auth
from google.cloud import bigquery

from difficult_run_pipeline.pipeline import parse_date


SOURCE_COVERAGE_QUERY = """
WITH ordered AS (
  SELECT
    source_time_series_id,
    station_key,
    parameter_key,
    statistic_id,
    observed_at_utc,
    TIMESTAMP_DIFF(
      observed_at_utc,
      LAG(observed_at_utc) OVER (
        PARTITION BY source_time_series_id
        ORDER BY observed_at_utc
      ),
      SECOND
    ) AS interval_seconds
  FROM `{project_id}.{dataset_id}.fact_observation_current`
  WHERE observed_at_utc >= TIMESTAMP(@start_date)
    AND observed_at_utc < TIMESTAMP(@end_date)
),
interval_frequencies AS (
  SELECT
    source_time_series_id,
    interval_seconds,
    COUNT(*) AS frequency
  FROM ordered
  WHERE interval_seconds > 0
  GROUP BY source_time_series_id, interval_seconds
),
expected_intervals AS (
  SELECT source_time_series_id, interval_seconds
  FROM interval_frequencies
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY source_time_series_id
    ORDER BY frequency DESC, interval_seconds
  ) = 1
),
series_summary AS (
  SELECT
    source_time_series_id,
    ANY_VALUE(station_key) AS station_key,
    ANY_VALUE(parameter_key) AS parameter_key,
    ANY_VALUE(statistic_id) AS statistic_id,
    COUNT(*) AS observation_count,
    COUNT(DISTINCT DATE(observed_at_utc)) AS days_with_observations,
    MIN(observed_at_utc) AS first_observation_utc,
    MAX(observed_at_utc) AS last_observation_utc
  FROM ordered
  GROUP BY source_time_series_id
),
gap_summary AS (
  SELECT
    ordered.source_time_series_id,
    COUNTIF(
      ordered.interval_seconds > expected.interval_seconds * 1.5
    ) AS gap_count,
    SUM(
      IF(
        ordered.interval_seconds > expected.interval_seconds * 1.5,
        GREATEST(
          CAST(
            ROUND(
              SAFE_DIVIDE(
                ordered.interval_seconds,
                expected.interval_seconds
              )
            ) AS INT64
          ) - 1,
          0
        ),
        0
      )
    ) AS estimated_missing_observations,
    MAX(
      IF(
        ordered.interval_seconds > expected.interval_seconds * 1.5,
        ordered.interval_seconds,
        NULL
      )
    ) AS largest_gap_seconds
  FROM ordered
  JOIN expected_intervals AS expected
    USING (source_time_series_id)
  GROUP BY ordered.source_time_series_id
)
SELECT
  summary.source_time_series_id,
  summary.station_key,
  summary.parameter_key,
  summary.statistic_id,
  summary.observation_count,
  summary.days_with_observations,
  summary.first_observation_utc,
  summary.last_observation_utc,
  SAFE_DIVIDE(expected.interval_seconds, 60) AS expected_interval_minutes,
  COALESCE(gaps.gap_count, 0) AS gap_count,
  COALESCE(gaps.estimated_missing_observations, 0)
    AS estimated_missing_observations,
  SAFE_DIVIDE(gaps.largest_gap_seconds, 60) AS largest_gap_minutes
FROM series_summary AS summary
LEFT JOIN expected_intervals AS expected
  USING (source_time_series_id)
LEFT JOIN gap_summary AS gaps
  USING (source_time_series_id)
ORDER BY summary.station_key, summary.parameter_key,
  summary.source_time_series_id
"""


MONTHLY_COVERAGE_QUERY = """
WITH observations AS (
  SELECT
    source_time_series_id,
    station_key,
    parameter_key,
    observed_at_utc,
    TIMESTAMP_DIFF(
      observed_at_utc,
      LAG(observed_at_utc) OVER (
        PARTITION BY source_time_series_id
        ORDER BY observed_at_utc
      ),
      SECOND
    ) AS interval_seconds
  FROM `{project_id}.{dataset_id}.fact_observation_current`
  WHERE observed_at_utc >= TIMESTAMP(@start_date)
    AND observed_at_utc < TIMESTAMP(@end_date)
),
interval_frequencies AS (
  SELECT
    source_time_series_id,
    interval_seconds,
    COUNT(*) AS frequency
  FROM observations
  WHERE interval_seconds > 0
  GROUP BY source_time_series_id, interval_seconds
),
expected_intervals AS (
  SELECT source_time_series_id, interval_seconds
  FROM interval_frequencies
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY source_time_series_id
    ORDER BY frequency DESC, interval_seconds
  ) = 1
),
series AS (
  SELECT
    source_time_series_id,
    ANY_VALUE(station_key) AS station_key,
    ANY_VALUE(parameter_key) AS parameter_key
  FROM observations
  GROUP BY source_time_series_id
),
months AS (
  SELECT month_start
  FROM UNNEST(
    GENERATE_DATE_ARRAY(
      DATE_TRUNC(@start_date, MONTH),
      DATE_TRUNC(DATE_SUB(@end_date, INTERVAL 1 DAY), MONTH),
      INTERVAL 1 MONTH
    )
  ) AS month_start
),
monthly_counts AS (
  SELECT
    source_time_series_id,
    DATE_TRUNC(DATE(observed_at_utc), MONTH) AS month_start,
    COUNT(*) AS observation_count,
    MIN(observed_at_utc) AS first_observation_utc,
    MAX(observed_at_utc) AS last_observation_utc
  FROM observations
  GROUP BY source_time_series_id, month_start
),
coverage AS (
  SELECT
    series.source_time_series_id,
    series.station_key,
    series.parameter_key,
    months.month_start,
    expected.interval_seconds AS expected_interval_seconds,
    CAST(
      FLOOR(
        SAFE_DIVIDE(
          TIMESTAMP_DIFF(
            LEAST(
              TIMESTAMP(DATE_ADD(months.month_start, INTERVAL 1 MONTH)),
              TIMESTAMP(@end_date)
            ),
            GREATEST(
              TIMESTAMP(months.month_start),
              TIMESTAMP(@start_date)
            ),
            SECOND
          ),
          expected.interval_seconds
        )
      ) AS INT64
    ) AS expected_observation_count,
    COALESCE(counts.observation_count, 0) AS observation_count,
    counts.first_observation_utc,
    counts.last_observation_utc
  FROM series
  CROSS JOIN months
  LEFT JOIN expected_intervals AS expected
    USING (source_time_series_id)
  LEFT JOIN monthly_counts AS counts
    USING (source_time_series_id, month_start)
)
SELECT
  source_time_series_id,
  station_key,
  parameter_key,
  month_start,
  SAFE_DIVIDE(expected_interval_seconds, 60) AS expected_interval_minutes,
  expected_observation_count,
  observation_count,
  GREATEST(expected_observation_count - observation_count, 0)
    AS estimated_missing_observations,
  ROUND(
    100 * SAFE_DIVIDE(observation_count, expected_observation_count),
    2
  ) AS coverage_percent,
  first_observation_utc,
  last_observation_utc
FROM coverage
ORDER BY month_start, station_key, parameter_key,
  source_time_series_id
"""


RUN_HISTORY_QUERY = """
SELECT
  run_id,
  requested_start_date,
  requested_end_date,
  started_at_utc,
  finished_at_utc,
  status,
  source_count,
  file_count,
  extracted_row_count,
  transformed_row_count,
  loaded_row_count,
  output_file,
  load_batch_id,
  error_message
FROM `{project_id}.{dataset_id}.etl_run`
WHERE requested_start_date < @end_date
  AND requested_end_date > @start_date
ORDER BY started_at_utc
"""


def query_parameters(start_date, end_date):
    """Build the date parameters shared by all audit queries."""
    return [
        bigquery.ScalarQueryParameter("start_date", "DATE", start_date),
        bigquery.ScalarQueryParameter("end_date", "DATE", end_date),
    ]


def query_rows(client, query, start_date, end_date):
    """Execute one parameterized query and return plain dictionaries."""
    job_config = bigquery.QueryJobConfig(
        query_parameters=query_parameters(start_date, end_date)
    )
    result = client.query(query, job_config=job_config).result()
    return [dict(row.items()) for row in result]


def write_rows_csv(rows, output_path):
    """Write query result dictionaries to a CSV file."""
    if not rows:
        raise ValueError(f"Audit query returned no rows for {output_path}")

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


def run_warehouse_audit(
    start_date,
    end_date,
    project_id,
    dataset_id="difficult_run",
    output_dir="data/audit/post_backfill",
    client=None,
):
    """Query the warehouse and write coverage, gap, and run CSVs."""
    if end_date <= start_date:
        raise ValueError("end_date must be after start_date")

    if client is None:
        credentials, _ = google.auth.default(quota_project_id=project_id)
        client = bigquery.Client(
            project=project_id,
            credentials=credentials,
        )

    query_context = {
        "project_id": project_id,
        "dataset_id": dataset_id,
    }
    audit_queries = {
        "source_coverage": SOURCE_COVERAGE_QUERY.format(**query_context),
        "monthly_coverage": MONTHLY_COVERAGE_QUERY.format(**query_context),
        "run_history": RUN_HISTORY_QUERY.format(**query_context),
    }

    output_folder = Path(output_dir)
    results = {}

    for audit_name, query in audit_queries.items():
        print(f"Running {audit_name} audit...")
        rows = query_rows(client, query, start_date, end_date)
        output_file = write_rows_csv(
            rows,
            output_folder / f"{audit_name}.csv",
        )
        results[audit_name] = {
            "output_file": output_file,
            "row_count": len(rows),
        }
        print(f"Wrote {len(rows)} rows to {output_file}")

    return results


def main():
    """Read command-line arguments and run the warehouse audit."""
    parser = argparse.ArgumentParser(
        description=(
            "Audit BigQuery coverage, gaps, and ETL runs after a backfill."
        )
    )
    parser.add_argument("--start-date", required=True, type=parse_date)
    parser.add_argument("--end-date", required=True, type=parse_date)
    parser.add_argument("--bigquery-project-id", required=True)
    parser.add_argument("--dataset-id", default="difficult_run")
    parser.add_argument(
        "--output-dir",
        default="data/audit/post_backfill",
    )
    arguments = parser.parse_args()

    try:
        results = run_warehouse_audit(
            start_date=arguments.start_date,
            end_date=arguments.end_date,
            project_id=arguments.bigquery_project_id,
            dataset_id=arguments.dataset_id,
            output_dir=arguments.output_dir,
        )
    except ValueError as error:
        parser.error(str(error))

    total_rows = sum(result["row_count"] for result in results.values())
    print(f"Audit complete: {total_rows} summary rows written.")


if __name__ == "__main__":
    main()
