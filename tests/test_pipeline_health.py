import json
import tempfile
import unittest
from datetime import date, datetime, timezone
from pathlib import Path

from difficult_run_pipeline.pipeline_health import (
    export_pipeline_health,
    merge_sources,
    scrub_error,
)


NOW = datetime(2026, 12, 7, 18, 0, tzinfo=timezone.utc)

SOURCES = [
    {"name": "streamflow_01646000", "location_id": "USGS-01646000", "parameter_code": "00060"},
    {"name": "nitrate_plus_nitrite_01646000", "location_id": "USGS-01646000", "parameter_code": "99133"},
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
    """Answers each query by the tag on its first line."""

    def __init__(self, answers):
        self.answers = answers
        self.queries = []

    def query(self, query, job_config=None):
        self.queries.append(query)
        tag = query.strip().splitlines()[0].removeprefix("-- ").strip()
        return FakeQueryJob(self.answers.get(tag, []))


class ScrubTests(unittest.TestCase):
    def test_redacts_keys_and_shortens(self):
        message = "403 Client Error for url https://x.test/items?api_key=abc123&limit=5 " + "x" * 400

        cleaned = scrub_error(message)

        self.assertIn("api_key=REDACTED", cleaned)
        self.assertNotIn("abc123", cleaned)
        self.assertLessEqual(len(cleaned), 240)

    def test_empty_message_stays_empty(self):
        self.assertIsNone(scrub_error(None))
        self.assertIsNone(scrub_error(""))


class MergeTests(unittest.TestCase):
    def test_every_configured_feed_is_listed_even_without_data(self):
        merged = merge_sources(
            [{"station_key": "USGS:USGS-01646000", "parameter_key": "USGS:00060", "readings": 10, "reloaded": 2}],
            [{"station_key": "USGS:USGS-01646000", "parameter_key": "USGS:00060", "approved": 8}],
            sources=SOURCES,
        )

        self.assertEqual([m["source_name"] for m in merged], ["streamflow_01646000", "nitrate_plus_nitrite_01646000"])
        self.assertEqual(merged[0]["readings"], 10)
        self.assertEqual(merged[0]["approved"], 8)
        self.assertNotIn("readings", merged[1])


class ExportTests(unittest.TestCase):
    def test_writes_runs_sources_and_coverage(self):
        client = FakeClient({
            "runs": [{
                "run_id": "r1",
                "requested_start_date": date(2026, 12, 1),
                "started_at_utc": datetime(2026, 12, 4, 12, 0, tzinfo=timezone.utc),
                "status": "FAILED",
                "error_message": "boom token=secret",
            }],
            "versions": [{"station_key": "USGS:USGS-01646000", "parameter_key": "USGS:00060", "readings": 5}],
            "quality": [],
            "qualifiers": [{"qualifier": "EQUIP", "readings": 3}],
            "coverage": [{"station_key": "USGS:USGS-01646000", "parameter_key": "USGS:00060", "day": date(2026, 12, 6), "slots": 96}],
        })

        with tempfile.TemporaryDirectory() as folder:
            result = export_pipeline_health("test-project", folder, client=client, now=NOW)
            health = json.loads(Path(folder, "pipeline_health.json").read_text())

        self.assertEqual(result["runs"], 1)
        self.assertEqual(health["runs"][0]["requested_start_date"], "2026-12-01")
        self.assertEqual(health["runs"][0]["error_message"], "boom token=REDACTED")
        self.assertEqual(health["coverage"][0]["day"], "2026-12-06")
        self.assertEqual(health["qualifiers"][0]["qualifier"], "EQUIP")
        self.assertEqual(len(health["sources"]), 22)
        self.assertEqual(len(client.queries), 5)
        self.assertTrue(all("test-project.difficult_run" in q for q in client.queries))


if __name__ == "__main__":
    unittest.main()
