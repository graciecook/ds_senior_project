# Detect storm events at each gauge from 15-minute flow and write the event
# table and event time series for the dashboard's storm pages.
# Run from the repository root after `Rscript shiny_app/prepare_data.R`:
#
#   Rscript observable_dashboard/build_storm_exports.R
#
# The event definition is documented in observable_dashboard/R/storm_events.R.

suppressPackageStartupMessages(library(data.table))
source("observable_dashboard/R/storm_events.R")

out_dir <- "observable_dashboard/src/data"
LOCAL_TZ <- "America/New_York"

gauges <- data.table(
  station = c("Fox Lake", "South Fork", "Great Falls"),
  code = c("FL", "SF", "GF"),
  station_key = c("USGS:USGS-01645704", "USGS:USGS-01645762", "USGS:USGS-01646000"),
  flow_col = c("flow_fox_lake", "flow_south_fork", "flow_great_falls"),
  area_sq_mi = c(5.49, 2.71, 57.8)
)

# Recovery tolerance: back within max(20% of the pre-event level, a floor
# that allows for sensor noise and resolution).
parameters <- data.table(
  name = c("turbidity", "conductance", "nitrate"),
  prefix = c("turb", "cond", "nitrate"),
  tol_abs = c(2, 10, 0.1)
)
RISE_RATIO <- 1.5
SENSITIVITY_RISE <- c(1.5, 2)

hydro <- readRDS("shiny_app/data/hydro_15min.rds")
wq <- readRDS("shiny_app/data/wq_15min.rds")
time <- hydro$t
local_time <- time
attr(local_time, "tzone") <- LOCAL_TZ
month_of <- month(local_time)
season_of <- function(m) fcase(m %in% c(12, 1, 2), "Winter", m %in% 3:5, "Spring",
                               m %in% 6:8, "Summer", default = "Fall")

# Watershed rainfall: the average of the two gauges, either one if only one reports.
rain <- rowMeans(cbind(hydro$rain_glade, hydro$rain_churchill), na.rm = TRUE)
rain[is.nan(rain)] <- NA_real_

events <- list()
sensitivity <- list()
record_months <- list()
thresholds <- list()
days_in_month <- c(31, 28.25, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)
for (g in seq_len(nrow(gauges))) {
  gauge <- gauges[g]
  flow <- hydro[[gauge$flow_col]]
  base <- trailing_median(flow, 24)
  pct <- monthly_flow_percentiles(month_of, flow)
  thresholds[[g]] <- pct[, .(station = gauge$station, month, p90 = signif(p90, 4), p95 = signif(p95, 4))]
  record_years <- sum(!is.na(flow)) / (365.25 * 24 * STEPS_PER_HOUR)
  message(sprintf("%s: %.1f years of flow", gauge$station, record_years))
  # Years of flow record behind each calendar month, for events-per-year rates.
  record_months[[g]] <- data.table(month = month_of, ok = !is.na(flow))[, .(
    station = gauge$station,
    years = round(sum(ok) / (24 * STEPS_PER_HOUR) / days_in_month[month[1]], 2)
  ), by = month][order(month)]

  for (r in SENSITIVITY_RISE) {
    ev_r <- detect_flow_events(flow, rise_ratio = r, base = base)
    peak_month <- month_of[ev_r$i_peak]
    for (p in c("p90", "p95")) {
      n_events <- sum(ev_r$q_peak > pct[[p]][match(peak_month, pct$month)])
      sensitivity[[length(sensitivity) + 1L]] <- data.table(
        station = gauge$station, rise_ratio = r, percentile = p,
        events = n_events, per_year = n_events / record_years
      )
    }
  }

  ev <- detect_flow_events(flow, rise_ratio = RISE_RATIO, base = base)
  peak_month <- month_of[ev$i_peak]
  ev[, `:=`(
    station = gauge$station,
    event_id = sprintf("%s-%03d", gauge$code, .I),
    start = time[i_start],
    peak_time = time[i_peak],
    end = time[i_end],
    duration_h = (i_end - i_start) / STEPS_PER_HOUR,
    rise_h = (i_peak - i_start) / STEPS_PER_HOUR,
    peak_ratio = q_peak / q_pre,
    peak_percentile = percentile_in_month(q_peak, peak_month, month_of, flow),
    month_p90 = pct$p90[match(peak_month, pct$month)],
    month_p95 = pct$p95[match(peak_month, pct$month)],
    season = season_of(peak_month)
  )]
  ev[, `:=`(qualifies_p90 = q_peak > month_p90, qualifies_p95 = q_peak > month_p95)]
  ev <- cbind(ev, rain_metrics(ev, rain))
  ev[, runoff_in := runoff_depth(ev, flow, gauge$area_sq_mi)]
  ev[, runoff_ratio := fifelse(rain_total >= 0.1, runoff_in / rain_total, NA_real_)]

  next_start <- c(ev$i_start[-1], length(flow) + 1L)
  fr <- parameter_response(ev, flow, next_start, tol_rel = 0.2, search_from = ev$i_last_peak)
  ev[, `:=`(flow_recovery_h = fr$recovery_h, flow_recovered = fr$recovered)]

  w <- wq[station_key == gauge$station_key][data.table(t = time), on = "t"]
  for (k in seq_len(nrow(parameters))) {
    prm <- parameters[k]
    resp <- parameter_response(ev, w[[prm$name]], next_start, tol_rel = 0.2, tol_abs = prm$tol_abs)
    setnames(resp, paste0(prm$prefix, "_", names(resp)))
    ev <- cbind(ev, resp)
  }
  events[[g]] <- ev
}

events <- rbindlist(events)
events[, storm_id := assign_storm_ids(peak_time, station)]
events[, cause := fcase(
  rain_coverage < 0.5, "Rain gauges offline",
  rain_total >= 0.1, "Rain",
  default = "Little or no rain recorded"
)]
setorder(events, peak_time)
sensitivity <- rbindlist(sensitivity)

message(sprintf("%d events detected, %d above the monthly 90th percentile",
                nrow(events), sum(events$qualifies_p90)))

# ---- Event table -----------------------------------------------------------
event_cols <- c(
  "event_id", "storm_id", "station", "season", "cause", "start", "peak_time", "end", "end_reason",
  "duration_h", "rise_h", "n_peaks", "q_pre", "q_peak", "peak_ratio", "peak_percentile",
  "month_p90", "month_p95", "qualifies_p90", "qualifies_p95",
  "rain_total", "rain_peak_1h", "rain_7d_before", "rain_coverage", "rain_to_peak_h",
  "runoff_in", "runoff_ratio", "flow_recovery_h", "flow_recovered",
  grep("^(turb|cond|nitrate)_", names(events), value = TRUE)
)
out <- events[, ..event_cols]
num_cols <- names(out)[vapply(out, is.double, logical(1)) & !vapply(out, inherits, logical(1), "POSIXct")]
out[, (num_cols) := lapply(.SD, signif, 4), .SDcols = num_cols]
# Lowercase true/false, which the dashboard's CSV parser reads as booleans.
lgl_cols <- names(out)[vapply(out, is.logical, logical(1))]
out[, (lgl_cols) := lapply(.SD, function(x) fifelse(x, "true", "false")), .SDcols = lgl_cols]
fwrite(out, file.path(out_dir, "storm_events.csv"))
fwrite(sensitivity[, per_year := round(per_year, 1)], file.path(out_dir, "storm_sensitivity.csv"))
fwrite(rbindlist(record_months)[, .(station, month, years)], file.path(out_dir, "storm_record_months.csv"))
# Monthly flow thresholds, used by the current-conditions page to judge live rises.
fwrite(rbindlist(thresholds), file.path(out_dir, "storm_thresholds.csv"))

# ---- Storms: events grouped across gauges -----------------------------------
# Only storms that top the monthly 90th percentile at one or more gauges.
storms <- events[, .(
  qualifies = any(qualifies_p90),
  gauges_p90 = sum(qualifies_p90),
  first_peak = min(peak_time),
  rain_total = max(rain_total),
  rain_peak_1h = max(rain_peak_1h),
  cause = if (any(cause == "Rain")) "Rain" else cause[1],
  season = season[which.min(peak_time)],
  i_from = min(match(start, time)) - 24L * STEPS_PER_HOUR,
  # Through the later of the event end and the end of water-quality follow-up
  # (recovered or not), so charts show the return toward normal.
  i_to = max(
    match(end, time),
    match(peak_time, time) + as.integer(STEPS_PER_HOUR * suppressWarnings(max(
      c(turb_recovery_h, cond_recovery_h, nitrate_recovery_h, 0), na.rm = TRUE
    )))
  ) + 12L * STEPS_PER_HOUR
), by = storm_id][qualifies == TRUE][, qualifies := NULL]
storms[, `:=`(i_from = pmax(i_from, 1L))]
storms[, i_to := pmin(i_to, i_from + 7L * 24L * STEPS_PER_HOUR, length(time))]
storms[, `:=`(window_start = time[i_from], year = year(time[i_from]))]
fwrite(storms[, !c("i_from", "i_to")][, (c("rain_total", "rain_peak_1h")) := lapply(.SD, signif, 3),
                                       .SDcols = c("rain_total", "rain_peak_1h")],
       file.path(out_dir, "storms.csv"))

# ---- Time series for each storm window, one file per year --------------------
# `h` is hours since the storm's window_start (in storms.csv), which keeps the
# files small; the page loads only the year it needs.
series <- rbindlist(lapply(seq_len(nrow(gauges)), function(g) {
  gauge <- gauges[g]
  w <- wq[station_key == gauge$station_key][data.table(t = time), on = "t"]
  rbindlist(lapply(seq_len(nrow(storms)), function(k) {
    idx <- storms$i_from[k]:storms$i_to[k]
    data.table(
      year = storms$year[k], storm_id = storms$storm_id[k], station = gauge$code,
      h = (idx - storms$i_from[k]) / STEPS_PER_HOUR,
      flow = signif(hydro[[gauge$flow_col]][idx], 3),
      turbidity = signif(w$turbidity[idx], 3),
      conductance = signif(w$conductance[idx], 3),
      nitrate = signif(w$nitrate[idx], 3)
    )
  }))
}))
series <- series[!(is.na(flow) & is.na(turbidity) & is.na(conductance) & is.na(nitrate))]
for (y in sort(unique(series$year))) {
  fwrite(series[year == y, !"year"], file.path(out_dir, sprintf("storm_series_%d.csv", y)))
}
unlink(file.path(out_dir, "storm_series.csv"))

storm_rain <- rbindlist(lapply(seq_len(nrow(storms)), function(k) {
  idx <- storms$i_from[k]:storms$i_to[k]
  data.table(storm_id = storms$storm_id[k], h = (idx - storms$i_from[k]) / STEPS_PER_HOUR,
             rain = round(rain[idx], 3))
}))[!is.na(rain) & rain > 0]
fwrite(storm_rain, file.path(out_dir, "storm_rain.csv"))

# ---- Typical response: each parameter relative to its pre-event level --------
# For every qualifying event, the hourly mean of value / pre-event level from
# 12 h before to 72 h after the flow peak, stopping where the next event
# starts. Then the median and middle 50% across events, by gauge and hour.
curve_rows <- list()
# Storm-size classes by event rainfall, matching the dashboard's Storm outlook.
size_of <- function(rain, cause) {
  if (cause != "Rain" || is.na(rain)) return(NA_character_)
  if (rain < 0.5) "Under ½ inch" else if (rain < 1) "½ to 1 inch" else if (rain < 2) "1 to 2 inches" else "Over 2 inches"
}
for (g in seq_len(nrow(gauges))) {
  gauge <- gauges[g]
  ev <- events[station == gauge$station]
  next_start <- c(match(ev$start[-1], time), length(time) + 1L)
  w <- wq[station_key == gauge$station_key][data.table(t = time), on = "t"]
  series_of <- list(
    Streamflow = hydro[[gauge$flow_col]], Turbidity = w$turbidity,
    `Specific conductance` = w$conductance, Nitrate = w$nitrate
  )
  pre_of <- list(
    Streamflow = ev$q_pre, Turbidity = ev$turb_pre,
    `Specific conductance` = ev$cond_pre, Nitrate = ev$nitrate_pre
  )
  for (k in which(ev$qualifies_p90)) {
    p <- match(ev$peak_time[k], time)
    idx <- max(1L, p - 12L * STEPS_PER_HOUR):min(p + 72L * STEPS_PER_HOUR, next_start[k] - 1L, length(time))
    hour <- floor((idx - p) / STEPS_PER_HOUR)
    for (prm in names(series_of)) {
      pre <- pre_of[[prm]][k]
      if (is.na(pre) || pre <= 0) next
      curve_rows[[length(curve_rows) + 1L]] <- data.table(
        station = gauge$station, parameter = prm, event_id = ev$event_id[k],
        size = size_of(ev$rain_total[k], ev$cause[k]),
        hour = hour, ratio = series_of[[prm]][idx] / pre
      )[!is.na(ratio), .(ratio = mean(ratio)), by = .(station, parameter, event_id, size, hour)]
    }
  }
}
curve_all <- rbindlist(curve_rows)
summarize_curve <- function(d, by) d[, .(
  median = signif(median(ratio), 4),
  p25 = signif(quantile(ratio, 0.25, names = FALSE), 4),
  p75 = signif(quantile(ratio, 0.75, names = FALSE), 4),
  events = .N
), by = by]
curves <- summarize_curve(curve_all, c("station", "parameter", "hour"))
setorder(curves, station, parameter, hour)
fwrite(curves, file.path(out_dir, "storm_response_curves.csv"))

# The same curves split by storm size, plus "All storms", for the Storm outlook.
by_size <- rbind(
  summarize_curve(curve_all, c("station", "parameter", "hour"))[, size := "All storms"],
  summarize_curve(curve_all[!is.na(size)], c("station", "parameter", "size", "hour"))
)
setcolorder(by_size, c("station", "parameter", "size", "hour"))
setorder(by_size, station, parameter, size, hour)
fwrite(by_size, file.path(out_dir, "storm_curves_by_size.csv"))

message(sprintf("Wrote %d events, %d storms (%s series rows)",
                nrow(out), nrow(storms), format(nrow(series), big.mark = ",")))
