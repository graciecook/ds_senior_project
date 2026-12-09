---
title: Storm identification
---

# Storm identification

<p class="page-intro">Can storm events be picked out of the streamflow record, how often do they happen, and how does each gauge respond to rain? Events are found from 15-minute flow at each gauge, then checked against rainfall.</p>

```js
import {stationOrder, stationColor, colorOf, accent, seasonOrder, fmtDate, fmtDateTime, fmtHours, pct, stormLabel, keyHtml, logScale, stormTimeline, rankCorrelation, toET} from "./components/storms.js";

const events = await FileAttachment("data/storm_events.csv").csv({typed: true});
const storms = await FileAttachment("data/storms.csv").csv({typed: true});
const sensitivity = await FileAttachment("data/storm_sensitivity.csv").csv({typed: true});
const recordMonths = await FileAttachment("data/storm_record_months.csv").csv({typed: true});
const stormRain = await FileAttachment("data/storm_rain.csv").csv({typed: true});
const seriesFiles = new Map([
  [2023, FileAttachment("data/storm_series_2023.csv")],
  [2024, FileAttachment("data/storm_series_2024.csv")],
  [2025, FileAttachment("data/storm_series_2025.csv")],
  [2026, FileAttachment("data/storm_series_2026.csv")]
]);
```

```js
// Events that top the gauge's monthly 90th percentile: the events analyzed below.
const qualifying = events.filter((d) => d.qualifies_p90);
const withRain = qualifying.filter((d) => d.cause === "Rain");
const firstPeak = d3.min(events, (d) => d.peak_time);
const lastPeak = d3.max(events, (d) => d.peak_time);
const baseRate = sensitivity.filter((d) => d.rise_ratio === 1.5 && d.percentile === "p90");
const rateOf = (station, rise, p) => sensitivity.find((d) => d.station === station && d.rise_ratio === rise && d.percentile === p);
// Share of events each stricter setting removes, as a range across gauges.
const dropRange = (rise, p) => d3.extent(stationOrder, (s) => 1 - rateOf(s, rise, p).per_year / rateOf(s, 1.5, "p90").per_year);
const fmtRange = ([a, b]) => (Math.round(a * 100) === Math.round(b * 100) ? pct(a) : `${Math.round(a * 100)}–${pct(b)}`);

// Fox Lake → Great Falls: time between the two gauges' flow peaks in the same storm.
const travel = d3
  .groups(qualifying, (d) => d.storm_id)
  .map(([, v]) => {
    const fox = v.find((d) => d.station === "Fox Lake");
    const falls = v.find((d) => d.station === "Great Falls");
    return fox && falls ? (falls.peak_time - fox.peak_time) / 3600e3 : null;
  })
  .filter((h) => h !== null);
const lagByStation = new Map(d3.rollups(withRain, (v) => d3.median(v, (d) => d.rain_to_peak_h), (d) => d.station));
const runoffRatio = new Map(d3.rollups(withRain.filter((d) => d.runoff_ratio != null), (v) => d3.median(v, (d) => d.runoff_ratio), (d) => d.station));
```

<div class="stat-grid">
  <div class="card"><div class="stat-label">Storm events</div><div class="stat-value">${qualifying.length}</div><div class="stat-sub">at the three gauges, ${fmtDate(firstPeak)} – ${fmtDate(lastPeak)}</div></div>
  <div class="card"><div class="stat-label">Distinct storms</div><div class="stat-value">${storms.length}</div><div class="stat-sub">${storms.filter((s) => s.gauges_p90 === 3).length} reached all three gauges</div></div>
  <div class="card"><div class="stat-label">Events per gauge per year</div><div class="stat-value">${Math.round(d3.min(baseRate, (d) => d.per_year))}–${Math.round(d3.max(baseRate, (d) => d.per_year))}</div><div class="stat-sub">about one a week, most in summer</div></div>
  <div class="card"><div class="stat-label">Had recorded rain</div><div class="stat-value">${pct(withRain.length / qualifying.length)}</div><div class="stat-sub">≥ 0.1 in at the two rain gauges</div></div>
</div>

<div class="reading-guide">
  <p><strong>How an event is defined.</strong> Each gauge is scanned separately, using 15-minute streamflow.</p>
  <ol>
    <li><strong>Rise:</strong> flow reaches at least 1.5 times its median over the previous 24 hours. The event starts at the low point just before that rise.</li>
    <li><strong>Size:</strong> the peak is higher than 90% of that gauge’s 15-minute readings for the same calendar month. Smaller rises are kept in the data but not analyzed.</li>
    <li><strong>End:</strong> flow falls back to within 20% of its pre-event level, the next event begins, or 72 hours pass after the last peak.</li>
    <li><strong>Separate or merge:</strong> a second peak starts a new event only if flow first gave back at least half of the previous rise. Peaks less than 6 hours apart always count as one event.</li>
    <li><strong>Storm:</strong> events at different gauges whose peaks fall within 12 hours of each other belong to the same storm.</li>
  </ol>
  <p>Rain is the average of the Glade (Reston) and Churchill Road (McLean) gauges, totaled from 12 hours before the event starts to its last peak.</p>
</div>

## 1. How often do storms happen?

Each tick is one storm event at one gauge. Purple ticks had little or no rain at either rain gauge.

```js
const causeColor = {domain: ["Rain", "Little or no rain recorded", "Rain gauges offline"], range: ["#8796a5", accent, "#d4d4d4"]};
display(keyHtml([["Rain ≥ 0.1 in", "#8796a5"], ["Little or no rain recorded", accent], ["Rain gauges offline", "#d4d4d4"]]));
display(resize((width) => Plot.plot({
  width,
  height: 150,
  marginLeft: 90,
  x: {type: "utc", label: null},
  y: {domain: stationOrder, label: null, tickSize: 0},
  color: causeColor,
  marks: [
    Plot.tickX(qualifying, {x: (d) => toET(d.peak_time), y: "station", stroke: "cause", strokeWidth: 1.5}),
    Plot.tip(qualifying, Plot.pointerX({
      x: (d) => toET(d.peak_time),
      y: "station",
      title: (d) => `${d.station} · ${fmtDateTime(d.peak_time)}\nPeak ${d3.format(",.3~r")(d.q_peak)} ft³/s (${d3.format(".1f")(d.peak_ratio)}× pre-event)\nRain ${d3.format(".2f")(d.rain_total)} in`
    }))
  ]
})));
```

```js
const yearsOf = new Map(recordMonths.map((d) => [`${d.station}|${d.month}`, d.years]));
const monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const monthlyRate = d3
  .flatRollup(qualifying, (v) => v.length, (d) => d.station, (d) => toET(d.peak_time).getUTCMonth() + 1)
  .map(([station, month, n]) => ({station, month, n, years: yearsOf.get(`${station}|${month}`), rate: n / yearsOf.get(`${station}|${month}`)}));
const rateRows = d3.sort(monthlyRate, (d) => d.month);
display(html`<div class="grid grid-cols-2">
  <div class="card chart-card"><h3>Events per year, by calendar month</h3><div class="chart-sub">events in that month ÷ years of flow record for that month</div>${resize((width) => Plot.plot({
    width,
    height: 240,
    marginLeft: 40,
    x: {type: "point", domain: d3.range(1, 13), tickFormat: (m) => (width < 420 ? monthShort[m - 1][0] : monthShort[m - 1]), label: null, padding: 0.3},
    y: {label: null, grid: true, nice: true, zero: true},
    color: stationColor,
    marks: [
      Plot.lineY(rateRows, {x: "month", y: "rate", z: "station", stroke: "station", strokeWidth: 2}),
      Plot.dot(rateRows, {x: "month", y: "rate", fill: "station", r: 2.5}),
      Plot.tip(rateRows, Plot.pointer({x: "month", y: "rate", title: (d) => `${d.station} · ${monthShort[d.month - 1]}\n${d.n} events over ${d.years} years = ${d3.format(".1f")(d.rate)} per year`}))
    ]
  }))}</div>
  <div class="card chart-card"><h3>How much the definition matters</h3><div class="chart-sub">events per year at each gauge · base = 1.5× rise and 90th percentile, as defined above</div>${Inputs.table(
    stationOrder.map((s) => ({
      station: s,
      base: rateOf(s, 1.5, "p90").per_year,
      rise2: rateOf(s, 2, "p90").per_year,
      p95: rateOf(s, 1.5, "p95").per_year,
      both: rateOf(s, 2, "p95").per_year
    })),
    {
      columns: ["station", "base", "rise2", "p95", "both"],
      header: {station: "Gauge", base: "Base", rise2: "2× rise", p95: "95th pct.", both: "Both"},
      format: {base: d3.format(".1f"), rise2: d3.format(".1f"), p95: d3.format(".1f"), both: d3.format(".1f")},
      select: false,
      layout: "auto"
    }
  )}<p class="chart-note">A 2× rise removes ${fmtRange(dropRange(2, "p90"))} of events, because real storm peaks are usually many times pre-event flow. The 95th-percentile threshold removes ${fmtRange(dropRange(1.5, "p95"))}, the smaller ones.</p></div>
</div>`);
```

```js
const summerShare = qualifying.filter((d) => d.season === "Summer").length / qualifying.length;
const multiPeak = qualifying.filter((d) => d.n_peaks > 1).length / qualifying.length;
```

<div class="takeaways">

- **Storm events are frequent: about ${Math.round(d3.mean(baseRate, (d) => d.per_year))} a year at each gauge.** Summer has the most (${pct(summerShare)} of events), likely because of frequent thunderstorms, even though summer flow is lowest.
- **The count is stable under stricter settings.** Requiring a 2× rise removes only ${fmtRange(dropRange(2, "p90"))} of events, and raising the bar to the 95th percentile removes ${fmtRange(dropRange(1.5, "p95"))}. The water-quality responses on the Storm effects page point the same way under either setting. With the stricter threshold they are somewhat larger, since only bigger storms remain.
- **${pct(multiPeak)} of events have more than one peak**, for example when several bands of rain pass within a day.

</div>

## 2. Does more rain mean more runoff?

Runoff is the extra water that passed the gauge during the event (flow above the pre-event level), spread over the gauge’s drainage area so small and large streams can be compared. Dashed diagonal lines mark where runoff equals 100%, 10% and 1% of the rain.

```js
const runoffPts = withRain.filter((d) => d.runoff_in > 0 && d.rain_total > 0);
const [rLo, rHi] = d3.extent(runoffPts, (d) => d.rain_total);
const guides = [1, 0.1, 0.01].map((share) => ({share, points: [{x: rLo, y: rLo * share}, {x: rHi, y: rHi * share}]}));
display(resize((width) => Plot.plot({
  width,
  height: 320,
  marginLeft: 56,
  marginBottom: 40,
  x: logScale(runoffPts.map((d) => d.rain_total), {label: "Event rainfall (in, log scale) →"}),
  y: logScale([...runoffPts.map((d) => d.runoff_in), rLo * 0.01, rHi], {label: "↑ Runoff depth (in, log scale)"}),
  fx: {domain: stationOrder, label: null},
  color: stationColor,
  marks: [
    Plot.frame({stroke: "#e7e7e7"}),
    ...guides.map((g) => Plot.line(g.points, {x: "x", y: "y", stroke: "#b5b5b5", strokeDasharray: "3,3"})),
    Plot.text(guides, {x: () => rLo, y: (g) => rLo * g.share, text: (g) => pct(g.share), textAnchor: "start", dx: 2, dy: -7, fill: "#8a8a8a", fontSize: 10}),
    Plot.dot(runoffPts, {x: "rain_total", y: "runoff_in", fx: "station", fill: "station", fillOpacity: 0.6, r: 3}),
    Plot.tip(runoffPts, Plot.pointer({
      x: "rain_total",
      y: "runoff_in",
      fx: "station",
      title: (d) => `${d.station} · ${fmtDate(d.peak_time)}\nRain ${d3.format(".2f")(d.rain_total)} in → runoff ${d3.format(".3f")(d.runoff_in)} in (${pct(d.runoff_ratio)})`
    }))
  ]
})));
```

<div class="takeaways">

- **More rain produces more runoff at every gauge** (rank correlation ${stationOrder.map((s) => `${d3.format(".2f")(rankCorrelation(withRain.filter((d) => d.station === s && d.runoff_in != null).map((d) => d.rain_total), withRain.filter((d) => d.station === s && d.runoff_in != null).map((d) => d.runoff_in)))} at ${s}`).join(", ")}).
- **Only a small share of rain leaves as quick runoff.** In the median event, quick runoff equals ${stationOrder.map((s) => `${pct(runoffRatio.get(s))} of the rain at ${s}`).join(", ")}. The rest soaks in, evaporates, or reaches the stream later as groundwater.

</div>

<p class="chart-note">Runoff here counts only flow above the pre-event level until the event ends, so it understates the total effect of large storms whose recessions run past the 72-hour cutoff. Drainage areas: Fox Lake 5.49, South Fork 2.71, Great Falls 57.8 square miles.</p>

## 3. How fast does each gauge respond?

Time from the middle of the rainfall (half of the rain had fallen) to the highest flow, for events with rain. The box is the middle 50% of events and the line inside it is the median.

```js
display(resize((width) => Plot.plot({
  width,
  height: 170,
  marginLeft: 90,
  x: {domain: [-2, 24], label: "Hours from the middle of the rain to peak flow →", grid: true},
  y: {domain: stationOrder, label: null, tickSize: 0},
  color: stationColor,
  marks: [
    Plot.ruleX([0], {stroke: "#c2c2c2"}),
    Plot.boxX(withRain.filter((d) => d.rain_to_peak_h != null), {x: "rain_to_peak_h", y: "station", fill: "station", fillOpacity: 0.35, stroke: "station", r: 2, clip: true})
  ]
})));
```

<div class="takeaways">

- **The two small headwater gauges peak about ${d3.format(".1f")(d3.mean(["Fox Lake", "South Fork"], (s) => lagByStation.get(s)))} hours after the middle of the rain**, and Great Falls about ${d3.format(".1f")(lagByStation.get("Great Falls"))} hours after.
- **Great Falls peaks about ${d3.format(".1f")(d3.median(travel))} hours after Fox Lake in the same storm** (median of ${travel.length} storms seen at both; middle 50% ${d3.format(".1f")(d3.quantile(travel, 0.25))}–${d3.format(".1f")(d3.quantile(travel, 0.75))} hours). It drains about ten times the area, so water from its farthest tributaries takes longer to arrive and it stays high longer.

</div>

## 4. Storm explorer

Pick a storm to see its rain and the flow response at each gauge. Use it to check how individual events were identified.

```js
const stormsByDate = d3.sort(storms, (d) => d.first_peak);
const defaultStorm = d3.greatest(storms.filter((s) => s.gauges_p90 === 3), (s) => s.rain_total);
const stormInput = Inputs.select(stormsByDate, {label: "Storm", format: stormLabel, value: defaultStorm});
const selectedStorm = Generators.input(stormInput);
display(html`<div class="controls">${stormInput}</div>`);
```

```js
// Parse each year's series file once, on first use.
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
  panels: ["flow"]
})));
display(Inputs.table(stormEvents, {
  columns: ["station", "start", "peak_time", "end", "q_pre", "q_peak", "peak_ratio", "peak_percentile", "n_peaks", "end_reason"],
  header: {station: "Gauge", start: "Start", peak_time: "Peak", end: "End", q_pre: "Pre-event ft³/s", q_peak: "Peak ft³/s", peak_ratio: "Peak ÷ pre", peak_percentile: "Monthly percentile", n_peaks: "Peaks", end_reason: "Ended because"},
  format: {
    start: fmtDateTime,
    peak_time: fmtDateTime,
    end: fmtDateTime,
    q_pre: d3.format(",.3~r"),
    q_peak: d3.format(",.3~r"),
    peak_ratio: (v) => `${d3.format(".1f")(v)}×`,
    peak_percentile: d3.format(".1%")
  },
  select: false,
  layout: "auto"
}));
```

## 5. Events without recorded rain

These events crossed the size threshold although the rain gauges recorded less than 0.1 inch. Possible causes include a thunderstorm that missed both rain gauges, snow or ice melt, or a sensor problem. They are kept in the analysis but worth reviewing individually.

```js
Inputs.table(d3.sort(qualifying.filter((d) => d.cause !== "Rain"), (d) => d.peak_time), {
  columns: ["peak_time", "station", "season", "cause", "rain_total", "q_peak", "peak_ratio", "storm_id"],
  header: {peak_time: "Peak", station: "Gauge", season: "Season", cause: "Rain record", rain_total: "Rain (in)", q_peak: "Peak ft³/s", peak_ratio: "Peak ÷ pre", storm_id: "Storm"},
  format: {peak_time: fmtDateTime, rain_total: d3.format(".2f"), q_peak: d3.format(",.3~r"), peak_ratio: (v) => `${d3.format(".1f")(v)}×`},
  select: false,
  layout: "auto",
  rows: 12
})
```

<p class="chart-note">Event table, storm windows and definitions are built by <code>observable_dashboard/build_storm_exports.R</code> from the 15-minute data cached by <code>shiny_app/prepare_data.R</code>.</p>
