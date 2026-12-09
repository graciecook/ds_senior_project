# Checks for the flow-based storm-event functions on synthetic hydrographs.
# Run from the repository root:  Rscript observable_dashboard/tests/test_storm_events.R

suppressPackageStartupMessages(library(data.table))
script_arg <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
dash_dir <- dirname(dirname(normalizePath(script_arg)))
source(file.path(dash_dir, "R", "storm_events.R"))

check <- function(desc, ok) {
  if (!isTRUE(ok)) stop("FAILED: ", desc, call. = FALSE)
  cat("ok -", desc, "\n")
}

n <- 12 * 24 * 4            # 12 days of 15-minute steps
hour <- (seq_len(n) - 1) / 4
at <- function(h) as.integer(round(h * 4)) + 1L

# Baseflow of 2 plus storms: linear rise from onset to peak, exponential recession.
pulse <- function(onset, peak_h, height, tau) {
  q <- numeric(n)
  rise <- hour >= onset & hour <= peak_h
  q[rise] <- height * (hour[rise] - onset) / (peak_h - onset)
  rec <- hour > peak_h
  q[rec] <- height * exp(-(hour[rec] - peak_h) / tau)
  q
}
flow <- 2 +
  pulse(48, 50, 18, 1) +     # event 1: a sharp peak...
  pulse(53, 54, 22, 1) +     # ...and a second one 4 h later, after a deep drop
  pulse(100, 102, 18, 2) +   # event 2: flow falls to a fifth of its peak...
  pulse(106, 108, 18, 2) +   # ...then event 3 rises 6 h later
  pulse(150, 152, 18, 12) +  # event 4: flow stays above half its peak...
  pulse(160, 162, 18, 6) +   # ...so this second peak 10 h later is the same event
  pulse(216, 220, 18, 30) +  # event 5: slow recession...
  pulse(250, 252, 18, 6)     # ...cut short by event 6, 32 h after its peak

ev <- detect_flow_events(flow)
check("six events are found", nrow(ev) == 6)
check("peaks under 6 h apart merge, even after a deep drop",
      ev$n_peaks[1] == 2 && ev$i_last_peak[1] == at(54))
check("the main peak is the highest one", ev$i_peak[1] == at(54))
check("the start is where the rise began", abs(ev$i_start[1] - at(48)) <= 1)
check("pre-event flow is the baseflow", isTRUE(all.equal(ev$q_pre[1], 2)))
check("event 1 ends when flow is back within 20% of baseflow",
      ev$end_reason[1] == "Returned to baseflow" && flow[ev$i_end[1]] <= 2.4 &&
        flow[ev$i_end[1] - 1L] > 2.4)
check("a peak 6 h later after flow halved is a separate event",
      ev$i_peak[2] == at(102) && ev$i_peak[3] == at(108) && ev$end_reason[2] == "Next event began")
check("a second peak without a real drop in between stays in the same event",
      ev$i_peak[4] == at(162) && ev$i_last_peak[4] == at(162) && ev$i_start[4] < at(152))
check("a slow recession is cut off by the next event",
      ev$end_reason[5] == "Next event began" && ev$i_end[5] == ev$i_start[6] - 1L)

bump <- detect_flow_events(2 + pulse(48, 49, 1.5, 1) + pulse(80, 82, 18, 3))
check("a small bump that fully recedes is not merged with a storm days later",
      nrow(bump) == 2 && abs(bump$i_start[2] - at(80)) <= 1)

ev2 <- detect_flow_events(flow, rise_ratio = 2)
check("a stricter rise ratio cannot find more events", nrow(ev2) <= nrow(ev))

# Turbidity spikes an hour before the event-1 flow peak, then decays.
turb <- 5 + pulse(52, 53, 45, 3)
# Conductance dilutes during event 5 and recovers slowly.
cond <- 300 - pulse(216, 220, 150, 40)
next_start <- c(ev$i_start[-1], n + 1L)
tr <- parameter_response(ev, turb, next_start, tol_rel = 0.2, tol_abs = 1)
check("turbidity extreme is its peak, 1 h before the flow peak",
      tr$extreme[1] == max(turb) && tr$extreme_h[1] == -1)
check("turbidity change is relative to the pre-event level",
      isTRUE(all.equal(tr$change_pct[1], (max(turb) - 5) / 5)))
check("turbidity recovers about 10 h after the flow peak",
      isTRUE(tr$recovered[1]) && tr$recovery_h[1] > 9 && tr$recovery_h[1] < 12)

cr <- parameter_response(ev, cond, next_start, tol_rel = 0.2, tol_abs = 10)
check("conductance extreme is its dilution low", cr$extreme[5] == min(cond) && cr$change_pct[5] < 0)
check("an interrupted recovery is censored at the next event",
      identical(cr$recovered[5], FALSE) &&
        cr$recovery_h[5] == (ev$i_start[6] - 1L - ev$i_peak[5]) / 4)

gap <- turb
gap[at(53.5):at(61)] <- NA # 7.5 h, longer than the 6 h allowed
gr <- parameter_response(ev, gap, next_start, tol_rel = 0.2, tol_abs = 1)
check("a long data gap ends the follow-up instead of counting as recovery",
      identical(gr$recovered[1], FALSE) && gr$recovery_h[1] < 1)

flat <- parameter_response(ev, 300 - pulse(52, 54, 30, 6), next_start, tol_rel = 0.2, tol_abs = 10)
check("a change inside the tolerance is not a response and gets no recovery time",
      identical(flat$responded[1], FALSE) && is.na(flat$recovery_h[1]))

check("count_peaks needs a real drop between peaks",
      count_peaks(c(1, 3, 2.5, 3.2, 1, 4, 1), 1.5) == 2)

ids <- assign_storm_ids(
  peak_time = as.POSIXct("2025-06-01", tz = "UTC") + c(0, 3, 8, 40, 41) * 3600,
  station = c("Fox Lake", "South Fork", "Great Falls", "Fox Lake", "Fox Lake")
)
check("peaks within 12 h at different gauges share a storm", length(unique(ids[1:3])) == 1)
check("the same gauge twice starts a new storm", ids[4] != ids[5] && ids[4] != ids[1])

ps <- percentile_in_month(c(5, 50), c(6, 6), month = rep(6, 100), flow = 1:100)
check("percentile in month is the share of readings at or below", all.equal(ps, c(0.05, 0.5)))
