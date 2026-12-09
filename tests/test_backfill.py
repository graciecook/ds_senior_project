import unittest
from datetime import date
from pathlib import Path
from unittest.mock import call, patch

from difficult_run_pipeline.backfill import (
    monthly_windows,
    run_monthly_backfill,
)


class MonthlyWindowsTests(unittest.TestCase):
    def test_builds_full_and_partial_month_windows(self):
        windows = monthly_windows(
            date(2023, 2, 1),
            date(2023, 4, 15),
        )

        self.assertEqual(
            windows,
            [
                (date(2023, 2, 1), date(2023, 3, 1)),
                (date(2023, 3, 1), date(2023, 4, 1)),
                (date(2023, 4, 1), date(2023, 4, 15)),
            ],
        )

    def test_handles_december_and_leap_year(self):
        windows = monthly_windows(
            date(2023, 12, 1),
            date(2024, 3, 1),
        )

        self.assertEqual(
            windows,
            [
                (date(2023, 12, 1), date(2024, 1, 1)),
                (date(2024, 1, 1), date(2024, 2, 1)),
                (date(2024, 2, 1), date(2024, 3, 1)),
            ],
        )

    def test_rejects_empty_or_reversed_range(self):
        with self.assertRaisesRegex(ValueError, "must be after"):
            monthly_windows(date(2023, 2, 1), date(2023, 2, 1))


class RunMonthlyBackfillTests(unittest.TestCase):
    @patch("difficult_run_pipeline.backfill.run_pipeline")
    def test_runs_each_window_in_order(self, mock_run_pipeline):
        mock_run_pipeline.side_effect = [
            (Path("february.csv"), 100),
            (Path("march.csv"), 110),
        ]

        result = run_monthly_backfill(
            start_date=date(2023, 2, 1),
            end_date=date(2023, 4, 1),
            bigquery_project_id="test-project",
        )

        self.assertEqual(
            mock_run_pipeline.call_args_list,
            [
                call(
                    start_date="2023-02-01",
                    end_date="2023-03-01",
                    bigquery_project_id="test-project",
                    parameter_codes=None,
                ),
                call(
                    start_date="2023-03-01",
                    end_date="2023-04-01",
                    bigquery_project_id="test-project",
                    parameter_codes=None,
                ),
            ],
        )
        self.assertEqual(len(result), 2)
        self.assertEqual(result[0]["row_count"], 100)

    @patch("difficult_run_pipeline.backfill.run_pipeline")
    def test_dry_run_does_not_execute_pipeline(self, mock_run_pipeline):
        result = run_monthly_backfill(
            start_date=date(2023, 2, 1),
            end_date=date(2023, 4, 1),
            bigquery_project_id="test-project",
            dry_run=True,
        )

        mock_run_pipeline.assert_not_called()
        self.assertEqual(result, [])

    @patch("difficult_run_pipeline.backfill.run_pipeline")
    def test_stops_when_a_window_fails(self, mock_run_pipeline):
        mock_run_pipeline.side_effect = RuntimeError("load failed")

        with self.assertRaisesRegex(RuntimeError, "load failed"):
            run_monthly_backfill(
                start_date=date(2023, 2, 1),
                end_date=date(2023, 4, 1),
                bigquery_project_id="test-project",
            )

        self.assertEqual(mock_run_pipeline.call_count, 1)

    @patch("difficult_run_pipeline.backfill.run_pipeline")
    def test_passes_parameter_filter_to_each_window(self, mock_run_pipeline):
        mock_run_pipeline.return_value = (Path("nitrate.csv"), 50)

        run_monthly_backfill(
            start_date=date(2023, 2, 1),
            end_date=date(2023, 4, 1),
            bigquery_project_id="test-project",
            parameter_codes=["99133"],
        )

        self.assertEqual(mock_run_pipeline.call_count, 2)
        for window_call in mock_run_pipeline.call_args_list:
            self.assertEqual(
                window_call.kwargs["parameter_codes"],
                ["99133"],
            )

    @patch("difficult_run_pipeline.backfill.run_pipeline")
    def test_unknown_parameter_fails_before_any_window(
        self, mock_run_pipeline
    ):
        with self.assertRaisesRegex(ValueError, "not configured"):
            run_monthly_backfill(
                start_date=date(2023, 2, 1),
                end_date=date(2023, 4, 1),
                bigquery_project_id="test-project",
                parameter_codes=["00000"],
            )

        mock_run_pipeline.assert_not_called()


if __name__ == "__main__":
    unittest.main()
