---
title: Watershed map
toc: false
---

# Watershed map

<p class="page-intro">Where the gauges are, what each one measures, and how long a storm takes to travel from the headwaters to the outlet at Great Falls.</p>

```js
import {stationOrder, colorOf, keyHtml, pct} from "./components/storms.js";

const watershed = await FileAttachment("data/watershed.geojson").json();
const history = await FileAttachment("data/historical_daily.csv").csv({typed: true});
const events = await FileAttachment("data/storm_events.csv").csv({typed: true});
const sensitivity = await FileAttachment("data/storm_sensitivity.csv").csv({typed: true});
```

```js
// ---- Gauges (USGS site records) --------------------------------------------------------
const gauges = [
  {
    name: "Fox Lake", id: "01645704", role: "Upstream gauge", lat: 38.884695, lon: -77.332429, area: 5.49, flowSince: 2007,
    about: "Difficult Run above Fox Lake, near Fairfax. The first main-stem gauge a storm reaches.",
    measures: ["Streamflow", "Turbidity", "Specific conductance", "Dissolved oxygen", "Water temperature", "pH"]
  },
  {
    name: "South Fork", id: "01645762", role: "Tributary gauge", lat: 38.908889, lon: -77.338263, area: 2.71, flowSince: 2007,
    about: "South Fork Little Difficult Run near Vienna, a small side stream that joins the main stem below Fox Lake.",
    measures: ["Streamflow", "Turbidity", "Specific conductance", "Nitrate", "Dissolved oxygen", "Water temperature", "pH"]
  },
  {
    name: "Great Falls", id: "01646000", role: "Outlet gauge", lat: 38.975943, lon: -77.245814, area: 57.8, flowSince: 2003,
    about: "Difficult Run near Great Falls, just before it joins the Potomac. Everything upstream passes here, so the Why it matters page treats it as the hypothetical town’s intake.",
    measures: ["Streamflow", "Turbidity", "Specific conductance", "Nitrate", "Dissolved oxygen", "Water temperature", "pH"]
  }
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
const hours = (h) => `${d3.format(".1f")(h)} hours`;
```

```js
display(keyHtml([...gauges.map((g) => [g.name, colorOf(g.name)]), ["Rain gauge", "#5b6f84"], ["Main stem", "#2f6f9f", "swatch-line"]]));
display(resize((width) => {
  const height = Math.min(720, Math.max(480, width * 0.9));
  return Plot.plot({
    width,
    height,
    projection: {type: "mercator", domain: frame, inset: 48},
    marks: [
      Plot.geo(basin, {fill: "#eef4f8", stroke: "#9fb4c6", strokeWidth: 1.5}),
      Plot.geo(streams, {stroke: "#7fb2d8", strokeWidth: 1.2}),
      Plot.geo(mainstem, {stroke: "#2f6f9f", strokeWidth: 3.5}),
      Plot.dot(rainGauges, {x: "lon", y: "lat", symbol: "triangle", r: 9, fill: "#5b6f84", stroke: "white", strokeWidth: 1.5}),
      Plot.text(rainGauges, {x: "lon", y: "lat", text: "name", dy: 22, fontSize: 12, fill: "#4f6275", stroke: "white", strokeWidth: 4, paintOrder: "stroke"}),
      Plot.dot(gauges, {x: "lon", y: "lat", r: 10, fill: (d) => colorOf(d.name), stroke: "white", strokeWidth: 2.5}),
      // Labels to the left of the headwater gauges and to the right of the outlet.
      Plot.text(gauges.filter((g) => g.name !== "Great Falls"), {x: "lon", y: "lat", text: "name", dx: -16, textAnchor: "end", fontSize: 15, fontWeight: 700, fill: "#17324d", stroke: "white", strokeWidth: 5, paintOrder: "stroke"}),
      Plot.text(gauges.filter((g) => g.name === "Great Falls"), {x: "lon", y: "lat", text: "name", dx: 16, dy: -8, textAnchor: "start", fontSize: 15, fontWeight: 700, fill: "#17324d", stroke: "white", strokeWidth: 5, paintOrder: "stroke"}),
      Plot.text([gauges[2]], {x: "lon", y: "lat", text: () => "to the Potomac River ↗", dx: 16, dy: 10, textAnchor: "start", fontSize: 12, fill: "#4f6275", stroke: "white", strokeWidth: 4, paintOrder: "stroke"}),
      Plot.tip([...gauges, ...rainGauges], Plot.pointer({
        x: "lon",
        y: "lat",
        title: (d) =>
          d.area
            ? `${d.name} · ${d.role}\nUSGS ${d.id} · drains ${d.area} sq mi\nMeasures ${d.measures.length} things, including ${d.measures.includes("Nitrate") ? "nitrate" : "turbidity"}`
            : `${d.name}, ${d.place}\nUSGS ${d.id} · rainfall`
      }))
    ]
  });
}));
```

<p class="chart-note">Basin outline and streams from the USGS Network-Linked Data Index (NHDPlus flowlines). Hover a gauge for details.</p>

## How a storm moves through the watershed

```js
display(html`<div class="flow-diagram travel-strip">
  <div class="flow-step"><div class="flow-num">1</div><h3>Rain falls</h3><p class="flow-big">Two rain gauges</p><p>Glade (Reston) and Churchill Road (McLean) record rain every 5 minutes, the earliest sign of a storm.</p></div>
  <div class="flow-arrow" aria-hidden="true">→</div>
  <div class="flow-step"><div class="flow-num">2</div><h3>Small streams peak</h3><p class="flow-big">~${hours(d3.mean(["Fox Lake", "South Fork"], (s) => rainLag.get(s)))} later</p><p>Fox Lake and South Fork drain small, built-up areas, so they rise and fall quickly after the middle of the rain.</p></div>
  <div class="flow-arrow" aria-hidden="true">→</div>
  <div class="flow-step"><div class="flow-num">3</div><h3>The outlet peaks</h3><p class="flow-big">~${hours(travelMedian)} after Fox Lake</p><p>Great Falls drains ten times the area and peaks about ${hours(rainLag.get("Great Falls"))} after the middle of the rain: the head start upstream gauges give.</p></div>
</div>`);
```

<p class="chart-note">Medians over the storm events behind the Storm outlook page: time from the middle of the rain to each gauge’s peak flow, and between the Fox Lake and Great Falls peaks in the same storm (${travel.length} storms, middle half ${d3.format(".1f")(d3.quantile(travel, 0.25))}–${d3.format(".1f")(d3.quantile(travel, 0.75))} hours).</p>

## The gauges

```js
display(html`<div class="gauge-cards">${gauges.map((g) => html`<div class="card gauge-card">
  <div class="gauge-role">${g.role}</div>
  <h3><span class="swatch" style="background:${colorOf(g.name)}"></span>${g.name}</h3>
  <p>${g.about}</p>
  <dl class="gauge-facts">
    <div><dt>Drains</dt><dd>${g.area} sq mi</dd></div>
    <div><dt>Typical flow</dt><dd>${d3.format(".2~r")(medianFlow.get(g.name))} ft³/s</dd></div>
    <div><dt>Storm events</dt><dd>~${Math.round(perYear.get(g.name))} a year</dd></div>
    <div><dt>Peaks after rain</dt><dd>~${d3.format(".1f")(rainLag.get(g.name))} h</dd></div>
  </dl>
  <p class="gauge-measures"><b>Measures:</b> ${g.measures.join(", ")}.</p>
  <p class="gauge-link">USGS flow record since ${g.flowSince} · <a href="https://waterdata.usgs.gov/monitoring-location/${g.id}/" target="_blank" rel="noopener">USGS site ${g.id} ↗</a></p>
</div>`)}</div>`);
```

<p class="chart-note">Typical flow is the median daily average, February 2023 to November 2026. This project uses data from February 2023 onward; USGS’s own records at these gauges go back further.</p>
