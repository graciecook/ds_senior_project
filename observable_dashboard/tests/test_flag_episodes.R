# Checks for the episode logic behind the source-water check replay
# (observable_dashboard/R/flag_episodes.R), on small synthetic series.
# Run from the repository root:  Rscript observable_dashboard/tests/test_flag_episodes.R

suppressPackageStartupMessages(library(data.table))
script_arg <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
dash_dir <- dirname(dirname(normalizePath(script_arg)))
source(file.path(dash_dir, "R", "flag_episodes.R"))

check <- function(desc, ok) {
  if (!isTRUE(ok)) stop("FAILED: ", desc, call. = FALSE)
  cat("ok -", desc, "\n")
}

# A logical series of `n` readings that is TRUE over the given index ranges.
series <- function(n, ...) {
  x <- rep(FALSE, n)
  for (r in list(...)) x[r] <- TRUE
  x
}

# ---- Raising a check --------------------------------------------------------------------------
ep <- flag_episodes(series(100, 10:12))
check("45 minutes above the threshold does not raise a check", nrow(ep) == 0)

ep <- flag_episodes(series(100, 10:13))
check("an hour above the threshold raises a check", nrow(ep) == 1 && ep$s == 10 && ep$e == 13)

ep <- flag_episodes(series(100, 1:4, 97:100))
check("checks at the very start and end of the record are kept",
      nrow(ep) == 2 && ep$s[1] == 1 && ep$e[2] == 100)

ep <- flag_episodes(rep(FALSE, 50))
check("a quiet record has no checks but keeps its columns", nrow(ep) == 0 && identical(names(ep), c("s", "e")))

# ---- One storm, one check -------------------------------------------------------------------------
ep <- flag_episodes(series(200, 10:20, 45:60))  # 24 readings (6 h) between the runs
check("a break of exactly 6 hours continues the same check", nrow(ep) == 1 && ep$s == 10 && ep$e == 60)

ep <- flag_episodes(series(200, 10:20, 46:60))  # 25 readings between the runs
check("a break longer than 6 hours starts a new check", nrow(ep) == 2 && ep$s[2] == 46)

ep <- flag_episodes(series(200, 10:20, 30:31, 100:110))
check("a short blip near a check neither extends it nor counts on its own",
      nrow(ep) == 2 && ep$e[1] == 20 && ep$s[2] == 100)

ep <- flag_episodes(series(300, 10:20, 40:50, 70:80))
check("several runs chained by short breaks merge into one check", nrow(ep) == 1 && ep$s == 10 && ep$e == 80)

# ---- Missing readings ----------------------------------------------------------------------------
x <- series(100, 10:20)
x[15] <- NA
ep <- flag_episodes(x)
check("a single missing reading splits the run but the halves still merge",
      nrow(ep) == 1 && ep$s == 10 && ep$e == 20)

x <- series(100, 10:13)
x[12] <- NA
check("missing readings do not count toward the hour", nrow(flag_episodes(x)) == 0)

# ---- Sensor gaps use the same function with stricter settings ----------------------------------------
silent <- function(len) { v <- rep(1, 100); v[20:(19 + len)] <- NA; v }
check("a feed silent for exactly 6 hours is not a gap",
      nrow(flag_episodes(is.na(silent(24)), min_run = 25L, merge_gap = 0L)) == 0)
check("a feed silent for more than 6 hours is a gap",
      nrow(flag_episodes(is.na(silent(25)), min_run = 25L, merge_gap = 0L)) == 1)

# ---- Normal range by calendar day ----------------------------------------------------------------------
check("day of year uses a leap year, so February 29 and December 31 have slots",
      doy_of(2, 29) == 59 && doy_of(12, 31) == 365 && doy_of(1, 1) == 0)

# Ten daily means of 1 to 10 around mid-June, and one value of 100 on December 25.
top <- top_of_normal_by_doy(doy = c(doy_of(6, 10:19), doy_of(12, 25)), mean = c(1:10, 100))
check("the top of normal is the 90th percentile of nearby days",
      isTRUE(all.equal(top[doy_of(6, 15) + 1], quantile(1:10, 0.9, names = FALSE))))
check("the window wraps around New Year", top[doy_of(1, 5) + 1] == 100)
check("days with no data within 15 days have no normal range", is.na(top[doy_of(3, 15) + 1]))
check("missing daily means are ignored",
      isTRUE(all.equal(top_of_normal_by_doy(c(10, 11), c(5, NA))[11], 5)))

# ---- Upstream warning -------------------------------------------------------------------------------
t0 <- as.POSIXct("2025-06-01 12:00", tz = "UTC")
hours <- function(h) t0 + h * 3600
intake <- hours(c(0, 48, 100))
upstream <- hours(c(-5, -2, 44, 101, 100 - 13))
lead <- warning_lead_h(intake, upstream, max_h = 12)
check("the warning counts from the first upstream alert within 12 hours", lead[1] == 5)
check("a later intake check gets its own warning", lead[2] == 4)
check("upstream alerts after the intake check, or more than 12 hours before, give no warning", is.na(lead[3]))

followed <- followed_within(upstream, intake, max_h = 12)
check("an upstream alert counts as followed only if the intake follows within 12 hours",
      identical(followed, c(TRUE, TRUE, TRUE, FALSE, FALSE)))
