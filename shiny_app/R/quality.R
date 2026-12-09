# Water-quality standards, daily compliance, and the scorecard.
#
# Virginia water quality criteria for Class III nontidal waters (Coastal and
# Piedmont zones), 9VAC25-260-50. Turbidity and specific conductance have no
# numeric Virginia criteria for these streams, so they are shown for context only.

STANDARDS <- list(
  do = data.table::data.table(
    label = c("Minimum 4.0 mg/L (any time)", "Daily average 5.0 mg/L"),
    value = c(4, 5)
  ),
  ph = data.table::data.table(
    label = c("Minimum pH 6.0", "Maximum pH 9.0"),
    value = c(6, 9)
  ),
  temp = data.table::data.table(
    label = "Maximum 32 °C",
    value = 32
  )
)

STANDARD_SOURCE <- "Virginia criteria for Class III nontidal streams (9VAC25-260-50)."

daily_compliance <- function(wq) {
  w <- data.table::dcast(
    wq[indicator %in% c("do", "ph", "temp")],
    station_id + day ~ indicator,
    value.var = c("mean", "min", "max")
  )
  w[, `:=`(
    do_ok = min_do >= 4 & mean_do >= 5,
    ph_ok = min_ph >= 6 & max_ph <= 9,
    temp_ok = max_temp <= 32
  )]
  w[, all_ok := do_ok & ph_ok & temp_ok]
  w[]
}

# Typical readings per series, used to turn counts into percent coverage.
expected_daily_counts <- function(wq) {
  wq[n > 0, .(expected = stats::median(as.numeric(n))), by = .(station_id, indicator)]
}

indicator_scorecard <- function(wq_sel, comp_sel) {
  stats <- wq_sel[!is.na(mean), .(
    days = .N,
    median = stats::median(mean),
    p05 = stats::quantile(mean, 0.05, names = FALSE),
    p95 = stats::quantile(mean, 0.95, names = FALSE),
    lowest = min(min),
    highest = max(max)
  ), by = .(station_id, indicator)]

  ok <- data.table::melt(
    comp_sel[, .(station_id, do = do_ok, ph = ph_ok, temp = temp_ok)],
    id.vars = "station_id", variable.name = "indicator", value.name = "ok",
    variable.factor = FALSE
  )[, .(pct_ok = mean(ok, na.rm = TRUE), days_failed = sum(!ok, na.rm = TRUE)),
    by = .(station_id, indicator)]
  ok[is.nan(pct_ok), pct_ok := NA_real_]

  out <- ok[stats, on = .(station_id, indicator)]
  out <- STATIONS[, .(station_id, Station = short, s_ord = .I)][out, on = "station_id"]
  out <- INDICATORS[, .(indicator, Indicator = label, unit, ord = .I)][out, on = "indicator"]
  data.table::setorder(out, ord, s_ord)

  out[, .(
    Indicator = paste0(Indicator, " (", unit, ")"),
    Station,
    `Days with data` = formatC(days, big.mark = ","),
    `Typical day (median)` = fmt_num(median),
    `Usual range (5th–95th pct)` = paste(fmt_num(p05), "–", fmt_num(p95)),
    `Lowest / highest reading` = paste(fmt_num(lowest), "/", fmt_num(highest)),
    `Days meeting standard` = ifelse(
      is.na(pct_ok), "No standard",
      sprintf("%s (%s failed)", fmt_pct(pct_ok, 1), formatC(days_failed, big.mark = ","))
    )
  )]
}
