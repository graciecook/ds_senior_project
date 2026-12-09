# Airflow orchestration

## Purpose

Airflow schedules the Difficult Run pipeline once per day and provides task
history, logs, retries, and a post-load quality gate. The historical backfill
remains separate; the scheduled workflow only maintains recent data.

The local Docker environment is for development and demonstration. It runs
only while Docker Desktop and the host computer are running. Deploy the same
image and Dag to an always-on Airflow environment for continuous operation.

## Daily workflow

The `difficult_run_daily` Dag runs at 12:00 UTC (7 AM Eastern in winter) and
has three tasks:

1. `load_recent_observations` runs the existing package pipeline for the three
   previous days plus the run day so far (`recent_window` in `pipeline.py`).
   The overlap captures delayed or revised USGS observations. The append-only
   versions table and current view make repeated observations safe. A manual
   run without a logical date uses the current time.
2. `verify_recent_window` queries `fact_observation_current` and fails if the
   window is empty or contains fewer than the 22 configured
   station-parameter combinations (nitrate is configured only at South Fork
   and Great Falls, so a nitrate sensor outage there also fails this check).
3. `export_dashboard_data` runs only after the check passes. It writes the
   latest 10 days, each source's freshness and the pipeline's health (run
   log, corrections, approval status, 30-day completeness) to
   `observable_dashboard/src/data/live/`, which feeds the dashboard's Current
   conditions and Data health pages. A running dashboard preview shows the new data on reload; a
   built copy of the site needs a rebuild.

The load task can retry three times with exponential delays. Only one Dag run
may be active at a time, and `catchup=False` prevents Airflow from recreating
the already completed historical backfill.

## Local environment

The lightweight local environment uses Airflow 3.4 in one Docker container.
It mounts the repository's `dags`, `data`, and Airflow log directories, plus
`observable_dashboard/src/data/live` as the only writable dashboard folder. The
USGS key is supplied from the ignored `.env` file. The isolated Difficult Run
Google Cloud configuration is mounted read-only, so unrelated client
credentials are not available inside the container.

Build and start it from the repository root:

```bash
docker compose -f docker-compose.airflow.yml up --build
```

Open `http://localhost:8080`. Airflow standalone prints the generated admin
credentials during its first startup. The Dag starts paused so it can be
inspected and triggered manually before daily scheduling is enabled.

Unpause `difficult_run_daily` in the UI to start the daily schedule. Because
`catchup=False`, unpausing runs only the most recent interval. To refresh the
data on demand, for example just before a demonstration, use **Trigger** in the
UI or:

```bash
docker compose -f docker-compose.airflow.yml exec airflow airflow dags trigger difficult_run_daily
```

The scheduler runs only while Docker Desktop and this computer are running.
If it has been off for more than three days, fill the gap with the backfill
command before the next scheduled run.

The image installs the `difficult_run_pipeline` package when it is built,
so changes to `source/` take effect only after a rebuild (`docker compose -f
docker-compose.airflow.yml up --build -d`). Changes to `dags/` are picked up
without one.

Stop the environment without deleting its metadata:

```bash
docker compose -f docker-compose.airflow.yml down
```

Do not use `down --volumes` unless the local Airflow metadata and login may be
discarded.
