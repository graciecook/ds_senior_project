"""Build metadata records for Difficult Run pipeline executions."""

from datetime import datetime, timezone
from uuid import uuid4

import google.auth
from google.cloud import bigquery


RUN_STATUSES = {"SUCCEEDED", "FAILED"}

ETL_RUN_SCHEMA = [
    bigquery.SchemaField("run_id", "STRING"),
    bigquery.SchemaField("source_system", "STRING"),
    bigquery.SchemaField("requested_start_date", "DATE"),
    bigquery.SchemaField("requested_end_date", "DATE"),
    bigquery.SchemaField("started_at_utc", "TIMESTAMP"),
    bigquery.SchemaField("finished_at_utc", "TIMESTAMP"),
    bigquery.SchemaField("status", "STRING"),
    bigquery.SchemaField("source_count", "INT64"),
    bigquery.SchemaField("file_count", "INT64"),
    bigquery.SchemaField("extracted_row_count", "INT64"),
    bigquery.SchemaField("transformed_row_count", "INT64"),
    bigquery.SchemaField("loaded_row_count", "INT64"),
    bigquery.SchemaField("output_file", "STRING"),
    bigquery.SchemaField("load_batch_id", "STRING"),
    bigquery.SchemaField("error_message", "STRING"),
]


def build_run_record(
    requested_start_date,
    requested_end_date,
    status,
    source_count,
    file_count,
    extracted_row_count,
    transformed_row_count,
    loaded_row_count,
    started_at_utc,
    finished_at_utc=None,
    output_file=None,
    load_batch_id=None,
    error_message=None,
    run_id=None,
):
    """Build one terminal record describing a pipeline attempt."""
    if status not in RUN_STATUSES:
        raise ValueError(
            f"Invalid run status {status!r}; expected SUCCEEDED or FAILED"
        )

    if finished_at_utc is None:
        finished_at_utc = datetime.now(timezone.utc).isoformat()

    if run_id is None:
        run_id = str(uuid4())

    return {
        "run_id": run_id,
        "source_system": "USGS",
        "requested_start_date": requested_start_date,
        "requested_end_date": requested_end_date,
        "started_at_utc": started_at_utc,
        "finished_at_utc": finished_at_utc,
        "status": status,
        "source_count": source_count,
        "file_count": file_count,
        "extracted_row_count": extracted_row_count,
        "transformed_row_count": transformed_row_count,
        "loaded_row_count": loaded_row_count,
        "output_file": str(output_file) if output_file else None,
        "load_batch_id": load_batch_id,
        "error_message": error_message,
    }


def load_run_record(
    run_record,
    project_id,
    dataset_id="difficult_run",
    table_name="etl_run",
    client=None,
):
    """Create the run table when needed and append one run record."""
    if client is None:
        credentials, _ = google.auth.default(
            quota_project_id=project_id,
        )
        client = bigquery.Client(
            project=project_id,
            credentials=credentials,
        )

    table_id = f"{project_id}.{dataset_id}.{table_name}"
    table = bigquery.Table(table_id, schema=ETL_RUN_SCHEMA)
    client.create_table(table, exists_ok=True)

    job_config = bigquery.LoadJobConfig(
        schema=ETL_RUN_SCHEMA,
        write_disposition=bigquery.WriteDisposition.WRITE_APPEND,
    )
    load_job = client.load_table_from_json(
        [run_record],
        table_id,
        job_config=job_config,
    )
    load_job.result()

    return {
        "table_id": table_id,
        "run_id": run_record["run_id"],
        "output_rows": load_job.output_rows,
    }
