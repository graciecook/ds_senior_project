---
title: Gauges
toc: false
---

# Gauges

```js
import {lineage, recordText} from "./components/lineage.js";
display(lineage(["sensors", "airflow", "warehouse", "analysis", "page"], `record ${recordText(d3.utcDay.offset(d3.min(history, (d) => d.day), 1), d3.max(history, (d) => d.day)) /* the first Eastern day is partial */}`));
```

```js
import {colorOf, keyHtml} from "./components/storms.js";

const watershed = await FileAttachment("data/watershed.geojson").json();
const history = await FileAttachment("data/historical_daily.csv").csv({typed: true});
const events = await FileAttachment("data/storm_events.csv").csv({typed: true});
const sensitivity = await FileAttachment("data/storm_sensitivity.csv").csv({typed: true});
```

```js
// ---- Gauges (USGS site records) --------------------------------------------------------
const measurements = ["Streamflow", "Turbidity", "Specific conductance", "Nitrate", "Dissolved oxygen", "Water temperature", "pH"];
const gauges = [
  {name: "Fox Lake", id: "01645704", role: "Upstream", lat: 38.884695, lon: -77.332429, area: 5.49, measures: measurements.filter((m) => m !== "Nitrate")},
  {name: "South Fork", id: "01645762", role: "Tributary", lat: 38.908889, lon: -77.338263, area: 2.71, measures: measurements},
  {name: "Great Falls", id: "01646000", role: "Intake site", lat: 38.975943, lon: -77.245814, area: 57.8, measures: measurements}
];
const rainGauges = [
  {name: "Glade rain gauge", place: "Reston", id: "385536077204401", lat: 38.926667, lon: -77.345556},
  {name: "Churchill Road rain gauge", place: "McLean", id: "385655077112201", lat: 38.948611, lon: -77.189444}
];

// d3-geo expects clockwise outer rings; flip any polygon drawn the other way.
const rewind = (f) =>
  f.geometry.type === "Polygon" && d3.geoArea(f) > 2 * Math.PI
    ? {...f, geometry: {...f.geometry, coordinates: f.geometry.coordinates.map((ring) => [...ring].reverse())}}
    : f;
const layerOf = (name) => ({type: "FeatureCollection", features: watershed.features.filter((f) => f.properties.layer === name).map(rewind)});
const basin = layerOf("basin");
// Frame the map on the basin plus both rain gauges (Churchill Road sits just outside the basin).
const frame = {type: "FeatureCollection", features: [...basin.features, {type: "Feature", geometry: {type: "MultiPoint", coordinates: rainGauges.map((d) => [d.lon, d.lat])}}]};
const streams = layerOf("stream");
const mainstem = layerOf("mainstem");

// ---- What the record says about each gauge -------------------------------------------------
const medianFlow = new Map(d3.rollups(history.filter((d) => d.indicator === "Streamflow"), (v) => d3.median(v, (d) => d.mean), (d) => d.station));
const qualifying = events.filter((d) => d.qualifies_p90);
const rainLag = new Map(d3.rollups(qualifying.filter((d) => d.cause === "Rain" && d.rain_to_peak_h != null), (v) => d3.median(v, (d) => d.rain_to_peak_h), (d) => d.station));
const perYear = new Map(sensitivity.filter((d) => d.rise_ratio === 1.5 && d.percentile === "p90").map((d) => [d.station, d.per_year]));
const travel = d3
  .groups(qualifying, (d) => d.storm_id)
  .map(([, v]) => {
    const a = v.find((d) => d.station === "Fox Lake");
    const b = v.find((d) => d.station === "Great Falls");
    return a && b ? (b.peak_time - a.peak_time) / 3600e3 : null;
  })
  .filter((h) => h !== null);
const travelMedian = d3.median(travel);
const headwaterLag = d3.mean(["Fox Lake", "South Fork"], (s) => rainLag.get(s));
const hrs = (h) => `${d3.format(".1f")(h)} h`;
```

```js
display(html`<div class="outlook">
  <div class="outlook-head">A storm reaches <b>Fox Lake</b> first. The intake at <b>Great Falls</b> peaks about <b>${d3.format(".1f")(travelMedian)} hours</b> later.</div>
  <div class="outlook-tiles">
    <div><div class="fig-label">Rain to headwater peak</div><div class="fig-value">~${hrs(headwaterLag)}</div><div class="fig-sub">Fox Lake and South Fork</div></div>
    <div class="outlook-back"><div class="fig-label">Fox Lake to Great Falls</div><div class="fig-value">~${hrs(travelMedian)}</div><div class="fig-sub">usually ${d3.format(".1f")(d3.quantile(travel, 0.25))}–${hrs(d3.quantile(travel, 0.75))}</div></div>
    <div><div class="fig-label">Rain to intake peak</div><div class="fig-value">~${hrs(rainLag.get("Great Falls"))}</div><div class="fig-sub">Great Falls drains 10× the area</div></div>
  </div>
  <div class="outlook-foot">Medians over ${travel.length} storms that reached both gauges, February 2023 to November 2026. Rain times are from the middle of the rain.</div>
</div>`);
```

```js
display(keyHtml([...gauges.map((g) => [g.name, colorOf(g.name)]), ["Rain gauge", "#5b6f84"], ["Main stem", "#2f6f9f", "swatch-line"]]));
display(resize((width) => {
  const narrow = width < 560; // phones: keep every label inside the frame
  const height = narrow ? Math.round(width * 0.95) : Math.min(560, Math.max(420, width * 0.65));
  const fs = narrow ? 13 : 15;
  return Plot.plot({
    width,
    height,
    projection: {type: "mercator", domain: frame, inset: narrow ? 18 : 40},
    marks: [
      Plot.geo(basin, {fill: "#eef4f8", stroke: "#9fb4c6", strokeWidth: 1.5}),
      Plot.geo(streams, {stroke: "#7fb2d8", strokeWidth: 1.2}),
      Plot.geo(mainstem, {stroke: "#2f6f9f", strokeWidth: 3.5}),
      Plot.dot(rainGauges, {x: "lon", y: "lat", symbol: "triangle", r: 9, fill: "#5b6f84", stroke: "white", strokeWidth: 1.5}),
      Plot.text(narrow ? [] : rainGauges, {x: "lon", y: "lat", text: "name", dy: 22, fontSize: 12, fill: "#4f6275", stroke: "white", strokeWidth: 4, paintOrder: "stroke"}),
      Plot.dot(gauges, {x: "lon", y: "lat", r: 10, fill: (d) => colorOf(d.name), stroke: "white", strokeWidth: 2.5}),
      // Labels to the left of the headwater gauges and to the right of the outlet.
      Plot.text(gauges.filter((g) => g.name !== "Great Falls"), {x: "lon", y: "lat", text: "name", dx: -16, textAnchor: "end", fontSize: fs, fontWeight: 700, fill: "#17324d", stroke: "white", strokeWidth: 5, paintOrder: "stroke"}),
      Plot.text(gauges.filter((g) => g.name === "Great Falls"), {x: "lon", y: "lat", text: (d) => `${d.name} (intake)`, dx: narrow ? -14 : 16, dy: narrow ? -16 : -8, textAnchor: narrow ? "end" : "start", fontSize: fs, fontWeight: 700, fill: "#17324d", stroke: "white", strokeWidth: 5, paintOrder: "stroke"}),
      Plot.text([gauges[2]], {x: "lon", y: "lat", text: () => (narrow ? "to the Potomac ↗" : "to the Potomac River ↗"), dx: narrow ? -14 : 16, dy: narrow ? 2 : 10, textAnchor: narrow ? "end" : "start", fontSize: 12, fill: "#4f6275", stroke: "white", strokeWidth: 4, paintOrder: "stroke"}),
      Plot.tip([...gauges, ...rainGauges], Plot.pointer({
        x: "lon",
        y: "lat",
        title: (d) => (d.area ? `${d.name} · ${d.role}\nUSGS ${d.id} · drains ${d.area} sq mi` : `${d.name}, ${d.place}\nUSGS ${d.id} · rainfall`)
      }))
    ]
  });
}));
```

<p class="chart-note">Basin and streams: USGS Network-Linked Data Index (NHDPlus). Tap or hover a gauge for its USGS site number.</p>

```js
// Measurements some gauge lacks, for the table's title.
const missing = measurements.flatMap((m) => gauges.filter((g) => !g.measures.includes(m)).map((g) => `${m.toLowerCase()} at ${g.name}`));
const tick = (g, m) => (g.measures.includes(m) ? html`<td class="gauge-yes" data-label=${g.name}>✓</td>` : html`<td class="board-none" data-label=${g.name}>no sensor</td>`);
display(html`<h2 class="now-h2">${missing.length ? `All three gauges measure the same things, except ${missing.join(" and ")}` : "All three gauges measure the same things"}</h2>`);
display(html`<div style="overflow-x:auto"><table class="board gauge-table stack-mobile">
  <thead><tr><th></th>${gauges.map((g) => html`<th><span class="swatch" style="background:${colorOf(g.name)}"></span>${g.name}<span class="gauge-now-role">${g.role}</span></th>`)}</tr></thead>
  <tbody>
    <tr><th>Drains</th>${gauges.map((g) => html`<td data-label=${g.name}>${g.area} sq mi</td>`)}</tr>
    <tr><th>Typical flow</th>${gauges.map((g) => html`<td data-label=${g.name}>${d3.format(".2~r")(medianFlow.get(g.name))} ft³/s</td>`)}</tr>
    <tr><th>Storm events</th>${gauges.map((g) => html`<td data-label=${g.name}>~${Math.round(perYear.get(g.name))} a year</td>`)}</tr>
    <tr><th>Peaks after rain</th>${gauges.map((g) => html`<td data-label=${g.name}>~${hrs(rainLag.get(g.name))}</td>`)}</tr>
    ${measurements.map((m) => html`<tr><th>${m}</th>${gauges.map((g) => tick(g, m))}</tr>`)}
    <tr><th>USGS site</th>${gauges.map((g) => html`<td data-label=${g.name}><a href="https://waterdata.usgs.gov/monitoring-location/${g.id}/" target="_blank" rel="noopener">${g.id} ↗</a></td>`)}</tr>
  </tbody>
</table></div>`);
```

<p class="chart-note">Typical flow is the median daily average, February 2023 to November 2026. Stream gauges report every 15 minutes, rain gauges every 5.</p>
