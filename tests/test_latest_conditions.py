import json
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from difficult_run_pipeline.latest_conditions import (
    export_latest_conditions,
    summarize_freshness,
)


NOW = datetime(2026, 12, 3, 18, 0, tzinfo=timezone.utc)

SOURCES = [
    {
        "name": "streamflow_01646000",
        "location_id": "USGS-01646000",
        "parameter_code": "00060",
    },
    {
        "name": "turbidity_01646000",
        "location_id": "USGS-01646000",
        "parameter_code": "63680",
    },
    {
        "name": "nitrate_plus_nitrite_01646000",
        "location_id": "USGS-01646000",
        "parameter_code": "99133",
    },
]


class FakeRow:
    def __init__(self, values):
        self.values = values

    def items(self):
        return self.values.items()


class FakeQueryJob:
    def __init__(self, rows):
        self.rows = rows

    def result(self):
        return [FakeRow(row) for row in self.rows]


class FakeClient:
    """Answers the series, freshness and warehouse queries by their text."""

    def __init__(self, series_rows, freshness_rows, warehouse_rows=()):
        self.series_rows = series_rows
        self.freshness_rows = freshness_rows
        self.warehouse_rows = list(warehouse_rows)
        self.queries = []

    def query(self, query, job_config=None):
        self.queries.append((query, job_config))
        if "etl_run" in query:
            return FakeQueryJob(self.warehouse_rows)
        if "last_observation_utc" in query:
            return FakeQueryJob(self.freshness_rows)
        return FakeQueryJob(self.series_rows)


class FreshnessTests(unittest.TestCase):
    def test_flags_current_stale_and_missing_sources(self):
        rows = [
            {
                "station_key": "USGS:USGS-01646000",
                "parameter_key": "USGS:00060",
                "last_observation_utc": datetime(2026, 12, 3, 17, 45, tzinfo=timezone.utc),
                "observation_count": 960,
                "provisional_count": 960,
            },
            {
                "station_key": "USGS:USGS-01646000",
                "parameter_key": "USGS:63680",
                "last_observation_utc": datetime(2026, 12, 2, 6, 0, tzinfo=timezone.utc),
                "observation_count": 800,
                "provisional_count": 400,
            },
        ]

        report = summarize_freshness(rows, NOW, sources=SOURCES)
        status = {row["source_name"]: row["status"] for row in report}

        self.assertEqual(status["streamflow_01646000"], "current")
        self.assertEqual(status["turbidity_01646000"], "stale")
        self.assertEqual(status["nitrate_plus_nitrite_01646000"], "missing")
        self.assertEqual(report[0]["hours_since_last"], 0.25)
        self.assertEqual(report[1]["provisional_share"], 0.5)


class ExportTests(unittest.TestCase):
    def test_writes_series_and_metadata(self):
        client = FakeClient(
            series_rows=[
                {
                    "station_key": "USGS:USGS-01646000",
                    "parameter_key": "USGS:00060",
                    "t": datetime(2026, 12, 3, 17, 45, tzinfo=timezone.utc),
                    "value": 23.456789,
                }
            ],
            freshness_rows=[],
            warehouse_rows=[
                {
                    "readings": 3900000,
                    "first_observation_utc": datetime(2023, 2, 1, tzinfo=timezone.utc),
                    "pipeline_runs": 60,
                    "successful_runs": 58,
                    "last_successful_run_utc": datetime(2026, 12, 3, 12, 1, tzinfo=timezone.utc),
                }
            ],
        )

        with tempfile.TemporaryDirectory() as folder:
            result = export_latest_conditions(
                project_id="test-project",
                output_dir=folder,
                days=10,
                client=client,
                now=NOW,
            )
            series = Path(folder, "latest_series.csv").read_text().splitlines()
            meta = json.loads(Path(folder, "latest_meta.json").read_text())

        self.assertEqual(series[0], "station_key,parameter_key,t,value")
        self.assertEqual(series[1], "USGS:USGS-01646000,USGS:00060,2026-12-03T17:45:00Z,23.46")
        self.assertEqual(result["series_rows"], 1)
        self.assertEqual(meta["window_start_utc"], "2026-11-23T18:00:00+00:00")
        # With no freshness rows, every configured source is reported missing.
        self.assertTrue(all(s["status"] == "missing" for s in meta["sources"]))
        self.assertEqual(len(meta["sources"]), 22)
        self.assertTrue(all("fact_observation_current" in q for q, _ in client.queries))
        self.assertEqual(meta["warehouse"]["readings"], 3900000)
        self.assertEqual(meta["warehouse"]["first_observation_utc"], "2023-02-01T00:00:00+00:00")
        self.assertEqual(meta["warehouse"]["successful_runs"], 58)


if __name__ == "__main__":
    unittest.main()
