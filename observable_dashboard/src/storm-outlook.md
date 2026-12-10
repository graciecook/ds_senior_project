---
title: Storm outlook
toc: false
---

# Storm outlook

```js
import {lineage, recordText} from "./components/lineage.js";
display(lineage(["sensors", "airflow", "warehouse", "analysis", "page"], `storms from the record, ${recordText(d3.min(events, (d) => d.start), d3.max(events, (d) => d.end))}`));
```

<p class="page-intro">If rain is coming, what should you expect? Pick the amount and the gauge; the answer comes from every storm recorded since February 2023.</p>

```js
import {stationOrder, stationColor, colorOf, fmtDate, fmtHours, pct, signedPct, logScale, stormTimeline, kaplanMeier, keyHtml} from "./components/storms.js";

const events = await FileAttachment("data/storm_events.csv").csv({typed: true});
const curves = await FileAttachment("data/storm_curves_by_size.csv").csv({typed: true});
const storms = await FileAttachment("data/storms.csv").csv({typed: true});
const stormRain = await FileAttachment("data/storm_rain.csv").csv({typed: true});
const recordMonths = await FileAttachment("data/storm_record_months.csv").csv({typed: true});
const seriesFiles = new Map([
  [2023, FileAttachment("data/storm_series_2023.csv")],
  [2024, FileAttachment("data/storm_series_2024.csv")],
  [2025, FileAttachment("data/storm_series_2025.csv")],
  [2026, FileAttachment("data/storm_series_2026.csv")]
]);
```

```js
const sizes = [
  {label: "Under ½ inch", lo: 0.1, hi: 0.5},
  {label: "½ to 1 inch", lo: 0.5, hi: 1},
  {label: "1 to 2 inches", lo: 1, hi: 2},
  {label: "Over 2 inches", lo: 2, hi: Infinity}
];
const seasonMonths = {Winter: [12, 1, 2], Spring: [3, 4, 5], Summer: [6, 7, 8], Fall: [9, 10, 11]};
const sizeInput = Inputs.radio(sizes, {label: "Rain", format: (d) => d.label, value: sizes[1]});
const size = Generators.input(sizeInput);
const gaugeInput = Inputs.radio(stationOrder, {label: "Gauge", value: "Great Falls", format: (s) => html`<span><span class="swatch" style="background:${colorOf(s)}"></span>${s}${s === "Great Falls" ? " (intake)" : ""}</span>`});
const gauge = Generators.input(gaugeInput);
const seasonInput = Inputs.radio(["All year", "Winter", "Spring", "Summer", "Fall"], {label: "Season", value: "All year"});
const season = Generators.input(seasonInput);
display(html`<div class="controls outlook-controls">${sizeInput}${gaugeInput}${seasonInput}</div>`);
```

```js
// ---- Past storms like this one -----------------------------------------------------------
const rainEvents = events.filter((d) => d.qualifies_p90 && d.cause === "Rain");
const inSize = (d, s) => d.rain_total >= s.lo && d.rain_total < s.hi;
const inSeason = (d) => season === "All year" || d.season === season;
const matches = rainEvents.filter((d) => d.station === gauge && inSize(d, size) && inSeason(d));

// Storms per year: matches ÷ years of flow record in the chosen months.
const monthsOf = season === "All year" ? d3.range(1, 13) : seasonMonths[season];
const yearsOfRecord = d3.sum(recordMonths.filter((d) => d.station === gauge && monthsOf.includes(d.month)), (d) => d.years) / monthsOf.length;

// Fox Lake → Great Falls travel time, all storms seen at both.
const travel = d3.median(
  d3.groups(events.filter((d) => d.qualifies_p90), (d) => d.storm_id).map(([, v]) => {
    const a = v.find((d) => d.station === "Fox Lake");
    const b = v.find((d) => d.station === "Great Falls");
    return a && b ? (b.peak_time - a.peak_time) / 3600e3 : NaN;
  }).filter(Number.isFinite)
);

function summarize(v) {
  const med = (f) => d3.median(v.filter((d) => Number.isFinite(f(d))), f);
  const q = (f, p) => d3.quantile(v.filter((d) => Number.isFinite(f(d))), p, f);
  const turbRec = kaplanMeier(v.filter((d) => d.turb_responded === true).map((d) => ({time: d.turb_recovery_h, recovered: d.turb_recovered})));
  const flowRec = kaplanMeier(v.filter((d) => d.flow_recovered != null).map((d) => ({time: d.flow_recovery_h, recovered: d.flow_recovered})));
  return {
    n: v.length,
    lag: med((d) => d.rain_to_peak_h),
    surge: med((d) => d.peak_ratio),
    peakQ: med((d) => d.q_peak),
    peakQlo: q((d) => d.q_peak, 0.25),
    peakQhi: q((d) => d.q_peak, 0.75),
    turb: med((d) => (d.turb_change_pct == null ? NaN : 1 + d.turb_change_pct)),
    turbWhen: med((d) => d.turb_extreme_h),
    cond: med((d) => d.cond_change_pct),
    condWhen: med((d) => d.cond_extreme_h),
    condRose: v.filter((d) => d.cond_change_pct != null).length ? v.filter((d) => d.cond_change_pct > 0).length / v.filter((d) => d.cond_change_pct != null).length : NaN,
    nitrate: med((d) => d.nitrate_change_pct),
    turbBack: turbRec.n ? turbRec.median : null,
    flowBack: flowRec.n ? flowRec.median : null
  };
}
const s = summarize(matches);
const times = (v) => (Number.isFinite(v) ? `${d3.format(v < 10 ? ".1f" : ",.0f")(v)}×` : "–");
const when = (h) => (!Number.isFinite(h) ? "" : Math.abs(h) < 0.75 ? "at the flow peak" : h < 0 ? `${fmtHours(-h)} before the flow peak` : `${fmtHours(h)} after the flow peak`);
// Rounded: these are typical values, not precise forecasts.
const approxHours = (h) => (h === null || !Number.isFinite(h) ? "–" : h < 10 ? `${d3.format(".1~f")(h)} h` : h < 48 ? `${Math.round(h)} h` : `${d3.format(".1f")(h / 24)} days`);
const backText = (h) => (h === null ? "–" : `~${approxHours(h)}`);
```

```js
const seasonText = season === "All year" ? "" : ` in ${season.toLowerCase()}`;
display(html`<div class="outlook">
  <div class="outlook-head">After <b>${size.label.toLowerCase()}</b> of rain${seasonText}, <b>${gauge}</b> typically:</div>
  ${s.n === 0
    ? html`<p class="outlook-empty">No storms this size${seasonText} at ${gauge} in the record. Try another season or size.</p>`
    : html`<div class="outlook-tiles">
      <div><div class="fig-label">Peaks</div><div class="fig-value">${approxHours(s.lag)}</div><div class="fig-sub">after the middle of the rain${gauge === "Great Falls" ? `; ~${approxHours(travel)} after Fox Lake` : ""}</div></div>
      <div><div class="fig-label">Flow rises</div><div class="fig-value">${times(s.surge)}</div><div class="fig-sub">its pre-storm level; peak ${d3.format(",.3~r")(s.peakQ)} ft³/s (middle half ${d3.format(",.2~r")(s.peakQlo)}–${d3.format(",.2~r")(s.peakQhi)})</div></div>
      <div><div class="fig-label">Turbidity rises</div><div class="fig-value">${times(s.turb)}</div><div class="fig-sub">${when(s.turbWhen)}</div></div>
      <div><div class="fig-label">Salts change</div><div class="fig-value">${Number.isFinite(s.cond) ? signedPct(s.cond) : "–"}</div><div class="fig-sub">${when(s.condWhen)}${s.condRose >= 0.25 ? html`; <b>rose instead in ${pct(s.condRose)}</b> (road salt)` : ""}</div></div>
      ${gauge !== "Fox Lake" ? html`<div><div class="fig-label">Nitrate changes</div><div class="fig-value">${Number.isFinite(s.nitrate) ? signedPct(s.nitrate) : "–"}</div><div class="fig-sub">diluted by rainwater</div></div>` : ""}
      <div class="outlook-back"><div class="fig-label">Back to normal</div><div class="fig-value">${backText(s.turbBack)}</div><div class="fig-sub">turbidity, for half of storms; flow ${backText(s.flowBack)}</div></div>
    </div>
    <div class="outlook-foot">Based on <b>${s.n} past storm${s.n === 1 ? "" : "s"}</b> at ${gauge}${seasonText}, about ${d3.format(".1f")(matches.length / yearsOfRecord)} a year${s.n < 8 ? html` · <span class="chip chip-warn">⚠ few storms: treat as a rough guide</span>` : ""}</div>`}
</div>`);
```

```js
// ---- The typical storm of this size, over time ------------------------------------------------
const params = [
  {name: "Streamflow", log: true},
  {name: "Turbidity", log: true},
  {name: "Specific conductance", log: false},
  {name: "Nitrate", log: false}
];
const curveOf = (parameter, sizeLabel) => d3.sort(curves.filter((d) => d.station === gauge && d.parameter === parameter && d.size === sizeLabel), (d) => d.hour);
const at = (rows, h) => rows.find((d) => d.hour === h)?.median;
const turbCurve = curveOf("Turbidity", size.label);
const flowCurve = curveOf("Streamflow", size.label);
const curveTitle = turbCurve.length
  ? `A day after the peak, turbidity is typically still ${times(at(turbCurve, 24))} its pre-storm level and flow ${times(at(flowCurve, 24))}`
  : "Too few storms of this size for a typical curve";
function curveChart(p, width) {
  const mine = curveOf(p.name, size.label);
  const all = curveOf(p.name, "All storms");
  if (!mine.length && !all.length) return html`<div class="note-empty">No ${p.name.toLowerCase()} sensor at ${gauge}.</div>`;
  const values = [...mine, ...all].flatMap((d) => [d.p25, d.p75, d.median]).filter((v) => v > 0);
  return Plot.plot({
    width,
    height: 170,
    marginLeft: 46,
    marginTop: 8,
    x: {domain: [-12, 72], ticks: [0, 24, 48, 72], tickFormat: (h) => (h === 0 ? "peak" : `+${h}h`), label: null},
    y: p.log ? logScale([...values, 1], {label: null, tickFormat: (t) => `${d3.format(",~g")(+(10 ** t).toPrecision(2))}×`}) : {label: null, grid: true, tickFormat: pct, ticks: 4, domain: [Math.min(0.4, d3.min(values)), 1.1]},
    marks: [
      Plot.ruleY([1], {stroke: "#8a99a8"}),
      Plot.ruleX([0], {stroke: "#c2c2c2", strokeDasharray: "3,3"}),
      Plot.lineY(all, {x: "hour", y: "median", stroke: "#b5bec7", strokeWidth: 1.5}),
      Plot.areaY(mine, {x: "hour", y1: "p25", y2: "p75", fill: colorOf(gauge), fillOpacity: 0.15}),
      Plot.lineY(mine, {x: "hour", y: "median", stroke: colorOf(gauge), strokeWidth: 2.5}),
      Plot.tip(mine, Plot.pointerX({x: "hour", y: "median", title: (d) => `${d.hour >= 0 ? "+" : ""}${d.hour} h: ${p.log ? times(d.median) : pct(d.median)} of pre-storm (${d.events} storms)`}))
    ]
  });
}
display(html`<h2 class="now-h2">${curveTitle}</h2>`);
display(html`<div class="key"><span><span class="swatch-line" style="background:${colorOf(gauge)}; height: 3px"></span>${size.label} of rain (band: middle half of storms)</span><span><span class="swatch-line" style="background:#b5bec7"></span>All storms</span></div>`);
display(html`<div class="grid grid-cols-4 outlook-curves">${params.map((p) => html`<div class="card chart-card"><h3>${p.name}</h3><div class="chart-sub">${p.log ? "times pre-storm" : "% of pre-storm"}</div>${resize((width) => curveChart(p, width))}</div>`)}</div>`);
display(html`<p class="chart-note">All seasons. Hours from ${gauge}’s flow peak.</p>`);
```

```js
// ---- Every storm size at this gauge ----------------------------------------------------------
const sizeRows = sizes.map((z) => {
  const v = rainEvents.filter((d) => d.station === gauge && inSize(d, z) && inSeason(d));
  const t = summarize(v);
  return {size: z.label, selected: z.label === size.label, perYear: v.length / yearsOfRecord, storms: v.length, surge: t.surge, turb: t.turb, cond: t.cond, back: t.turbBack};
});
display(html`<h2 class="now-h2">Bigger storms, bigger and longer effects at ${gauge}${seasonText}</h2>
<div class="table-scroll"><table class="status-table size-table stack-mobile">
  <thead><tr><th>Rain</th><th>Storms a year</th><th>Flow rises</th><th>Turbidity rises</th><th>Salts change</th><th>Back to normal</th></tr></thead>
  <tbody>${sizeRows.map((r) => html`<tr class="${r.selected ? "row-selected" : ""}">
    <th scope="row">${r.size}</th>
    <td data-label="Storms a year">${r.storms ? d3.format(".1f")(r.perYear) : "0"}</td>
    <td data-label="Flow rises">${times(r.surge)}</td>
    <td data-label="Turbidity rises">${times(r.turb)}</td>
    <td data-label="Salts change">${Number.isFinite(r.cond) ? signedPct(r.cond) : "–"}</td>
    <td data-label="Back to normal">${r.back === null ? "–" : approxHours(r.back)}${r.storms && r.storms < 8 ? html` <span class="muted">(${r.storms} storms)</span>` : ""}</td>
  </tr>`)}</tbody>
</table></div>`);
```

```js
// ---- Past storms like this -------------------------------------------------------------------
const pastRows = d3.sort(matches, (d) => -d.peak_time).map((d) => ({
  ...d,
  turbX: d.turb_change_pct == null ? null : 1 + d.turb_change_pct,
  backText: d.turb_responded !== true ? "–" : d.turb_recovered ? approxHours(d.turb_recovery_h) : `not within ${approxHours(d.turb_recovery_h)}`
}));
const pastInput = Inputs.table(pastRows, {
  columns: ["peak_time", "season", "rain_total", "q_peak", "peak_ratio", "turbX", "backText"],
  header: {peak_time: "Peak", season: "Season", rain_total: "Rain (in)", q_peak: "Peak ft³/s", peak_ratio: "Flow rise", turbX: "Turbidity rise", backText: "Turbidity back after"},
  format: {peak_time: fmtDate, rain_total: d3.format(".2f"), q_peak: d3.format(",.3~r"), peak_ratio: times, turbX: times},
  multiple: false,
  value: pastRows[0],
  required: false,
  rows: 8,
  layout: "auto"
});
const picked = Generators.input(pastInput);
display(html`<h2 class="now-h2">${matches.length} past storm${matches.length === 1 ? "" : "s"} like this at ${gauge}: pick one to replay it</h2>`);
display(pastInput);
```

```js
const seriesCache = new Map();
function seriesForYear(year) {
  if (!seriesCache.has(year)) seriesCache.set(year, seriesFiles.get(year).csv({typed: true}));
  return seriesCache.get(year);
}
```

```js
const pickedStorm = picked ? storms.find((d) => d.storm_id === picked.storm_id) : null;
const pickedSeries = pickedStorm ? (await seriesForYear(pickedStorm.year)).filter((d) => d.storm_id === pickedStorm.storm_id) : [];
```

```js
if (pickedStorm) {
  const stormEvents = d3.sort(events.filter((d) => d.storm_id === pickedStorm.storm_id), (d) => stationOrder.indexOf(d.station));
  display(html`<div class="chart-note">${fmtDate(pickedStorm.first_peak)} · ${d3.format(".2f")(pickedStorm.rain_total)} in of rain · all three gauges, dashed lines at each gauge’s flow peak</div>`);
  // Which line is which gauge: the colors match the Gauge picker above.
  display(keyHtml(stationOrder.map((s) => [s === "Great Falls" ? "Great Falls (intake)" : s, colorOf(s), "swatch-line"])));
  display(resize((width) => stormTimeline({
    storm: pickedStorm,
    series: pickedSeries,
    rain: stormRain.filter((d) => d.storm_id === pickedStorm.storm_id),
    events: stormEvents,
    width,
    panels: ["flow", "turbidity", "conductance", "nitrate"]
  })));
} else {
  display(html`<p class="chart-note">Select a storm in the table to replay it.</p>`);
}
```

<details class="chart-note now-details">
  <summary>How storms are counted</summary>
  <ul>
    <li>A storm event is a rise in 15-minute flow to at least 1.5 times the previous day’s median, peaking above that gauge’s 90th-percentile flow for the month.</li>
    <li>Rain is the average of the Reston and McLean rain gauges from 12 hours before the rise to the peak. Events with less than 0.1 inch of recorded rain are left out here.</li>
    <li>Changes are measured against the 24 hours before the storm. “Back to normal” means within 20% of that level; storms interrupted by the next one are still counted, for as long as they were followed.</li>
  </ul>
</details>
