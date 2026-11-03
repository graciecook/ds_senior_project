"""Retrieve a small sample of data from the configured USGS sources."""

from difficult_run_pipeline.config import USGS_SOURCES
from difficult_run_pipeline.extract import extract_usgs_data


START_DATE = "2026-09-01"
END_DATE = "2026-09-02"


def run_sample(start_date=START_DATE, end_date=END_DATE):
    """Retrieve sample data from every configured USGS source."""

    for source in USGS_SOURCES:
        output_paths, record_count = extract_usgs_data(
            monitoring_location_id=source["location_id"],
            parameter_code=source["parameter_code"],
            start_date=start_date,
            end_date=end_date,
            output_name=f"{source['name']}_{start_date}_to_{end_date}",
        )

        print(
            f"Saved {record_count} records for {source['name']} "
            f"across {len(output_paths)} page(s)"
        )


if __name__ == "__main__":
    run_sample()
