"""Load validated Difficult Run observations into BigQuery."""

import csv
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path

import google.auth
from google.cloud import bigquery

OBSERVATION_VERSION_SCHEMA = [
    bigquery.SchemaField("source_system", "STRING"),
    bigquery.SchemaField("source_time_series_id", "STRING"),
    bigquery.SchemaField("observed_at_utc", "TIMESTAMP"),
    bigquery.SchemaField("station_key", "STRING"),
    bigquery.SchemaField("parameter_key", "STRING"),
    bigquery.SchemaField("statistic_id", "STRING"),
    bigquery.SchemaField("value_numeric", "NUMERIC"),
    bigquery.SchemaField("unit_of_measure", "STRING"),
    bigquery.SchemaField("approval_status", "STRING"),
    bigquery.SchemaField("qualifier", "STRING"),
    bigquery.SchemaField(
        "source_last_modified_at_utc",
        "TIMESTAMP",
    ),
    bigquery.SchemaField("source_file", "STRING"),
    bigquery.SchemaField("load_batch_id", "STRING"),
    bigquery.SchemaField("loaded_at_utc", "TIMESTAMP"),
]


def build_observation_version_row(row, load_batch_id, loaded_at_utc):
    """Convert one processed CSV row to the warehouse version schema."""
    return {
        "source_system": "USGS",
        "source_time_series_id": row["time_series_id"],
        "observed_at_utc": row["time"],
        "station_key": f"USGS:{row['monitoring_location_id']}",
        "parameter_key": f"USGS:{row['parameter_code']}",
        "statistic_id": row["statistic_id"],
        "value_numeric": (
            str(Decimal(row["value"])) if row["value"] else None
        ),
        "unit_of_measure": row["unit_of_measure"],
        "approval_status": row["approval_status"],
        "qualifier": row["qualifier"] or None,
        "source_last_modified_at_utc": row["last_modified"] or None,
        "source_file": row["source_file"],
        "load_batch_id": load_batch_id,
        "loaded_at_utc": loaded_at_utc,
    }


def read_observation_version_rows(
    csv_path,
    load_batch_id,
    loaded_at_utc=None,
):
    """Read a processed CSV and prepare rows for BigQuery."""
    if loaded_at_utc is None:
        loaded_at_utc = datetime.now(timezone.utc).isoformat()

    with Path(csv_path).open(newline="") as file:
        processed_rows = csv.DictReader(file)

        return [
            build_observation_version_row(
                row,
                load_batch_id=load_batch_id,
                loaded_at_utc=loaded_at_utc,
            )
            for row in processed_rows
        ]


def load_observation_versions(
    csv_path,
    project_id,
    dataset_id="difficult_run",
    table_name="observation_versions",
    load_batch_id=None,
    client=None,
):
    """Append one validated CSV batch to BigQuery."""
    loaded_at_utc = datetime.now(timezone.utc).isoformat()

    if load_batch_id is None:
        timestamp = datetime.now(timezone.utc).strftime(
            "%Y%m%dT%H%M%SZ"
        )
        load_batch_id = f"{Path(csv_path).stem}_{timestamp}"

    rows = read_observation_version_rows(
        csv_path,
        load_batch_id=load_batch_id,
        loaded_at_utc=loaded_at_utc,
    )

    if not rows:
        raise ValueError("The processed CSV contains no observations")

    if client is None:
        credentials, _ = google.auth.default(
            quota_project_id=project_id,
        )
        client = bigquery.Client(
            project=project_id,
            credentials=credentials,
        )

    table_id = f"{project_id}.{dataset_id}.{table_name}"

    job_config = bigquery.LoadJobConfig(
        schema=OBSERVATION_VERSION_SCHEMA,
        write_disposition=bigquery.WriteDisposition.WRITE_APPEND,
    )

    load_job = client.load_table_from_json(
        rows,
        table_id,
        job_config=job_config,
    )
    load_job.result()

    return {
        "table_id": table_id,
        "load_batch_id": load_batch_id,
        "input_rows": len(rows),
        "output_rows": load_job.output_rows,
    }
