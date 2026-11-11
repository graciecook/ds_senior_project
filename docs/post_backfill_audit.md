# Post-backfill quality audit

Audit period: February 1, 2023 through the November 11, 2026 boundary.

## Scope and method

The audit reads the deduplicated `fact_observation_current` view. It does not
download observations from USGS again and does not modify warehouse data.

For each source time series, the audit treats its most common positive time
interval as its expected cadence. An interval longer than 1.5 times that
cadence is counted as a gap. Monthly expected counts are calculated from that
cadence and compared with observed counts. These estimates identify periods
for review; they do not prove why observations are missing.

## Results

- 20 configured source time series were present.
- 920 source-month combinations were evaluated: 20 sources across 46 months.
- 3,593,393 current observations occurred within the audit period.
- 3,706,752 observations were expected from the inferred cadences.
- Overall estimated coverage was 96.94%.
- The estimated shortfall was 113,359 observations.
- Every source-month combination contained at least one observation.
- The audit found 47 successful and 4 failed ETL attempts. All four failures
  were USGS HTTP 429 rate-limit responses, and each failed window was later
  rerun successfully.

## Coverage by parameter

| Parameter | Estimated coverage |
| --- | ---: |
| Rainfall | 99.75% |
| Temperature | 98.47% |
| pH | 97.80% |
| Specific conductance | 97.33% |
| Dissolved oxygen | 96.67% |
| Turbidity | 94.93% |
| Streamflow | 94.33% |

## Lowest-coverage source-months

The largest monthly shortfalls include:

| Month | Station | Parameter | Coverage |
| --- | --- | --- | ---: |
| December 2025 | 01645704 | Dissolved oxygen | 12.50% |
| November 2023 | 01645762 | Streamflow | 32.15% |
| April 2024 | 01645704 | Streamflow | 38.31% |
| September 2023 | 01645704 | Streamflow | 39.62% |
| October 2023 | 01645762 | Streamflow | 43.88% |

The low-coverage months are source-data quality findings, not evidence that
the backfill skipped a month. Every expected backfill window has a successful
run record, and the analysis-facing view contains no duplicate observation
identities.

## Interpretation

Rainfall has the strongest coverage. Streamflow and turbidity have the lowest
aggregate coverage and should receive extra attention in storm-event analyses.
The December 2025 dissolved-oxygen outage at station 01645704 is large enough
to affect analyses requiring that parameter during that month.

Analytical features should retain a coverage or completeness indicator so a
storm event is not interpreted as having normal conditions when a required
sensor was unavailable. Missing readings should remain null or absent unless
an analysis explicitly uses and documents an appropriate interpolation rule.

## Reproducible outputs

The audit command writes:

- `source_coverage.csv`: one row per source time series, including inferred
  cadence, total gaps, estimated missing observations, and largest gap.
- `monthly_coverage.csv`: one row per source and month, including expected and
  observed counts and estimated coverage percentage.
- `run_history.csv`: the pipeline attempts overlapping the audit period.
