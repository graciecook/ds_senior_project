# Station, indicator, and cache-loading helpers shared by the app and
# prepare_data.R.

LOCAL_TZ <- "America/New_York"

STATIONS <- data.table::data.table(
  station_key = c("USGS:USGS-01645704", "USGS:USGS-01645762", "USGS:USGS-01646000"),
  station_id  = c("fox_lake", "south_fork", "great_falls"),
  short       = c("Fox Lake", "South Fork", "Great Falls"),
  label       = c(
    "Difficult Run above Fox Lake, Fairfax (upstream)",
    "South Fork Little Difficult Run, Vienna (tributary)",
    "Difficult Run near Great Falls (outlet)"
  ),
  # Reference categorical slots 1-3 (validated all-pairs for colorblind safety)
  color       = c("#2a78d6", "#eb6834", "#1baf7a"),
  usgs_id     = c("01645704", "01645762", "01646000"),
  drainage_sq_mi = c(5.49, 2.71, 57.8),
  # Decimal coordinates (NAD83) from the USGS site records
  lat         = c(38.884695, 38.908889, 38.975943),
  lon         = c(-77.332429, -77.338263, -77.245814)
)

RAIN_GAUGES <- data.table::data.table(
  station_key = c("USGS:USGS-385536077204401", "USGS:USGS-385655077112201"),
  gauge_id    = c("glade", "churchill"),
  label       = c("Glade Recreation Area, Reston", "Churchill Road Park, McLean"),
  usgs_id     = c("385536077204401", "385655077112201"),
  # Decoded from the site IDs (DDMMSS latitude + DDDMMSS longitude)
  lat         = c(38.926667, 38.948611),
  lon         = c(-77.345556, -77.189444)
)

INDICATORS <- data.table::data.table(
  parameter_key = c("USGS:00300", "USGS:00400", "USGS:00010",
                    "USGS:63680", "USGS:00095", "USGS:00060"),
  indicator     = c("do", "ph", "temp", "turbidity", "conductance", "flow"),
  label         = c("Dissolved oxygen", "pH", "Water temperature",
                    "Turbidity", "Specific conductance", "Streamflow"),
  unit          = c("mg/L", "pH units", "°C", "FNU", "µS/cm", "ft³/s"),
  log_default   = c(FALSE, FALSE, FALSE, TRUE, TRUE, TRUE),
  about         = c(
    "Oxygen available to fish and stream insects. Higher is healthier. Virginia requires at least 4.0 mg/L at all times and a daily average of at least 5.0 mg/L.",
    "Acidity of the water. Virginia requires pH between 6.0 and 9.0.",
    "Warm water holds less oxygen and stresses aquatic life. Virginia's maximum for this stream class is 32 °C.",
    "Cloudiness from suspended sediment. It spikes when storms wash soil into the stream. Virginia has no numeric turbidity standard for streams.",
    "Dissolved salts in the water. Winter spikes come from road salt. Virginia has no numeric standard for conductance.",
    "Volume of water passing the gauge. Not a quality measure, but context for every other indicator."
  )
)

indicator_info <- function(id) INDICATORS[INDICATORS$indicator == id]
station_info <- function(id) STATIONS[STATIONS$station_id == id]

load_app_data <- function(data_dir = "data") {
  paths <- file.path(data_dir, c("wq_daily.rds", "hydro_15min.rds", "extract_meta.rds"))
  missing <- paths[!file.exists(paths)]
  if (length(missing)) {
    stop(
      "Missing cached data: ", paste(basename(missing), collapse = ", "),
      ". Run `Rscript shiny_app/prepare_data.R` from the repository root first.",
      call. = FALSE
    )
  }

  wq <- data.table::as.data.table(readRDS(paths[1]))
  hydro <- data.table::as.data.table(readRDS(paths[2]))
  meta <- readRDS(paths[3])

  wq <- STATIONS[, .(station_key, station_id)][wq, on = "station_key", nomatch = NULL]
  wq <- INDICATORS[, .(parameter_key, indicator)][wq, on = "parameter_key", nomatch = NULL]
  wq[, c("station_key", "parameter_key") := NULL]

  # The extract window is in UTC, so the first and last local days can be
  # partial (e.g. only 7 p.m. to midnight). Drop boundary days with less than
  # half a normal day's readings.
  per_day <- wq[, .(n = sum(n)), by = day][order(day)]
  full_days <- per_day[n >= 0.5 * stats::median(per_day$n), day]
  wq <- wq[day >= min(full_days) & day <= max(full_days)]

  # Complete daily grid so plotted lines break across sensor outages.
  grid <- data.table::CJ(
    station_id = STATIONS$station_id,
    indicator  = INDICATORS$indicator,
    day        = seq(min(wq$day), max(wq$day), by = "day")
  )
  wq <- wq[grid, on = c("station_id", "indicator", "day")]
  data.table::setkey(wq, station_id, indicator, day)

  attr(hydro$t, "tzone") <- LOCAL_TZ

  # Optional: stream lines and basin outline for the map tab.
  geo_path <- file.path(data_dir, "watershed_geo.rds")
  geo <- if (file.exists(geo_path)) readRDS(geo_path) else NULL

  list(wq = wq, hydro = hydro, meta = meta, geo = geo)
}
