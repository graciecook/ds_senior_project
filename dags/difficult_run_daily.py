"""Daily Airflow workflow for the Difficult Run USGS pipeline."""

import os
from datetime import datetime, timedelta, timezone

from airflow.sdk import dag, get_current_context, task

from difficult_run_pipeline.latest_conditions import export_latest_conditions
from difficult_run_pipeline.monitoring import check_recent_window
from difficult_run_pipeline.pipeline_health import export_pipeline_health
from difficult_run_pipeline.publish import publish_dashboard_data
from difficult_run_pipeline.pipeline import recent_window, run_pipeline


BIGQUERY_PROJECT_ID = os.getenv("DIFFICULT_RUN_BIGQUERY_PROJECT_ID")
DASHBOARD_DATA_DIR = os.getenv("DIFFICULT_RUN_DASHBOARD_DATA_DIR")
GITHUB_REPO = os.getenv("DIFFICULT_RUN_GITHUB_REPO")
GITHUB_BRANCH = os.getenv("DIFFICULT_RUN_GITHUB_BRANCH", "main")
LOOKBACK_DAYS = 3


@dag(
    dag_id="difficult_run_daily",
    description=(
        "Load recent USGS observations, verify all configured sources, "
        "refresh the dashboard's current-conditions data, and publish it."
    ),
    schedule="0 12 * * *",
    start_date=datetime(2026, 11, 11, tzinfo=timezone.utc),
    catchup=False,
    max_active_runs=1,
    tags=["difficult-run", "usgs", "bigquery"],
)
def difficult_run_daily():
    """Define the daily load, quality check, dashboard export and publish."""

    @task(
        task_id="load_recent_observations",
        retries=3,
        retry_delay=timedelta(minutes=10),
        retry_exponential_backoff=True,
        max_retry_delay=timedelta(hours=1),
        execution_timeout=timedelta(hours=2),
    )
    def load_recent_observations():
        if not BIGQUERY_PROJECT_ID:
            raise ValueError(
                "DIFFICULT_RUN_BIGQUERY_PROJECT_ID is not configured"
            )

        # Scheduled runs use the end of their data interval. A manual run may
        # have no logical date in Airflow 3, so fall back to the current time.
        context = get_current_context()
        run_time = (
            context.get("data_interval_end")
            or context.get("logical_date")
            or datetime.now(timezone.utc)
        )
        start_date, end_date = recent_window(run_time, LOOKBACK_DAYS)

        output_file, row_count = run_pipeline(
            start_date=start_date,
            end_date=end_date,
            bigquery_project_id=BIGQUERY_PROJECT_ID,
        )

        return {
            "start_date": start_date,
            "end_date": end_date,
            "output_file": str(output_file),
            "row_count": row_count,
        }

    @task(
        task_id="verify_recent_window",
        retries=1,
        retry_delay=timedelta(minutes=5),
    )
    def verify_recent_window(load_result):
        result = check_recent_window(
            start_date=load_result["start_date"],
            end_date=load_result["end_date"],
            project_id=BIGQUERY_PROJECT_ID,
        )
        # Timestamps as text so the result passes cleanly between tasks.
        return {
            key: value.isoformat() if isinstance(value, datetime) else value
            for key, value in result.items()
        }

    @task(
        task_id="export_dashboard_data",
        retries=1,
        retry_delay=timedelta(minutes=5),
    )
    def export_dashboard_data(check_result):
        """Write the latest 10 days and pipeline health for the dashboard.

        Runs only after the freshness check passes, so the dashboard is never
        refreshed from an incomplete load.
        """
        if not DASHBOARD_DATA_DIR:
            raise ValueError(
                "DIFFICULT_RUN_DASHBOARD_DATA_DIR is not configured"
            )

        result = export_latest_conditions(
            project_id=BIGQUERY_PROJECT_ID,
            output_dir=DASHBOARD_DATA_DIR,
        )
        health = export_pipeline_health(
            project_id=BIGQUERY_PROJECT_ID,
            output_dir=DASHBOARD_DATA_DIR,
        )
        return {
            "runs_logged": health["runs"],
            "checked_through": check_result["last_observation_utc"],
            "series_rows": result["series_rows"],
            "stale_or_missing": result["stale_or_missing"],
        }

    @task(
        task_id="publish_dashboard",
        retries=3,
        retry_delay=timedelta(minutes=10),
    )
    def publish_dashboard():
        """Send the refreshed files to GitHub, which rebuilds the public site.

        Runs only after the export succeeds. Commits nothing when GitHub
        already has the same files. The token is read here, at run time, and
        is never returned or logged.
        """
        if not DASHBOARD_DATA_DIR:
            raise ValueError(
                "DIFFICULT_RUN_DASHBOARD_DATA_DIR is not configured"
            )

        return publish_dashboard_data(
            data_dir=DASHBOARD_DATA_DIR,
            repo=GITHUB_REPO,
            token=os.getenv("DIFFICULT_RUN_GITHUB_TOKEN"),
            branch=GITHUB_BRANCH,
        )

    exported = export_dashboard_data(
        verify_recent_window(load_recent_observations())
    )
    exported >> publish_dashboard()


difficult_run_daily()
