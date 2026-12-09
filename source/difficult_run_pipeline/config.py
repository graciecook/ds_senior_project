"""Monitoring stations and parameters used by the Difficult Run pipeline."""


WATER_STATIONS = [
    {
        "location_id": "USGS-01645704",
        "station_id": "01645704",
        "station_name": "Difficult Run above Fox Lake near Fairfax, Virginia",
    },
    {
        "location_id": "USGS-01645762",
        "station_id": "01645762",
        "station_name": (
            "South Fork Little Difficult Run above mouth near Vienna, Virginia"
        ),
    },
    {
        "location_id": "USGS-01646000",
        "station_id": "01646000",
        "station_name": "Difficult Run near Great Falls, Virginia",
    },
]


WATER_PARAMETERS = [
    {
        "name": "streamflow",
        "parameter_code": "00060",
    },
    {
        "name": "temperature",
        "parameter_code": "00010",
    },
    {
        "name": "specific_conductance",
        "parameter_code": "00095",
    },
    {
        "name": "dissolved_oxygen",
        "parameter_code": "00300",
    },
    {
        "name": "ph",
        "parameter_code": "00400",
    },
    {
        "name": "turbidity",
        "parameter_code": "63680",
    },
    {
        # Nitrate plus nitrite, in situ, mg/L as N. Fox Lake (01645704)
        # has no nitrate sensor, so only the stations listed here are used.
        "name": "nitrate_plus_nitrite",
        "parameter_code": "99133",
        "station_ids": ["01645762", "01646000"],
    },
]


RAINFALL_STATIONS = [
    {
        "location_id": "USGS-385536077204401",
        "station_id": "385536077204401",
        "station_name": "Glade Recreation Area at Reston, Virginia",
    },
    {
        "location_id": "USGS-385655077112201",
        "station_id": "385655077112201",
        "station_name": "Churchill Road Park at McLean, Virginia",
    },
]


RAINFALL_PARAMETER = {
    "name": "rainfall",
    "parameter_code": "00045",
}


def build_usgs_sources():
    """Build the station-and-parameter requests used by the pipeline."""
    sources = []

    for station in WATER_STATIONS:
        for parameter in WATER_PARAMETERS:
            # A parameter without "station_ids" is measured at every station.
            station_ids = parameter.get("station_ids")
            if station_ids is not None and station["station_id"] not in station_ids:
                continue

            sources.append(
                {
                    "name": (
                        f"{parameter['name']}_{station['station_id']}"
                    ),
                    "location_id": station["location_id"],
                    "parameter_code": parameter["parameter_code"],
                    "station_name": station["station_name"],
                    "parameter_name": parameter["name"],
                }
            )

    for station in RAINFALL_STATIONS:
        sources.append(
            {
                "name": (
                    f"{RAINFALL_PARAMETER['name']}_"
                    f"{station['station_id']}"
                ),
                "location_id": station["location_id"],
                "parameter_code": RAINFALL_PARAMETER["parameter_code"],
                "station_name": station["station_name"],
                "parameter_name": RAINFALL_PARAMETER["name"],
            }
        )

    return sources


USGS_SOURCES = build_usgs_sources()