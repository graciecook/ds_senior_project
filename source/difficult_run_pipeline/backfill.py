"""Run the Difficult Run pipeline over a historical range by month."""

import argparse
from datetime import date

from difficult_run_pipeline.pipeline import (
    parse_date,
    run_pipeline,
    select_sources,
)


def first_day_of_next_month(value):
    """Return the first calendar day of the month after ``value``."""
    if value.month == 12:
        return date(value.year + 1, 1, 1)

    return date(value.year, value.month + 1, 1)


def monthly_windows(start_date, end_date):
    """Return adjacent monthly windows covering start through end."""
    if end_date <= start_date:
        raise ValueError("end_date must be after start_date")

    windows = []
    window_start = start_date

    while window_start < end_date:
        window_end = min(
            first_day_of_next_month(window_start),
            end_date,
        )
        windows.append((window_start, window_end))
        window_start = window_end

    return windows


def run_monthly_backfill(
    start_date,
    end_date,
    bigquery_project_id,
    dry_run=False,
    parameter_codes=None,
):
    """Run each monthly window in order, stopping on the first failure.

    ``parameter_codes`` limits the backfill to those parameters, e.g. to
    add a newly configured parameter without reloading the others.
    """
    windows = monthly_windows(start_date, end_date)
    select_sources(parameter_codes)  # fail fast on an unknown code
    scope = (
        f" for parameter(s) {', '.join(parameter_codes)}"
        if parameter_codes
        else ""
    )

    print(
        f"Backfill plan: {len(windows)} monthly window(s) "
        f"from {start_date} through {end_date}{scope}."
    )

    completed_windows = []

    for window_number, (window_start, window_end) in enumerate(
        windows,
        start=1,
    ):
        print(
            f"[{window_number}/{len(windows)}] "
            f"{window_start} to {window_end}"
        )

        if dry_run:
            continue

        output_file, row_count = run_pipeline(
            start_date=window_start.isoformat(),
            end_date=window_end.isoformat(),
            bigquery_project_id=bigquery_project_id,
            parameter_codes=parameter_codes,
        )
        completed_windows.append(
            {
                "start_date": window_start.isoformat(),
                "end_date": window_end.isoformat(),
                "output_file": str(output_file),
                "row_count": row_count,
            }
        )

    if dry_run:
        print("Dry run complete; no data was extracted or loaded.")
    else:
        print(
            f"Backfill complete: {len(completed_windows)} "
            "monthly window(s) loaded."
        )

    return completed_windows


def main():
    """Read command-line arguments and run a monthly backfill."""
    parser = argparse.ArgumentParser(
        description=(
            "Run the Difficult Run pipeline over a historical range "
            "one month at a time."
        )
    )
    parser.add_argument(
        "--start-date",
        required=True,
        type=parse_date,
        help="Beginning of the backfill range in YYYY-MM-DD format.",
    )
    parser.add_argument(
        "--end-date",
        required=True,
        type=parse_date,
        help="End boundary of the backfill range in YYYY-MM-DD format.",
    )
    parser.add_argument(
        "--bigquery-project-id",
        required=True,
        help="BigQuery project that receives each validated month.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Print the monthly windows without extracting or loading data.",
    )
    parser.add_argument(
        "--parameter-code",
        action="append",
        dest="parameter_codes",
        help=(
            "Only backfill sources with this USGS parameter code "
            "(repeatable). Omit to backfill every configured source."
        ),
    )

    arguments = parser.parse_args()

    try:
        run_monthly_backfill(
            start_date=arguments.start_date,
            end_date=arguments.end_date,
            bigquery_project_id=arguments.bigquery_project_id,
            dry_run=arguments.dry_run,
            parameter_codes=arguments.parameter_codes,
        )
    except ValueError as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
