# Watershed map: basin outline, stream network, stream gauges, rain gauges.
# Geometry comes from data/watershed_geo.rds (built by prepare_data.R). If it
# is missing, the map still shows the gauges on the basemap.

RAIN_COLOR <- "#52514e"

gauge_popup <- function(title, lines) {
  sprintf("<strong>%s</strong><br>%s", title, paste(lines, collapse = "<br>"))
}

plot_watershed_map <- function(geo = NULL) {
  # Use the standard OpenStreetMap tiles here rather than CARTO's provider
  # tiles. CARTO can return a MAP KEY REQUIRED placeholder when its public
  # tile endpoint changes or rate-limits an unauthenticated client.
  m <- leaflet::leaflet(options = leaflet::leafletOptions(zoomSnap = 0.25)) |>
    leaflet::addTiles(
      urlTemplate = "https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png",
      attribution = "&copy; <a href='https://www.openstreetmap.org/copyright'>OpenStreetMap</a> contributors"
    )

  if (!is.null(geo)) {
    m <- m |>
      leaflet::addPolygons(
        data = geo$basin, group = "Watershed boundary",
        color = PAL$ink2, weight = 1.5, dashArray = "4 4",
        fillColor = "#2a78d6", fillOpacity = 0.04
      ) |>
      leaflet::addPolylines(
        data = geo$streams, group = "Streams",
        color = "#7fb0e6", weight = 1.5, opacity = 0.9
      ) |>
      leaflet::addPolylines(
        data = geo$mainstem, group = "Streams",
        color = "#1d5fae", weight = 3.5, opacity = 0.95,
        label = "Difficult Run (main stem)"
      )
  }

  stations <- STATIONS
  m <- m |>
    leaflet::addCircleMarkers(
      data = stations, lng = ~lon, lat = ~lat, group = "Stream gauges",
      radius = 9, color = "#ffffff", weight = 2,
      fillColor = ~color, fillOpacity = 1,
      label = ~short,
      labelOptions = leaflet::labelOptions(noHide = TRUE, direction = "right",
                                           textOnly = TRUE,
                                           style = list("font-weight" = "600")),
      popup = gauge_popup(
        stations$label,
        list(sprintf("USGS %s", stations$usgs_id),
             sprintf("Drainage area %.2f sq mi", stations$drainage_sq_mi))
      )
    ) |>
    leaflet::addMarkers(
      data = RAIN_GAUGES, lng = ~lon, lat = ~lat, group = "Rain gauges",
      icon = leaflet::makeIcon(
        iconUrl = rain_icon_uri(), iconWidth = 18, iconHeight = 18
      ),
      label = ~paste("Rain gauge:", label),
      popup = gauge_popup(RAIN_GAUGES$label,
                          list(sprintf("USGS %s", RAIN_GAUGES$usgs_id)))
    ) |>
    leaflet::addLegend(
      position = "bottomright",
      colors = c(STATIONS$color, RAIN_COLOR, "#1d5fae", "#7fb0e6"),
      labels = c(STATIONS$short, "Rain gauge", "Difficult Run main stem", "Tributaries"),
      opacity = 1
    ) |>
    leaflet::addLayersControl(
      overlayGroups = c("Stream gauges", "Rain gauges", "Streams", "Watershed boundary"),
      options = leaflet::layersControlOptions(collapsed = TRUE)
    )

  pts <- rbind(STATIONS[, .(lat, lon)], RAIN_GAUGES[, .(lat, lon)])
  if (!is.null(geo)) {
    bb <- sf::st_bbox(geo$basin)
    m |> leaflet::fitBounds(bb[["xmin"]], bb[["ymin"]], bb[["xmax"]], bb[["ymax"]])
  } else {
    m |> leaflet::fitBounds(min(pts$lon) - 0.02, min(pts$lat) - 0.02,
                            max(pts$lon) + 0.02, max(pts$lat) + 0.02)
  }
}

# Small square raindrop icon as an inline SVG data URI (no external file).
rain_icon_uri <- function() {
  svg <- sprintf(paste0(
    "<svg xmlns='http://www.w3.org/2000/svg' width='18' height='18' viewBox='0 0 18 18'>",
    "<rect x='1' y='1' width='16' height='16' rx='3' fill='%s' stroke='white' stroke-width='2'/>",
    "<path d='M9 4 C9 4 5.5 8.5 5.5 10.5 a3.5 3.5 0 0 0 7 0 C12.5 8.5 9 4 9 4z' fill='white'/>",
    "</svg>"), RAIN_COLOR)
  paste0("data:image/svg+xml;charset=utf-8,", utils::URLencode(svg, reserved = TRUE))
}

map_footer <- function(geo) {
  if (is.null(geo)) {
    return("Stream lines not cached yet. Run prepare_data.R (needs the sf and nhdplusTools packages) to add the stream network and watershed boundary.")
  }
  sprintf(paste(
    "Streams and boundary: USGS NHDPlus via the NLDI service, everything upstream of the Great Falls gauge (fetched %s).",
    "Gauge locations from USGS site records. Click a marker for details; toggle layers at top right."
  ), format(geo$fetched_at, "%b %d, %Y"))
}

station_table_ui <- function() {
  rows <- lapply(seq_len(nrow(STATIONS)), function(i) {
    s <- STATIONS[i]
    shiny::tags$tr(
      shiny::tags$td(shiny::tags$span(style = sprintf("color:%s;", s$color), "●"), " ", s$label),
      shiny::tags$td(s$usgs_id),
      shiny::tags$td(sprintf("%.2f sq mi", s$drainage_sq_mi))
    )
  })
  rain <- lapply(seq_len(nrow(RAIN_GAUGES)), function(i) {
    g <- RAIN_GAUGES[i]
    shiny::tags$tr(
      shiny::tags$td(shiny::tags$span(style = sprintf("color:%s;", RAIN_COLOR), "■"), " Rain gauge: ", g$label),
      shiny::tags$td(g$usgs_id),
      shiny::tags$td("—")
    )
  })
  bslib::card(
    bslib::card_header("Gauges"),
    shiny::tags$table(
      class = "table table-sm mb-0",
      shiny::tags$thead(shiny::tags$tr(
        shiny::tags$th("Gauge"), shiny::tags$th("USGS ID"), shiny::tags$th("Drainage area")
      )),
      shiny::tags$tbody(c(rows, rain))
    )
  )
}
