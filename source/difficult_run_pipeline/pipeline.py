"""Run the USGS extraction, transformation, and validation pipeline."""

import argparse
from datetime import date

from difficult_run_pipeline.config import USGS_SOURCES
from difficult_run_pipeline.extract import extract_usgs_data
from difficult_run_pipeline.transform import transform_raw_folder


def parse_date(value):
    """Convert a YYYY-MM-DD command-line value into a date."""
    try:
        return date.fromisoformat(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError(
            f"Invalid date '{value}'. Use YYYY-MM-DD."
        ) from error


def run_pipeline(start_date, end_date):
    """Extract configured USGS data, transform it, and validate the result."""

    print(
        f"Retrieving {len(USGS_SOURCES)} USGS sources "
        f"from {start_date} through {end_date}."
    )

    downloaded_files = []

    for source in USGS_SOURCES:
        output_paths, record_count = extract_usgs_data(
            monitoring_location_id=source["location_id"],
            parameter_code=source["parameter_code"],
            start_date=start_date,
            end_date=end_date,
            output_name=f"{source['name']}_{start_date}_to_{end_date}",
        )
        downloaded_files.extend(output_paths)

        print(
            f"Saved {record_count} records for {source['name']} "
            f"across {len(output_paths)} page(s)"
        )

    # transform_raw_folder also validates the resulting CSV.
    output_file, row_count = transform_raw_folder(json_files=downloaded_files)

    print(f"Pipeline completed successfully.")
    print(f"Saved {row_count} measurements to {output_file}")

    return output_file, row_count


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

    arguments = parser.parse_args()

    if arguments.end_date < arguments.start_date:
        parser.error("--end-date must be on or after --start-date")

    run_pipeline(
        start_date=arguments.start_date.isoformat(),
        end_date=arguments.end_date.isoformat(),
    )


if __name__ == "__main__":
    main()
