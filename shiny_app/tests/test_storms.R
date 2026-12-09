# Checks for the storm-identification functions on small synthetic series.
# Run from the repository root:  Rscript shiny_app/tests/test_storms.R

suppressPackageStartupMessages(library(data.table))
script_arg <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
app_dir <- dirname(dirname(normalizePath(script_arg)))
source(file.path(app_dir, "R", "storms.R"))

check <- function(desc, ok) {
  if (!isTRUE(ok)) stop("FAILED: ", desc, call. = FALSE)
  cat("ok -", desc, "\n")
}

t0 <- as.POSIXct("2025-06-01 00:00:00", tz = "UTC")
time <- seq(t0, by = 900, length.out = 4 * 72) # 72 hours of 15-minute steps
at <- function(h) as.integer(h * 4) + 1L        # index of hour h

# Two bursts with 3 dry hours between them, then a third burst 20 hours later.
rain <- numeric(length(time))
rain[at(10):at(11)] <- 0.1  # 10:00-11:15
rain[at(14):at(14.5)] <- 0.2 # 14:00-14:45, 2.75 h dry after first burst
rain[at(36)] <- 0.05

ev6 <- find_rain_events(time, rain, miet_hours = 6)
check("6 h dry spell merges the first two bursts", nrow(ev6) == 2)
check("merged event depth sums both bursts", isTRUE(all.equal(ev6$depth[1], 0.5 + 0.6)))
check("event ends at the end of its last wet interval",
      ev6$end[1] == t0 + 14.75 * 3600)

ev2 <- find_rain_events(time, rain, miet_hours = 2)
check("2 h dry spell keeps the bursts separate", nrow(ev2) == 3)
check("peak intensity converts 15-minute depth to in/h",
      isTRUE(all.equal(ev2$peak_intensity[2], 0.8)))

# Flow: baseline 1 cfs, rises to 6 cfs peaking at hour 16, then recedes.
flow <- rep(1, length(time))
rise <- at(12):at(16)
flow[rise] <- seq(1, 6, length.out = length(rise))
fall <- at(16):at(26)
flow[fall] <- seq(6, 1.2, length.out = length(fall))

resp <- measure_flow_response(ev6, time, flow, response_hours = 12, ratio_threshold = 2)
check("first event responds with a 6x rise", isTRUE(all.equal(resp$ratio[1], 6)))
check("first event is flagged as a storm response", isTRUE(resp$responded[1]))
check("lag runs from rain centroid to flow peak",
      resp$peak_time[1] == t0 + 16 * 3600 && resp$lag_h[1] > 0 && resp$lag_h[1] < 4)
check("small later event has no response", identical(resp$responded[2], FALSE))

window_capped <- measure_flow_response(ev2, time, flow, response_hours = 12)
check("response window stops at the next event's start",
      window_capped$window_end[1] == ev2$start[2])

missing_flow <- flow
missing_flow[at(10):at(30)] <- NA
resp_na <- measure_flow_response(ev6, time, missing_flow)
check("missing flow gives an unknown response, not a miss", is.na(resp_na$responded[1]))

spikes <- find_flow_spikes(time, flow, ratio_threshold = 2)
check("one flow spike is found without using rain", nrow(spikes) == 1)
check("spike peak matches the hydrograph peak", spikes$peak_time[1] == t0 + 16 * 3600)

cls <- classify_flow_spikes(spikes, time, rain, min_depth = 0.25)
check("spike preceded by rain is explained", cls$class[1] == "Qualifying rain")
cls_dry <- classify_flow_spikes(spikes, time, numeric(length(time)), min_depth = 0.25)
check("spike with zero rain is flagged", cls_dry$class[1] == "No rain recorded")
cls_off <- classify_flow_spikes(spikes, time, rep(NA_real_, length(time)), min_depth = 0.25)
check("spike with no rain data is flagged as gauge offline", cls_off$class[1] == "Rain gauge offline")

rates <- response_by_depth(resp, min_depth = 0.05)
check("depth bins start at the minimum depth", grepl("^0.05", as.character(rates$bin[1])))
check("every event lands in one bin", sum(rates$n) == sum(!is.na(resp$responded)))

cat("All storm checks passed.\n")
