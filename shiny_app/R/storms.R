# Storm-event identification from rainfall and streamflow.
#
# 1. Rain events: wet 15-minute intervals are grouped until a dry spell of at
#    least `miet_hours` (minimum inter-event time) separates them.
# 2. Flow response: for each rain event, the peak flow between rain start and
#    `response_hours` after rain ends (capped at the next event's start),
#    relative to the median flow in the `pre_hours` before rain started.
#    An event "responded" when peak / pre-storm flow >= `ratio_threshold`.
# 3. Flow spikes: periods when flow is at least `ratio_threshold` times its
#    running 24-hour minimum, found WITHOUT looking at rain. Checking which
#    spikes had rain before them shows storms the rain-first method misses.

STEP_MINUTES <- 15

as_time <- function(x, tz) as.POSIXct(x, origin = "1970-01-01", tz = tz)
time_tz <- function(time) attr(time, "tzone") %||% "UTC"

watershed_rain <- function(hydro, gauge = c("mean", "glade", "churchill")) {
  gauge <- match.arg(gauge)
  switch(
    gauge,
    glade = hydro$rain_glade,
    churchill = hydro$rain_churchill,
    mean = {
      r <- rowMeans(cbind(hydro$rain_glade, hydro$rain_churchill), na.rm = TRUE)
      r[is.nan(r)] <- NA_real_
      r
    }
  )
}

find_rain_events <- function(time, rain, miet_hours = 6, step_minutes = STEP_MINUTES) {
  tz <- time_tz(time)
  rain[is.na(rain)] <- 0
  wet <- which(rain > 0)
  if (!length(wet)) {
    return(data.table(
      event_id = integer(), start = as_time(numeric(), tz), end = as_time(numeric(), tz),
      depth = numeric(), peak_intensity = numeric(), centroid = as_time(numeric(), tz),
      duration_h = numeric()
    ))
  }

  step_s <- step_minutes * 60
  t <- as.numeric(time[wet])
  dry_hours <- c(Inf, diff(t) / 3600 - step_minutes / 60)
  cluster <- cumsum(dry_hours >= miet_hours)

  ev <- data.table(cluster = cluster, t = t, r = rain[wet])[, .(
    start = min(t),
    end = max(t) + step_s,
    depth = sum(r),
    peak_intensity = max(r) * 60 / step_minutes,
    centroid = sum((t + step_s / 2) * r) / sum(r)
  ), by = cluster]

  ev[, duration_h := (end - start) / 3600]
  ev[, `:=`(start = as_time(start, tz), end = as_time(end, tz), centroid = as_time(centroid, tz))]
  ev[, cluster := NULL]
  ev[, event_id := seq_len(.N)]
  setcolorder(ev, "event_id")
  ev[]
}

measure_flow_response <- function(events, time, flow, pre_hours = 2, response_hours = 12,
                                  ratio_threshold = 2, min_coverage = 0.5) {
  tz <- time_tz(time)
  ev <- copy(events)
  if (!nrow(ev)) {
    empty_t <- as_time(numeric(), tz)
    ev[, `:=`(q_pre = numeric(), q_peak = numeric(), peak_time = empty_t,
              window_end = empty_t, ratio = numeric(), lag_h = numeric(),
              responded = logical())]
    return(ev[])
  }

  tn <- as.numeric(time)
  start <- as.numeric(ev$start)
  end <- as.numeric(ev$end)
  next_start <- c(start[-1], Inf)
  win_end <- pmin(end + response_hours * 3600, next_start)

  first_at_or_after <- function(v) findInterval(v, tn, left.open = TRUE) + 1L
  last_at_or_before <- function(v) findInterval(v, tn)
  last_before <- function(v) findInterval(v, tn, left.open = TRUE)

  pre_lo <- first_at_or_after(start - pre_hours * 3600)
  pre_hi <- last_before(start)
  win_lo <- first_at_or_after(start)
  win_hi <- last_at_or_before(win_end)

  res <- vapply(seq_len(nrow(ev)), function(i) {
    q_pre <- if (pre_lo[i] <= pre_hi[i]) {
      stats::median(flow[pre_lo[i]:pre_hi[i]], na.rm = TRUE)
    } else {
      NA_real_
    }
    if (win_lo[i] > win_hi[i]) return(c(q_pre, NA_real_, NA_real_))
    seg <- flow[win_lo[i]:win_hi[i]]
    if (all(is.na(seg)) || mean(!is.na(seg)) < min_coverage) {
      return(c(q_pre, NA_real_, NA_real_))
    }
    k <- which.max(seg)
    c(q_pre, seg[k], tn[win_lo[i] + k - 1L])
  }, numeric(3))

  ev[, `:=`(
    q_pre = res[1, ],
    q_peak = res[2, ],
    peak_time = as_time(res[3, ], tz),
    window_end = as_time(win_end, tz)
  )]
  ev[, ratio := q_peak / pmax(q_pre, 1e-6)]
  ev[, lag_h := (as.numeric(peak_time) - as.numeric(centroid)) / 3600]
  ev[, responded := ratio >= ratio_threshold]
  ev[]
}

find_flow_spikes <- function(time, flow, ratio_threshold = 2, baseline_hours = 24,
                             merge_hours = 6, step_minutes = STEP_MINUTES) {
  tz <- time_tz(time)
  empty <- data.table(
    spike_id = integer(), start = as_time(numeric(), tz), end = as_time(numeric(), tz),
    peak_time = as_time(numeric(), tz), q_base = numeric(), q_peak = numeric(),
    ratio = numeric()
  )
  k <- as.integer(round(baseline_hours * 60 / step_minutes))
  # partial = TRUE so the first day of the record still gets a baseline
  base <- data.table::frollmin(flow, k, align = "right", na.rm = TRUE, partial = TRUE)
  base[!is.finite(base) | base <= 0] <- NA_real_

  idx <- which(!is.na(flow) & !is.na(base) & flow / base >= ratio_threshold)
  if (!length(idx)) return(empty)

  tn <- as.numeric(time)
  gap_h <- c(Inf, diff(tn[idx]) / 3600 - step_minutes / 60)
  grp <- cumsum(gap_h >= merge_hours)
  runs <- data.table(grp = grp, i = idx)[, .(i_start = min(i), i_end = max(i)), by = grp]
  i_peak <- mapply(function(a, b) a - 1L + which.max(flow[a:b]), runs$i_start, runs$i_end)

  out <- data.table(
    spike_id = seq_len(nrow(runs)),
    start = as_time(tn[runs$i_start], tz),
    end = as_time(tn[runs$i_end] + step_minutes * 60, tz),
    peak_time = as_time(tn[i_peak], tz),
    q_base = base[runs$i_start],
    q_peak = flow[i_peak]
  )
  out[, ratio := q_peak / q_base]
  out[]
}

classify_flow_spikes <- function(spikes, time, rain, min_depth, lookback_hours = 12) {
  sp <- copy(spikes)
  if (!nrow(sp)) {
    sp[, `:=`(rain_before = numeric(), rain_coverage = numeric(),
              class = character(), winter = logical())]
    return(sp[])
  }
  tn <- as.numeric(time)
  filled <- rain
  filled[is.na(filled)] <- 0
  cum_rain <- c(0, cumsum(filled))
  cum_obs <- c(0, cumsum(!is.na(rain)))

  lo <- findInterval(as.numeric(sp$start) - lookback_hours * 3600, tn, left.open = TRUE) + 1L
  hi <- findInterval(as.numeric(sp$peak_time), tn)
  sp[, rain_before := cum_rain[hi + 1L] - cum_rain[lo]]
  sp[, rain_coverage := (cum_obs[hi + 1L] - cum_obs[lo]) / pmax(hi - lo + 1L, 1L)]
  sp[, class := fcase(
    rain_coverage < 0.5, "Rain gauge offline",
    rain_before >= min_depth - 1e-9, "Qualifying rain",
    rain_before >= 0.01, "Small rain only",
    default = "No rain recorded"
  )]
  sp[, winter := data.table::month(peak_time) %in% c(12, 1, 2, 3)]
  sp[]
}

season_of <- function(time) {
  m <- data.table::month(time)
  fcase(
    m %in% c(12, 1, 2), "Winter",
    m %in% 3:5, "Spring",
    m %in% 6:8, "Summer",
    default = "Fall"
  )
}

fmt_depth <- function(x) sub("\\.?0+$", "", formatC(x, format = "f", digits = 2))

response_by_depth <- function(storms, min_depth) {
  s <- storms[!is.na(responded)]
  cuts <- c(0.5, 1, 2)
  edges <- sort(unique(c(min_depth, cuts[cuts > min_depth + 1e-9])))
  breaks <- c(edges, Inf)
  labels <- vapply(seq_along(edges), function(i) {
    if (is.infinite(breaks[i + 1])) {
      sprintf("≥ %s in", fmt_depth(breaks[i]))
    } else {
      sprintf("%s–%s in", fmt_depth(breaks[i]), fmt_depth(breaks[i + 1]))
    }
  }, character(1))
  s[, bin := cut(depth, breaks, labels = labels, right = FALSE)]
  out <- s[, .(n = .N, k = sum(responded)), by = bin]
  out <- out[data.table(bin = factor(labels, levels = labels)), on = "bin"]
  out[is.na(n), `:=`(n = 0L, k = 0L)]
  out[, rate := fifelse(n > 0, k / n, NA_real_)]
  out[]
}
