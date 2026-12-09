# Pull summarized data from the BigQuery warehouse into local caches for the
# Shiny app. Run from the repository root:
#
#   Rscript shiny_app/prepare_data.R
#
# Authenticates with the application-default credentials in the project's
# isolated gcloud config (~/.config/gcloud-difficult-run) unless CLOUDSDK_CONFIG
# already points somewhere else.

suppressPackageStartupMessages({
  library(bigrquery)
  library(data.table)
})

script_arg <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
app_dir <- if (length(script_arg)) dirname(normalizePath(script_arg)) else getwd()
source(file.path(app_dir, "R", "data.R"))

project <- Sys.getenv("DIFFICULT_RUN_BIGQUERY_PROJECT_ID", "difficult-run-water-quality")
dataset <- "difficult_run"
out_dir <- file.path(app_dir, "data")
dir.create(out_dir, showWarnings = FALSE)

if (!nzchar(Sys.getenv("CLOUDSDK_CONFIG"))) {
  Sys.setenv(CLOUDSDK_CONFIG = path.expand("~/.config/gcloud-difficult-run"))
}
token <- gargle::credentials_app_default(
  scopes = "https://www.googleapis.com/auth/bigquery"
)
if (is.null(token)) {
  stop("No application-default credentials found in ", Sys.getenv("CLOUDSDK_CONFIG"))
}
bq_auth(token = token)

fact <- sprintf("`%s.%s.fact_observation_current`", project, dataset)
quoted <- function(x) paste(sprintf("'%s'", x), collapse = ", ")
run_query <- function(sql) {
  as.data.table(bq_table_download(bq_project_query(project, sql)))
}

# Daily statistics for every stream indicator ------------------------------
# Nitrate (USGS:99133) is measured only at South Fork and Great Falls. It is
# cached for the Observable historical page; load_app_data() keeps it out of
# the Shiny app, whose indicators all cover every gauge.
cached_parameter_keys <- c(INDICATORS$parameter_key, "USGS:99133")
message("Querying daily water-quality statistics...")
wq_daily <- run_query(sprintf("
SELECT
  station_key,
  parameter_key,
  DATE(observed_at_utc, '%s') AS day,
  AVG(CAST(value_numeric AS FLOAT64)) AS mean,
  MIN(CAST(value_numeric AS FLOAT64)) AS min,
  MAX(CAST(value_numeric AS FLOAT64)) AS max,
  COUNT(*) AS n
FROM %s
WHERE station_key IN (%s)
  AND parameter_key IN (%s)
  AND value_numeric IS NOT NULL
GROUP BY 1, 2, 3
", LOCAL_TZ, fact, quoted(STATIONS$station_key), quoted(cached_parameter_keys)))
wq_daily[, day := as.Date(day)]
message(sprintf("  %s daily rows", format(nrow(wq_daily), big.mark = ",")))

# 15-minute rain (sum) and streamflow (mean), one column per gauge ---------
message("Querying 15-minute rain and streamflow...")
rain_cols <- sprintf(
  "SUM(IF(station_key = '%s', CAST(value_numeric AS FLOAT64), NULL)) AS rain_%s",
  RAIN_GAUGES$station_key, RAIN_GAUGES$gauge_id
)
flow_cols <- sprintf(
  "AVG(IF(station_key = '%s' AND parameter_key = 'USGS:00060', CAST(value_numeric AS FLOAT64), NULL)) AS flow_%s",
  STATIONS$station_key, STATIONS$station_id
)
hydro <- run_query(sprintf("
SELECT
  TIMESTAMP_SECONDS(DIV(UNIX_SECONDS(observed_at_utc), 900) * 900) AS t,
  %s
FROM %s
WHERE parameter_key IN ('USGS:00045', 'USGS:00060')
  AND value_numeric IS NOT NULL
GROUP BY t
", paste(c(rain_cols, flow_cols), collapse = ",\n  "), fact))

# Regular 15-minute grid so gaps are explicit NA rows.
hydro[, t := as.POSIXct(t, tz = "UTC")]
grid <- data.table(t = seq(min(hydro$t), max(hydro$t), by = 900))
hydro <- hydro[grid, on = "t"]
setkey(hydro, t)
message(sprintf("  %s 15-minute rows", format(nrow(hydro), big.mark = ",")))

# 15-minute water quality for the storm-event analysis -----------------------
# One row per gauge and 15-minute step, one column per parameter. Used by
# observable_dashboard/build_storm_exports.R, not by the Shiny app.
message("Querying 15-minute water quality...")
wq_param_cols <- c(
  turbidity = "USGS:63680", conductance = "USGS:00095", nitrate = "USGS:99133",
  do = "USGS:00300", temp = "USGS:00010", ph = "USGS:00400"
)
wq_15min <- run_query(sprintf("
SELECT
  station_key,
  TIMESTAMP_SECONDS(DIV(UNIX_SECONDS(observed_at_utc), 900) * 900) AS t,
  %s
FROM %s
WHERE station_key IN (%s)
  AND parameter_key IN (%s)
  AND value_numeric IS NOT NULL
GROUP BY 1, 2
",
  paste(sprintf("AVG(IF(parameter_key = '%s', CAST(value_numeric AS FLOAT64), NULL)) AS %s",
                wq_param_cols, names(wq_param_cols)), collapse = ",\n  "),
  fact, quoted(STATIONS$station_key), quoted(wq_param_cols)))
wq_15min[, t := as.POSIXct(t, tz = "UTC")]
setkey(wq_15min, station_key, t)
message(sprintf("  %s 15-minute rows", format(nrow(wq_15min), big.mark = ",")))

saveRDS(wq_daily, file.path(out_dir, "wq_daily.rds"))
saveRDS(hydro, file.path(out_dir, "hydro_15min.rds"))
saveRDS(wq_15min, file.path(out_dir, "wq_15min.rds"))
saveRDS(
  list(
    extracted_at = Sys.time(),
    project = project,
    dataset = dataset,
    first_day = min(wq_daily$day),
    last_day = max(wq_daily$day)
  ),
  file.path(out_dir, "extract_meta.rds")
)
message("Saved caches to ", out_dir)

# Stream lines and basin outline for the map tab -----------------------------
# Pulled from the USGS NLDI service (NHDPlus flowlines). Optional: the app
# still runs without it, showing station markers only.
message("Fetching stream lines and basin outline from USGS NLDI...")
tryCatch({
  suppressPackageStartupMessages({
    library(sf)
    library(nhdplusTools)
  })
  outlet <- list(featureSource = "nwissite", featureID = "USGS-01646000")
  pick_lines <- function(res) {
    if (inherits(res, "sf")) return(res)
    res[[grep("flowlines", names(res))[1]]]
  }
  as_wgs84 <- function(x) st_transform(st_zm(x), 4326)
  geo <- list(
    basin     = as_wgs84(get_nldi_basin(outlet)),
    streams   = as_wgs84(pick_lines(navigate_nldi(outlet, mode = "UT", distance_km = 100))),
    mainstem  = as_wgs84(pick_lines(navigate_nldi(outlet, mode = "UM", distance_km = 100))),
    fetched_at = Sys.time()
  )
  saveRDS(geo, file.path(out_dir, "watershed_geo.rds"))
  message(sprintf("  %d stream segments saved", nrow(geo$streams)))
}, error = function(e) {
  message("  Skipped the map layers: ", conditionMessage(e))
})
