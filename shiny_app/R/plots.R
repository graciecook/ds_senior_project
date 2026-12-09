# Plotly figures for the app. Every chart has one y-scale per panel; rain and
# streamflow are stacked panels on a shared time axis, never a dual axis.

fmt_t <- function(x) format(x, "%Y-%m-%d %H:%M:%S", tz = LOCAL_TZ)

# plotly drops layout shapes set after subplot() at build time, so attach
# them to the built figure instead.
with_shapes <- function(p, shapes) {
  built <- plotly::plotly_build(p)
  built$x$layout$shapes <- shapes
  built
}

standard_traces <- function(p, ind_id, x_range, showlegend = TRUE) {
  refs <- STANDARDS[[ind_id]]
  if (is.null(refs)) return(p)
  dashes <- c("dot", "dash")
  for (j in seq_len(nrow(refs))) {
    p <- p |>
      plotly::add_lines(
        x = x_range, y = rep(refs$value[j], 2), inherit = FALSE,
        name = refs$label[j], legendgroup = refs$label[j], showlegend = showlegend,
        line = list(color = PAL$ink2, width = 1, dash = dashes[j]),
        hoverinfo = "skip"
      )
  }
  p
}

# ---- Tab 1: water quality ---------------------------------------------------

plot_wq_timeseries <- function(d, ind_id, log_y = FALSE) {
  info <- indicator_info(ind_id)
  st <- STATIONS[station_id %in% unique(d$station_id)]
  x_range <- range(d$day)
  digits <- if (ind_id %in% c("conductance")) 0 else 2

  plots <- lapply(seq_len(nrow(st)), function(i) {
    s <- st[i]
    di <- d[station_id == s$station_id]
    di[, hover := ifelse(
      is.na(mean), "no data",
      sprintf("%s: mean %s (low %s, high %s) %s", s$short,
              formatC(mean, format = "f", digits = digits, big.mark = ","),
              formatC(min, format = "f", digits = digits, big.mark = ","),
              formatC(max, format = "f", digits = digits, big.mark = ","), info$unit)
    )]
    # One ribbon per unbroken run of days, so outages show as gaps instead of
    # a band stretched across the missing stretch.
    has_range <- !is.na(di$min) & !is.na(di$max)
    di[, run := cumsum(c(TRUE, diff(has_range) != 0))]
    p <- plotly::plot_ly(di, x = ~day) |>
      plotly::add_ribbons(
        data = di[has_range], ymin = ~min, ymax = ~max, split = ~run,
        showlegend = FALSE, hoverinfo = "skip",
        fillcolor = alpha_hex(s$color, 0.18), line = list(width = 0, color = s$color)
      ) |>
      plotly::add_lines(
        y = ~mean, name = s$short, showlegend = FALSE, text = ~hover,
        line = list(color = s$color, width = 1.4),
        hovertemplate = "%{text}<extra></extra>"
      )
    p <- standard_traces(p, ind_id, x_range, showlegend = i == 1)
    p |> plotly::layout(
      yaxis = ax(type = if (log_y) "log" else "linear", title = list(text = info$unit)),
      annotations = list(panel_title(s$label))
    )
  })

  plotly::subplot(plots, nrows = length(plots), shareX = TRUE, titleY = TRUE,
                  margin = c(0, 0, 0.05, 0.02)) |>
    pl_style(hovermode = "x unified", xaxis = ax(type = "date"))
}

plot_wq_seasonal <- function(d, ind_id, log_y = FALSE) {
  info <- indicator_info(ind_id)
  s <- d[!is.na(mean), .(
    med = stats::median(mean),
    q1 = stats::quantile(mean, 0.25, names = FALSE),
    q3 = stats::quantile(mean, 0.75, names = FALSE),
    n = .N
  ), by = .(station_id, month = data.table::month(day))]
  data.table::setorder(s, station_id, month)

  p <- plotly::plot_ly()
  for (sid in STATIONS$station_id[STATIONS$station_id %in% s$station_id]) {
    st <- station_info(sid)
    ds <- s[station_id == sid]
    p <- p |>
      plotly::add_ribbons(
        data = ds, x = ~month, ymin = ~q1, ymax = ~q3, inherit = FALSE,
        fillcolor = alpha_hex(st$color, 0.12), line = list(width = 0),
        showlegend = FALSE, hoverinfo = "skip"
      ) |>
      plotly::add_trace(
        data = ds, x = ~month, y = ~med, type = "scatter", mode = "lines+markers",
        inherit = FALSE, name = st$short,
        line = list(color = st$color, width = 2),
        marker = list(color = st$color, size = 8, line = list(color = PAL$surface, width = 2)),
        text = ~sprintf("%s, %s: median %s %s (middle half %s–%s; %d days)",
                        st$short, month.abb[month], fmt_num(med), info$unit,
                        fmt_num(q1), fmt_num(q3), n),
        hovertemplate = "%{text}<extra></extra>"
      )
  }
  p <- standard_traces(p, ind_id, c(1, 12))
  p |> pl_style(
    xaxis = ax(tickvals = 1:12, ticktext = month.abb, title = list(text = "")),
    yaxis = ax(type = if (log_y) "log" else "linear", title = list(text = info$unit))
  )
}

plot_wq_box <- function(d, ind_id, log_y = FALSE) {
  info <- indicator_info(ind_id)
  p <- plotly::plot_ly()
  present <- STATIONS[station_id %in% unique(d[!is.na(mean)]$station_id)]
  for (i in seq_len(nrow(present))) {
    st <- present[i]
    p <- p |>
      plotly::add_trace(
        data = d[station_id == st$station_id & !is.na(mean)],
        y = ~mean, x = st$short, type = "box", name = st$short,
        boxpoints = FALSE, showlegend = FALSE,
        fillcolor = alpha_hex(st$color, 0.18),
        line = list(color = st$color, width = 1.5)
      )
  }
  refs <- STANDARDS[[ind_id]]
  shapes <- if (is.null(refs)) list() else lapply(seq_len(nrow(refs)), function(j) {
    y <- if (log_y) log10(refs$value[j]) else refs$value[j]
    list(type = "line", xref = "paper", x0 = 0, x1 = 1, y0 = y, y1 = y,
         line = list(color = PAL$ink2, width = 1, dash = c("dot", "dash")[j]))
  })
  p |> pl_style(
    shapes = shapes,
    xaxis = ax(categoryorder = "array", categoryarray = present$short),
    yaxis = ax(type = if (log_y) "log" else "linear", title = list(text = info$unit)),
    margin = list(l = 64, r = 16, t = 16, b = 40)
  )
}

plot_coverage <- function(wq_sel, expected) {
  cov <- wq_sel[, .(n = sum(n, na.rm = TRUE), days = .N),
                by = .(station_id, indicator, month = as.Date(format(day, "%Y-%m-01")))]
  cov <- expected[cov, on = c("station_id", "indicator")]
  cov[, pct := pmin(100, 100 * n / (days * expected))]
  cov[is.na(pct), pct := 0]

  rows <- data.table::CJ(station_id = STATIONS$station_id, indicator = INDICATORS$indicator, sorted = FALSE)
  rows <- rows[station_id %in% cov$station_id]
  rows[, label := paste(STATIONS$short[match(station_id, STATIONS$station_id)], "·",
                        INDICATORS$label[match(indicator, INDICATORS$indicator)])]
  months <- sort(unique(cov$month))
  z <- matrix(NA_real_, nrow(rows), length(months))
  key_r <- paste(rows$station_id, rows$indicator)
  z[cbind(match(paste(cov$station_id, cov$indicator), key_r), match(cov$month, months))] <- cov$pct

  plotly::plot_ly(
    x = months, y = rows$label, z = z, type = "heatmap",
    zmin = 0, zmax = 100, xgap = 2, ygap = 2,
    colorscale = list(c(0, "#f3f7fd"), c(0.5, "#9ec5f4"), c(0.85, "#3987e5"), c(1, "#1c5cab")),
    colorbar = list(title = list(text = "% received", font = list(size = 11)),
                    ticksuffix = "%", thickness = 10, len = 0.9,
                    tickfont = list(color = PAL$muted, size = 11)),
    hovertemplate = "%{y}<br>%{x|%b %Y}: %{z:.0f}% of expected readings<extra></extra>"
  ) |>
    pl_style(
      xaxis = ax(type = "date", showgrid = FALSE),
      yaxis = ax(autorange = "reversed", showgrid = FALSE, tickfont = list(color = PAL$ink2, size = 11)),
      margin = list(l = 190, r = 16, t = 16, b = 40)
    )
}

# ---- Tab 2: storm identification -------------------------------------------

aggregate_series <- function(time, rain, flow, res_minutes) {
  if (res_minutes == 15) return(data.table::data.table(t = time, rain = rain, flow = flow))
  tz <- time_tz(time)
  size <- res_minutes * 60
  dt <- data.table::data.table(b = floor(as.numeric(time) / size) * size, rain = rain, flow = flow)
  out <- suppressWarnings(dt[, .(
    rain = sum(rain, na.rm = TRUE),
    rain_n = sum(!is.na(rain)),
    flow = max(flow, na.rm = TRUE)
  ), by = b])
  out[rain_n == 0, rain := NA_real_]
  out[!is.finite(flow), flow := NA_real_]
  out[, .(t = as_time(b, tz), rain, flow)]
}

slice_period <- function(time, from, to) {
  tn <- as.numeric(time)
  lo <- findInterval(as.numeric(from), tn, left.open = TRUE) + 1L
  hi <- findInterval(as.numeric(to), tn)
  if (lo > hi) integer() else lo:hi
}

SPIKE_STYLES <- list(
  "Qualifying rain"    = list(symbol = "circle", fill = TRUE),
  "Small rain only"    = list(symbol = "circle-open", fill = FALSE),
  "No rain recorded"   = list(symbol = "x", fill = FALSE),
  "Rain gauge offline" = list(symbol = "diamond-open", fill = FALSE)
)

spike_marker <- function(cls, color) {
  st <- SPIKE_STYLES[[cls]]
  if (cls == "No rain recorded") {
    return(list(symbol = "x", size = 9, color = PAL$ink, line = list(color = PAL$ink, width = 1)))
  }
  if (cls == "Rain gauge offline") {
    return(list(symbol = "diamond-open", size = 9, color = PAL$muted, line = list(color = PAL$muted, width = 1.5)))
  }
  if (st$fill) {
    list(symbol = st$symbol, size = 8, color = color, line = list(color = PAL$surface, width = 1.5))
  } else {
    list(symbol = st$symbol, size = 9, color = color, line = list(color = color, width = 1.5))
  }
}

plot_storm_timeline <- function(hydro, rain, flow, storms, spikes, station_id, from, to) {
  s <- station_info(station_id)
  idx <- slice_period(hydro$t, from, to)
  days <- (as.numeric(to) - as.numeric(from)) / 86400
  res <- if (days <= 45) 15 else if (days <= 400) 60 else 360
  res_label <- c(`15` = "15 min", `60` = "hour", `360` = "6 h")[[as.character(res)]]
  agg <- aggregate_series(hydro$t[idx], rain[idx], flow[idx], res)

  p_rain <- plotly::plot_ly(
    agg, x = ~t, y = ~rain, type = "bar", name = "Rain",
    marker = list(color = PAL$muted),
    hovertemplate = paste0("Rain %{y:.2f} in per ", res_label, "<extra></extra>")
  ) |>
    plotly::layout(yaxis = ax(autorange = "reversed",
                              title = list(text = paste0("Rain (in / ", res_label, ")"))))

  p_flow <- plotly::plot_ly(
    agg, x = ~t, y = ~flow, type = "scatter", mode = "lines",
    name = paste(s$short, "streamflow"),
    line = list(color = s$color, width = 1.2),
    hovertemplate = paste0(s$short, " flow %{y:,.1f} ft³/s<extra></extra>")
  )
  for (cls in names(SPIKE_STYLES)) {
    sp <- spikes[class == cls]
    if (!nrow(sp)) next
    p_flow <- p_flow |>
      plotly::add_markers(
        data = sp, x = ~peak_time, y = ~q_peak, inherit = FALSE,
        name = paste("Flow spike:", tolower(cls)),
        marker = spike_marker(cls, s$color),
        text = ~sprintf("Flow spike, %s<br>Peak %s ft³/s (%s× baseline)<br>Rain in prior 12 h: %s in",
                        tolower(cls), fmt_num(q_peak), fmt_num(ratio), fmt_num(rain_before)),
        hovertemplate = "%{text}<extra></extra>"
      )
  }
  p_flow <- p_flow |>
    plotly::layout(yaxis = ax(type = "log", title = list(text = "Streamflow (ft³/s)")))

  shapes <- lapply(seq_len(nrow(storms)), function(i) {
    r <- storms[i]
    x1 <- max(r$end, r$peak_time, na.rm = TRUE)
    list(
      type = "rect", xref = "x", yref = "paper", layer = "below",
      x0 = fmt_t(r$start), x1 = fmt_t(x1), y0 = 0, y1 = 1,
      fillcolor = if (isTRUE(r$responded)) alpha_hex(s$color, 0.16) else alpha_hex(PAL$muted, 0.16),
      line = list(width = 0)
    )
  })

  plotly::subplot(p_rain, p_flow, nrows = 2, heights = c(0.26, 0.74), shareX = TRUE,
                  titleY = TRUE, margin = 0.03) |>
    pl_style(
      hovermode = "x unified", bargap = 0,
      xaxis = ax(type = "date", range = c(fmt_t(from), fmt_t(to)))
    ) |>
    with_shapes(shapes)
}

plot_storm_scatter <- function(storms, station_id, ratio_threshold) {
  s <- station_info(station_id)
  d <- storms[!is.na(responded)]
  d[, hover := sprintf(
    "%s<br>%s in of rain over %s h<br>Flow rose %s× (%s → %s ft³/s)",
    format(start, "%b %d, %Y %H:%M"), fmt_num(depth), fmt_num(duration_h),
    fmt_num(ratio), fmt_num(q_pre), fmt_num(q_peak)
  )]
  p <- plotly::plot_ly(source = "st_scatter")
  if (nrow(d[responded == TRUE])) {
    p <- p |> plotly::add_markers(
      data = d[responded == TRUE], x = ~depth, y = ~ratio, customdata = ~event_id,
      name = "Flow responded", text = ~hover, hovertemplate = "%{text}<extra></extra>",
      marker = list(color = s$color, size = 9, line = list(color = PAL$surface, width = 1.5))
    )
  }
  if (nrow(d[responded == FALSE])) {
    p <- p |> plotly::add_markers(
      data = d[responded == FALSE], x = ~depth, y = ~ratio, customdata = ~event_id,
      name = "No clear response", text = ~hover, hovertemplate = "%{text}<extra></extra>",
      marker = list(symbol = "circle-open", color = PAL$muted, size = 9,
                    line = list(color = PAL$muted, width = 1.5))
    )
  }
  if (nrow(d)) {
    p <- p |> plotly::add_lines(
      x = range(d$depth), y = rep(ratio_threshold, 2), inherit = FALSE,
      name = sprintf("%s× threshold", fmt_depth(ratio_threshold)),
      line = list(color = PAL$ink2, width = 1, dash = "dot"), hoverinfo = "skip"
    )
  }
  p |>
    pl_style(
      xaxis = ax(type = "log", title = list(text = "Rain depth (in, log scale)"),
                 tickvals = c(0.05, 0.1, 0.25, 0.5, 1, 2, 4),
                 ticktext = c("0.05", "0.1", "0.25", "0.5", "1", "2", "4")),
      yaxis = ax(type = "log", title = list(text = "Peak flow ÷ pre-storm flow"),
                 tickvals = c(1, 2, 5, 10, 20, 50, 100, 200, 500),
                 ticktext = c("1×", "2×", "5×", "10×", "20×", "50×", "100×", "200×", "500×"))
    ) |>
    plotly::event_register("plotly_click")
}

plot_response_rate <- function(rates, station_id) {
  s <- station_info(station_id)
  r <- rates[n > 0]
  plotly::plot_ly(
    r, x = ~bin, y = ~rate * 100, type = "bar", name = "Response rate",
    marker = list(color = s$color, cornerradius = 4),
    text = ~sprintf("%d of %d", k, n), textposition = "outside",
    textfont = list(color = PAL$ink2, size = 11), cliponaxis = FALSE,
    hovertemplate = "%{x}: %{y:.0f}% responded (%{text})<extra></extra>"
  ) |>
    pl_style(
      bargap = 0.35, showlegend = FALSE,
      xaxis = ax(title = list(text = "Rain depth"), showgrid = FALSE),
      yaxis = ax(range = c(0, 112), ticksuffix = "%", title = list(text = "Events with a flow surge")),
      margin = list(l = 64, r = 16, t = 24, b = 40)
    )
}

plot_lag_hist <- function(storms, station_id) {
  s <- station_info(station_id)
  d <- storms[responded == TRUE & !is.na(lag_h)]
  if (!nrow(d)) return(plotly::plotly_empty() |> pl_style())
  med <- stats::median(d$lag_h)
  size <- if (med > 4) 1 else 0.5
  # Show the central 96% so a few long multi-day events don't squash the bars.
  lims <- stats::quantile(d$lag_h, c(0.02, 0.98), names = FALSE)
  lims <- c(floor(lims[1]) - size, ceiling(lims[2]) + size)
  plotly::plot_ly(
    d, x = ~lag_h, type = "histogram", name = "Events",
    xbins = list(start = floor(min(d$lag_h)), size = size),
    marker = list(color = s$color),
    hovertemplate = "%{x} h: %{y} events<extra></extra>"
  ) |>
    pl_style(
      showlegend = FALSE, bargap = 0.08,
      shapes = list(list(type = "line", xref = "x", yref = "paper", x0 = med, x1 = med,
                         y0 = 0, y1 = 1, line = list(color = PAL$ink, width = 1.5))),
      annotations = list(list(x = med, xref = "x", y = 1, yref = "paper", xanchor = "left",
                              yanchor = "top", showarrow = FALSE,
                              text = sprintf(" median %s h", formatC(med, format = "f", digits = 1)),
                              font = list(color = PAL$ink, size = 12))),
      xaxis = ax(title = list(text = "Hours from rain center to peak flow"), range = lims),
      yaxis = ax(title = list(text = "Events")),
      margin = list(l = 56, r = 16, t = 24, b = 40)
    )
}

plot_event_detail <- function(hydro, rain, flow, station_id, current, ratio_threshold) {
  s <- station_info(station_id)
  r <- current$row
  if (current$kind == "storm") {
    from <- r$start - 12 * 3600
    to <- max(r$window_end, r$peak_time, na.rm = TRUE) + 12 * 3600
    band <- c(r$start, r$end)
  } else {
    from <- r$start - 24 * 3600
    to <- r$end + 24 * 3600
    band <- c(r$start, r$end)
  }
  idx <- slice_period(hydro$t, from, to)
  d <- data.table::data.table(t = hydro$t[idx], rain = rain[idx], flow = flow[idx])

  p_rain <- plotly::plot_ly(
    d, x = ~t, y = ~rain, type = "bar", name = "Rain", marker = list(color = PAL$muted),
    hovertemplate = "Rain %{y:.2f} in<extra></extra>"
  ) |>
    plotly::layout(yaxis = ax(autorange = "reversed", title = list(text = "Rain (in / 15 min)")))

  p_flow <- plotly::plot_ly(
    d, x = ~t, y = ~flow, type = "scatter", mode = "lines", name = paste(s$short, "streamflow"),
    line = list(color = s$color, width = 1.8),
    hovertemplate = "Flow %{y:,.2f} ft³/s<extra></extra>"
  )

  annotations <- list()
  if (current$kind == "storm" && !is.na(r$q_pre)) {
    pre_x <- c(r$start - 2 * 3600, r$window_end)
    p_flow <- p_flow |>
      plotly::add_lines(x = pre_x, y = rep(r$q_pre, 2), inherit = FALSE, name = "Pre-storm flow",
                        line = list(color = PAL$ink2, width = 1, dash = "dot"), hoverinfo = "skip") |>
      plotly::add_lines(x = pre_x, y = rep(r$q_pre * ratio_threshold, 2), inherit = FALSE,
                        name = sprintf("Surge threshold (%s×)", fmt_depth(ratio_threshold)),
                        line = list(color = PAL$muted, width = 1, dash = "dash"), hoverinfo = "skip")
  }
  if (!is.na(r$q_peak)) {
    p_flow <- p_flow |>
      plotly::add_markers(x = r$peak_time, y = r$q_peak, inherit = FALSE, name = "Peak",
                          showlegend = FALSE, hoverinfo = "skip",
                          marker = list(color = s$color, size = 10, line = list(color = PAL$surface, width = 2)))
    label <- if (current$kind == "storm") {
      sprintf("Peak %s ft³/s<br>%s h %s rain center", fmt_num(r$q_peak),
              formatC(abs(r$lag_h), format = "f", digits = 1),
              if (r$lag_h < 0) "before" else "after")
    } else {
      sprintf("Peak %s ft³/s<br>%s× baseline", fmt_num(r$q_peak), fmt_num(r$ratio))
    }
    # Put the label on whichever side of the peak has more room.
    on_right <- (as.numeric(r$peak_time) - as.numeric(from)) / (as.numeric(to) - as.numeric(from)) < 0.5
    annotations <- list(list(
      x = fmt_t(r$peak_time), y = r$q_peak, xref = "x", yref = "y2", text = label,
      showarrow = TRUE, arrowhead = 0, arrowcolor = PAL$muted,
      ax = if (on_right) 40 else -40, ay = -10,
      xanchor = if (on_right) "left" else "right", align = if (on_right) "left" else "right",
      font = list(color = PAL$ink, size = 12), bgcolor = alpha_hex(PAL$surface, 0.85)
    ))
  }
  p_flow <- p_flow |> plotly::layout(yaxis = ax(title = list(text = "Streamflow (ft³/s)"), rangemode = "tozero"))

  plotly::subplot(p_rain, p_flow, nrows = 2, heights = c(0.3, 0.7), shareX = TRUE,
                  titleY = TRUE, margin = 0.03) |>
    pl_style(
      hovermode = "x unified", bargap = 0.1, annotations = annotations,
      # Fixed range: plotly's autorange would otherwise stretch to fit the label.
      xaxis = ax(type = "date", range = c(fmt_t(from), fmt_t(to))),
      legend = list(orientation = "h", x = 0, xanchor = "left", y = -0.12, yanchor = "top",
                    font = list(size = 11, color = PAL$ink2)),
      margin = list(l = 64, r = 16, t = 16, b = 40)
    ) |>
    with_shapes(list(list(
      type = "rect", xref = "x", yref = "paper", layer = "below",
      x0 = fmt_t(band[1]), x1 = fmt_t(band[2]), y0 = 0, y1 = 1,
      fillcolor = alpha_hex(s$color, 0.10), line = list(width = 0)
    )))
}
