# Plain-language summary of whether storm events are identifiable with the
# current settings. Every number is computed from the selected data.

storm_diagnosis <- function(storms, spikes, rates, station_short, min_depth, ratio_threshold) {
  valid <- storms[!is.na(responded)]
  n <- nrow(valid)
  if (n < 5) {
    return(htmltools::div(
      class = "diagnosis",
      htmltools::p(class = "diagnosis-verdict", "Not enough rain events in this period to judge."),
      htmltools::p("Widen the period or lower the minimum rain depth.")
    ))
  }

  k <- sum(valid$responded)
  pct <- k / n
  verdict <- if (pct >= 0.8) {
    sprintf("Yes. Storms are clearly identifiable at %s with these settings.", station_short)
  } else if (pct >= 0.6) {
    sprintf("Mostly. Most storms show up at %s, but a sizable share do not.", station_short)
  } else {
    sprintf("Not reliably. Fewer than 60%% of rain events produce a clear surge at %s.", station_short)
  }

  bullets <- list()
  excluded <- nrow(storms) - n
  bullets[[length(bullets) + 1]] <- sprintf(
    "%d of %d rain events of at least %s in (%s) raised streamflow to %s× or more of its pre-storm level.%s",
    k, n, fmt_depth(min_depth), fmt_pct(pct), fmt_depth(ratio_threshold),
    if (excluded > 0) sprintf(" %d more had no flow data and are excluded.", excluded) else ""
  )

  good <- rates[n >= 3]
  if (nrow(good)) {
    reliable <- which(rev(cumprod(rev(good$rate >= 0.9))) == 1)
    if (length(reliable)) {
      first <- good[min(reliable)]
      all_hit <- all(good[min(reliable):.N]$rate == 1)
      bullets[[length(bullets) + 1]] <- sprintf(
        "Response is %s from the %s bin upward.",
        if (all_hit) "certain (every event responded)" else "reliable (at least 90% responded)",
        as.character(first$bin)
      )
    } else {
      bullets[[length(bullets) + 1]] <- "No rain-depth bin reaches a 90% response rate."
    }
  }

  lags <- valid[responded == TRUE]$lag_h
  if (length(lags) >= 3) {
    q <- stats::quantile(lags, c(0.25, 0.5, 0.75), names = FALSE)
    bullets[[length(bullets) + 1]] <- sprintf(
      "Flow peaks a median %s h after the rain's center of mass (middle half of events: %s–%s h).",
      formatC(q[2], format = "f", digits = 1), formatC(q[1], format = "f", digits = 1),
      formatC(q[3], format = "f", digits = 1)
    )
  }

  rho <- suppressWarnings(stats::cor(valid$depth, valid$ratio, method = "spearman"))
  if (is.finite(rho)) {
    strength <- if (abs(rho) >= 0.6) "strongly" else if (abs(rho) >= 0.3) "moderately" else "weakly"
    bullets[[length(bullets) + 1]] <- sprintf(
      "More rain means a bigger surge, %s so (Spearman ρ = %s between rain depth and flow rise).",
      strength, formatC(rho, format = "f", digits = 2)
    )
  }

  by_season <- valid[, .(n = .N, rate = mean(responded)), by = .(season = season_of(start))][n >= 5]
  if (nrow(by_season) >= 2) {
    low <- by_season[which.min(rate)]
    if (low$rate < pct - 0.05) {
      why <- switch(
        low$season,
        Summer = " Dry soils and full tree canopy absorb more of a summer storm.",
        Winter = " Winter precipitation can fall as snow and reach the stream later as melt.",
        ""
      )
      bullets[[length(bullets) + 1]] <- sprintf(
        "%s is the weakest season: %s of %d events responded.%s",
        low$season, fmt_pct(low$rate), low$n, why
      )
    }
  }

  if (nrow(spikes)) {
    tab <- spikes[, .N, by = class]
    count <- function(cls) if (cls %in% tab$class) tab[class == cls]$N else 0L
    no_rain <- count("No rain recorded")
    no_rain_winter <- nrow(spikes[class == "No rain recorded" & winter == TRUE])
    offline <- count("Rain gauge offline")
    bullets[[length(bullets) + 1]] <- sprintf(
      "Checked the other way: %d flow spikes were found from flow alone. %d (%s) followed qualifying rain, %d followed only light rain, and %d had no rain recorded%s.%s",
      nrow(spikes), count("Qualifying rain"), fmt_pct(count("Qualifying rain") / nrow(spikes)),
      count("Small rain only"), no_rain,
      if (no_rain > 0) {
        sprintf(" (%d in Dec–Mar, consistent with snowmelt or a frozen rain gauge; the rest may be storms that missed both rain gauges, or small wobbles when base flow is very low)",
                no_rain_winter)
      } else "",
      if (offline > 0) sprintf(" %d happened while the rain gauge was offline.", offline) else ""
    )
    small <- count("Small rain only")
    if (small / nrow(spikes) >= 0.15) {
      bullets[[length(bullets) + 1]] <- sprintf(
        "%s of flow spikes followed rain lighter than %s in. Paved urban areas send even small storms straight to the stream, so a lower minimum depth would count these as storms too.",
        fmt_pct(small / nrow(spikes)), fmt_depth(min_depth)
      )
    }
  }

  htmltools::div(
    class = "diagnosis",
    htmltools::p(class = "diagnosis-verdict", verdict),
    htmltools::tags$ul(lapply(bullets, htmltools::tags$li))
  )
}
