import unittest
from collections import Counter

from difficult_run_pipeline.config import USGS_SOURCES


class UsgsSourcesTests(unittest.TestCase):
    def test_source_count(self):
        # 3 stream stations x 6 shared parameters, nitrate at 2 stations,
        # and rainfall at 2 gauges.
        self.assertEqual(len(USGS_SOURCES), 22)

    def test_nitrate_only_where_a_sensor_exists(self):
        nitrate_stations = sorted(
            source["location_id"]
            for source in USGS_SOURCES
            if source["parameter_code"] == "99133"
        )

        self.assertEqual(
            nitrate_stations,
            ["USGS-01645762", "USGS-01646000"],
        )

    def test_shared_parameters_cover_every_stream_station(self):
        per_parameter = Counter(
            source["parameter_code"]
            for source in USGS_SOURCES
            if source["parameter_code"] not in {"99133", "00045"}
        )

        self.assertEqual(len(per_parameter), 6)
        self.assertTrue(all(count == 3 for count in per_parameter.values()))

    def test_source_names_are_unique(self):
        names = [source["name"] for source in USGS_SOURCES]

        self.assertEqual(len(names), len(set(names)))
        self.assertIn("nitrate_plus_nitrite_01646000", names)


if __name__ == "__main__":
    unittest.main()
