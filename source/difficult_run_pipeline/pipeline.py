"""Run the USGS extraction, transformation, and validation pipeline."""

import argparse
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from uuid import uuid4

from difficult_run_pipeline.config import USGS_SOURCES
from difficult_run_pipeline.extract import extract_usgs_data
from difficult_run_pipeline.load import load_observation_versions
from difficult_run_pipeline.tracking import (
    build_run_record,
    load_run_record,
)
from difficult_run_pipeline.transform import transform_raw_folder


def parse_date(value):
    """Convert a YYYY-MM-DD command-line value into a date."""
    try:
        return date.fromisoformat(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError(
            f"Invalid date '{value}'. Use YYYY-MM-DD."
        ) from error


def recent_window(run_time, lookback_days=3):
    """Date range for a scheduled run: the previous days plus today so far.

    ``end_date`` is the day after ``run_time`` because the USGS request
    treats it as an exclusive midnight boundary; this way readings from
    earlier on the run's own day are loaded too. Returns ISO date strings.
    """
    run_day = run_time.date()
    start_date = run_day - timedelta(days=lookback_days)
    end_date = run_day + timedelta(days=1)
    return start_date.isoformat(), end_date.isoformat()


def select_sources(parameter_codes=None):
    """Return the configured sources, optionally limited to parameter codes.

    Used to backfill a newly added parameter without re-downloading and
    re-loading every existing series.
    """
    if not parameter_codes:
        return list(USGS_SOURCES)

    wanted = set(parameter_codes)
    unknown = wanted - {source["parameter_code"] for source in USGS_SOURCES}
    if unknown:
        raise ValueError(
            f"Parameter code(s) not configured: {sorted(unknown)}"
        )

    return [
        source
        for source in USGS_SOURCES
        if source["parameter_code"] in wanted
    ]


def run_pipeline(
    start_date,
    end_date,
    bigquery_project_id=None,
    parameter_codes=None,
):
    """Extract, transform, validate, and optionally load USGS data.

    ``parameter_codes`` limits the run to those parameters. A limited run
    writes its processed CSV under a separate name so it never overwrites
    the full processed file for the same window.
    """

    sources = select_sources(parameter_codes)
    subset_suffix = (
        "_" + "-".join(sorted(set(parameter_codes)))
        if parameter_codes
        else ""
    )

    run_id = str(uuid4())
    started_at_utc = datetime.now(timezone.utc).isoformat()
    load_batch_id = (
        f"usgs_{start_date}_to_{end_date}{subset_suffix}_{run_id}"
    )

    print(
        f"Run {run_id}: "
        f"Retrieving {len(sources)} USGS sources "
        f"from {start_date} through {end_date}."
    )

    downloaded_files = []
    extracted_row_count = 0
    transformed_row_count = 0
    loaded_row_count = 0
    output_file = None

    try:
        for source in sources:
            output_paths, record_count = extract_usgs_data(
                monitoring_location_id=source["location_id"],
                parameter_code=source["parameter_code"],
                start_date=start_date,
                end_date=end_date,
                output_name=(
                    f"{source['name']}_{start_date}_to_{end_date}"
                ),
            )
            downloaded_files.extend(output_paths)
            extracted_row_count += record_count

            print(
                f"Saved {record_count} records for {source['name']} "
                f"across {len(output_paths)} page(s)"
            )

        # transform_raw_folder also validates the resulting CSV.
        processed_output = Path("data/processed") / (
            f"usgs_measurements_{start_date}_to_{end_date}"
            f"{subset_suffix}.csv"
        )

        output_file, transformed_row_count = transform_raw_folder(
            output_path=processed_output,
            json_files=downloaded_files,
        )
        print("Pipeline completed successfully.")
        print(
            f"Saved {transformed_row_count} measurements to "
            f"{output_file}"
        )

        if bigquery_project_id:
            load_result = load_observation_versions(
                output_file,
                project_id=bigquery_project_id,
                load_batch_id=load_batch_id,
            )
            loaded_row_count = load_result["output_rows"] or 0

            print(
                f"Loaded {loaded_row_count} rows into "
                f"{load_result['table_id']}"
            )
    except Exception as error:
        if bigquery_project_id:
            failed_record = build_run_record(
                requested_start_date=start_date,
                requested_end_date=end_date,
                status="FAILED",
                source_count=len(sources),
                file_count=len(downloaded_files),
                extracted_row_count=extracted_row_count,
                transformed_row_count=transformed_row_count,
                loaded_row_count=loaded_row_count,
                started_at_utc=started_at_utc,
                output_file=output_file,
                load_batch_id=load_batch_id,
                error_message=f"{type(error).__name__}: {error}",
                run_id=run_id,
            )

            try:
                load_run_record(
                    failed_record,
                    project_id=bigquery_project_id,
                )
            except Exception as tracking_error:
                print(
                    "Warning: failed to write the run-tracking record: "
                    f"{tracking_error}"
                )

        raise

    if bigquery_project_id:
        successful_record = build_run_record(
            requested_start_date=start_date,
            requested_end_date=end_date,
            status="SUCCEEDED",
            source_count=len(sources),
            file_count=len(downloaded_files),
            extracted_row_count=extracted_row_count,
            transformed_row_count=transformed_row_count,
            loaded_row_count=loaded_row_count,
            started_at_utc=started_at_utc,
            output_file=output_file,
            load_batch_id=load_batch_id,
            run_id=run_id,
        )
        tracking_result = load_run_record(
            successful_record,
            project_id=bigquery_project_id,
        )
        print(
            f"Recorded run {run_id} in "
            f"{tracking_result['table_id']}"
        )

    return output_file, transformed_row_count


def main():
    """Read command-line arguments and start the pipeline."""
    parser = argparse.ArgumentParser(
        description=(
            "Retrieve, transform, and validate Difficult Run USGS data."
        )
    )

    parser.add_argument(
        "--start-date",
        required=True,
        type=parse_date,
        help="Beginning of the USGS date range in YYYY-MM-DD format.",
    )

    parser.add_argument(
        "--end-date",
        required=True,
        type=parse_date,
        help="End of the USGS date range in YYYY-MM-DD format.",
    )

    parser.add_argument(
        "--bigquery-project-id",
        help=(
            "Append validated observations to this BigQuery project. "
            "Omit this option to run without loading."
        ),
    )

    parser.add_argument(
        "--parameter-code",
        action="append",
        dest="parameter_codes",
        help=(
            "Only run sources with this USGS parameter code "
            "(repeatable). Omit to run every configured source."
        ),
    )

    arguments = parser.parse_args()

    if arguments.end_date < arguments.start_date:
        parser.error("--end-date must be on or after --start-date")

    try:
        select_sources(arguments.parameter_codes)
    except ValueError as error:
        parser.error(str(error))

    run_pipeline(
        start_date=arguments.start_date.isoformat(),
        end_date=arguments.end_date.isoformat(),
        bigquery_project_id=arguments.bigquery_project_id,
        parameter_codes=arguments.parameter_codes,
    )


if __name__ == "__main__":
    main()
