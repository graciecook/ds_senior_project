# Difficult Run Observable dashboard

An Observable Framework dashboard for a hypothetical user: a source-water
protection coordinator watching the streams that feed an intake at Great
Falls. Each page answers one question first; explanations of the project live
in the blog (`../docs/blog_material.md`).

## Pages

| Page | Question it answers |
|---|---|
| Now (`src/index.md`) | Is anything unusual right now, and is a storm on its way to the intake? |
| Storm outlook (`src/storm-outlook.md`) | If a storm of this size hits, what happens to the water, and when is it back to normal? |
| Normal ranges (`src/normal-ranges.md`) | What is normal for this measurement, gauge and time of year? |
| Gauges (`src/gauges.md`) | Where are the gauges, what does each measure, and how much warning does upstream give? |
| Data health (`src/data-health.md`) | Can the numbers be trusted: are they current, complete and checked? |
| Guide (`src/guide.md`) | What do the suggested checks mean, how often would each have come up, and what does each measurement tell me? |

Retired pages are kept in `archive/` (see `archive/README.md`).

## Data

- `src/data/live/`: written by the daily Airflow job (`latest_series.csv`,
  `latest_meta.json`, `pipeline_health.json`).
- Storm, historical and map exports: written by `build_storm_exports.R`,
  `build_historical_exports.R` and `build_map_export.R`.
- Source-water check counts (`flag_episodes.csv`, `flag_summary.csv`): written by
  `build_flag_exports.R`, which replays the Now page's check rules over the
  full 15-minute record. Run it after the historical and storm exports.

## Run locally

Install Node.js, then from this directory:

```bash
npm install
npm run dev
```

`npm run build` writes the static site to `dist/`.

## Tests

From the repository root:

```bash
Rscript observable_dashboard/tests/test_storm_events.R
Rscript observable_dashboard/tests/test_flag_episodes.R
```

The first covers storm-event detection; the second covers the episode logic
behind the source-water check replay (`R/flag_episodes.R`).
