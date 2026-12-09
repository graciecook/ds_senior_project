# Write the watershed's basin outline and stream network as GeoJSON for the
# dashboard's Watershed map page. Run from the repository root after
# `Rscript shiny_app/prepare_data.R` (which fetches the layers from USGS NLDI):
#
#   Rscript observable_dashboard/build_map_export.R

suppressPackageStartupMessages(library(sf))

geo <- readRDS("shiny_app/data/watershed_geo.rds")
layer <- function(x, name) {
  x <- st_zm(x)
  st_sf(layer = rep(name, nrow(x)), geometry = st_geometry(x))
}
layers <- rbind(
  layer(geo$basin, "basin"),
  layer(geo$streams, "stream"),
  layer(geo$mainstem, "mainstem")
)
out <- "observable_dashboard/src/data/watershed.geojson"
unlink(out)
st_write(layers, out, driver = "GeoJSON", layer_options = "COORDINATE_PRECISION=5", quiet = TRUE)
message(sprintf("Wrote %s (%d features, %.0f KB)", out, nrow(layers), file.size(out) / 1024))
