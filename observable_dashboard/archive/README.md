# Archived dashboard pages

Pages retired when the dashboard was reorganized into a tool for its
hypothetical user. They are kept here, outside `src/`, so they are not built
but their code can still be reused. Their explanatory text is collected in
`docs/blog_material.md`.

- `water-quality.md`: the former Current conditions page, replaced by Now
  (`src/index.md`). It also had per-gauge 10-day charts with typical daily
  ranges and a full criteria scorecard against the 2023–2026 record.
- `storm-identification.md` and `storm-effects.md`: the two storm analysis
  pages, replaced by Storm outlook (`src/storm-outlook.md`). Their findings
  are in `docs/blog_material.md`; the explorer and recovery-curve code here
  can be reused.
- `historical-understanding.md`: the historical baseline analysis (seasonality
  ranking, typical year, daily swings, flow relationships, coverage), replaced
  by the Normal ranges lookup (`src/normal-ranges.md`). Findings are in
  `docs/blog_material.md`. It read `historical_coverage.csv` and
  `historical_relationships.csv`, which `build_historical_exports.R` still
  writes.
- `watershed-map.md` and `data-health.md`: the longer versions of the Gauges
  (`src/gauges.md`, formerly Watershed map) and Data health pages, before they
  were trimmed to an answer box, conclusion titles and one note per chart.
  Their text is in `docs/blog_material.md`.
- `why-it-matters.md`: the narrative page (personal motivation, scope note,
  pipeline diagram, hour-by-hour storm replay with suggested actions,
  measurement guide, limits). It moved to the blog; its text and the three
  storm walkthroughs are in `docs/blog_material.md`. It read
  `storm_series_{year}.csv`, `storm_rain.csv`, `storm_events.csv` and
  `live/latest_meta.json`, which are still exported.
