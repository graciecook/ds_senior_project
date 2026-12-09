---
title: Current conditions
---

# Current conditions

<p class="page-intro">What is happening at each gauge right now, and is it unusual for this time of year? The latest readings come from the warehouse, which the pipeline keeps up to date, and are compared with the 2023–2026 record from the Historical understanding page.</p>

```js
import {stationOrder, colorOf, accent, fmtDateTime, fmtHours, pct, keyHtml, logScale, toET} from "./components/storms.js";

// Written by the pipeline's export step (the Airflow job, or the latest_conditions command).
const latest = await FileAttachment("data/live/latest_series.csv").csv({typed: true});
const latestMeta = await FileAttachment("data/live/latest_meta.json").json();
const history = await FileAttachment("data/historical_daily.csv").csv({typed: true});
const thresholds = await FileAttachment("data/storm_thresholds.csv").csv({typed: true});
```

```js
// ---- Reference tables ----------------------------------------------------------------
const stationOfKey = {
  "USGS:USGS-01645704": "Fox Lake",
  "USGS:USGS-01645762": "South Fork",
  "USGS:USGS-01646000": "Great Falls"
};
const rainGaugeOfKey = {
  "USGS:USGS-385536077204401": "Glade (Reston)",
  "USGS:USGS-385655077112201": "Churchill Road (McLean)"
};
const indicators = [
  {key: "USGS:00060", name: "Streamflow", unit: "ft³/s", log: true, format: ",.3~r"},
  {key: "USGS:63680", name: "Turbidity", unit: "FNU", log: true, format: ",.3~r"},
  {key: "USGS:00095", name: "Specific conductance", unit: "µS/cm", log: true, format: ",.0f"},
  {key: "USGS:99133", name: "Nitrate", unit: "mg/L as N", log: false, format: ".2f"},
  {key: "USGS:00300", name: "Dissolved oxygen", unit: "mg/L", log: false, format: ".1f"},
  {key: "USGS:00010", name: "Water temperature", unit: "°C", log: false, format: ".1f"},
  {key: "USGS:00400", name: "pH", unit: "", log: false, format: ".1f"}
];
const indicatorOfKey = new Map(indicators.map((d) => [d.key, d]));
const spec = new Map(indicators.map((d) => [d.name, d]));
const fmt = (indicator, v) => (Number.isFinite(v) ? d3.format(spec.get(indicator).format)(v) : "–");
const withUnit = (indicator, v) => `${fmt(indicator, v)}${spec.get(indicator).unit ? ` ${spec.get(indicator).unit}` : ""}`;
// Recovery tolerance floors, the same as on the Storm effects page.
const floors = {Turbidity: 2, "Specific conductance": 10, Nitrate: 0.1};
const monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
// All calendar logic uses Eastern time (the gauges' local time), via toET.
const partOfMonth = (date) => {
  const e = toET(date);
  return `${e.getUTCDate() <= 10 ? "early" : e.getUTCDate() <= 20 ? "mid" : "late"} ${monthLong[e.getUTCMonth()]}`;
};
const monthOf = (date) => toET(date).getUTCMonth();
// Share of reference days below (or above) a value, in words.
const rankText = (rank) => (rank >= 0.5 ? `higher than ${pct(rank)} of days` : `lower than ${pct(1 - rank)} of days`);
```

```js
// ---- Latest observations -----------------------------------------------------------------
const obs = latest
  .filter((d) => stationOfKey[d.station_key] && indicatorOfKey.has(d.parameter_key) && Number.isFinite(d.value))
  .map((d) => ({station: stationOfKey[d.station_key], indicator: indicatorOfKey.get(d.parameter_key).name, t: d.t, value: d.value}));
const rain = latest
  .filter((d) => rainGaugeOfKey[d.station_key])
  .map((d) => ({gauge: rainGaugeOfKey[d.station_key], t: d.t, value: d.value}));
const seriesOf = d3.group(d3.sort(obs, (d) => d.t), (d) => d.station, (d) => d.indicator);
const latestTime = d3.max(obs, (d) => d.t);
const windowStart = d3.min(obs, (d) => d.t);
const extractedAt = new Date(latestMeta.extracted_at_utc);
const notCurrent = latestMeta.sources.filter((s) => s.status !== "current");
const provisionalShare = d3.mean(latestMeta.sources.filter((s) => s.provisional_share != null), (s) => s.provisional_share);

// ---- Normal for this time of year: daily values within ±15 days of a date, 2023–2026 ----
const doyOf = (month, day) => Math.round((Date.UTC(2000, month, day) - Date.UTC(2000, 0, 1)) / 864e5);
const doyGap = (a, b) => Math.min(Math.abs(a - b), 366 - Math.abs(a - b));
const historyBy = d3.group(
  history
    .filter((d) => Number.isFinite(d.mean))
    .map((d) => ({...d, doy: doyOf(d.day.getUTCMonth(), d.day.getUTCDate())})),
  (d) => `${d.station}|${d.indicator}`
);
// `month` is 0–11 and `day` 1–31, both on the Eastern calendar.
function normalFor(station, indicator, month, day) {
  const target = doyOf(month, day);
  const rows = (historyBy.get(`${station}|${indicator}`) ?? []).filter((d) => doyGap(d.doy, target) <= 15);
  const means = rows.map((d) => d.mean).sort(d3.ascending);
  return {
    n: means.length,
    means,
    p10: d3.quantileSorted(means, 0.1),
    p90: d3.quantileSorted(means, 0.9),
    median: d3.quantileSorted(means, 0.5),
    low: d3.median(rows, (d) => d.min), // typical daily low
    high: d3.median(rows, (d) => d.max) // typical daily high
  };
}
const normalAt = (station, indicator, time) => {
  const e = toET(time);
  return normalFor(station, indicator, e.getUTCMonth(), e.getUTCDate());
};
```

```js
// ---- Current status of every gauge and parameter -----------------------------------------
const current = indicators.flatMap(({name}) =>
  stationOrder.map((station) => {
    const rows = seriesOf.get(station)?.get(name);
    if (!rows?.length) return {station, indicator: name, missing: true};
    const last = rows.at(-1);
    const day = rows.filter((d) => d.t > last.t - 864e5);
    const mean24 = d3.mean(day, (d) => d.value);
    const normal = normalAt(station, name, last.t);
    const rank = normal.n ? d3.bisectRight(normal.means, mean24) / normal.n : NaN;
    const hourAgo = d3.least(rows, (d) => Math.abs(d.t - (last.t - 3600e3)));
    const change = hourAgo ? last.value / hourAgo.value - 1 : NaN;
    return {
      station,
      indicator: name,
      last,
      mean24,
      normal,
      rank,
      status: !normal.n ? "unknown" : mean24 < normal.p10 ? "low" : mean24 > normal.p90 ? "high" : "normal",
      trend: change > 0.05 ? "rising" : change < -0.05 ? "falling" : "steady",
      stale: latestTime - last.t > 3 * 3600e3
    };
  })
);
const currentOf = new Map(current.map((d) => [`${d.station}|${d.indicator}`, d]));
const unusual = current.filter((d) => d.status === "low" || d.status === "high");
```

```js
// Warn when the snapshot is older than a missed daily run would explain.
const viewedAt = new Date();
const ageHours = (viewedAt - latestTime) / 3600e3;
const plural = (n, unit) => `${n} ${unit}${n === 1 ? "" : "s"}`;
const ageText = ageHours < 48 ? plural(Math.round(ageHours), "hour") : plural(Math.round(ageHours / 24), "day");
if (ageHours > 36) {
  display(html`<div class="stale-banner" role="alert"><strong>⚠ These readings are ${ageText} old.</strong> The pipeline last refreshed this page on ${fmtDateTime(extractedAt)} (Eastern time), so it shows that snapshot, not current conditions.</div>`);
}
```

```js
display(html`<div class="card freshness">
  <div><div class="stat-label">Data through</div><div class="stat-value-sm">${fmtDateTime(latestTime)}</div><div class="stat-sub">exported ${fmtDateTime(extractedAt)} · window starts ${fmtDateTime(windowStart)}</div></div>
  <div><div class="stat-label">Sources reporting</div><div class="stat-value-sm">${latestMeta.sources.length - notCurrent.length} of ${latestMeta.sources.length}</div><div class="stat-sub">${notCurrent.length ? html`<span class="chip chip-warn">⚠ ${notCurrent.map((s) => `${s.source_name} (${s.status})`).join(", ")}</span>` : "every gauge and parameter has a reading from the last 3 hours of the export"}</div></div>
  <div><div class="stat-label">Approval</div><div class="stat-value-sm">${pct(provisionalShare)} provisional</div><div class="stat-sub">USGS reviews recent readings and may revise them</div></div>
  <div><div class="stat-label">Unusual right now</div><div class="stat-value-sm">${unusual.length} of ${current.filter((d) => !d.missing).length}</div><div class="stat-sub">gauge readings outside the normal range for ${partOfMonth(latestTime)}</div></div>
</div>`);
```

<div class="reading-guide">
  <p><strong>How current is this page?</strong> It updates when the project’s pipeline runs. An Airflow job loads new USGS readings every morning at 12:00 UTC (7 AM Eastern), checks that all 22 sources arrived, and refreshes this page’s data. It is not real-time: USGS readings arrive with a short delay and are provisional, and the scheduler runs on a personal computer, so updates pause when it is off. “Data through” above shows how current the readings are.</p>
  <p><strong>How to read this page.</strong> <em>Normal</em> means the middle 80% of daily averages recorded within 15 days of today’s date in 2023–2026. A gauge is flagged when its average over the last 24 hours falls outside that range. These flags say a reading is unusual for the season, not that it is harmful.</p>
  <p>Storm status uses the same rules as the storm pages: a rise of 1.5 times the previous day’s median flow, measured from the low point where it began.</p>
</div>

## Right now

The latest 15-minute reading at each gauge, with its last-24-hour average compared with the normal range for ${partOfMonth(latestTime)}.

```js
const statusChip = (d) =>
  d.status === "high"
    ? html`<span class="chip chip-unusual">▲ Above normal</span>`
    : d.status === "low"
    ? html`<span class="chip chip-unusual">▼ Below normal</span>`
    : d.status === "normal"
    ? html`<span class="chip">● Normal</span>`
    : html`<span class="chip">No baseline</span>`;
const trendArrow = (d) => (d.indicator === "Streamflow" ? ` ${d.trend === "rising" ? "↗ rising" : d.trend === "falling" ? "↘ falling" : "→ steady"}` : "");
display(html`<div class="table-scroll"><table class="status-table">
  <thead><tr><th>Parameter</th>${stationOrder.map((s) => html`<th><span class="swatch" style="background:${colorOf(s)}"></span>${s}</th>`)}</tr></thead>
  <tbody>${indicators.map(({name}) => html`<tr>
    <th scope="row">${name}</th>
    ${stationOrder.map((s) => {
      const d = currentOf.get(`${s}|${name}`);
      if (d.missing) return html`<td class="muted">No sensor</td>`;
      return html`<td title="Normal daily average for ${partOfMonth(d.last.t)}: ${fmt(name, d.normal.p10)}–${fmt(name, d.normal.p90)}">
        <div class="status-value">${withUnit(name, d.last.value)}<span class="status-trend">${trendArrow(d)}</span></div>
        <div>${statusChip(d)}${d.stale ? html` <span class="chip chip-warn">⚠ last reading ${fmtHours((latestTime - d.last.t) / 3600e3)} old</span>` : ""}</div>
        <div class="status-sub">24-h average ${fmt(name, d.mean24)} · ${rankText(d.rank)} this time of year</div>
      </td>`;
    })}
  </tr>`)}</tbody>
</table></div>`);
```

```js
const describe = (d) => `${d.indicator.toLowerCase() === "ph" ? "pH" : d.indicator.toLowerCase()} at ${d.station} (${d.status === "high" ? "above" : "below"} normal, ${rankText(d.rank)} at this time of year)`;
display(html`<div class="takeaways"><ul>${
  unusual.length
    ? [
        html`<li><strong>${unusual.length} reading${unusual.length === 1 ? " is" : "s are"} outside the normal range for ${partOfMonth(latestTime)}:</strong> ${unusual.map(describe).join("; ")}.</li>`,
        html`<li>Everything else is within the range seen on 80% of days at this time of year.</li>`
      ]
    : html`<li><strong>Every gauge reading is within its normal range for ${partOfMonth(latestTime)}.</strong></li>`
}</ul></div>`);
```

## Is a storm under way?

The most recent rise in flow at each gauge within the exported window, and how far each parameter has returned toward its pre-storm level.

```js
// Most recent rise in flow at a gauge, found with the storm pages' rules.
function latestRise(station) {
  const flow = seriesOf.get(station)?.get("Streamflow") ?? [];
  const n = flow.length;
  if (n < 200) return {station, found: false};
  const ms = flow.map((d) => +d.t);
  const v = flow.map((d) => d.value);

  // Baseline: median flow over the previous 24 hours.
  const base = new Array(n).fill(NaN);
  for (let i = 0, lo = 0; i < n; i++) {
    while (ms[lo] <= ms[i] - 864e5) lo++;
    if (i - lo >= 48) base[i] = d3.median(v.slice(lo, i));
  }
  const trig = (i) => Number.isFinite(base[i]) && v[i] >= 1.5 * base[i];
  let last = -1;
  for (let i = n - 1; i >= 0; i--) if (trig(i)) { last = i; break; }
  if (last < 0) return {station, found: false};

  // The run of rising flow, bridging gaps of up to an hour.
  let first = last;
  for (let i = last - 1, gap = 0; i >= 0; i--) {
    if (trig(i)) { first = i; gap = 0; } else if (++gap > 4) break;
  }
  // Within the run, a new rise starts after flow gives back half of the previous one.
  let rising = true, top = first, segFirst = first, prevPeak = -1, trough = Infinity;
  let floorQ = d3.min(v.slice(Math.max(0, first - 24), first + 1));
  for (let j = first; j <= Math.min(n - 1, last + 12); j++) {
    if (rising) {
      if (v[j] > v[top]) top = j;
      if (v[j] <= floorQ + 0.5 * (v[top] - floorQ)) { rising = false; trough = v[j]; prevPeak = top; }
    } else {
      trough = Math.min(trough, v[j]);
      if (v[j] >= 1.5 * trough) { rising = true; top = j; segFirst = j; floorQ = trough; }
    }
  }
  // Start: the latest low point in the 6 hours before the rise.
  let start = segFirst;
  for (let i = segFirst; i >= Math.max(prevPeak + 1, segFirst - 24, 0); i--) if (v[i] < v[start]) start = i;
  const pre = d3.median(flow.filter((d, i) => i < start && ms[i] > ms[start] - 864e5), (d) => d.value);
  let peak = start;
  for (let i = start; i < n; i++) if (v[i] > v[peak]) peak = i;
  let end = -1;
  for (let i = peak + 1; i < n; i++) if (v[i] <= 1.2 * pre) { end = i; break; }
  const p90 = thresholds.find((d) => d.station === station && d.month === monthOf(flow[peak].t) + 1)?.p90;

  const startT = flow[start].t;
  const endT = end >= 0 ? flow[end].t : latestTime;
  const responses = ["Turbidity", "Specific conductance", "Nitrate"].map((indicator) => {
    const rows = seriesOf.get(station)?.get(indicator);
    if (!rows) return {indicator, missing: true};
    const before = rows.filter((d) => d.t < startT && d.t > startT - 864e5).map((d) => d.value);
    const during = rows.filter((d) => d.t >= startT && d.t <= endT);
    if (before.length < 24 || !during.length) return {indicator, noData: true};
    const preV = d3.median(before);
    const hi = d3.greatest(during, (d) => d.value);
    const lo = d3.least(during, (d) => d.value);
    const ext = hi.value - preV >= preV - lo.value ? hi : lo;
    const now = rows.at(-1).value;
    const tol = Math.max(0.2 * Math.abs(preV), floors[indicator]);
    // Past its pre-storm level on the other side from the extreme (e.g. clearer than before).
    const overshot = Math.sign(now - preV) !== Math.sign(ext.value - preV) && now !== preV;
    return {
      indicator,
      pre: preV,
      extreme: ext.value,
      now,
      moved: Math.abs(ext.value - preV) > tol,
      back: Math.abs(now - preV) <= tol,
      overshot,
      recovered: Math.max(0, Math.min(1, 1 - Math.abs(now - preV) / Math.abs(ext.value - preV)))
    };
  });

  return {
    station,
    found: true,
    startT,
    peakT: flow[peak].t,
    endT: end >= 0 ? flow[end].t : null,
    pre,
    peakQ: v[peak],
    nowQ: v[n - 1],
    p90,
    stormSized: p90 != null && v[peak] > p90,
    phase: end >= 0 ? "ended" : peak >= n - 4 ? "rising" : "receding",
    flowRecovered: Math.max(0, Math.min(1, (v[peak] - v[n - 1]) / (v[peak] - pre))),
    responses
  };
}
const rises = stationOrder.map(latestRise);
```

```js
const phaseChip = (r) =>
  !r.found
    ? html`<span class="chip">● No recent rise</span>`
    : r.phase === "rising"
    ? html`<span class="chip chip-unusual">▲ Rising or near peak</span>`
    : r.phase === "receding"
    ? html`<span class="chip chip-unusual">↘ Receding</span>`
    : html`<span class="chip">✓ Back to baseflow</span>`;
const responseLine = (d) => {
  if (d.missing) return html`<li class="muted">${d.indicator}: no sensor</li>`;
  if (d.noData) return html`<li class="muted">${d.indicator}: not enough data around this rise</li>`;
  const change = spec.get(d.indicator).log && d.extreme > d.pre ? `${d3.format(",.2~r")(d.extreme / d.pre)}×` : d3.format("+.0%")(d.extreme / d.pre - 1);
  return html`<li><strong>${d.indicator}:</strong> ${withUnit(d.indicator, d.pre)} before → ${withUnit(d.indicator, d.extreme)} (${change})${
    d.moved
      ? html`; now ${withUnit(d.indicator, d.now)}, ${d.back ? "back to its pre-storm level" : d.overshot ? `past its pre-storm level (${d.now < d.pre ? "lower" : "higher"} than before)` : `${pct(d.recovered)} of the way back`}`
      : "; no clear change"
  }</li>`;
};
display(html`<div class="gauge-cards">${rises.map((r) => html`<div class="card">
  <h3><span class="swatch" style="background:${colorOf(r.station)}"></span>${r.station} ${phaseChip(r)}</h3>
  ${!r.found
    ? html`<p>No rise in flow of 1.5 times the previous day’s median since ${fmtDateTime(windowStart)}.</p>`
    : html`<p>Flow began rising ${fmtDateTime(r.startT)} and peaked ${fmtDateTime(r.peakT)} at ${withUnit("Streamflow", r.peakQ)}, ${d3.format(".1f")(r.peakQ / r.pre)}× the pre-storm ${withUnit("Streamflow", r.pre)}.
        ${r.stormSized ? `That tops the ${monthLong[monthOf(r.peakT)]} 90th percentile for this gauge (${withUnit("Streamflow", r.p90)}), so it counts as a storm event.` : `That is below the ${monthLong[monthOf(r.peakT)]} 90th percentile for this gauge (${withUnit("Streamflow", r.p90)}), so it is a small rise, not a storm event.`}</p>
      <p>${r.endT ? `Flow was back near baseflow by ${fmtDateTime(r.endT)}.` : `Flow is now ${withUnit("Streamflow", r.nowQ)}, ${pct(r.flowRecovered)} of the way back, ${fmtHours((latestTime - r.peakT) / 3600e3)} after the peak.`}</p>
      <ul class="response-list">${r.responses.map(responseLine)}</ul>`}
</div>`)}</div>`);
```

```js
const rainTotals = d3.sort([...new Set(rain.map((d) => d.gauge))]).map((gauge) => {
  const rows = rain.filter((d) => d.gauge === gauge);
  const since = (hours) => d3.sum(rows.filter((d) => d.t > latestTime - hours * 3600e3), (d) => d.value);
  const wet = rows.filter((d) => d.value > 0);
  return {gauge, h24: since(24), h72: since(72), d7: since(168), lastWet: wet.length ? d3.max(wet, (d) => d.t) : null};
});
display(html`<div class="card chart-card"><h3>Rainfall</h3><div class="chart-sub">inches at each rain gauge, up to ${fmtDateTime(latestTime)}</div>${Inputs.table(rainTotals, {
  columns: ["gauge", "h24", "h72", "d7", "lastWet"],
  header: {gauge: "Rain gauge", h24: "Last 24 h", h72: "Last 3 days", d7: "Last 7 days", lastWet: "Last rain recorded"},
  format: {h24: d3.format(".2f"), h72: d3.format(".2f"), d7: d3.format(".2f"), lastWet: (t) => (t ? fmtDateTime(t) : "none in window")},
  select: false,
  layout: "auto"
})}</div>`);
```

## The last 10 days

Pick a gauge. The line is every 15-minute reading. The shaded band is the typical range within a day at this time of year (the median daily low to the median daily high, 2023–2026), so readings outside it stand out.

```js
const trendGaugeInput = Inputs.radio(stationOrder, {label: "Gauge", value: "Great Falls"});
const trendGauge = Generators.input(trendGaugeInput);
display(html`<div class="controls">${trendGaugeInput}</div>`);
```

```js
// Charts plot Eastern wall-clock times (toET) on UTC scales.
const xStart = toET(windowStart);
const xEnd = toET(latestTime);
const xDomain = [xStart, xEnd];
const days = d3.utcDay.range(d3.utcDay.floor(xStart), d3.utcDay.offset(d3.utcDay.floor(xEnd), 1));
const rainAvg = d3
  .rollups(rain, (v) => d3.mean(v, (d) => d.value), (d) => +d3.utcHour.floor(d.t), (d) => d.gauge)
  .map(([t, gauges]) => ({t: new Date(t), value: d3.sum(gauges, ([, v]) => v)}))
  .map((d) => ({...d, x: toET(d.t), x2: toET(new Date(+d.t + 3600e3))}));
function trendChart(indicator, width) {
  const s = spec.get(indicator);
  const rows = seriesOf.get(trendGauge)?.get(indicator) ?? [];
  const ok = (v) => Number.isFinite(v) && (!s.log || v > 0);
  const points = rows.filter((d) => ok(d.value)).map((d) => ({...d, x: toET(d.t)}));
  const lineRows = points.flatMap((d, j, a) => (j > 0 && d.t - a[j - 1].t > 16 * 60e3 ? [{x: d.x, value: NaN}, d] : [d]));
  const bands = days
    .map((day) => ({x1: day < xStart ? xStart : day, x2: d3.min([d3.utcDay.offset(day, 1), xEnd]), ...normalFor(trendGauge, indicator, day.getUTCMonth(), day.getUTCDate())}))
    .filter((d) => ok(d.low) && ok(d.high));
  const values = [...rows.map((d) => d.value), ...bands.flatMap((d) => [d.low, d.high])].filter(ok);
  return Plot.plot({
    width,
    height: 200,
    marginLeft: 52,
    marginTop: 10,
    x: {type: "utc", domain: xDomain, label: null},
    y: s.log ? logScale(values, {label: null}) : {label: null, grid: true, nice: true, ticks: 4},
    marks: [
      Plot.rect(bands, {x1: "x1", x2: "x2", y1: "low", y2: "high", fill: colorOf(trendGauge), fillOpacity: 0.14}),
      Plot.lineY(lineRows, {x: "x", y: "value", stroke: colorOf(trendGauge), strokeWidth: 1.6}),
      Plot.tip(points, Plot.pointerX({
        x: "x",
        y: "value",
        title: (d) => {
          const n = normalAt(trendGauge, indicator, d.t);
          return `${fmtDateTime(d.t)}\n${indicator}: ${withUnit(indicator, d.value)}\nTypical daily range for the date: ${fmt(indicator, n.low)}–${fmt(indicator, n.high)}`;
        }
      }))
    ]
  });
}
display(html`<div class="card chart-card"><h3>Rain</h3><div class="chart-sub">watershed average, inches per hour</div>${resize((width) => Plot.plot({
  width,
  height: 90,
  marginLeft: 52,
  marginTop: 6,
  x: {type: "utc", domain: xDomain, label: null},
  y: {label: null, grid: true, ticks: 2, nice: true},
  marks: [
    Plot.rectY(rainAvg, {x1: "x", x2: "x2", y: "value", fill: "#5b6f84"}),
    Plot.ruleY([0], {stroke: "#c2c2c2"}),
    Plot.tip(rainAvg, Plot.pointerX({x: "x", y: "value", title: (d) => `${fmtDateTime(d.t)}\n${d3.format(".2f")(d.value)} in that hour`}))
  ]
}))}</div>`);
display(html`<div class="grid grid-cols-2">${indicators.map(({name}) => {
  const s = spec.get(name);
  const has = seriesOf.get(trendGauge)?.has(name);
  return html`<div class="card chart-card"><h3>${name}</h3><div class="chart-sub">${s.unit || "pH units"}${s.log ? " · log scale" : ""}</div>${
    has ? resize((width) => trendChart(name, width)) : html`<div class="note-empty">No ${name.toLowerCase()} sensor at ${trendGauge}.</div>`
  }</div>`;
})}</div>`);
```

## Water-quality criteria

How often each gauge met Virginia’s water-quality criteria for this kind of stream (Class III nontidal waters, 9VAC25-260-50), over the 2023–2026 record and in the recent window.

```js
const criteria = [
  {id: "do_min", label: "Dissolved oxygen never below 4.0 mg/L", indicator: "Dissolved oxygen", test: (d) => d.min >= 4.0},
  {id: "do_avg", label: "Dissolved oxygen daily average at least 5.0 mg/L", indicator: "Dissolved oxygen", test: (d) => d.mean >= 5.0},
  {id: "ph", label: "pH between 6.0 and 9.0", indicator: "pH", test: (d) => d.min >= 6.0 && d.max <= 9.0},
  {id: "temp", label: "Water temperature at most 32 °C", indicator: "Water temperature", test: (d) => d.max <= 32}
];
// Daily min, mean and max from the 15-minute readings of the last 10 days (local days).
const fmtShortDate = (d) => d3.utcFormat("%b %-d")(toET(d));
const recentDays = d3
  .flatRollup(obs, (v) => ({min: d3.min(v, (d) => d.value), max: d3.max(v, (d) => d.value), mean: d3.mean(v, (d) => d.value)}), (d) => d.station, (d) => d.indicator, (d) => +d3.utcDay.floor(toET(d.t)))
  .map(([station, indicator, day, s]) => ({station, indicator, day: new Date(day), ...s}));
const scorecard = criteria.map((c) => ({
  ...c,
  cells: stationOrder.map((station) => {
    const past = history.filter((d) => d.station === station && d.indicator === c.indicator && Number.isFinite(d.min) && Number.isFinite(d.max));
    const recent = recentDays.filter((d) => d.station === station && d.indicator === c.indicator);
    const missed = recent.filter((d) => !c.test(d));
    return {station, pastShare: past.filter(c.test).length / past.length, pastDays: past.length, recentDays: recent.length, missed};
  })
}));
display(html`<div class="table-scroll"><table class="status-table">
  <thead><tr><th>Criterion</th>${stationOrder.map((s) => html`<th><span class="swatch" style="background:${colorOf(s)}"></span>${s}</th>`)}</tr></thead>
  <tbody>${scorecard.map((c) => html`<tr>
    <th scope="row">${c.label}</th>
    ${c.cells.map((cell) => html`<td>
      <div>${cell.missed.length
        ? html`<span class="chip chip-fail">✕ Not met on ${cell.missed.length} of ${cell.recentDays} days since ${fmtShortDate(windowStart)}</span>`
        : html`<span class="chip chip-ok">✓ Met every day since ${fmtShortDate(windowStart)}</span>`}</div>
      <div class="status-sub">2023–2026: met on ${d3.format(".1%")(cell.pastShare)} of ${d3.format(",")(cell.pastDays)} days</div>
    </td>`)}
  </tr>`)}</tbody>
</table></div>`);
```

<p class="chart-note">This is a screening comparison using continuous sensor data, much of it provisional. It is not an official water-quality assessment: Virginia DEQ assesses streams with its own sampling, averaging and data-quality rules. A day counts as meeting a criterion when every reading that day did.</p>

<details class="chart-note">
<summary>How this page is updated</summary>

1. The Airflow job `difficult_run_daily` loads the last few days of USGS observations into BigQuery and checks that all 22 sources arrived.
2. Its last step exports the latest 10 days and each source’s freshness to `src/data/live/` (`latest_series.csv` and `latest_meta.json`). The same export can be run by hand with `python -m difficult_run_pipeline.latest_conditions --bigquery-project-id difficult-run-water-quality`.
3. The running dashboard shows the new files on reload; a built copy of the site needs a rebuild. The normal ranges come from the historical exports and do not change.

</details>
