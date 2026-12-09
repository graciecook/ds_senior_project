# Difficult Run watershed explorer.
#   Map: where the stream and rain gauges sit in the watershed
#   Tab 1: how clean is the water (exploratory analysis)
#   Tab 2: can we identify storm events from rain + streamflow?
#   Tab 3: (planned) do storm events change water quality?
#
# Data comes from local caches built by prepare_data.R. Files in R/ are
# sourced automatically by Shiny before this file runs.

library(shiny)
library(bslib)
library(plotly)
library(DT)
library(data.table)
library(leaflet)

APP <- load_app_data("data")
WQ <- APP$wq
HYDRO <- APP$hydro
META <- APP$meta
GEO <- APP$geo
COMPLIANCE <- daily_compliance(WQ)
EXPECTED <- expected_daily_counts(WQ)
FIRST_DAY <- min(WQ$day)
LAST_DAY <- max(WQ$day)

station_choices <- setNames(STATIONS$station_id, STATIONS$label)
indicator_choices <- setNames(INDICATORS$indicator, INDICATORS$label)
gauge_choices <- c(
  "Average of both rain gauges" = "mean",
  "Glade Recreation Area, Reston" = "glade",
  "Churchill Road Park, McLean" = "churchill"
)

light_value_box <- function(title, value, ...) {
  value_box(title = title, value = value, ...,
            theme = value_box_theme(bg = "#ffffff", fg = PAL$ink))
}

station_dot <- function(sid) {
  s <- station_info(sid)
  tags$span(tags$span(style = sprintf("color:%s;", s$color), "●"), " ", s$label)
}

# ---- UI ---------------------------------------------------------------------

map_tab <- nav_panel(
  "Watershed map",
  card(
    full_screen = TRUE,
    card_header("Difficult Run watershed: the gauges in this analysis"),
    leafletOutput("map_watershed", height = "640px"),
    card_footer(map_footer(GEO))
  ),
  station_table_ui()
)

wq_tab <- nav_panel(
  "1 · Water quality",
  layout_sidebar(
    fillable = FALSE,
    sidebar = sidebar(
      width = 300,
      checkboxGroupInput("wq_stations", "Stream gauges", choices = station_choices,
                         selected = STATIONS$station_id),
      radioButtons("wq_indicator", "Indicator", choices = indicator_choices, selected = "do"),
      uiOutput("wq_about"),
      dateRangeInput("wq_dates", "Dates", start = FIRST_DAY, end = LAST_DAY,
                     min = FIRST_DAY, max = LAST_DAY),
      checkboxInput("wq_log", "Log scale", value = FALSE)
    ),
    uiOutput("wq_value_boxes"),
    card(
      card_header("Scorecard: every indicator at every gauge"),
      DTOutput("wq_scorecard", fill = FALSE),
      card_footer(STANDARD_SOURCE, " “Days meeting standard” counts days with data whose daily readings stayed within the criteria.")
    ),
    card(
      full_screen = TRUE,
      card_header(textOutput("wq_ts_title", inline = TRUE)),
      plotlyOutput("wq_timeseries", height = "560px"),
      card_footer("Line = daily mean. Band = daily low to high. Dotted and dashed lines = Virginia standards, where they exist. Gaps = sensor outages.")
    ),
    layout_columns(
      col_widths = c(7, 5),
      card(
        full_screen = TRUE,
        card_header("Seasonal pattern"),
        plotlyOutput("wq_seasonal", height = "340px"),
        card_footer("Median daily mean for each calendar month. Band = middle half of days.")
      ),
      card(
        full_screen = TRUE,
        card_header("Station comparison"),
        plotlyOutput("wq_box", height = "340px"),
        card_footer("Distribution of daily means over the selected dates.")
      )
    ),
    card(
      full_screen = TRUE,
      card_header("Data coverage: share of expected readings received each month"),
      plotlyOutput("wq_coverage", height = "480px")
    )
  )
)

storm_tab <- nav_panel(
  "2 · Storm identification",
  layout_sidebar(
    fillable = FALSE,
    sidebar = sidebar(
      width = 320,
      selectInput("st_station", "Stream gauge", choices = station_choices, selected = "fox_lake"),
      selectInput("st_gauge", "Rain gauge", choices = gauge_choices),
      sliderInput("st_min_depth", "Smallest rain that counts as a storm (in)",
                  min = 0.05, max = 1.5, value = 0.25, step = 0.05),
      sliderInput("st_miet", "Dry hours that separate two storms",
                  min = 1, max = 24, value = 6, step = 1),
      sliderInput("st_ratio", "A surge means flow rises to at least this many times pre-storm flow",
                  min = 1.2, max = 5, value = 2, step = 0.1, post = "×"),
      sliderInput("st_window", "Hours after rain ends to look for the peak",
                  min = 3, max = 48, value = 12, step = 1),
      dateRangeInput("st_dates", "Period", start = FIRST_DAY, end = LAST_DAY,
                     min = FIRST_DAY, max = LAST_DAY),
      tags$details(
        tags$summary("How storms are identified"),
        tags$p(class = "indicator-about", tags$strong("Rain first. "),
               "15-minute rain is grouped into events separated by the dry-hours setting. Events at least as deep as the minimum are candidate storms."),
        tags$p(class = "indicator-about", tags$strong("Flow response. "),
               "Pre-storm flow is the median in the 2 hours before rain starts. The peak is the highest flow from rain start until the look-ahead window closes (or the next storm starts). A storm is confirmed when peak ÷ pre-storm flow reaches the surge multiple."),
        tags$p(class = "indicator-about", tags$strong("Cross-check. "),
               "Flow spikes are also found from flow alone (flow at least the surge multiple above its 24-hour low), then checked for rain in the 12 hours before. Spikes with no rain point to snowmelt, gauge gaps, or storms the rain gauges missed.")
      )
    ),
    uiOutput("st_value_boxes"),
    card(
      card_header("Diagnosis: can we identify storm events?"),
      uiOutput("st_diagnosis")
    ),
    card(
      full_screen = TRUE,
      card_header("Rain and streamflow timeline"),
      plotlyOutput("st_timeline", height = "540px"),
      card_footer("Shaded windows = candidate storms (tinted = flow surged, gray = no surge). Markers = flow spikes found from flow alone. Rain hangs from the top. Narrow the period for finer time steps.")
    ),
    layout_columns(
      col_widths = c(4, 4, 4),
      card(
        full_screen = TRUE,
        card_header("Does more rain mean a bigger surge?"),
        plotlyOutput("st_scatter", height = "340px"),
        card_footer("Each dot is one rain event. Click a dot to inspect it below.")
      ),
      card(
        full_screen = TRUE,
        card_header("Response rate by rain depth"),
        plotlyOutput("st_rate", height = "340px")
      ),
      card(
        full_screen = TRUE,
        card_header("Time from rain to peak flow"),
        plotlyOutput("st_lag", height = "340px")
      )
    ),
    layout_columns(
      col_widths = c(7, 5),
      navset_card_tab(
        full_screen = TRUE,
        nav_panel("Rain events", DTOutput("st_events", fill = FALSE)),
        nav_panel("Flow spikes (from flow alone)", DTOutput("st_spikes", fill = FALSE))
      ),
      card(
        full_screen = TRUE,
        card_header(textOutput("st_detail_title", inline = TRUE)),
        plotlyOutput("st_detail", height = "430px"),
        card_footer("15-minute data. Click a table row or a scatter dot to change the event.")
      )
    )
  )
)

plan_tab <- nav_panel(
  "3 · Storm effects (planned)",
  card(
    class = "plan",
    card_header("Next: does a storm event change water quality?"),
    tags$p(tags$strong("Status: not built yet."),
           " This tab depends on Tab 2. Once the storm definition there is settled (rain depth, dry-hours separation, surge multiple, look-ahead window), those confirmed storm events become the unit of analysis here."),
    tags$h5("Question"),
    tags$p("When a storm hits Difficult Run, how much do water-quality indicators change, in which direction, and how quickly do they recover? (This is the core question from the project proposal.)"),
    tags$h5("Planned approach"),
    tags$ol(
      tags$li("Use only Tab 2's confirmed storms (rain plus a flow surge) at each stream gauge."),
      tags$li("For each storm and indicator, define three windows: a pre-storm baseline (24 h before rain starts), the event (rain start to flow peak plus recession), and recovery (until the indicator returns to within 10% of baseline, or the next storm)."),
      tags$li("Measure the change from baseline: peak change, event mean, time to peak, and time to recovery."),
      tags$li("Plot concentration against discharge for each storm to look for hysteresis. A clockwise loop means a first flush: the indicator peaks before the flow does."),
      tags$li("Compare effects by season, storm size, rain intensity, how wet the preceding days were, and gauge (upstream vs. tributary vs. outlet).")
    ),
    tags$h5("Indicators and what we expect to see"),
    tags$ul(
      tags$li(tags$strong("Turbidity: "), "sharp spikes from sediment washed in, peaking near or before the flow peak."),
      tags$li(tags$strong("Specific conductance: "), "dilution (drops) during most storms, but surges in winter when rain or melt flushes road salt."),
      tags$li(tags$strong("Dissolved oxygen: "), "likely small changes. Possible dips if warm runoff or organic material enters the stream."),
      tags$li(tags$strong("Water temperature: "), "summer warm pulses from runoff off hot pavement."),
      tags$li(tags$strong("pH: "), "small shifts toward rainwater's lower pH.")
    ),
    tags$h5("Statistics"),
    tags$ul(
      tags$li("Paired baseline-vs-event comparisons per indicator (Wilcoxon signed-rank test, since storm responses are skewed)."),
      tags$li("Regression or mixed-effects models of response size on rain depth, intensity, season, and antecedent conditions, with station as a grouping factor."),
      tags$li("Recovery-time distributions (survival-style curves) by indicator and season.")
    ),
    tags$h5("Data work needed first"),
    tags$ul(
      tags$li("Extend prepare_data.R to cache 15-minute water-quality series alongside rain and flow (the app currently caches daily water-quality statistics only)."),
      tags$li("Save the chosen storm definition from Tab 2 so Tab 3 uses the same events.")
    )
  )
)

ui <- page_navbar(
  title = "Difficult Run Watershed",
  theme = app_theme(),
  fillable = FALSE,
  map_tab,
  wq_tab,
  storm_tab,
  plan_tab,
  nav_spacer(),
  nav_item(tags$span(
    class = "navbar-text-note",
    sprintf("USGS data %s to %s · cached %s",
            format(FIRST_DAY, "%b %d, %Y"), format(LAST_DAY, "%b %d, %Y"),
            format(META$extracted_at, "%b %d, %Y"))
  ))
)

# ---- Server -----------------------------------------------------------------

server <- function(input, output, session) {

  # ---- Map ------------------------------------------------------------------

  output$map_watershed <- renderLeaflet(plot_watershed_map(GEO))

  # ---- Tab 1: water quality -------------------------------------------------

  wq_sel <- reactive({
    req(input$wq_stations, input$wq_dates)
    WQ[station_id %in% input$wq_stations &
         day >= input$wq_dates[1] & day <= input$wq_dates[2]]
  })
  comp_sel <- reactive({
    req(input$wq_stations, input$wq_dates)
    COMPLIANCE[station_id %in% input$wq_stations &
                 day >= input$wq_dates[1] & day <= input$wq_dates[2]]
  })
  wq_ind <- reactive(wq_sel()[indicator == input$wq_indicator])

  observeEvent(input$wq_indicator, {
    updateCheckboxInput(session, "wq_log", value = indicator_info(input$wq_indicator)$log_default)
  }, ignoreInit = TRUE)

  output$wq_about <- renderUI({
    tags$p(class = "indicator-about", indicator_info(input$wq_indicator)$about)
  })

  output$wq_value_boxes <- renderUI({
    comp <- comp_sel()
    boxes <- lapply(input$wq_stations, function(sid) {
      c_s <- comp[station_id == sid & !is.na(all_ok)]
      fails <- c(
        `dissolved oxygen` = sum(!c_s$do_ok),
        pH = sum(!c_s$ph_ok),
        temperature = sum(!c_s$temp_ok)
      )
      detail <- if (!nrow(c_s)) {
        "No days with complete readings in this range."
      } else if (sum(fails) == 0) {
        "No day broke the oxygen, pH, or temperature standard."
      } else {
        paste0("Days failing: ", paste(sprintf("%s %d", names(fails)[fails > 0], fails[fails > 0]),
                                       collapse = ", "), ".")
      }
      light_value_box(
        title = station_dot(sid),
        value = fmt_pct(if (nrow(c_s)) mean(c_s$all_ok) else NA_real_, 1),
        tags$p(sprintf("of %s days met all three Virginia standards (oxygen, pH, temperature)",
                       format(nrow(c_s), big.mark = ","))),
        tags$p(detail)
      )
    })
    do.call(layout_column_wrap, c(list(width = 1 / 3), boxes))
  })

  output$wq_scorecard <- renderDT({
    datatable(
      indicator_scorecard(wq_sel(), comp_sel()),
      rownames = FALSE, selection = "none", class = "compact hover",
      options = list(dom = "t", paging = FALSE, ordering = FALSE, scrollX = TRUE)
    )
  })

  output$wq_ts_title <- renderText({
    info <- indicator_info(input$wq_indicator)
    sprintf("%s (%s), daily", info$label, info$unit)
  })

  output$wq_timeseries <- renderPlotly({
    d <- wq_ind()
    validate(need(any(!is.na(d$mean)), "No data for this selection."))
    plot_wq_timeseries(d, input$wq_indicator, isTRUE(input$wq_log))
  })

  output$wq_seasonal <- renderPlotly({
    d <- wq_ind()
    validate(need(any(!is.na(d$mean)), "No data for this selection."))
    plot_wq_seasonal(d, input$wq_indicator, isTRUE(input$wq_log))
  })

  output$wq_box <- renderPlotly({
    d <- wq_ind()
    validate(need(any(!is.na(d$mean)), "No data for this selection."))
    plot_wq_box(d, input$wq_indicator, isTRUE(input$wq_log))
  })

  output$wq_coverage <- renderPlotly(plot_coverage(wq_sel(), EXPECTED))

  # ---- Tab 2: storm identification ------------------------------------------

  st_min_depth <- debounce(reactive(input$st_min_depth), 400)
  st_miet <- debounce(reactive(input$st_miet), 400)
  st_ratio <- debounce(reactive(input$st_ratio), 400)
  st_window <- debounce(reactive(input$st_window), 400)

  st_period <- reactive({
    req(input$st_dates)
    as.POSIXct(c(format(input$st_dates[1]), format(input$st_dates[2] + 1)), tz = LOCAL_TZ)
  })
  in_period <- function(x) {
    p <- st_period()
    x >= p[1] & x < p[2]
  }

  rain_vec <- reactive(watershed_rain(HYDRO, input$st_gauge))
  flow_vec <- reactive(HYDRO[[paste0("flow_", input$st_station)]])
  station_short <- reactive(station_info(input$st_station)$short)

  rain_events <- reactive(find_rain_events(HYDRO$t, rain_vec(), st_miet()))

  storms_all <- reactive({
    candidates <- rain_events()[depth >= st_min_depth() - 1e-9]
    measure_flow_response(candidates, HYDRO$t, flow_vec(),
                          response_hours = st_window(), ratio_threshold = st_ratio())
  })
  storms <- reactive(storms_all()[in_period(start)])

  spikes_raw <- reactive(find_flow_spikes(HYDRO$t, flow_vec(), ratio_threshold = st_ratio(),
                                          merge_hours = st_miet()))
  spikes <- reactive({
    sp <- classify_flow_spikes(spikes_raw(), HYDRO$t, rain_vec(), st_min_depth())
    sp[in_period(peak_time)]
  })

  rates <- reactive(response_by_depth(storms(), st_min_depth()))

  output$st_value_boxes <- renderUI({
    s <- storms()
    valid <- s[!is.na(responded)]
    sp <- spikes()
    lag_med <- stats::median(valid[responded == TRUE]$lag_h)
    no_rain <- nrow(sp[class == "No rain recorded"])
    layout_column_wrap(
      width = 1 / 4,
      light_value_box(
        sprintf("Rain events ≥ %s in", fmt_depth(st_min_depth())),
        format(nrow(s), big.mark = ","),
        tags$p(sprintf("%s rain, %s", names(gauge_choices)[gauge_choices == input$st_gauge],
                       paste(format(input$st_dates, "%b %Y"), collapse = " to ")))
      ),
      light_value_box(
        "Produced a flow surge",
        fmt_pct(if (nrow(valid)) mean(valid$responded) else NA_real_),
        tags$p(sprintf("%d of %d rose to ≥ %s× pre-storm flow at %s",
                       sum(valid$responded), nrow(valid), fmt_depth(st_ratio()), station_short()))
      ),
      light_value_box(
        "Typical time to peak",
        if (is.finite(lag_med)) sprintf("%s h", formatC(lag_med, format = "f", digits = 1)) else "—",
        tags$p("median, from the rain's center of mass to peak flow")
      ),
      light_value_box(
        "Flow spikes with no rain",
        format(no_rain, big.mark = ","),
        tags$p(sprintf("of %d spikes found from flow alone", nrow(sp)))
      )
    )
  })

  output$st_diagnosis <- renderUI({
    storm_diagnosis(storms(), spikes(), rates(), station_short(), st_min_depth(), st_ratio())
  })

  output$st_timeline <- renderPlotly({
    p <- st_period()
    plot_storm_timeline(HYDRO, rain_vec(), flow_vec(), storms(), spikes(),
                        input$st_station, p[1], p[2])
  })

  output$st_scatter <- renderPlotly({
    validate(need(nrow(storms()) > 0, "No rain events in this period."))
    plot_storm_scatter(storms(), input$st_station, st_ratio())
  })

  output$st_rate <- renderPlotly({
    validate(need(sum(rates()$n) > 0, "No rain events in this period."))
    plot_response_rate(rates(), input$st_station)
  })

  output$st_lag <- renderPlotly(plot_lag_hist(storms(), input$st_station))

  # Event tables and the selected-event detail view.
  events_table <- reactive(storms()[order(-as.numeric(start))])
  spikes_table <- reactive(spikes()[order(-as.numeric(peak_time))])

  output$st_events <- renderDT({
    s <- events_table()
    d <- data.frame(
      Start = format(s$start, "%Y-%m-%d %H:%M"),
      `Rain (in)` = s$depth,
      `Rise ×` = s$ratio,
      `Lag (h)` = s$lag_h,
      Surge = fcase(is.na(s$responded), "No data", s$responded, "Yes", default = "No"),
      check.names = FALSE
    )
    datatable(d, rownames = FALSE, selection = "single", class = "compact hover nowrap",
              caption = "Rise = peak ÷ pre-storm flow. Lag = hours from the rain's center to peak flow.",
              options = list(pageLength = 8, dom = "ftip", order = list(), scrollX = TRUE)) |>
      formatRound("Rain (in)", 2) |>
      formatRound(c("Rise ×", "Lag (h)"), 1)
  })

  output$st_spikes <- renderDT({
    sp <- spikes_table()
    d <- data.frame(
      Peak = format(sp$peak_time, "%Y-%m-%d %H:%M"),
      `Rise ×` = sp$ratio,
      `Rain 12 h before (in)` = sp$rain_before,
      Explanation = sp$class,
      check.names = FALSE
    )
    datatable(d, rownames = FALSE, selection = "single", class = "compact hover nowrap",
              caption = "Rise = peak ÷ lowest flow in the previous 24 hours.",
              options = list(pageLength = 8, dom = "ftip", order = list(), scrollX = TRUE)) |>
      formatRound("Rain 12 h before (in)", 2) |>
      formatRound("Rise ×", 1)
  })

  selected <- reactiveVal(NULL)
  observeEvent(list(storms(), spikes()), selected(NULL))
  observeEvent(input$st_events_rows_selected, {
    i <- input$st_events_rows_selected
    if (length(i)) selected(list(kind = "storm", id = events_table()$event_id[i]))
  })
  observeEvent(input$st_spikes_rows_selected, {
    i <- input$st_spikes_rows_selected
    if (length(i)) selected(list(kind = "spike", id = spikes_table()$spike_id[i]))
  })
  # Watch the raw input so nothing asks plotly for click data before the
  # scatter plot has rendered and registered its click event.
  observeEvent(input[["plotly_click-st_scatter"]], {
    click <- event_data("plotly_click", source = "st_scatter")
    if (!is.null(click$customdata)) selected(list(kind = "storm", id = as.integer(click$customdata)))
  })

  current_event <- reactive({
    sel <- selected()
    if (!is.null(sel) && sel$kind == "spike") {
      row <- spikes()[spike_id == sel$id]
      if (nrow(row)) return(list(kind = "spike", row = row))
    }
    s <- storms()
    if (!is.null(sel) && sel$kind == "storm") {
      row <- s[event_id == sel$id]
      if (nrow(row)) return(list(kind = "storm", row = row))
    }
    if (!nrow(s)) return(NULL)
    list(kind = "storm", row = s[which.max(depth)])
  })

  output$st_detail_title <- renderText({
    cur <- current_event()
    if (is.null(cur)) return("Event detail")
    r <- cur$row
    if (cur$kind == "storm") {
      sprintf("Rain event of %s · %s in of rain · flow rose %s×",
              format(r$start, "%b %d, %Y %H:%M"), fmt_num(r$depth), fmt_num(r$ratio))
    } else {
      sprintf("Flow spike of %s · %s", format(r$peak_time, "%b %d, %Y %H:%M"), tolower(r$class))
    }
  })

  output$st_detail <- renderPlotly({
    cur <- current_event()
    validate(need(!is.null(cur), "No event selected."))
    plot_event_detail(HYDRO, rain_vec(), flow_vec(), input$st_station, cur, st_ratio())
  })
}

shinyApp(ui, server)
