---
title: Storm effects
---

# Storm effects

<p class="page-intro">How do turbidity, specific conductance and nitrate change during a storm, which responds first, and how long until the stream is back to its pre-storm state? Every storm event from the Storm identification page is measured against the 24 hours before it began.</p>

```js
import {stationOrder, stationColor, colorOf, accent, seasonOrder, seasonMonths, fmtDate, fmtDateTime, fmtHours, pct, signedPct, stormLabel, keyHtml, logScale, stormTimeline, kaplanMeier, rankCorrelation} from "./components/storms.js";

const events = await FileAttachment("data/storm_events.csv").csv({typed: true});
const storms = await FileAttachment("data/storms.csv").csv({typed: true});
const curves = await FileAttachment("data/storm_response_curves.csv").csv({typed: true});
const stormRain = await FileAttachment("data/storm_rain.csv").csv({typed: true});
const seriesFiles = new Map([
  [2023, FileAttachment("data/storm_series_2023.csv")],
  [2024, FileAttachment("data/storm_series_2024.csv")],
  [2025, FileAttachment("data/storm_series_2025.csv")],
  [2026, FileAttachment("data/storm_series_2026.csv")]
]);
```

```js
const qualifying = events.filter((d) => d.qualifies_p90);

// Parameters measured per event: column prefix, units, and display rules.
const params = [
  {name: "Turbidity", prefix: "turb", unit: "FNU", log: true},
  {name: "Specific conductance", prefix: "cond", unit: "µS/cm", log: false},
  {name: "Nitrate", prefix: "nitrate", unit: "mg/L as N", log: false}
];
const paramOf = new Map(params.map((p) => [p.name, p]));
const field = (p, f) => `${paramOf.get(p).prefix}_${f}`;
const measured = (p) => qualifying.filter((d) => d[field(p, "pre")] != null && d[field(p, "change_pct")] != null);
const shareWhere = (rows, test) => rows.filter(test).length / rows.length;
const stationsWith = (p) => stationOrder.filter((s) => measured(p).some((d) => d.station === s));

const turbRows = measured("Turbidity");
const condRows = measured("Specific conductance");
const nitrateRows = measured("Nitrate");
const medianBy = (rows, f) => new Map(d3.rollups(rows, (v) => d3.median(v, f), (d) => d.station));
const turbFactor = medianBy(turbRows, (d) => 1 + d.turb_change_pct);
const condChange = medianBy(condRows, (d) => d.cond_change_pct);
const nitrateChange = medianBy(nitrateRows, (d) => d.nitrate_change_pct);
const rangeText = (map, f, stations = stationOrder) => {
  const [a, b] = d3.extent(stations.filter((s) => map.has(s)), (s) => map.get(s));
  return f(a) === f(b) ? f(a) : `${f(a)} to ${f(b)}`;
};
```

<div class="stat-grid">
  <div class="card"><div class="stat-label">Turbidity rose</div><div class="stat-value">${pct(shareWhere(turbRows, (d) => d.turb_change_pct > 0))}</div><div class="stat-sub">of ${turbRows.length} events · typical peak ${rangeText(turbFactor, (v) => `${Math.round(v)}×`)} pre-storm</div></div>
  <div class="card"><div class="stat-label">Conductance fell</div><div class="stat-value">${pct(shareWhere(condRows, (d) => d.cond_change_pct < 0))}</div><div class="stat-sub">of ${condRows.length} events · typical change ${rangeText(condChange, signedPct)}</div></div>
  <div class="card"><div class="stat-label">Nitrate fell</div><div class="stat-value">${pct(shareWhere(nitrateRows, (d) => d.nitrate_change_pct < 0))}</div><div class="stat-sub">of ${nitrateRows.length} events at South Fork and Great Falls · typical change ${rangeText(nitrateChange, signedPct, ["South Fork", "Great Falls"])}</div></div>
  <div class="card"><div class="stat-label">Storm events</div><div class="stat-value">${qualifying.length}</div><div class="stat-sub">at three gauges, ${fmtDate(d3.min(qualifying, (d) => d.peak_time))} – ${fmtDate(d3.max(qualifying, (d) => d.peak_time))}</div></div>
</div>

<div class="reading-guide">
  <p><strong>How responses are measured.</strong> The <em>pre-storm level</em> is the median over the 24 hours before an event starts. The <em>response</em> is the largest departure from that level during the event, up or down, and its timing is measured from the flow peak.</p>
  <p>A parameter has <em>recovered</em> when it is back within 20% of its pre-storm level for at least an hour. Small floors allow for sensor noise: 2 FNU for turbidity, 10 µS/cm for conductance and 0.1 mg/L for nitrate. Many recoveries are cut short by the next storm, a data gap or the 7-day limit. Those events count as “not yet recovered” for as long as they were followed, rather than being dropped.</p>
</div>

## 1. What does a typical storm do?

Each line is the median across every storm event at that gauge, relative to the pre-storm level (1 = no change), from 12 hours before the flow peak to 3 days after. The band is the middle 50% of events. Values after the next storm begins are left out.

```js
const curveSpecs = [
  {name: "Streamflow", log: true},
  {name: "Turbidity", log: true},
  {name: "Specific conductance", log: false},
  {name: "Nitrate", log: false}
];
function curveChart(spec, width) {
  const rows = d3.sort(curves.filter((d) => d.parameter === spec.name), (d) => d.hour);
  const values = rows.flatMap((d) => [d.p25, d.p75]);
  const times = (t) => `${d3.format(",~g")(+t.toPrecision(3))}×`;
  const hover = d3.groups(rows, (d) => d.hour).map(([hour, v]) => ({
    hour,
    top: d3.max(v, (d) => d.median),
    title: [`${hour >= 0 ? "+" : ""}${hour} h from the flow peak`, ...stationOrder.flatMap((s) => {
      const d = v.find((r) => r.station === s);
      return d ? [`${s}: ${spec.log ? times(d.median) : pct(d.median)} of pre-storm (${d.events} events)`] : [];
    })].join("\n")
  }));
  return Plot.plot({
    width,
    height: 230,
    marginLeft: 50,
    marginTop: 12,
    x: {domain: [-12, 72], ticks: [-12, 0, 12, 24, 36, 48, 60, 72], label: "Hours from the flow peak →"},
    y: spec.log
      ? logScale([...values, 1], {label: null, tickFormat: (t) => times(10 ** t)})
      : {label: null, grid: true, nice: true, tickFormat: pct, ticks: 5},
    color: stationColor,
    marks: [
      Plot.ruleY([1], {stroke: "#8a8a8a"}),
      Plot.ruleX([0], {stroke: "#c2c2c2", strokeDasharray: "3,3"}),
      Plot.areaY(rows, {x: "hour", y1: "p25", y2: "p75", z: "station", fill: "station", fillOpacity: 0.1}),
      Plot.lineY(rows, {x: "hour", y: "median", z: "station", stroke: "station", strokeWidth: 2}),
      Plot.ruleX(hover, Plot.pointerX({x: "hour", stroke: "#999", strokeOpacity: 0.5})),
      Plot.tip(hover, Plot.pointerX({x: "hour", y: "top", title: "title"}))
    ]
  });
}
display(keyHtml(stationOrder.map((s) => [s, colorOf(s)])));
display(html`<div class="grid grid-cols-2">${curveSpecs.map((spec) =>
  html`<div class="card chart-card"><h3>${spec.name}</h3><div class="chart-sub">${spec.log ? "times the pre-storm level, log scale" : "percent of the pre-storm level"}${spec.name === "Nitrate" ? " · no sensor at Fox Lake" : ""}</div>${resize((width) => curveChart(spec, width))}</div>`
)}</div>`);
```

```js
const curveOf = (station, parameter) => d3.sort(curves.filter((d) => d.station === station && d.parameter === parameter), (d) => d.hour);
const lowHour = (station, parameter) => d3.least(curveOf(station, parameter), (d) => d.median)?.hour;
const at = (station, parameter, hour) => curveOf(station, parameter).find((d) => d.hour === hour)?.median;
const rangeOf = (stations, f, format) => {
  const [a, b] = d3.extent(stations, f);
  return format(a) === format(b) ? format(a) : `${format(a)}–${format(b)}`;
};
const times1 = (v) => `${d3.format(".1f")(v)}×`;
```

<div class="takeaways">

- **Turbidity rises with the flow and peaks at about the same time.** At Great Falls it climbs ahead of the flow: two hours before the flow peak it is already ${Math.round(at("Great Falls", "Turbidity", -2))}× its pre-storm level, against ${Math.round(at("Great Falls", "Streamflow", -2))}× for flow. That is consistent with a “first flush” of sediment washed off nearby surfaces early in the storm.
- **Conductance and nitrate are diluted, and stay low for many hours.** A day after the flow peak, the typical event still has conductance at ${rangeOf(stationOrder, (s) => at(s, "Specific conductance", 24), pct)} and nitrate at ${rangeOf(["South Fork", "Great Falls"], (s) => at(s, "Nitrate", 24), pct)} of their pre-storm levels. This fits dilution: rain and quick runoff carry less dissolved salt and nitrate than the groundwater that feeds the stream between storms.
- **Turbidity falls back more slowly than flow.** A day after the peak, typical turbidity is still ${rangeOf(stationOrder, (s) => at(s, "Turbidity", 24), times1)} its pre-storm level, while flow is down to ${rangeOf(stationOrder, (s) => at(s, "Streamflow", 24), times1)}.

</div>

## 2. Which parameter responds first?

When each parameter reached its largest change, relative to the flow peak (0). Negative values are before the peak. The box covers the middle 50% of events and the line inside is the median.

```js
const timingRows = params.flatMap((p) =>
  qualifying
    .filter((d) => d[field(p.name, "responded")] === true && d[field(p.name, "extreme_h")] != null)
    .map((d) => ({station: d.station, parameter: p.name, hours: d[field(p.name, "extreme_h")]}))
);
const signedHours = (h) => (Math.abs(h) < 0.05 ? "0 h" : `${d3.format("+.1f")(h)} h`);
const timingMedian = new Map(d3.rollups(timingRows, (v) => d3.median(v, (d) => d.hours), (d) => d.parameter, (d) => d.station).map(([p, v]) => [p, new Map(v)]));
display(resize((width) => Plot.plot({
  width,
  height: 330,
  marginLeft: 90,
  marginRight: 130,
  x: {domain: [-12, 24], ticks: [-12, -6, 0, 6, 12, 18, 24], label: "Hours from the flow peak →", grid: true},
  y: {domain: stationOrder, label: null, tickSize: 0},
  fy: {domain: params.map((p) => p.name), label: null},
  color: stationColor,
  marks: [
    Plot.ruleX([0], {stroke: "#8a8a8a"}),
    Plot.boxX(timingRows, {x: "hours", y: "station", fy: "parameter", fill: "station", fillOpacity: 0.35, stroke: "station", r: 1.5, clip: true}),
    Plot.text([{parameter: "Nitrate", station: "Fox Lake"}], {fy: "parameter", y: "station", frameAnchor: "left", dx: 6, text: () => "No sensor at this gauge", fill: "#767676", fontSize: 11})
  ]
})));
```

<div class="takeaways">

- **Turbidity peaks first**, within about an hour of the flow peak at every gauge (median ${stationOrder.map((s) => `${signedHours(timingMedian.get("Turbidity").get(s))} at ${s}`).join(", ")}, where negative means before the peak).
- **Conductance and nitrate change later**, usually reaching their low point a median ${d3.format(".1f")(d3.min(stationOrder, (s) => timingMedian.get("Specific conductance").get(s)))}–${d3.format(".1f")(d3.max(stationOrder, (s) => timingMedian.get("Specific conductance").get(s)))} hours after the flow peak for conductance and ${d3.format(".1f")(d3.min(["South Fork", "Great Falls"], (s) => timingMedian.get("Nitrate").get(s)))}–${d3.format(".1f")(d3.max(["South Fork", "Great Falls"], (s) => timingMedian.get("Nitrate").get(s)))} hours after for nitrate. For sampling, this suggests that sediment is best caught near the flow peak and the dilution low a few hours later.

</div>

<p class="chart-note">Only events where the parameter moved beyond its recovery tolerance are included, so tiny changes with arbitrary timing do not blur the picture.</p>

## 3. Do bigger storms cause bigger changes?

Each dot is one event. Choose the measure of storm size and the parameter.

```js
const sizeParamInput = Inputs.radio(params.map((p) => p.name), {label: "Parameter", value: "Turbidity"});
const sizeParam = Generators.input(sizeParamInput);
const sizeByInput = Inputs.radio(new Map([["Flow surge (peak ÷ pre-storm flow)", "peak_ratio"], ["Event rainfall", "rain_total"]]), {label: "Storm size", value: "peak_ratio"});
const sizeBy = Generators.input(sizeByInput);
display(html`<div class="controls">${sizeParamInput}${sizeByInput}</div>`);
```

```js
const sizeSpec = paramOf.get(sizeParam);
const sizeRows = measured(sizeParam)
  .filter((d) => d[sizeBy] > 0)
  .map((d) => ({...d, x: d[sizeBy], y: sizeSpec.log ? 1 + d[field(sizeParam, "change_pct")] : d[field(sizeParam, "change_pct")]}))
  .filter((d) => !sizeSpec.log || d.y > 0);
const sizeStations = stationsWith(sizeParam);
const sizeRho = sizeStations.map((s) => {
  const v = sizeRows.filter((d) => d.station === s);
  return {station: s, rho: rankCorrelation(v.map((d) => d.x), v.map((d) => d.y)), n: v.length};
});
const xLabel = sizeBy === "peak_ratio" ? "Flow surge (peak ÷ pre-storm flow, log scale) →" : "Event rainfall (in, log scale) →";
display(resize((width) => Plot.plot({
  width,
  height: 320,
  marginLeft: 60,
  marginBottom: 40,
  x: logScale(sizeRows.map((d) => d.x), {label: xLabel}),
  y: sizeSpec.log
    ? logScale(sizeRows.map((d) => d.y), {label: "↑ Peak turbidity ÷ pre-storm (log scale)", tickFormat: (t) => `${d3.format(",~g")(+(10 ** t).toPrecision(3))}×`})
    : {label: `↑ Largest change in ${sizeParam.toLowerCase()} (% of pre-storm)`, grid: true, tickFormat: signedPct, nice: true},
  fx: {domain: sizeStations, label: null},
  color: stationColor,
  marks: [
    Plot.frame({stroke: "#e7e7e7"}),
    sizeSpec.log ? Plot.ruleY([1], {stroke: "#8a8a8a"}) : Plot.ruleY([0], {stroke: "#8a8a8a"}),
    Plot.dot(sizeRows, {x: "x", y: "y", fx: "station", fill: "station", fillOpacity: 0.55, r: 2.8}),
    Plot.text(sizeRho, {fx: "station", frameAnchor: "top-left", dx: 6, dy: 6, text: (d) => `rank correlation ${d3.format("+.2f")(d.rho)}`, fill: "currentColor", fontSize: 11}),
    Plot.tip(sizeRows, Plot.pointer({
      x: "x",
      y: "y",
      fx: "station",
      title: (d) => `${d.station} · ${fmtDate(d.peak_time)} (${d.season})\nFlow surge ${d3.format(".1f")(d.peak_ratio)}× · rain ${d3.format(".2f")(d.rain_total)} in\n${sizeParam}: ${d3.format(",.3~r")(d[field(sizeParam, "pre")])} → ${d3.format(",.3~r")(d[field(sizeParam, "extreme")])} ${sizeSpec.unit} (${signedPct(d[field(sizeParam, "change_pct")])})`
    }))
  ]
})));
```

```js
// Rank correlations for every parameter and size measure, for the takeaways.
const rhoOf = (p, by) => new Map(stationsWith(p).map((s) => {
  const v = measured(p).filter((d) => d.station === s && d[by] > 0);
  return [s, rankCorrelation(v.map((d) => d[by]), v.map((d) => d[field(p, "change_pct")]))];
}));
const rhoText = (p, by) => {
  const m = rhoOf(p, by);
  const [a, b] = d3.extent([...m.values()]);
  return `${d3.format(".2f")(a)} to ${d3.format(".2f")(b)}`;
};
```

<div class="takeaways">

- **Yes: bigger flow surges bring bigger turbidity spikes** (rank correlation ${rhoText("Turbidity", "peak_ratio")} across the gauges). Rainfall predicts turbidity less well (${rhoText("Turbidity", "rain_total")}), likely because how hard the rain falls and how wet the ground already is both shape the runoff.
- **Bigger storms dilute more.** Conductance changes more negatively as the surge grows (${rhoText("Specific conductance", "peak_ratio")}), and so does nitrate (${rhoText("Nitrate", "peak_ratio")}).
- Rank correlation runs from −1 to +1. It measures whether larger storms tend to produce larger changes, without assuming a straight-line relationship.

</div>

## 4. How long does recovery take?

Share of events that have not yet recovered, by hours since the flow peak. The curve drops as events recover. Events cut short by the next storm or a data gap stay in until they leave the record, which keeps quick, interrupted events from making recovery look faster than it is.

```js
const recSeasonInput = Inputs.radio(["All seasons", ...seasonOrder], {label: "Season", value: "All seasons", format: (s) => (s === "All seasons" ? s : `${s} (${seasonMonths[s]})`)});
const recSeason = Generators.input(recSeasonInput);
display(html`<div class="controls">${recSeasonInput}</div>`);
```

```js
const recoveryParams = [
  {name: "Streamflow", rows: (v) => v.filter((d) => d.flow_recovered != null).map((d) => ({time: d.flow_recovery_h, recovered: d.flow_recovered}))},
  ...params.map((p) => ({
    name: p.name,
    rows: (v) => v.filter((d) => d[`${p.prefix}_responded`] === true && d[`${p.prefix}_recovered`] != null).map((d) => ({time: d[`${p.prefix}_recovery_h`], recovered: d[`${p.prefix}_recovered`]}))
  }))
];
const recEvents = recSeason === "All seasons" ? qualifying : qualifying.filter((d) => d.season === recSeason);
const km = recoveryParams.flatMap((p) =>
  stationOrder.map((s) => ({parameter: p.name, station: s, ...kaplanMeier(p.rows(recEvents.filter((d) => d.station === s)))})).filter((d) => d.n > 0)
);
function kmChart(parameter, width) {
  const rows = km.filter((d) => d.parameter === parameter);
  const pts = rows.flatMap((d) => d.curve.filter((c) => c.time <= 168).map((c) => ({...c, station: d.station})));
  const medians = rows.filter((d) => d.median !== null && d.median <= 168);
  return Plot.plot({
    width,
    height: 220,
    marginLeft: 44,
    marginTop: 12,
    x: {domain: [0, 168], ticks: [0, 24, 48, 72, 96, 120, 144, 168], tickFormat: (h) => (h === 0 ? "0" : `${h / 24}d`), label: "Time since the flow peak →"},
    y: {domain: [0, 1], tickFormat: pct, grid: true, label: null},
    color: stationColor,
    marks: [
      Plot.ruleY([0.5], {stroke: "#b5b5b5", strokeDasharray: "3,3"}),
      Plot.line(pts, {x: "time", y: "survival", z: "station", stroke: "station", strokeWidth: 2, curve: "step-after"}),
      Plot.dot(medians, {x: "median", y: 0.5, fill: "station", stroke: "white", r: 4}),
      Plot.tip(pts, Plot.pointer({x: "time", y: "survival", title: (d) => `${d.station} · ${fmtHours(d.time)} after the peak\n${pct(d.survival)} not yet recovered (${d.atRisk} events still followed)`}))
    ]
  });
}
display(keyHtml([...stationOrder.map((s) => [s, colorOf(s)]), ["Dot = half of events recovered", "#b5b5b5"]]));
display(html`<div class="grid grid-cols-2">${recoveryParams.map((p) =>
  html`<div class="card chart-card"><h3>${p.name}</h3><div class="chart-sub">share of events not yet back within 20% of the pre-storm level${p.name === "Nitrate" ? " · no sensor at Fox Lake" : ""}</div>${resize((width) => kmChart(p.name, width))}</div>`
)}</div>`);
```

```js
const kmRange = (parameter) => {
  const medians = km.filter((d) => d.parameter === parameter && d.median !== null).map((d) => d.median);
  if (!medians.length) return "more than a week";
  const [a, b] = d3.extent(medians);
  return Math.round(a) === Math.round(b) ? `about ${Math.round(a)} h` : `${Math.round(a)}–${Math.round(b)} h`;
};
const censoredShare = d3.sum(km, (d) => d.censored) / d3.sum(km, (d) => d.n);
const recoveryDays = (() => {
  const [a, b] = d3.extent(km.filter((d) => d.median !== null), (d) => d.median).map((h) => Math.max(1, Math.round(h / 24)));
  return a === b ? `${a} day${a === 1 ? "" : "s"}` : `${a}–${b} days`;
})();
const kmTable = stationOrder.map((s) => ({
  station: s,
  ...Object.fromEntries(recoveryParams.map((p) => {
    const d = km.find((k) => k.parameter === p.name && k.station === s);
    return [p.name, d ? (d.median === null ? `> ${fmtHours(d3.max(d.curve, (c) => c.time))}` : fmtHours(d.median)) : "no sensor"];
  }))
}));
display(html`<div class="card chart-card"><h3>Typical recovery time${recSeason === "All seasons" ? "" : `, ${recSeason.toLowerCase()} events`}</h3><div class="chart-sub">hours from the flow peak until half of the events had recovered</div>${Inputs.table(kmTable, {
  columns: ["station", ...recoveryParams.map((p) => p.name)],
  header: {station: "Gauge"},
  select: false,
  layout: "auto"
})}</div>`);
```

<div class="takeaways">

- **Half of events are back to normal within about ${recoveryDays}.** Across the gauges, the typical recovery takes ${recoveryParams.map((p) => `${kmRange(p.name)} for ${p.name === "Streamflow" ? "flow" : p.name.toLowerCase()}`).join(", ")}${recSeason === "All seasons" ? "" : ` (${recSeason.toLowerCase()} events)`}.
- **Turbidity counts as recovered sooner than its curve in section 1 suggests**, because its 2 FNU noise floor is large next to a clear-water level of a few FNU. By that measure it recovers about as fast as flow, even though the typical event is still about twice its pre-storm turbidity a day after the peak.
- **Recovery is often interrupted.** ${pct(censoredShare)} of the events shown were cut short by the next storm, a data gap or the 7-day limit before they recovered. Leaving them out would make recovery look faster than it is.

</div>

## 5. Do winter storms behave differently?

Conductance usually falls during a storm because rain dilutes the stream. In winter, runoff can instead carry road salt and push conductance up. This chart shows how often conductance rose during an event, by season.

```js
const seasonRows = d3
  .flatRollup(condRows, (v) => ({n: v.length, rose: v.filter((d) => d.cond_change_pct > 0).length / v.length}), (d) => d.season, (d) => d.station)
  .map(([season, station, s]) => ({season, station, ...s}));
display(resize((width) => Plot.plot({
  width,
  height: 200,
  marginLeft: 70,
  marginRight: 30,
  x: {domain: [0, Math.max(0.6, d3.max(seasonRows, (d) => d.rose))], tickFormat: pct, grid: true, label: "Share of events in which conductance rose →"},
  y: {domain: seasonOrder, label: null, tickSize: 0},
  color: stationColor,
  marks: [
    Plot.ruleY(seasonOrder, {stroke: "#eeeeee"}),
    Plot.dot(seasonRows, {x: "rose", y: "season", fill: "station", r: 6, stroke: "white", strokeWidth: 2}),
    Plot.tip(seasonRows, Plot.pointer({x: "rose", y: "season", title: (d) => `${d.station} · ${d.season}\nConductance rose in ${pct(d.rose)} of ${d.n} events`}))
  ]
})));
```

```js
const bySeason = seasonOrder.map((season) => {
  const v = qualifying.filter((d) => d.season === season);
  return {
    season,
    events: v.length,
    condRose: shareWhere(v.filter((d) => d.cond_change_pct != null), (d) => d.cond_change_pct > 0),
    turb: d3.median(v.filter((d) => d.turb_change_pct != null), (d) => 1 + d.turb_change_pct),
    nitrate: d3.median(v.filter((d) => d.nitrate_change_pct != null), (d) => d.nitrate_change_pct),
    noRain: shareWhere(v, (d) => d.cause !== "Rain")
  };
});
const seasonOf = new Map(bySeason.map((d) => [d.season, d]));
display(Inputs.table(bySeason, {
  columns: ["season", "events", "condRose", "turb", "nitrate", "noRain"],
  header: {season: "Season", events: "Events", condRose: "Conductance rose", turb: "Typical turbidity peak", nitrate: "Typical nitrate change", noRain: "Little or no rain recorded"},
  format: {condRose: pct, turb: (v) => `${Math.round(v)}×`, nitrate: signedPct, noRain: pct},
  select: false,
  layout: "auto"
}));
```

<div class="takeaways">

- **Winter storms are the most likely to raise conductance** (${pct(seasonOf.get("Winter").condRose)} of winter events, against ${pct(seasonOf.get("Summer").condRose)} in summer). That pattern fits road salt being washed in, which matches the winter peak in conductance on the Historical understanding page.
- **Winter storms also cut nitrate the most** (typical change ${signedPct(seasonOf.get("Winter").nitrate)}, against ${signedPct(seasonOf.get("Summer").nitrate)} in summer), likely because winter nitrate starts from its highest level of the year.
- **Events with little or no recorded rain are uncommon in every season** (${bySeason.map((d) => `${pct(d.noRain)} in ${d.season.toLowerCase()}`).join(", ")}). They could be thunderstorms that missed both rain gauges or, in winter, snow and ice melt, which these gauges do not measure well. Snowfall records from a nearby weather station would be needed to tell them apart.

</div>

## 6. Storm explorer

Pick a storm to see how each parameter responded at each gauge.

```js
const stormsByDate = d3.sort(storms, (d) => d.first_peak);
const defaultStorm = d3.greatest(storms.filter((s) => s.gauges_p90 === 3), (s) => s.rain_total);
const stormInput = Inputs.select(stormsByDate, {label: "Storm", format: stormLabel, value: defaultStorm});
const selectedStorm = Generators.input(stormInput);
display(html`<div class="controls">${stormInput}</div>`);
```

```js
const seriesCache = new Map();
function seriesForYear(year) {
  if (!seriesCache.has(year)) seriesCache.set(year, seriesFiles.get(year).csv({typed: true}));
  return seriesCache.get(year);
}
```

```js
const stormSeries = (await seriesForYear(selectedStorm.year)).filter((d) => d.storm_id === selectedStorm.storm_id);
const stormEvents = d3.sort(events.filter((d) => d.storm_id === selectedStorm.storm_id), (d) => stationOrder.indexOf(d.station));
```

```js
display(keyHtml(stationOrder.map((s) => [s, colorOf(s)])));
display(resize((width) => stormTimeline({
  storm: selectedStorm,
  series: stormSeries,
  rain: stormRain.filter((d) => d.storm_id === selectedStorm.storm_id),
  events: stormEvents,
  width,
  panels: ["flow", "turbidity", "conductance", "nitrate"]
})));
const change = (pre, ext, pctChange, unit, asFactor = false) =>
  pre == null ? "–" : `${d3.format(",.3~r")(pre)} → ${d3.format(",.3~r")(ext)} ${unit} (${asFactor ? `${d3.format(",.2~r")(1 + pctChange)}×` : signedPct(pctChange)})`;
const recovery = (responded, h, ok) => (responded !== true ? "no clear change" : ok ? fmtHours(h) : `not within ${fmtHours(h)}`);
display(Inputs.table(stormEvents.map((e) => ({
  station: e.station,
  turbidity: change(e.turb_pre, e.turb_extreme, e.turb_change_pct, "FNU", true),
  turbRec: recovery(e.turb_responded, e.turb_recovery_h, e.turb_recovered),
  conductance: change(e.cond_pre, e.cond_extreme, e.cond_change_pct, "µS/cm"),
  condRec: recovery(e.cond_responded, e.cond_recovery_h, e.cond_recovered),
  nitrate: e.station === "Fox Lake" ? "no sensor" : change(e.nitrate_pre, e.nitrate_extreme, e.nitrate_change_pct, "mg/L"),
  nitrateRec: e.station === "Fox Lake" ? "" : recovery(e.nitrate_responded, e.nitrate_recovery_h, e.nitrate_recovered)
})), {
  header: {station: "Gauge", turbidity: "Turbidity", turbRec: "Recovered after", conductance: "Conductance", condRec: "Recovered after", nitrate: "Nitrate", nitrateRec: "Recovered after"},
  select: false,
  layout: "auto"
}));
```

<p class="chart-note">Recovery times count from each gauge’s flow peak. “Not within” means the parameter had not recovered when the next storm began, the data broke off, or 7 days passed.</p>
