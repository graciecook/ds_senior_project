library(data.table)

out_dir <- "observable_dashboard/src/data"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

stations <- data.table(
  station_key = c("USGS:USGS-01645704", "USGS:USGS-01645762", "USGS:USGS-01646000"),
  station = c("Fox Lake", "South Fork", "Great Falls")
)

# Nitrate (nitrate plus nitrite, mg/L as N) has sensors at South Fork and
# Great Falls only, so it has no Fox Lake rows.
indicators <- data.table(
  parameter_key = c("USGS:00300", "USGS:00400", "USGS:00010", "USGS:63680", "USGS:00095", "USGS:00060", "USGS:99133"),
  indicator = c("Dissolved oxygen", "pH", "Water temperature", "Turbidity", "Specific conductance", "Streamflow", "Nitrate")
)

wq <- as.data.table(readRDS("shiny_app/data/wq_daily.rds"))
wq <- stations[wq, on = "station_key"]
wq <- indicators[wq, on = "parameter_key"]
wq[, day := as.IDate(day)]
wq[, `:=`(
  month = month(day),
  season = fifelse(month(day) %in% c(12, 1, 2), "Winter",
            fifelse(month(day) %in% c(3, 4, 5), "Spring",
            fifelse(month(day) %in% c(6, 7, 8), "Summer", "Fall")))
)]

fwrite(wq[, .(station, day, indicator, mean, min, max, n)], file.path(out_dir, "historical_daily.csv"))

percentiles <- wq[, .(
  p10 = quantile(mean, 0.10, na.rm = TRUE),
  p25 = quantile(mean, 0.25, na.rm = TRUE),
  median = median(mean, na.rm = TRUE),
  p75 = quantile(mean, 0.75, na.rm = TRUE),
  p90 = quantile(mean, 0.90, na.rm = TRUE),
  days_with_data = sum(!is.na(mean)),
  first_day = min(day, na.rm = TRUE),
  last_day = max(day, na.rm = TRUE)
), by = .(station, indicator)]
fwrite(percentiles, file.path(out_dir, "historical_percentiles.csv"))

seasonal <- wq[, .(
  p25 = quantile(mean, 0.25, na.rm = TRUE),
  median = median(mean, na.rm = TRUE),
  p75 = quantile(mean, 0.75, na.rm = TRUE),
  n = sum(!is.na(mean))
), by = .(station, indicator, season)]
seasonal[, season := factor(season, levels = c("Winter", "Spring", "Summer", "Fall"))]
setorder(seasonal, station, indicator, season)
fwrite(seasonal, file.path(out_dir, "historical_seasonal.csv"))

coverage <- wq[, .(observed_days = sum(!is.na(mean))), by = .(station, indicator, month = format(day, "%Y-%m"))]
coverage[, expected_days := {
  first_day <- as.Date(paste0(month, "-01"))
  next_month <- as.Date(format(first_day + 32, "%Y-%m-01"))
  as.integer(next_month - first_day)
}]
coverage[, coverage := observed_days / expected_days]
fwrite(coverage, file.path(out_dir, "historical_coverage.csv"))

station_comparison <- wq[, .(
  median = median(mean, na.rm = TRUE),
  p25 = quantile(mean, 0.25, na.rm = TRUE),
  p75 = quantile(mean, 0.75, na.rm = TRUE),
  days_with_data = sum(!is.na(mean))
), by = .(indicator, station)]
fwrite(station_comparison, file.path(out_dir, "historical_station_comparison.csv"))

hydro <- as.data.table(readRDS("shiny_app/data/hydro_15min.rds"))
hydro[, day := as.IDate(as.POSIXct(t, tz = "UTC"))]
flow <- melt(
  hydro[, .(flow_fox_lake = mean(flow_fox_lake, na.rm = TRUE),
           flow_south_fork = mean(flow_south_fork, na.rm = TRUE),
           flow_great_falls = mean(flow_great_falls, na.rm = TRUE)), by = day],
  id.vars = "day", variable.name = "flow_station", value.name = "flow_mean"
)
flow[, station := c("Fox Lake", "South Fork", "Great Falls")[match(flow_station, c("flow_fox_lake", "flow_south_fork", "flow_great_falls"))]]
flow[, flow_station := NULL]

relationships <- dcast(
  wq[indicator %in% c("Turbidity", "Specific conductance", "Nitrate"), .(value = mean), by = .(station, day, indicator)],
  station + day ~ indicator,
  value.var = "value"
)
setnames(relationships, c("Turbidity", "Specific conductance", "Nitrate"), c("turbidity", "conductance", "nitrate"), skip_absent = TRUE)
relationships <- flow[relationships, on = .(station, day)]
fwrite(relationships, file.path(out_dir, "historical_relationships.csv"))
