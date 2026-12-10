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
has four tasks:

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
   conditions and Data health pages. A running dashboard preview shows the new data on reload.
4. `publish_dashboard` runs only after the export succeeds. It commits the
   three live files to `main` on GitHub as one commit (skipping any file
   GitHub already has, and committing nothing if none changed). That commit
   starts the **Publish dashboard** GitHub Actions workflow, which rebuilds
   the site and deploys it to GitHub Pages at
   https://graciecook.github.io/ds_senior_project/ within a few minutes.

The load task can retry three times with exponential delays. Only one Dag run
may be active at a time, and `catchup=False` prevents Airflow from recreating
the already completed historical backfill.

## Publishing the public dashboard

`publish_dashboard` uses GitHub's API with its own token, because the
container has no access to the host's GitHub login. Create the token once:

1. On GitHub, open **Settings → Developer settings → Personal access tokens →
   Fine-grained tokens → Generate new token**.
2. Name it (for example, "Difficult Run daily publish") and choose an
   expiration date after the last day the dashboard must stay current.
3. Under **Repository access**, choose **Only select repositories** and pick
   `ds_senior_project`.
4. Under **Permissions → Repository permissions**, set **Contents** to
   **Read and write**. Leave everything else at No access.
5. Generate the token and add it to the ignored `.env` file in the
   repository root:

   ```
   DIFFICULT_RUN_GITHUB_TOKEN=<the token>
   ```

6. Recreate the container so it reads the new value:

   ```bash
   docker compose -f docker-compose.airflow.yml up --build -d
   ```

Without a token, everything else still runs and only `publish_dashboard`
fails. When the token expires the task fails with a message saying so;
create a new one and repeat steps 5 and 6.

The publish task commits to GitHub, not to this working copy, so the local
`main` falls behind by one data commit each day. Airflow also rewrites the
same live files locally, so Git shows them as modified. Pull with
`git pull --autostash`, or discard the local copies first with
`git restore observable_dashboard/src/data/live`; the pulled versions are
the same data.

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
