# Flow-based storm-event detection and per-event metrics on a regular
# 15-minute grid. Used by observable_dashboard/build_storm_exports.R.
#
# Event definition, applied to each gauge separately:
#   1. Baseline: median flow over the previous 24 hours.
#   2. Rise: flow reaches `rise_ratio` times that baseline.
#   3. Peaks: within each rise, a new peak begins only after flow has given
#      back at least `split_drop` (half) of the previous rise and then risen
#      `rise_ratio` times from that low point.
#   4. Merge: consecutive peaks form one event when they are less than
#      `merge_hours` apart, or when flow never gave back half of the earlier
#      rise between them. `n_peaks` counts the distinct peaks in the event.
#   5. Start: the lowest flow in the `backtrack_hours` before the rise, where
#      it began. Pre-event flow is the median of the 24 hours before the start.
#   6. End: the first time after the last peak that flow is back within
#      `end_tolerance` of pre-event flow, or the step before the next event
#      starts, or `max_recession_hours` after the last peak, whichever is first.
#   7. Qualify: the peak exceeds the gauge's 90th (or 95th) percentile of
#      15-minute flow for that calendar month.
#
# All positions are row indices into the 15-minute grid.

suppressPackageStartupMessages(library(data.table))

STEP_SECONDS <- 900
STEPS_PER_HOUR <- 3600 / STEP_SECONDS
SQ_MILE_FT2 <- 5280^2

# Median of the `hours` before each step (the step itself excluded). NA when
# less than half of that window has data.
trailing_median <- function(x, hours = 24) {
  k <- as.integer(hours * STEPS_PER_HOUR)
  med <- frollapply(x, k, function(w) stats::median(w, na.rm = TRUE), align = "right")
  obs <- frollsum(as.numeric(!is.na(x)), k, align = "right")
  med[is.na(obs) | obs < k / 2] <- NA_real_
  shift(med, 1L)
}

# Candidate peaks. Runs of steps where flow >= rise_ratio x baseline are found
# first (gaps of up to `bridge_steps` bridged). The search extends a few hours
# past each run, because a slow rise can lift the 24-hour median and end the
# run before flow tops out. Inside a run, a new candidate begins only after
# flow gives back `split_drop` of the current rise (peak minus the low point
# the rise started from) and then rises `rise_ratio` times from its low point.
# `q_floor` is that starting low point.
find_candidate_peaks <- function(flow, base, rise_ratio, split_drop, bridge_steps = 4L,
                                 peak_extend_hours = 3, backtrack_hours = 6) {
  empty <- data.table(i_first = integer(), i_peak = integer(), q_floor = numeric())
  trig <- which(!is.na(flow) & !is.na(base) & base > 0 & flow >= rise_ratio * base)
  if (!length(trig)) return(empty)
  grp <- cumsum(c(TRUE, diff(trig) > bridge_steps + 1L))
  runs <- data.table(i = trig, grp = grp)[, .(i_first = min(i), i_last = max(i)), by = grp]
  next_first <- c(runs$i_first[-1], length(flow) + 1L)
  search_end <- pmin(runs$i_last + as.integer(peak_extend_hours * STEPS_PER_HOUR), next_first - 1L,
                     length(flow))

  back <- as.integer(backtrack_hours * STEPS_PER_HOUR)
  firsts <- integer()
  peaks <- integer()
  floors <- numeric()
  for (r in seq_len(nrow(runs))) {
    a <- runs$i_first[r]
    rising <- TRUE
    top <- a
    seg_first <- a
    floor_q <- min(flow[max(1L, a - back):a], na.rm = TRUE)
    trough <- Inf
    for (j in a:search_end[r]) {
      v <- flow[j]
      if (is.na(v)) next
      if (rising) {
        if (v > flow[top]) top <- j
        if (v <= floor_q + split_drop * (flow[top] - floor_q)) {
          firsts <- c(firsts, seg_first)
          peaks <- c(peaks, top)
          floors <- c(floors, floor_q)
          rising <- FALSE
          trough <- v
        }
      } else {
        trough <- min(trough, v)
        if (v >= rise_ratio * trough) {
          rising <- TRUE
          top <- j
          seg_first <- j
          floor_q <- trough
        }
      }
    }
    if (rising) {
      firsts <- c(firsts, seg_first)
      peaks <- c(peaks, top)
      floors <- c(floors, floor_q)
    }
  }
  data.table(i_first = firsts, i_peak = peaks, q_floor = floors)
}

# Number of distinct peaks in a hydrograph segment: a peak counts once flow
# has risen `ratio` times above the lowest point since the previous peak, and
# the next can only start after flow falls back by the same factor.
count_peaks <- function(seg, ratio) {
  seg <- seg[!is.na(seg)]
  if (!length(seg)) return(0L)
  peaks <- 0L
  armed <- TRUE
  trough <- seg[1]
  top <- seg[1]
  for (v in seg) {
    if (armed) {
      trough <- min(trough, v)
      if (v >= ratio * trough) {
        peaks <- peaks + 1L
        armed <- FALSE
        top <- v
      }
    } else {
      top <- max(top, v)
      if (v <= top / ratio) {
        armed <- TRUE
        trough <- v
      }
    }
  }
  max(peaks, 1L)
}

detect_flow_events <- function(flow, rise_ratio = 1.5, split_drop = 0.5, merge_hours = 6,
                               end_tolerance = 0.2, backtrack_hours = 6,
                               max_recession_hours = 72, baseline_hours = 24, base = NULL) {
  empty <- data.table(
    i_start = integer(), i_peak = integer(), i_last_peak = integer(), i_end = integer(),
    n_peaks = integer(), end_reason = character(), q_pre = numeric(), q_peak = numeric()
  )
  n <- length(flow)
  if (is.null(base)) base <- trailing_median(flow, baseline_hours)
  cand <- find_candidate_peaks(flow, base, rise_ratio, split_drop)
  if (!nrow(cand)) return(empty)

  # A candidate starts a new event only if it is at least merge_hours after the
  # previous one and, in between, flow gave back split_drop of the previous rise.
  new_event <- rep(TRUE, nrow(cand))
  for (j in seq_len(nrow(cand))[-1]) {
    a <- cand$i_peak[j - 1L]
    b <- cand$i_peak[j]
    floor_q <- cand$q_floor[j - 1L]
    real_drop <- min(flow[a:b], na.rm = TRUE) <= floor_q + split_drop * (flow[a] - floor_q)
    new_event[j] <- (b - a) / STEPS_PER_HOUR >= merge_hours && real_drop
  }
  cand[, event := cumsum(new_event)]
  ev <- cand[, .(
    i_first = min(i_first),
    i_peak = i_peak[which.max(flow[i_peak])],
    i_last_peak = max(i_peak)
  ), by = event]
  ev[, event := NULL]

  # Start: lowest flow shortly before the rise, after the previous event's last peak.
  back <- as.integer(backtrack_hours * STEPS_PER_HOUR)
  prev_last_peak <- c(0L, head(ev$i_last_peak, -1L))
  ev[, i_start := mapply(function(f, p) {
    lo <- max(p + 1L, f - back, 1L)
    seg <- flow[lo:f]
    f + 1L - which.min(rev(seg)) # the latest low point, where the rise began
  }, i_first, prev_last_peak)]
  ev[, q_pre := fifelse(is.na(base[i_start]), base[i_first], base[i_start])]
  ev[, q_peak := flow[i_peak]]

  # End: back near pre-event flow, the next event, or the recession cap.
  next_start <- c(ev$i_start[-1], n + 1L)
  cap_steps <- as.integer(max_recession_hours * STEPS_PER_HOUR)
  i_end <- integer(nrow(ev))
  end_reason <- character(nrow(ev))
  for (k in seq_len(nrow(ev))) {
    lp <- ev$i_last_peak[k]
    limit <- min(next_start[k] - 1L, lp + cap_steps, n)
    hit <- if (limit > lp) which(flow[(lp + 1L):limit] <= (1 + end_tolerance) * ev$q_pre[k])[1] else NA
    if (!is.na(hit)) {
      i_end[k] <- lp + hit
      end_reason[k] <- "Returned to baseflow"
    } else if (next_start[k] - 1L <= min(lp + cap_steps, n)) {
      i_end[k] <- max(lp, next_start[k] - 1L)
      end_reason[k] <- if (next_start[k] > n) "End of record" else "Next event began"
    } else {
      i_end[k] <- min(lp + cap_steps, n)
      end_reason[k] <- if (lp + cap_steps >= n) "End of record" else "Still elevated"
    }
  }
  ev[, `:=`(i_end = i_end, end_reason = end_reason)]
  ev[, n_peaks := mapply(function(s, e) count_peaks(flow[s:e], rise_ratio), i_start, i_end)]
  ev[, i_first := NULL]
  setcolorder(ev, names(empty))
  ev[]
}

# Calendar-month flow percentiles for one gauge. `month` is 1-12.
monthly_flow_percentiles <- function(month, flow, probs = c(0.90, 0.95)) {
  dt <- data.table(month = month, flow = flow)[!is.na(flow)]
  out <- dt[, as.list(stats::quantile(flow, probs, names = FALSE)), by = month]
  setnames(out, c("month", sprintf("p%02d", round(probs * 100))))
  setorder(out, month)
  out[]
}

# Percentile rank of each value within its calendar month's flow distribution.
percentile_in_month <- function(value, value_month, month, flow) {
  keep <- !is.na(flow)
  sorted <- lapply(split(flow[keep], month[keep]), sort)
  vapply(seq_along(value), function(k) {
    s <- sorted[[as.character(value_month[k])]]
    if (is.null(s) || is.na(value[k])) return(NA_real_)
    findInterval(value[k], s) / length(s)
  }, numeric(1))
}

# Rainfall before and during each event. `rain` is depth per 15-minute step (in).
rain_metrics <- function(ev, rain, lead_hours = 12, antecedent_days = 7) {
  filled <- fifelse(is.na(rain), 0, rain)
  cum <- c(0, cumsum(filled))
  obs <- c(0, cumsum(!is.na(rain)))
  one_hour <- frollsum(filled, STEPS_PER_HOUR, align = "right")
  lead <- as.integer(lead_hours * STEPS_PER_HOUR)
  ante <- as.integer(antecedent_days * 24 * STEPS_PER_HOUR)

  rbindlist(lapply(seq_len(nrow(ev)), function(k) {
    lo <- max(1L, ev$i_start[k] - lead)
    hi <- ev$i_last_peak[k]
    total <- cum[hi + 1L] - cum[lo]
    centroid <- if (total > 0) sum((lo:hi) * filled[lo:hi]) / total else NA_real_
    a_lo <- max(1L, lo - ante)
    data.table(
      rain_total = total,
      rain_peak_1h = max(one_hour[lo:hi], na.rm = TRUE),
      rain_7d_before = if (lo > 1L) cum[lo] - cum[a_lo] else NA_real_,
      rain_coverage = (obs[hi + 1L] - obs[lo]) / (hi - lo + 1L),
      rain_to_peak_h = (ev$i_peak[k] - centroid) / STEPS_PER_HOUR
    )
  }))
}

# Quickflow (flow above pre-event flow) from start to end, as depth over the
# drainage area in inches. NA when flow is missing for more than 20% of the event.
runoff_depth <- function(ev, flow, area_sq_mi) {
  vapply(seq_len(nrow(ev)), function(k) {
    seg <- flow[ev$i_start[k]:ev$i_end[k]]
    if (mean(!is.na(seg)) < 0.8) return(NA_real_)
    volume_ft3 <- sum(pmax(seg - ev$q_pre[k], 0), na.rm = TRUE) * STEP_SECONDS
    volume_ft3 / (area_sq_mi * SQ_MILE_FT2) * 12
  }, numeric(1))
}

# Response of one parameter `x` (aligned to the flow grid) to each event.
#   pre:        median of the `pre_hours` before the event start
#   extreme:    the in-event max or min, whichever departs further from pre
#   extreme_h:  hours from the flow peak to that extreme (negative = before)
#   responded:  the extreme departs from pre by more than the tolerance,
#               max(tol_rel x pre, tol_abs)
#   recovery_h: for events that responded, hours from the flow peak until x
#               is back within the tolerance of pre for `sustain_steps` in a
#               row. When that does not happen before the next event, the data
#               break off, or `max_recovery_days`, recovered = FALSE and
#               recovery_h is how long it was followed (a censored value).
parameter_response <- function(ev, x, next_start, tol_rel = 0.2, tol_abs = 0,
                               pre_hours = 24, min_coverage = 0.5, sustain_steps = 4L,
                               max_recovery_days = 7, max_gap_hours = 6, search_from = NULL) {
  n <- length(x)
  pre_steps <- as.integer(pre_hours * STEPS_PER_HOUR)
  max_gap <- as.integer(max_gap_hours * STEPS_PER_HOUR)
  na_row <- data.table(
    pre = NA_real_, max = NA_real_, min = NA_real_, extreme = NA_real_, change_pct = NA_real_,
    extreme_h = NA_real_, responded = NA, recovery_h = NA_real_, recovered = NA,
    coverage = NA_real_
  )

  rbindlist(lapply(seq_len(nrow(ev)), function(k) {
    s <- ev$i_start[k]
    e <- ev$i_end[k]
    p <- ev$i_peak[k]
    pre_seg <- x[max(1L, s - pre_steps):max(1L, s - 1L)]
    seg <- x[s:e]
    row <- copy(na_row)
    row$coverage <- mean(!is.na(seg))
    if (s <= 1L || mean(!is.na(pre_seg)) < min_coverage || row$coverage < min_coverage) return(row)

    pre <- stats::median(pre_seg, na.rm = TRUE)
    i_max <- s - 1L + which.max(seg)
    i_min <- s - 1L + which.min(seg)
    i_ext <- if (x[i_max] - pre >= pre - x[i_min]) i_max else i_min
    row$pre <- pre
    row$max <- x[i_max]
    row$min <- x[i_min]
    row$extreme <- x[i_ext]
    row$change_pct <- if (pre != 0) (x[i_ext] - pre) / abs(pre) else NA_real_
    row$extreme_h <- (i_ext - p) / STEPS_PER_HOUR
    tol <- max(tol_rel * abs(pre), tol_abs)
    row$responded <- abs(x[i_ext] - pre) > tol
    if (!row$responded) return(row)

    # Recovery search, from the extreme (or `search_from`) to the first limit reached.
    from <- if (is.null(search_from)) i_ext else max(i_ext, search_from[k])
    limit <- max(from, min(next_start[k] - 1L, p + as.integer(max_recovery_days * 24 * STEPS_PER_HOUR), n))
    idx <- from:limit
    ok <- !is.na(x[idx]) & abs(x[idx] - pre) <= tol
    sustained <- frollsum(as.numeric(ok), sustain_steps, align = "left") == sustain_steps
    first_ok <- which(sustained)[1]

    # A long data gap before recovery ends the follow-up at the gap.
    missing_run <- rle(is.na(x[idx]))
    run_end <- cumsum(missing_run$lengths)
    run_start <- run_end - missing_run$lengths + 1L
    long_gap <- run_start[missing_run$values & missing_run$lengths > max_gap]
    first_gap <- if (length(long_gap)) long_gap[1] else NA_integer_

    if (!is.na(first_ok) && (is.na(first_gap) || first_ok < first_gap)) {
      row$recovered <- TRUE
      row$recovery_h <- max(0, (idx[first_ok] - p) / STEPS_PER_HOUR)
    } else {
      stop_at <- if (!is.na(first_gap)) idx[first_gap] - 1L else limit
      row$recovered <- FALSE
      row$recovery_h <- max(0, (stop_at - p) / STEPS_PER_HOUR)
    }
    row
  }))
}

# Group events at different gauges into shared storms: events whose peaks
# fall within `window_hours` of the storm's first peak, one per gauge.
assign_storm_ids <- function(peak_time, station, window_hours = 12) {
  ord <- order(peak_time)
  storm <- integer(length(peak_time))
  current <- 0L
  first_peak <- -Inf
  members <- character()
  for (k in ord) {
    t <- as.numeric(peak_time[k])
    if (t - first_peak > window_hours * 3600 || station[k] %in% members) {
      current <- current + 1L
      first_peak <- t
      members <- character()
    }
    members <- c(members, station[k])
    storm[k] <- current
  }
  storm
}
