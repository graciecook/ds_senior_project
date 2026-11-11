# Difficult Run warehouse design

Status: BigQuery Sandbox warehouse with an on-demand Python batch loader and
run tracking. The project is `difficult-run-water-quality`, the dataset is
`difficult_run`, and the original staging table is `stg_usgs_observations`
(2,708 USGS rows). The executable first-load SQL is in
[bigquery_sample_load.sql](bigquery_sample_load.sql).

## Purpose and grain

Store rainfall, streamflow, and water-quality observations so the project can
compare storms with downstream water-quality changes. One observation is one
source time series at one UTC timestamp. The candidate observation identity is
`(source_system, source_time_series_id, observed_at_utc)`; test it again on
historical data. A later NOAA/NWS source must provide a stable series ID with
the same meaning.

The CSV is one flat file: station and parameter identifiers repeat on every
reading. The warehouse separates station and parameter descriptions from the
readings. Source IDs and reported units are always retained.

## Sandbox constraint and update strategy

BigQuery Sandbox does not support DML (`INSERT`, `UPDATE`, `DELETE`, or
`MERGE`) or streaming. A batch load can still create or append to a table.
Consequently, **do not use an upsert** for revised USGS measurements:

1. Keep each loaded version in the append-only `observation_versions` table.
2. Identify versions of the same observation by the candidate identity above.
3. Read `fact_observation_current`, a view that chooses the row with the latest
   `source_last_modified_at_utc`; if those timestamps tie, choose the latest
   `loaded_at_utc` and then `load_batch_id`.

Re-loading the same file may increase the versions table count, but it must not
increase the current-view count. An older source revision loaded later should
not displace a newer revision. If two conflicting rows share the same source
modification timestamp, the load-time tie-breaker is only a practical rule;
investigate such conflicts rather than assuming it reflects source truth.

The Sandbox has a lifetime storage quota and automatically expires tables and
views after 60 days. Keep the local raw JSON and processed CSV as recoverable
copies. Re-create the tables/view if they expire; do not rely on the Sandbox as
permanent storage.

## Tables and view

### `stg_usgs_observations` — uploaded sample

The already-uploaded CSV, with `parameter_code` and `statistic_id` stored as
strings so codes such as `00060` keep their leading zeros. It is a landing
table, not the final warehouse fact table. A fresh run's files should replace
or use a separate staging table before being appended to the version table.

### `dim_station` — where a reading was taken

One row per `(source_system, source_station_id)`. The sample load uses a stable
string `station_key` formed from those IDs. It includes `station_name`,
`station_type`, and nullable `latitude`/`longitude`. Names and types are seeded
from the project's `config.py`; coordinates remain null until verified against
provider metadata. Do not treat the dimensions as automatically updated when
new stations arrive.

### `dim_parameter` — what was measured

One row per `(source_system, source_parameter_code)`. The stable string
`parameter_key` is formed from those IDs. `parameter_name` and `category` are
seeded from `config.py`. Each observation retains its reported unit, since
sources can use different units or cadences for similar parameters.

### `observation_versions` — all loaded versions

| Column | Source or purpose |
| --- | --- |
| `source_system` | Initially `USGS` |
| `source_time_series_id`, `observed_at_utc` | CSV `time_series_id`, `time` |
| `station_key`, `parameter_key` | Links to the dimensions |
| `statistic_id`, `value_numeric`, `unit_of_measure` | Original statistic, numeric reading, original unit |
| `approval_status`, `qualifier` | Source quality metadata |
| `source_last_modified_at_utc`, `source_file` | Source revision and traceability |
| `load_batch_id`, `loaded_at_utc` | Identifies when/where a version was loaded |

The first SQL load uses `sample_2026-09-01_to_2026-09-02` as its batch ID.
Later loads must use a new batch ID and supply both load metadata fields.

### `fact_observation_current` — analysis-facing view

One row per candidate observation identity, selecting the latest version. Use
this view—not the versions table—for counts, charts, and storm analysis. The
view does not delete or modify older versions.

### `etl_run` — pipeline attempts

The Python pipeline creates this table when it first writes a run record. Each
BigQuery-enabled pipeline attempt receives a UUID run ID and a matching unique
load batch ID. After the attempt reaches a terminal state, the pipeline appends
one `SUCCEEDED` or `FAILED` record containing the requested date window,
timestamps, source and file counts, extracted/transformed/loaded row counts,
output file, load batch ID, and any caught error message.

The table is append-only to remain compatible with BigQuery Sandbox. A process
terminated outside Python's exception handling might not produce a terminal
record; the backfill runner must also treat a missing expected window as work
that still needs to be completed.

## Historical backfill

The `difficult-run-backfill` command divides a requested historical range into
monthly windows and runs the existing tracked pipeline for each window in
order. It stops on the first failed month so the problem can be investigated
before later months are attempted. Use `--dry-run` first to inspect the plan
without making API requests or loading BigQuery.

The USGS date filter includes both window boundaries. Neighboring months can
therefore contain the same midnight observation at their shared boundary.
Those copies are retained as versions, while `fact_observation_current`
returns one current observation for the candidate identity. Restart a failed
backfill at the failed window's start date rather than automatically rerunning
the entire range.

## Post-backfill audit

The `difficult-run-warehouse-audit` command reads
`fact_observation_current` rather than downloading the historical record from
USGS again. It writes three CSV summaries: overall source coverage and gaps,
monthly source coverage, and ETL run history. Expected cadence is inferred as
the most common positive interval for each source time series. Intervals more
than 1.5 times that cadence are counted as gaps, and monthly coverage compares
observed rows with the count expected at that cadence.

The audit is diagnostic. Missing sensor observations remain missing and are
not interpolated, deleted, or treated as pipeline failures. Review unusually
large gaps and low-coverage months before creating analytical features.

## First proof-of-concept load

1. Run `docs/bigquery_sample_load.sql` in BigQuery Studio against the verified
   `stg_usgs_observations` table. It creates two dimensions, the versions table,
   and the current view. The table statements use `IF NOT EXISTS` so re-running
   the script does not duplicate the initial sample.
2. Check for five stations, seven parameters, 2,708 versions, 2,708 current
   observations, zero unresolved dimension keys, and zero duplicate candidate
   identities in the current view.
3. For future runs, batch-load an enriched file with the version-table schema
   using **Append to table**. Re-loading the same data should add versions but
   leave the current-view observation count unchanged.
4. In a controlled test, append a revised observation and confirm the current
   view picks the one with the newer source modification time. Do not alter the
   original sample data just to perform this test.

## Decisions to revisit

- Audit historical availability, cadence, and gaps for all 20 USGS series
  before choosing a backfill period.
- Validate the candidate `(source_system, source_time_series_id,
  observed_at_utc)` identity on a larger history. The current validator checks
  station, time, parameter, and statistic instead.
- Assess whether the two USGS rainfall series suffice. Add NOAA/NWS when a
  nearby, useful series is identified; preserve its original IDs and units.
- Add a time-series dimension if method or cadence changes matter.
- Add storm-event and recovery tables after historical and repeatable loads
  work.

## References

- [BigQuery Sandbox limitations](https://docs.cloud.google.com/bigquery/docs/sandbox)
- [BigQuery DDL (`CREATE TABLE AS SELECT`)](https://docs.cloud.google.com/bigquery/docs/reference/standard-sql/data-definition-language)
- [BigQuery batch loading and append options](https://docs.cloud.google.com/bigquery/docs/batch-loading-data)
