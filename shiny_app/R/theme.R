# Colors, fonts, and shared plotly styling (light mode, reference palette).

PAL <- list(
  surface = "#fcfcfb",
  page    = "#f9f9f7",
  ink     = "#0b0b0b",
  ink2    = "#52514e",
  muted   = "#898781",
  grid    = "#e1e0d9",
  axis    = "#c3c2b7",
  band    = "#f0efec"
)

FONT_STACK <- "system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif"

app_theme <- function() {
  bslib::bs_theme(
    version = 5,
    bg = PAL$surface,
    fg = PAL$ink,
    primary = "#2a78d6",
    secondary = PAL$ink2,
    base_font = bslib::font_collection("system-ui", "-apple-system", "Segoe UI", "Roboto", "sans-serif"),
    heading_font = bslib::font_collection("system-ui", "-apple-system", "Segoe UI", "Roboto", "sans-serif"),
    "border-color" = PAL$grid,
    "card-cap-bg" = PAL$surface
  ) |>
    bslib::bs_add_rules("
      body { background: #f9f9f7; }
      .card { border-color: #e1e0d9; box-shadow: none; }
      .card-header { font-weight: 600; border-bottom-color: #e1e0d9; }
      .card-footer { color: #52514e; font-size: 0.85rem; background: #fcfcfb; }
      .bslib-value-box .value-box-title { color: #52514e; font-size: 0.9rem; }
      .bslib-value-box .value-box-value { font-weight: 650; }
      .bslib-value-box p { color: #52514e; font-size: 0.85rem; margin-bottom: 0; }
      .indicator-about { color: #52514e; font-size: 0.85rem; }
      .diagnosis-verdict { font-size: 1.1rem; font-weight: 600; margin-bottom: 0.5rem; }
      .diagnosis ul { margin-bottom: 0; }
      .plan h5 { margin-top: 1.25rem; }
      .navbar-text-note { color: #898781; font-size: 0.85rem; }
      table.dataTable td, table.dataTable th { font-variant-numeric: tabular-nums; }
    ")
}

alpha_hex <- function(hex, a) {
  rgb <- grDevices::col2rgb(hex)
  sprintf("rgba(%d,%d,%d,%.2f)", rgb[1], rgb[2], rgb[3], a)
}

ax <- function(...) {
  utils::modifyList(
    list(
      gridcolor = PAL$grid,
      linecolor = PAL$axis,
      showline = FALSE,
      zeroline = FALSE,
      tickfont = list(color = PAL$muted, size = 11),
      title = list(font = list(color = PAL$ink2, size = 12))
    ),
    list(...)
  )
}

pl_style <- function(p, ...) {
  defaults <- list(
    paper_bgcolor = PAL$surface,
    plot_bgcolor = PAL$surface,
    font = list(family = FONT_STACK, size = 12, color = PAL$ink2),
    hoverlabel = list(
      bgcolor = "#ffffff", bordercolor = PAL$axis,
      font = list(family = FONT_STACK, color = PAL$ink, size = 12)
    ),
    legend = list(
      orientation = "h", x = 0, xanchor = "left", y = 1.02, yanchor = "bottom",
      font = list(size = 12, color = PAL$ink2), bgcolor = "rgba(0,0,0,0)"
    ),
    margin = list(l = 64, r = 16, t = 36, b = 40)
  )
  # Caller settings win over the defaults (merged key by key).
  settings <- utils::modifyList(defaults, list(...))
  do.call(plotly::layout, c(list(p), settings)) |>
    plotly::config(
      displaylogo = FALSE,
      modeBarButtonsToRemove = c("lasso2d", "select2d", "autoScale2d",
                                 "toggleSpikelines", "hoverClosestCartesian",
                                 "hoverCompareCartesian")
    )
}

panel_title <- function(text) {
  list(
    text = text, x = 0, xref = "paper", xanchor = "left",
    y = 1, yref = "paper", yanchor = "bottom", showarrow = FALSE,
    font = list(size = 12, color = PAL$ink)
  )
}

fmt_num <- function(x) {
  out <- ifelse(
    is.na(x), "—",
    ifelse(abs(x) < 10, formatC(x, format = "f", digits = 2),
      ifelse(abs(x) < 100, formatC(x, format = "f", digits = 1),
        formatC(x, format = "f", digits = 0, big.mark = ",")))
  )
  out
}

fmt_pct <- function(x, digits = 0) {
  ifelse(is.na(x), "—", paste0(formatC(100 * x, format = "f", digits = digits), "%"))
}
