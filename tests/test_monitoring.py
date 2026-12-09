import unittest

from difficult_run_pipeline.monitoring import check_recent_window


class FakeRow:
    def __init__(self, values):
        self.values = values

    def items(self):
        return self.values.items()


class FakeQueryJob:
    def __init__(self, values):
        self.values = values

    def result(self):
        return [FakeRow(self.values)]


class FakeClient:
    def __init__(self, values):
        self.values = values
        self.query_text = None
        self.job_config = None

    def query(self, query, job_config):
        self.query_text = query
        self.job_config = job_config
        return FakeQueryJob(self.values)


class RecentWindowCheckTests(unittest.TestCase):
    def test_returns_summary_when_all_sources_are_present(self):
        client = FakeClient(
            {
                "observation_count": 8100,
                "source_count": 20,
                "first_observation_utc": "2026-11-08T00:00:00Z",
                "last_observation_utc": "2026-11-10T23:55:00Z",
            }
        )

        result = check_recent_window(
            start_date="2026-11-08",
            end_date="2026-11-11",
            project_id="test-project",
            expected_source_count=20,
            client=client,
        )

        self.assertEqual(result["observation_count"], 8100)
        self.assertEqual(result["source_count"], 20)
        self.assertIn("fact_observation_current", client.query_text)
        self.assertEqual(
            client.job_config.query_parameters[0].value.isoformat(),
            "2026-11-08",
        )

    def test_rejects_an_empty_window(self):
        client = FakeClient(
            {
                "observation_count": 0,
                "source_count": 0,
                "first_observation_utc": None,
                "last_observation_utc": None,
            }
        )

        with self.assertRaisesRegex(ValueError, "No current observations"):
            check_recent_window(
                start_date="2026-11-08",
                end_date="2026-11-11",
                project_id="test-project",
                client=client,
            )

    def test_rejects_missing_sources(self):
        client = FakeClient(
            {
                "observation_count": 7500,
                "source_count": 19,
                "first_observation_utc": "2026-11-08T00:00:00Z",
                "last_observation_utc": "2026-11-10T23:55:00Z",
            }
        )

        with self.assertRaisesRegex(ValueError, "19 of 20"):
            check_recent_window(
                start_date="2026-11-08",
                end_date="2026-11-11",
                project_id="test-project",
                expected_source_count=20,
                client=client,
            )

    def test_rejects_invalid_date_range(self):
        with self.assertRaisesRegex(ValueError, "must be after"):
            check_recent_window(
                start_date="2026-11-11",
                end_date="2026-11-11",
                project_id="test-project",
                client=object(),
            )


if __name__ == "__main__":
    unittest.main()
