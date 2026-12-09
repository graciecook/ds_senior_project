FROM apache/airflow:3.4.0-python3.14

COPY --chown=airflow:root pyproject.toml /tmp/difficult-run/
COPY --chown=airflow:root source /tmp/difficult-run/source

RUN pip install --no-cache-dir /tmp/difficult-run
