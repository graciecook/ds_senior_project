---
title: Normal ranges
toc: false
---

# Normal ranges

```js
import {lineage, recordText} from "./components/lineage.js";
display(lineage(["sensors", "airflow", "warehouse", "analysis", "page"], `ranges from ${recordText(d3.utcDay.offset(d3.min(history, (d) => d.day), 1), d3.max(history, (d) => d.day)) /* the first Eastern day is partial */}; latest reading from the ${archived ? "last" : "daily"} refresh`));
```

<p class="page-intro">What is normal for this time of year? Pick a measurement, a gauge and a date. These are the same ranges the Now page uses to flag readings.</p>

```js
import {stationOrder, colorOf, pct, logScale, toET} from "./components/storms.js";
import {archived, now} from "./components/archive.js";

const history = await FileAttachment("data/historical_daily.csv").csv({typed: true});
const latest = await FileAttachment("data/live/latest_series.csv").csv({typed: true});
```

```js
const measures = [
  {name: "Streamflow", key: "USGS:00060", unit: "ft³/s", format: ",.3~r", log: true, useLatest: true},
  {name: "Turbidity", key: "USGS:63680", unit: "FNU", format: ",.3~r", log: true, useLatest: true},
  {name: "Specific conductance", key: "USGS:00095", unit: "µS/cm", format: ",.0f", log: true, useLatest: true},
  {name: "Nitrate", key: "USGS:99133", unit: "mg/L", format: ".2f", log: false, useLatest: true},
  {name: "Dissolved oxygen", key: "USGS:00300", unit: "mg/L", format: ".1f", log: false, useLatest: false},
  {name: "Water temperature", key: "USGS:00010", unit: "°C", format: ".1f", log: false, useLatest: false},
  {name: "pH", key: "USGS:00400", unit: "", format: ".2f", log: false, useLatest: false}
];
const measureInput = Inputs.select(measures, {label: "Measurement", format: (d) => d.name, value: measures[1]});
const measure = Generators.input(measureInput);
const gaugeInput = Inputs.radio(stationOrder, {label: "Gauge", value: "Great Falls", format: (s) => html`<span><span class="swatch" style="background:${colorOf(s)}"></span>${s}</span>`});
const gauge = Generators.input(gaugeInput);
const today = toET(now()); // the last refresh while archived
const dateInput = Inputs.date({label: "Date", value: new Date(Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate()))});
const date = Generators.input(dateInput);
display(html`<div class="controls outlook-controls">${measureInput}${gaugeInput}${dateInput}</div>`);
```

```js
// ---- Daily record for the chosen gauge and measurement --------------------------------------
const doyBase = Date.UTC(2000, 0, 1);
const doyOf = (d) => Math.round((Date.UTC(2000, d.getUTCMonth(), d.getUTCDate()) - doyBase) / 864e5);
const doyGap = (a, b) => Math.min(Math.abs(a - b), 366 - Math.abs(a - b));
const fmt = (v) => (Number.isFinite(v) ? d3.format(measure.format)(v) : "–");
const withUnit = (v) => `${fmt(v)}${measure.unit ? ` ${measure.unit}` : ""}`;
const lower = measure.name === "pH" ? "pH" : measure.name.toLowerCase();
const monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

const days = history
  .filter((d) => d.station === gauge && d.indicator === measure.name && Number.isFinite(d.mean))
  .map((d) => ({...d, doy: doyOf(d.day), month: d.day.getUTCMonth(), year: d.day.getUTCFullYear(), swing: d.max - d.min}));
const stats = (v) => {
  const x = v.map((d) => d.mean).sort(d3.ascending);
  return {n: x.length, p10: d3.quantileSorted(x, 0.1), p25: d3.quantileSorted(x, 0.25), median: d3.quantileSorted(x, 0.5), p75: d3.quantileSorted(x, 0.75), p90: d3.quantileSorted(x, 0.9), swing: d3.median(v, (d) => d.swing), means: x};
};
// Normal for a date: every daily value within 15 days of it, all years (the Now page's rule).
const windowOf = (doy) => days.filter((d) => doyGap(d.doy, doy) <= 15);
const target = doyOf(date);
const normal = stats(windowOf(target));
const dateText = d3.utcFormat("%B %-d")(date);

// The latest live reading, judged the same way as on the Now page.
const live = latest
  .filter((d) => d.parameter_key === measure.key && {"USGS:USGS-01645704": "Fox Lake", "USGS:USGS-01645762": "South Fork", "USGS:USGS-01646000": "Great Falls"}[d.station_key] === gauge && Number.isFinite(d.value))
  .sort((a, b) => a.t - b.t);
const lastLive = live.at(-1);
const liveValue = lastLive ? (measure.useLatest ? lastLive.value : d3.mean(live.filter((d) => d.t > lastLive.t - 864e5), (d) => d.value)) : null;
const liveNormal = lastLive ? stats(windowOf(doyOf(new Date(Date.UTC(toET(lastLive.t).getUTCFullYear(), toET(lastLive.t).getUTCMonth(), toET(lastLive.t).getUTCDate()))))) : null;
const liveStatus = liveValue == null || !liveNormal?.n ? null : liveValue < liveNormal.p10 ? "below" : liveValue > liveNormal.p90 ? "above" : "within";
```

```js
if (!days.length) {
  display(html`<div class="outlook"><p class="outlook-empty">${gauge} has no ${lower} sensor. Nitrate is measured at South Fork and Great Falls.</p></div>`);
} else {
  display(html`<div class="outlook">
    <div class="outlook-head">Normal <b>${lower}</b> at <b>${gauge}</b> around <b>${dateText}</b>:</div>
    <div class="outlook-tiles">
      <div><div class="fig-label">Normal range</div><div class="fig-value">${fmt(normal.p10)}–${fmt(normal.p90)}</div><div class="fig-sub">${measure.unit || "pH units"}, 8 of 10 days</div></div>
      <div><div class="fig-label">Everyday range</div><div class="fig-value">${fmt(normal.p25)}–${fmt(normal.p75)}</div><div class="fig-sub">half of days</div></div>
      <div><div class="fig-label">Typical</div><div class="fig-value">${withUnit(normal.median)}</div><div class="fig-sub">median daily average</div></div>
      <div><div class="fig-label">Daily swing</div><div class="fig-value">${withUnit(normal.swing)}</div><div class="fig-sub">typical high minus low in a day</div></div>
      ${liveValue != null ? html`<div class="outlook-back"><div class="fig-label">Latest reading</div><div class="fig-value">${withUnit(liveValue)}</div><div class="fig-sub">${d3.utcFormat("%b %-d, %-I:%M %p")(toET(lastLive.t))} · <b>${liveStatus === "within" ? "normal" : `${liveStatus} normal`}</b>${measure.useLatest ? "" : " (24-h average)"}</div></div>` : ""}
    </div>
    <div class="outlook-foot">From ${normal.n} daily averages within 15 days of ${dateText}, ${d3.min(days, (d) => d.year)}–${d3.max(days, (d) => d.year)}.</div>
  </div>`);
}
```

```js
// ---- Through the year ---------------------------------------------------------------------------
const envelope = d3.range(366).map((k) => ({date: new Date(doyBase + k * 864e5), ...stats(windowOf(k))}));
const monthly = d3.range(12).map((m) => ({month: m, ...stats(days.filter((d) => d.month === m))}));
const ranked = monthly.filter((d) => d.n >= 15);
const high = d3.greatest(ranked, (d) => d.median);
const low = d3.least(ranked, (d) => d.median);
const years = [...new Set(days.map((d) => d.year))].sort();
const thisYear = years.at(-1);
const ok = (v) => Number.isFinite(v) && (!measure.log || v > 0);
const yearLines = d3.groups(days, (d) => d.year).flatMap(([year, v]) => {
  v = d3.sort(v, (d) => d.day);
  return v.flatMap((d, i) => {
    const point = {year, date: new Date(doyBase + d.doy * 864e5), mean: ok(d.mean) ? d.mean : NaN};
    return i > 0 && d.day - v[i - 1].day > 864e5 ? [{year, date: point.date, mean: NaN}, point] : [point];
  });
});
if (days.length) {
  display(html`<h2 class="now-h2">${measure.name} at ${gauge} is typically highest in ${monthLong[high.month]} and lowest in ${monthLong[low.month]}</h2>`);
  display(html`<div class="key">
    <span><span class="swatch" style="background:${colorOf(gauge)}; opacity:0.2"></span>Normal range</span>
    <span><span class="swatch" style="background:${colorOf(gauge)}; opacity:0.4"></span>Everyday range</span>
    <span><span class="swatch-line" style="background:#9aa6b2"></span>Earlier years</span>
    <span><span class="swatch-line" style="background:${colorOf(gauge)}; height:3px"></span>${thisYear}</span>
    <span><span class="swatch-line" style="background:#6a4ce2"></span>${dateText}</span>
  </div>`);
  display(resize((width) => {
    const env = envelope.filter((d) => ok(d.p10) && ok(d.p90));
    const values = [...env.flatMap((d) => [d.p10, d.p90]), ...yearLines.map((d) => d.mean)].filter(ok);
    return Plot.plot({
      width,
      height: 340,
      marginLeft: 56,
      x: {type: "utc", domain: [new Date(doyBase), new Date(doyBase + 365 * 864e5)], tickFormat: "%b", ticks: "month", label: null},
      y: measure.log ? logScale(values, {label: null}) : {label: null, grid: true, nice: true},
      marks: [
        Plot.areaY(env, {x: "date", y1: "p10", y2: "p90", fill: colorOf(gauge), fillOpacity: 0.14}),
        Plot.areaY(env, {x: "date", y1: "p25", y2: "p75", fill: colorOf(gauge), fillOpacity: 0.22}),
        Plot.lineY(yearLines.filter((d) => d.year !== thisYear), {x: "date", y: "mean", z: "year", stroke: "#9aa6b2", strokeOpacity: 0.5, strokeWidth: 1}),
        Plot.lineY(yearLines.filter((d) => d.year === thisYear), {x: "date", y: "mean", stroke: colorOf(gauge), strokeWidth: 2}),
        Plot.ruleX([new Date(doyBase + target * 864e5)], {stroke: "#6a4ce2", strokeWidth: 1.5}),
        Plot.tip(env, Plot.pointerX({x: "date", y: "median", title: (d) => `${d3.utcFormat("%B %-d")(d.date)}\nTypical ${withUnit(d.median)}\nNormal ${fmt(d.p10)}–${fmt(d.p90)}`}))
      ]
    });
  }));
} else {
  display(html`<span></span>`); // replaces the previous gauge's chart
}
```

```js
// ---- Month by month ---------------------------------------------------------------------------------
if (days.length) {
  const selMonth = date.getUTCMonth();
  display(html`<details class="chart-note"><summary>Month-by-month table</summary>
    <div class="table-scroll"><table class="status-table size-table stack-mobile">
      <thead><tr><th>Month</th><th>Typical</th><th>Normal range</th><th>Everyday range</th><th>Daily swing</th><th>Days</th></tr></thead>
      <tbody>${monthly.map((m) => html`<tr class="${m.month === selMonth ? "row-selected" : ""}">
        <th scope="row">${monthLong[m.month]}</th><td data-label="Typical">${withUnit(m.median)}</td><td data-label="Normal range">${fmt(m.p10)}–${fmt(m.p90)}</td><td data-label="Everyday range">${fmt(m.p25)}–${fmt(m.p75)}</td><td data-label="Daily swing">${withUnit(m.swing)}</td><td data-label="Days">${m.n}</td>
      </tr>`)}</tbody>
    </table></div>
  </details>`);
} else {
  display(html`<span></span>`);
}
```

```js
// ---- The same measurement at every gauge ------------------------------------------------------
const compare = stationOrder.map((s) => {
  const v = history.filter((d) => d.station === s && d.indicator === measure.name && Number.isFinite(d.mean)).map((d) => ({...d, doy: doyOf(d.day), swing: d.max - d.min}));
  return {station: s, ...stats(v.filter((d) => doyGap(d.doy, target) <= 15))};
}).filter((d) => d.n > 0);
const widest = d3.greatest(compare, (d) => d.median);
display(html`<h2 class="now-h2">${compare.length > 1 ? `Around ${dateText}, ${widest.station} usually runs highest` : `Only ${compare[0]?.station ?? gauge} measures ${lower}`}</h2>`);
display(resize((width) => Plot.plot({
  width,
  height: 40 + 34 * compare.length,
  marginLeft: 90,
  x: measure.log ? logScale(compare.flatMap((d) => [d.p10, d.p90]).filter((v) => v > 0), {label: `${measure.unit || "pH units"}${measure.log ? ", log scale" : ""}`}) : {label: measure.unit || "pH units", grid: true, nice: true},
  y: {domain: compare.map((d) => d.station), label: null, tickSize: 0},
  color: {domain: stationOrder, range: stationOrder.map(colorOf)},
  marks: [
    Plot.ruleY(compare, {y: "station", x1: "p10", x2: "p90", stroke: "station", strokeWidth: 2, strokeOpacity: 0.6}),
    Plot.ruleY(compare, {y: "station", x1: "p25", x2: "p75", stroke: "station", strokeWidth: 12}),
    Plot.dot(compare, {y: "station", x: "median", fill: "white", stroke: "station", strokeWidth: 2, r: 5}),
    Plot.tip(compare, Plot.pointerY({y: "station", x: "median", title: (d) => `${d.station}\nTypical ${withUnit(d.median)}\nNormal ${fmt(d.p10)}–${fmt(d.p90)}`}))
  ]
})));
display(html`<p class="chart-note">Thick bar: everyday range (half of days). Thin line: normal range (8 of 10 days). Dot: typical.</p>`);
```

<details class="chart-note now-details">
  <summary>How “normal” is defined</summary>
  <ul>
    <li>Each value is a day’s average of a gauge’s sensor readings, February 2023 to November 2026.</li>
    <li>The normal range for a date is the middle 80% of daily averages within 15 days of that date, all years pooled; the everyday range is the middle half.</li>
    <li>With only 3–4 years behind each date, one unusually wet or dry year can shift these ranges.</li>
  </ul>
</details>
