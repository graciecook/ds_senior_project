import json
import os
from pathlib import Path

import requests
from dotenv import load_dotenv

# Load the API key from the local .env file into the environment.
load_dotenv()

# Modern USGS endpoint for continuous sensor measurements.
USGS_URL = (
    "https://api.waterdata.usgs.gov/ogcapi/v1/"
    "collections/continuous/items"
)


def extract_usgs_data(
    monitoring_location_id,
    parameter_code,
    start_date,
    end_date,
    output_name,
):
    """Retrieve every page of USGS observations and save each raw response."""

    api_key = os.getenv("USGS_API_KEY")
    if not api_key:
        raise ValueError("USGS_API_KEY was not found in .env")

    params = {
        "monitoring_location_id": monitoring_location_id,
        "parameter_code": parameter_code,
        "datetime": f"{start_date}/{end_date}",
        "limit": 1000,
        "f": "json",
    }

    # This header sends the API key on every request, including next pages.
    headers = {"X-Api-Key": api_key}

    output_folder = Path("data/raw/usgs")
    output_folder.mkdir(parents=True, exist_ok=True)

    page_url = USGS_URL
    page_number = 1
    output_paths = []
    total_records = 0

    while page_url:
        response = requests.get(
            page_url,
            params=params,
            headers=headers,
            timeout=30,
        )
        response.raise_for_status()
        data = response.json()

        output_path = (
            output_folder / f"{output_name}_page_{page_number:03}.json"
        )
        with output_path.open("w") as file:
            json.dump(data, file, indent=2)

        output_paths.append(output_path)
        total_records += len(data.get("features", []))

        # USGS supplies the complete URL for the following page.
        page_url = next(
            (
                link["href"]
                for link in data.get("links", [])
                if link.get("rel") == "next"
            ),
            None,
        )

        # The next URL already contains the query parameters.
        params = None
        page_number += 1

    return output_paths, total_records