# Replay the dashboard's source-water check flags over the full 15-minute
# record and write how often each would have been raised.
# Run from the repository root after `Rscript shiny_app/prepare_data.R` and
# `Rscript observable_dashboard/build_historical_exports.R`:
#
#   Rscript observable_dashboard/build_flag_exports.R
#
# The flags are illustrative: they suggest what a utility drawing water at
# Great Falls might test at its intake. The rules match the Now page:
#
# - Runoff: turbidity above its normal range for the date for at least an hour.
# - Salts: specific conductance at least 25% above the top of its normal range
#   for at least an hour. Without the margin the flag fires about 20 times a
#   year, mostly a few percent above normal during dry spells; with it, only
#   the winter road-salt pulses remain.
# - Nitrate: nitrate at or above 5 mg/L, half the 10 mg/L drinking-water limit
#   (the level at which federal rules move surface-water systems to quarterly
#   nitrate testing).
# - Sensor gap: a Great Falls water-quality feed silent for more than 6 hours.
#
# "Normal range" is the 10th-90th percentile of daily averages within 15 days
# of the date, all years (historical_daily.csv), the same baseline the
# dashboard uses everywhere. Exceedances less than 6 hours apart are one
# episode. The baseline includes the years being replayed, so this is an
# in-sample check of how often the flags fire, not a forecast test.

suppressPackageStartupMessages(library(data.table))
source("observable_dashboard/R/flag_episodes.R")

out_dir <- "observable_dashboard/src/data"
LOCAL_TZ <- "America/New_York"
MIN_RUN <- 4L     # readings (1 hour) above the threshold before a flag is raised
MERGE_GAP <- 24L  # readings (6 hours): shorter breaks continue the same episode
GAP_RUN <- 25L    # readings: a feed silent for more than 6 hours is a gap
HEADS_UP_H <- 12  # upstream episodes starting up to 12 hours earlier count as warning
NITRATE_LIMIT <- 10
SALT_MARGIN <- 1.25 # salts must exceed the top of normal by 25%

keys <- c("Fox Lake" = "USGS:USGS-01645704", "South Fork" = "USGS:USGS-01645762", "Great Falls" = "USGS:USGS-01646000")
hydro <- readRDS("shiny_app/data/hydro_15min.rds")
wq <- readRDS("shiny_app/data/wq_15min.rds")
daily <- fread(file.path(out_dir, "historical_daily.csv"))
events <- fread(file.path(out_dir, "storm_events.csv"))

grid <- data.table(t = seq(min(hydro$t), max(hydro$t), by = 900))
years <- as.numeric(difftime(max(grid$t), min(grid$t), units = "days")) / 365.25
local_time <- grid$t
attr(local_time, "tzone") <- LOCAL_TZ
grid[, `:=`(doy = doy_of(month(local_time), mday(local_time)), month = month(local_time))]
season_of <- function(m) fcase(m %in% c(12, 1, 2), "Winter", m %in% 3:5, "Spring", m %in% 6:8, "Summer", default = "Fall")
iso <- function(t) format(t, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

# Top of the normal range for each calendar day (0 = Jan 1 of a leap year).
daily[, doy := doy_of(month(day), mday(day))]
top_of_normal <- function(station_name, indicator_name) {
  v <- daily[station == station_name & indicator == indicator_name]
  top_of_normal_by_doy(v$doy, v$mean)
}
episodes <- flag_episodes

series_of <- function(station_name, column) {
  merge(grid, wq[station_key == keys[[station_name]], c("t", column), with = FALSE], by = "t", all.x = TRUE)[[column]]
}

describe <- function(ep, flag_name, station_name, values, threshold) {
  if (!nrow(ep)) return(NULL)
  ep[, .(
    flag = flag_name,
    station = station_name,
    start = grid$t[s],
    end = grid$t[e],
    duration_h = (e - s + 1L) / 4,
    peak = vapply(seq_len(.N), function(i) max(values[s[i]:e[i]], na.rm = TRUE), numeric(1)),
    threshold = threshold[s],
    month = grid$month[s]
  )]
}

out <- list()

# ---- Runoff and salts: above the normal range, at every gauge --------------------------------
for (st in names(keys)) {
  turb <- series_of(st, "turbidity")
  thr <- top_of_normal(st, "Turbidity")[grid$doy + 1L]
  out[[length(out) + 1]] <- describe(episodes(turb > thr, MIN_RUN, MERGE_GAP), "Runoff", st, turb, thr)
  cond <- series_of(st, "conductance")
  thr <- top_of_normal(st, "Specific conductance")[grid$doy + 1L]
  out[[length(out) + 1]] <- describe(episodes(cond > SALT_MARGIN * thr, MIN_RUN, MERGE_GAP), "Salts", st, cond, SALT_MARGIN * thr)
  if (st == "Great Falls") salts_without_margin <- nrow(episodes(cond > thr, MIN_RUN, MERGE_GAP))
}

# ---- Nitrate: half the drinking-water limit (no nitrate sensor at Fox Lake) ------------------
nitrate_max <- list()
for (st in c("South Fork", "Great Falls")) {
  no3 <- series_of(st, "nitrate")
  nitrate_max[[st]] <- max(no3, na.rm = TRUE)
  thr <- rep(NITRATE_LIMIT / 2, nrow(grid))
  out[[length(out) + 1]] <- describe(episodes(no3 >= NITRATE_LIMIT / 2, MIN_RUN, MERGE_GAP), "Nitrate", st, no3, thr)
}

# ---- Sensor gaps at the intake -----------------------------------------------------------------
for (column in c("turbidity", "conductance", "nitrate")) {
  v <- series_of("Great Falls", column)
  ep <- episodes(is.na(v), GAP_RUN, 0L)
  if (nrow(ep)) {
    out[[length(out) + 1]] <- ep[, .(flag = "Sensor gap", station = "Great Falls", start = grid$t[s], end = grid$t[e],
                                     duration_h = (e - s + 1L) / 4, peak = NA_real_, threshold = NA_real_,
                                     month = grid$month[s], feed = column)]
  }
}

all_episodes <- rbindlist(out, fill = TRUE)
all_episodes[, season := season_of(month)]
setorder(all_episodes, flag, station, start)

# ---- Runoff at the intake: warning from upstream, timing against the flow peak -----------------
gf_runoff <- all_episodes[flag == "Runoff" & station == "Great Falls"]
upstream <- all_episodes[flag == "Runoff" & station %in% c("Fox Lake", "South Fork")]
gf_runoff[, upstream_lead_h := warning_lead_h(start, upstream$start, HEADS_UP_H)]
# Of the upstream episodes, how many were followed at the intake within the window?
upstream[, followed := followed_within(start, gf_runoff$start, HEADS_UP_H)]
gf_peaks <- as.POSIXct(events[station == "Great Falls" & qualifies_p90 == TRUE, peak_time], format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
gf_runoff[, before_flow_peak_h := vapply(seq_len(.N), function(i) {
  lead <- as.numeric(difftime(gf_peaks, start[i], units = "hours"))
  lead <- lead[lead >= -6 & gf_peaks <= end[i]]
  if (length(lead)) min(lead) else NA_real_
}, numeric(1))]
all_episodes <- merge(all_episodes, gf_runoff[, .(flag, station, start, upstream_lead_h, before_flow_peak_h)],
                      by = c("flag", "station", "start"), all.x = TRUE)

# ---- Summary per flag at the intake --------------------------------------------------------------
summarize_flag <- function(flag_name, station_name = "Great Falls") {
  ep <- all_episodes[flag == flag_name & station == station_name]
  data.table(
    flag = flag_name,
    station = station_name,
    episodes = nrow(ep),
    per_year = round(nrow(ep) / years, 1),
    median_h = if (nrow(ep)) median(ep$duration_h) else NA_real_,
    p90_h = if (nrow(ep)) quantile(ep$duration_h, 0.9, names = FALSE) else NA_real_,
    winter_share = if (nrow(ep)) mean(ep$month %in% c(12, 1, 2)) else NA_real_,
    summer_share = if (nrow(ep)) mean(ep$month %in% 6:8) else NA_real_,
    busiest_month = if (nrow(ep)) as.integer(names(which.max(table(factor(ep$month, 1:12))))) else NA_integer_
  )
}
summary <- rbindlist(lapply(c("Runoff", "Salts", "Nitrate", "Sensor gap"), summarize_flag))
summary <- rbind(summary, rbindlist(lapply(c("Fox Lake", "South Fork"), function(s) summarize_flag("Runoff", s))),
                 summarize_flag("Nitrate", "South Fork"))
summary[flag == "Runoff" & station == "Great Falls", `:=`(
  warned_share = mean(!is.na(gf_runoff$upstream_lead_h)),
  warned_lead_h = median(gf_runoff$upstream_lead_h, na.rm = TRUE),
  followed_share = mean(upstream$followed),
  before_peak_share = mean(gf_runoff$before_flow_peak_h > 0, na.rm = TRUE),
  before_peak_h = median(gf_runoff$before_flow_peak_h, na.rm = TRUE)
)]
summary[flag == "Nitrate", max_value := unlist(nitrate_max[station])]
summary[flag == "Salts", without_margin_per_year := round(salts_without_margin / years, 1)]
summary[, `:=`(record_start = iso(min(grid$t)), record_end = iso(max(grid$t)), years = round(years, 2))]

all_episodes[, `:=`(start = iso(start), end = iso(end))]
fwrite(all_episodes, file.path(out_dir, "flag_episodes.csv"))
fwrite(summary, file.path(out_dir, "flag_summary.csv"))
print(summary)
