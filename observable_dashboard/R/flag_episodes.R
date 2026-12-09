# Episode logic for replaying the dashboard's source-water checks over a
# regular 15-minute grid. Used by observable_dashboard/build_flag_exports.R and
# mirrored by the Now page (src/index.md).
#
# - A check is raised once its condition holds for `min_run` consecutive
#   readings (4 = one hour). Shorter blips are ignored.
# - Breaks of `merge_gap` readings or fewer (24 = six hours) between raised
#   runs continue the same episode, so one storm counts as one check.
# - Missing readings count as "condition not met".

suppressPackageStartupMessages(library(data.table))

# Start and end indexes (s, e) of each episode in a logical vector.
flag_episodes <- function(flag, min_run = 4L, merge_gap = 24L) {
  flag[is.na(flag)] <- FALSE
  r <- rle(as.logical(flag))
  ends <- cumsum(r$lengths)
  starts <- ends - r$lengths + 1L
  keep <- r$values & r$lengths >= min_run
  out <- data.table(s = as.integer(starts[keep]), e = as.integer(ends[keep]))
  if (nrow(out) < 2) return(out)
  out[, g := cumsum(c(TRUE, s[-1] - e[-.N] - 1L > merge_gap))]
  out[, .(s = min(s), e = max(e)), by = g][, !"g"]
}

# Day of year in a leap year, 0 = January 1, so every calendar date has one slot.
doy_of <- function(month, day) {
  as.integer(as.Date(sprintf("2000-%02d-%02d", month, day)) - as.Date("2000-01-01"))
}

# Top of the normal range for each calendar day (0-365): the `prob` quantile of
# daily means within `window` days of it in any year, wrapping around New Year.
top_of_normal_by_doy <- function(doy, mean, window = 15L, prob = 0.9) {
  ok <- is.finite(mean)
  doy <- doy[ok]
  mean <- mean[ok]
  vapply(0:365, function(target) {
    gap <- pmin(abs(doy - target), 366L - abs(doy - target))
    v <- mean[gap <= window]
    if (length(v)) quantile(v, prob, names = FALSE) else NA_real_
  }, numeric(1))
}

# Hours of warning each `starts` had from `earlier` starts up to `max_h` hours
# before it: the lead from the first such earlier start, or NA if none.
warning_lead_h <- function(starts, earlier, max_h = 12) {
  vapply(seq_along(starts), function(i) {
    lead <- as.numeric(difftime(starts[i], earlier, units = "hours"))
    lead <- lead[lead > 0 & lead <= max_h]
    if (length(lead)) max(lead) else NA_real_
  }, numeric(1))
}

# Whether each `earlier` start was followed by one of `starts` within `max_h` hours.
followed_within <- function(earlier, starts, max_h = 12) {
  vapply(seq_along(earlier), function(i) {
    lag <- as.numeric(difftime(starts, earlier[i], units = "hours"))
    any(lag > 0 & lag <= max_h)
  }, logical(1))
}
