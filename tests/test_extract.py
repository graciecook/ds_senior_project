import json
from pathlib import Path
from unittest.mock import Mock, call, patch

from difficult_run_pipeline.extract import USGS_URL, extract_usgs_data


def test_extract_follows_next_link_and_saves_both_pages(
    tmp_path, monkeypatch
):
    # Put test files in a temporary directory, not your real data folder.
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("USGS_API_KEY", "test-key")

    next_url = "https://api.waterdata.usgs.gov/example-next-page"

    first_page = {
        "type": "FeatureCollection",
        "features": [{"id": "observation-1"}],
        "links": [{"rel": "next", "href": next_url}],
    }
    second_page = {
        "type": "FeatureCollection",
        "features": [{"id": "observation-2"}],
        "links": [],
    }

    first_response = Mock()
    first_response.json.return_value = first_page

    second_response = Mock()
    second_response.json.return_value = second_page

    with patch(
        "difficult_run_pipeline.extract.requests.get",
        side_effect=[first_response, second_response],
    ) as mock_get:
        paths, record_count = extract_usgs_data(
            monitoring_location_id="USGS-01645704",
            parameter_code="00060",
            start_date="2026-09-01",
            end_date="2026-09-02",
            output_name="streamflow_test",
        )

    assert record_count == 2
    assert paths == [
        Path("data/raw/usgs/streamflow_test_page_001.json"),
        Path("data/raw/usgs/streamflow_test_page_002.json"),
    ]

    assert json.loads(paths[0].read_text()) == first_page
    assert json.loads(paths[1].read_text()) == second_page

    assert mock_get.call_args_list == [
        call(
            USGS_URL,
            params={
                "monitoring_location_id": "USGS-01645704",
                "parameter_code": "00060",
                "datetime": "2026-09-01/2026-09-02",
                "limit": 1000,
                "f": "json",
            },
            headers={"X-Api-Key": "test-key"},
            timeout=30,
        ),
        call(
            next_url,
            params=None,
            headers={"X-Api-Key": "test-key"},
            timeout=30,
        ),
    ]