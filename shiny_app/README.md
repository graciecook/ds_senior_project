# Difficult Run Shiny app

Interactive companion to the warehouse in BigQuery.

| Tab | Question | Status |
|---|---|---|
| Watershed map | Where are the stream and rain gauges, and how are the streams connected? | Built |
| 1 · Water quality | How clean is the water? Daily trends, seasonal patterns, a scorecard against Virginia standards, and data coverage. | Built |
| 2 · Storm identification | Can storm events be identified from rain and streamflow? Tunable storm definition, plus a cross-check from flow alone and a plain-language diagnosis. | Built |
| 3 · Storm effects | Does a storm change water quality, and how fast does it recover? | Planned (see the tab for the approach) |

## Run it

From the repository root:

```bash
Rscript shiny_app/prepare_data.R   # pull data from BigQuery into shiny_app/data/
Rscript shiny_app/tests/test_storms.R
Rscript -e "shiny::runApp('shiny_app')"
```

`prepare_data.R` authenticates with the application-default credentials in the
project's isolated gcloud config (`~/.config/gcloud-difficult-run`). It caches
daily water-quality statistics and 15-minute rain and streamflow (about 1 MB,
git-ignored). Re-run it to pick up newly loaded data.

R packages: shiny, bslib, plotly, DT, data.table, bigrquery, leaflet, sf, nhdplusTools.

`prepare_data.R` also caches the stream network and watershed boundary
(`watershed_geo.rds`) from the USGS NLDI service. If that step fails, the map
still shows the gauges, just without stream lines.

## Layout

- `app.R`: UI and server
- `R/data.R`: station and indicator metadata, cache loading
- `R/storms.R`: rain-event grouping, flow response, flow-only spike detection
- `R/quality.R`: Virginia standards (9VAC25-260-50, Class III), daily compliance, scorecard
- `R/diagnosis.R`: the computed plain-language storm diagnosis
- `R/map.R`: the watershed map (leaflet) and gauge table
- `R/plots.R`, `R/theme.R`: plotly figures and styling
