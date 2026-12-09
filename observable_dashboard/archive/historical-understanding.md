---
title: Historical understanding
---

# Historical understanding

<p class="page-intro">What does “normal” look like at each gauge? This page builds a baseline from the full daily record, so current conditions and storm responses can be compared with what is typical for the same place and time of year.</p>

```js
const raw = await FileAttachment("data/historical_daily.csv").csv({typed: true});
const coverage = await FileAttachment("data/historical_coverage.csv").csv({typed: true});
const relationships = await FileAttachment("data/historical_relationships.csv").csv({typed: true});
```

```js
// ---- Shared constants and helpers -------------------------------------------------
const stationOrder = ["Fox Lake", "South Fork", "Great Falls"];
const stationColors = ["#257de0", "#f47230", "#00b894"]; // validated for color-vision deficiency
const stationColor = {domain: stationOrder, range: stationColors};
const colorOf = (station) => stationColors[stationOrder.indexOf(station)];
const accent = "#6a4ce2"; // highlight color that is not a station color

const monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const seasonMonths = {Winter: "Dec–Feb", Spring: "Mar–May", Summer: "Jun–Aug", Fall: "Sep–Nov"};
const seasonOf = (month) => ["Winter", "Winter", "Spring", "Spring", "Spring", "Summer", "Summer", "Summer", "Fall", "Fall", "Fall", "Winter"][month];

// Units and display rules. `log` marks right-skewed parameters (storm or road-salt spikes):
// they are summarized and plotted on a log scale so a few extreme days do not dominate.
const meta = new Map([
  ["Water temperature", {unit: "°C", log: false, format: ".1f"}],
  ["Dissolved oxygen", {unit: "mg/L", log: false, format: ".1f"}],
  ["Specific conductance", {unit: "µS/cm", log: true, format: ",.0f"}],
  ["Streamflow", {unit: "ft³/s", log: true, format: ",.3~r"}],
  ["pH", {unit: "", log: false, format: ".2f"}],
  ["Turbidity", {unit: "FNU", log: true, format: ",.3~r"}],
  ["Nitrate", {unit: "mg/L as N", log: false, format: ".2f"}] // nitrate plus nitrite; no sensor at Fox Lake
]);
const lower = (indicator) => (indicator === "pH" ? indicator : indicator.toLowerCase());
const fmt = (indicator, v) => (Number.isFinite(v) ? d3.format(meta.get(indicator).format)(v) : "–");
const withUnit = (indicator, v) => `${fmt(indicator, v)}${meta.get(indicator).unit ? ` ${meta.get(indicator).unit}` : ""}`;
const axisLabel = (indicator) => `${meta.get(indicator).unit || "pH units"}${meta.get(indicator).log ? " · log scale" : ""}`;
const pct = d3.format(".0%");
const fmtDate = d3.utcFormat("%b %-d, %Y");

const doyBase = Date.UTC(2000, 0, 1); // 2000 is a leap year, so Feb 29 has a slot
const doyIndex = (date) => Math.round((date - doyBase) / 864e5);

function summarize(values) {
  const x = values.filter(Number.isFinite).sort(d3.ascending);
  return {
    n: x.length,
    p10: d3.quantileSorted(x, 0.1),
    p25: d3.quantileSorted(x, 0.25),
    median: d3.quantileSorted(x, 0.5),
    p75: d3.quantileSorted(x, 0.75),
    p90: d3.quantileSorted(x, 0.9)
  };
}

// Sparse 1–2–5 ticks for log axes (Plot's defaults draw a gridline at every minor step).
function logTicks(values) {
  const [lo, hi] = d3.extent(values.filter((x) => x > 0));
  for (const steps of [[1, 2, 5], [1, 3], [1], [1, 1.5, 2, 3, 5, 7]]) {
    const ticks = [];
    for (let k = Math.floor(Math.log10(lo)); k <= Math.ceil(Math.log10(hi)); k++) {
      for (const s of steps) {
        const t = +(s * 10 ** k).toPrecision(3);
        if (t >= lo && t <= hi) ticks.push(t);
      }
    }
    if (ticks.length >= 3 && ticks.length <= 7) return ticks;
  }
  return d3.ticks(lo, hi, 4);
}
const tickNumber = d3.format(",~g");

// Scale options in a parameter's own units: log for skewed parameters, linear otherwise.
// The log case positions log10(value) on a linear scale, because Plot's log axes blank out
// some tick labels (e.g. 5 and 50) and ignore a custom label format.
function valueScale(indicator, values, extra = {}) {
  return meta.get(indicator).log
    ? {
        type: "linear",
        transform: Math.log10,
        ticks: logTicks(values).map(Math.log10),
        tickFormat: (t) => tickNumber(+(10 ** t).toPrecision(3)),
        grid: true,
        ...extra
      }
    : {type: "linear", nice: true, ticks: 5, grid: true, ...extra};
}

function stationKey(stations = stationOrder) {
  return html`<div class="key">${stations.map((s) => html`<span><span class="swatch" style="background:${colorOf(s)}"></span>${s}</span>`)}</div>`;
}

function chartCard(title, subtitle, render) {
  return html`<div class="card chart-card"><h3>${title}</h3><div class="chart-sub">${subtitle}</div>${resize(render)}</div>`;
}
```

```js
// ---- Baseline statistics, computed from daily means ---------------------------------
const daily = raw
  .filter((d) => meta.has(d.indicator) && Number.isFinite(d.mean))
  .map((d) => {
    const month = d.day.getUTCMonth();
    return {
      station: d.station,
      indicator: d.indicator,
      day: d.day,
      mean: d.mean,
      month,
      year: d.day.getUTCFullYear(),
      doyDate: new Date(Date.UTC(2000, month, d.day.getUTCDate())),
      dayRange: Number.isFinite(d.max) && Number.isFinite(d.min) ? d.max - d.min : NaN
    };
  });

const firstDay = d3.min(daily, (d) => d.day);
const lastDay = d3.max(daily, (d) => d.day);

// One row per parameter × station × calendar month, pooling all years.
const monthly = d3
  .flatRollup(
    daily,
    (v) => ({
      ...summarize(v.map((d) => d.mean)),
      range: summarize(v.map((d) => d.dayRange)),
      years: d3.rollups(v, (g) => g.length, (d) => d.year).filter(([, n]) => n >= 15).length
    }),
    (d) => d.indicator,
    (d) => d.station,
    (d) => d.month
  )
  .map(([indicator, station, month, s]) => ({indicator, station, month, ...s}));

const annual = d3
  .flatRollup(daily, (v) => summarize(v.map((d) => d.mean)), (d) => d.indicator, (d) => d.station)
  .map(([indicator, station, s]) => ({indicator, station, ...s}));
const annualOf = new Map(annual.map((d) => [`${d.indicator}|${d.station}`, d]));

// Not every parameter is measured at every gauge (Fox Lake has no nitrate sensor).
const stationsWith = (indicator) => stationOrder.filter((s) => annualOf.has(`${indicator}|${s}`));
const stationsWithout = (indicator) => stationOrder.filter((s) => !annualOf.has(`${indicator}|${s}`));
const sensorNote = (indicator) => (stationsWithout(indicator).length ? ` · no sensor at ${stationsWithout(indicator).join(", ")}` : "");
const sharedIndicators = [...meta.keys()].filter((ind) => stationsWithout(ind).length === 0);
const partialIndicators = [...meta.keys()].filter((ind) => stationsWithout(ind).length > 0);

// Seasonal signal (η²): the share of day-to-day variance explained by calendar month.
function etaSquared(rows, log) {
  const pts = rows.filter((d) => !log || d.mean > 0).map((d) => ({month: d.month, x: log ? Math.log(d.mean) : d.mean}));
  const grand = d3.mean(pts, (d) => d.x);
  const monthMean = d3.rollup(pts, (g) => d3.mean(g, (d) => d.x), (d) => d.month);
  const total = d3.sum(pts, (d) => (d.x - grand) ** 2);
  const within = d3.sum(pts, (d) => (d.x - monthMean.get(d.month)) ** 2);
  return 1 - within / total;
}
const seasonality = d3
  .flatRollup(daily, (v) => etaSquared(v, meta.get(v[0].indicator).log), (d) => d.indicator, (d) => d.station)
  .map(([indicator, station, eta]) => ({indicator, station, eta}));

const strengthOf = (eta) => (eta >= 0.6 ? "Strong" : eta >= 0.25 ? "Moderate" : "Weak");

// Month a parameter is typically highest / lowest. Each gauge is divided by its own average first,
// so a large stream and a small one count equally.
function extremeMonths(indicator, pick = (d) => d.median) {
  const rows = monthly.filter((d) => d.indicator === indicator);
  const stationMean = d3.rollup(rows, (v) => d3.mean(v, pick), (d) => d.station);
  const rel = d3
    .rollups(rows, (v) => d3.mean(v, (d) => pick(d) / stationMean.get(d.station)), (d) => d.month)
    .sort((a, b) => a[1] - b[1]);
  return {low: rel[0][0], high: rel.at(-1)[0]};
}

const seasonSummary = d3
  .groups(seasonality, (d) => d.indicator)
  .map(([indicator, rows]) => {
    const eta = d3.mean(rows, (d) => d.eta);
    return {
      indicator,
      eta,
      strength: strengthOf(eta),
      min: d3.min(rows, (d) => d.eta),
      max: d3.max(rows, (d) => d.eta),
      ...Object.fromEntries(rows.map((d) => [d.station, d.eta])),
      ...extremeMonths(indicator),
      rangeHigh: extremeMonths(indicator, (d) => d.range.median).high
    };
  })
  .sort((a, b) => d3.descending(a.eta, b.eta));
const summaryOf = new Map(seasonSummary.map((d) => [d.indicator, d]));
const indicatorOrder = seasonSummary.map((d) => d.indicator);

const yearsPerMonth = d3.extent(monthly, (d) => d.years);
const phSwing = d3.max(stationOrder, (s) => {
  const v = monthly.filter((d) => d.indicator === "pH" && d.station === s);
  return d3.max(v, (d) => d.median) - d3.min(v, (d) => d.median);
});
const nitrateSwing = d3.rollup(
  daily.filter((d) => d.indicator === "Nitrate" && Number.isFinite(d.dayRange)),
  (v) => d3.median(v, (d) => d.dayRange),
  (d) => d.station
);
```

<div class="stat-grid">
  <div class="card"><div class="stat-label">Record length</div><div class="stat-value">${((lastDay - firstDay) / (365.25 * 864e5)).toFixed(1)} years</div><div class="stat-sub">${fmtDate(firstDay)} – ${fmtDate(lastDay)}</div></div>
  <div class="card"><div class="stat-label">Series</div><div class="stat-value">${annual.length}</div><div class="stat-sub">${sharedIndicators.length} parameters at all ${stationOrder.length} gauges${partialIndicators.map((ind) => `, ${lower(ind)} at ${stationsWith(ind).length}`).join("")}</div></div>
  <div class="card"><div class="stat-label">Days per series</div><div class="stat-value">${d3.format(",")(Math.round(d3.median(annual, (d) => d.n)))}</div><div class="stat-sub">median across the ${annual.length} series</div></div>
  <div class="card"><div class="stat-label">Years behind each month</div><div class="stat-value">${yearsPerMonth[0]}–${yearsPerMonth[1]}</div><div class="stat-sub">years with ≥ 15 days in that month</div></div>
</div>

<div class="reading-guide">
  <p><strong>How “typical” is defined.</strong> Every value is a daily average of a gauge’s continuous sensor readings. The <em>median</em> is the middle day. The <em>middle 50%</em> of days (25th–75th percentile) is the everyday normal range. The <em>middle 80%</em> (10th–90th percentile) is a wider range that still leaves out the most extreme days.</p>
  <p>Seasonal summaries pool all years by calendar month, so they describe an average year, not a trend. Specific conductance, streamflow and turbidity are skewed by short spikes from storms and road salt, so they are summarized and plotted on log scales.</p>
  <p><em>Nitrate</em> here is nitrate plus nitrite, reported as nitrogen (mg/L as N) by in-stream sensors. Only South Fork and Great Falls have one, so nitrate appears for those two gauges.</p>
</div>

## 1. Which parameters vary most by season?

Each dot shows, for one gauge, how much of a parameter’s day-to-day variation is explained by the calendar month. Near 100% means the month alone predicts the typical value well. Near 0% means most of the variation comes from something else, usually storms.

```js
display(stationKey());
display(resize((width) => Plot.plot({
  width,
  height: 60 + 38 * indicatorOrder.length,
  marginTop: 34,
  marginLeft: 140,
  marginRight: 70,
  x: {domain: [0, 1], tickFormat: "%", label: "Share of daily variation explained by calendar month →", grid: true},
  y: {domain: indicatorOrder, label: null, tickSize: 0},
  color: stationColor,
  marks: [
    Plot.ruleX([0.25, 0.6], {stroke: "#c2c2c2"}),
    Plot.text(
      [{x: 0.125, label: "Weak"}, {x: 0.425, label: "Moderate"}, {x: 0.8, label: "Strong"}],
      {x: "x", text: "label", frameAnchor: "top", dy: -20, fill: "#666", fontSize: 11}
    ),
    Plot.ruleY(seasonSummary, {y: "indicator", x1: "min", x2: "max", stroke: "#c2c2c2", strokeWidth: 2}),
    Plot.dot(seasonality, {x: "eta", y: "indicator", fill: "station", r: 6, stroke: "white", strokeWidth: 2}),
    Plot.text(seasonSummary, {x: "max", y: "indicator", text: (d) => `avg ${pct(d.eta)}`, dx: 12, textAnchor: "start", fill: "currentColor", fontSize: 11}),
    Plot.tip(seasonality, Plot.pointer({
      x: "eta",
      y: "indicator",
      title: (d) => `${d.station} · ${d.indicator}\n${pct(d.eta)} of daily variation explained by month`
    }))
  ]
})));
```

```js
// Inputs.table leaves missing cells blank, so label gauges without a sensor explicitly.
Inputs.table(seasonSummary.map((d) => ({...d, ...Object.fromEntries(stationsWithout(d.indicator).map((s) => [s, "no sensor"]))})), {
  columns: ["indicator", "strength", "eta", ...stationOrder, "high", "low"],
  header: {indicator: "Parameter", strength: "Signal", eta: "Average", high: "Highest in", low: "Lowest in"},
  format: {
    eta: pct,
    ...Object.fromEntries(stationOrder.map((s) => [s, (v) => (typeof v === "number" ? pct(v) : v)])),
    high: (m) => monthShort[m],
    low: (m) => monthShort[m]
  },
  layout: "auto",
  select: false,
  rows: indicatorOrder.length + 1
})
```

<div class="takeaways">

- **Water temperature and dissolved oxygen are by far the most seasonal** (about ${pct(summaryOf.get("Water temperature").eta)} and ${pct(summaryOf.get("Dissolved oxygen").eta)} of daily variation explained by month). They mirror each other. Temperature peaks in ${monthLong[summaryOf.get("Water temperature").high]} and oxygen bottoms out in ${monthLong[summaryOf.get("Dissolved oxygen").low]}, because warm water holds less dissolved oxygen.
- **Nitrate is next (${pct(summaryOf.get("Nitrate").eta)}, averaged over South Fork and Great Falls).** It is highest in late winter (${monthLong[summaryOf.get("Nitrate").high]} on average) and lowest in ${monthLong[summaryOf.get("Nitrate").low]}. This is consistent with plants, algae and stream microbes removing more nitrogen during the warm growing season. South Fork typically runs about ${d3.format(".1f")(annualOf.get("Nitrate|South Fork").median / annualOf.get("Nitrate|Great Falls").median)} times Great Falls’ level.
- **Specific conductance (${pct(summaryOf.get("Specific conductance").eta)}) and streamflow (${pct(summaryOf.get("Streamflow").eta)}) follow.** Each has a clear seasonal shape, but storms and salt pulses add a lot of day-to-day noise around it. Conductance is highest in ${monthLong[summaryOf.get("Specific conductance").high]}, consistent with winter road-salt runoff. Streamflow is highest in ${monthLong[summaryOf.get("Streamflow").high]} and lowest in ${monthLong[summaryOf.get("Streamflow").low]}: while trees are dormant more rain reaches the stream, and by late summer they draw down soil water.
- **pH (${pct(summaryOf.get("pH").eta)}) and turbidity (${pct(summaryOf.get("Turbidity").eta)}) are the least seasonal.** pH’s monthly medians shift by at most ${fmt("pH", phSwing)} units at any gauge, which is real but small. Turbidity is driven by individual storms more than by the time of year, so a seasonal baseline alone will not predict it well.

</div>

<p class="chart-note">Method: η² = 1 − (variation of daily values around their month’s average) ÷ (variation around the overall average). It is computed on log values for the three skewed parameters. The Weak / Moderate / Strong cut-offs at 25% and 60% are rules of thumb for this page, not standards.</p>

## 2. What does a typical year look like?

Each panel shows the monthly median in real units (line) and the range of ordinary days in that month (band), pooled across all years. Panels run from most to least seasonal. Each has its own y-axis, so compare *shapes* across panels and *levels* within a panel.

```js
const bandInput = Inputs.radio(
  new Map([["Middle 50% of days", "iqr"], ["Middle 80% of days", "wide"], ["Medians only", "none"]]),
  {label: "Shaded band", value: "iqr"}
);
const band = Generators.input(bandInput);
const stationInput = Inputs.checkbox(stationOrder, {
  label: "Gauges",
  value: stationOrder,
  format: (s) => html`<span><span class="swatch" style="background:${colorOf(s)}"></span>${s}</span>`
});
const shownStations = Generators.input(stationInput);
display(html`<div class="controls">${bandInput}${stationInput}</div>`);
```

```js
function monthlyChart(indicator, width, {metric = "value", band = "iqr", stations = stationOrder} = {}) {
  const m = meta.get(indicator);
  const rows = d3
    .sort(monthly.filter((d) => d.indicator === indicator && stations.includes(d.station)), (d) => d.month)
    .map((d) => {
      const s = metric === "range" ? d.range : d;
      return {
        station: d.station,
        month: d.month,
        median: s.median,
        lo: band === "wide" ? s.p10 : s.p25,
        hi: band === "wide" ? s.p90 : s.p75
      };
    })
    .filter((d) => !m.log || d.median > 0);
  const bandRows = band === "none" ? [] : rows.filter((d) => !m.log || d.lo > 0);
  const hover = d3.groups(rows, (d) => d.month).map(([month, v]) => ({
    month,
    top: d3.max(v, (d) => (band === "none" ? d.median : d.hi)),
    title: [
      monthLong[month],
      ...stationOrder.flatMap((s) => {
        const d = v.find((r) => r.station === s);
        if (!d) return [];
        const range = band === "none" ? "" : `  (${fmt(indicator, d.lo)}–${fmt(indicator, d.hi)})`;
        return [`${s}: ${fmt(indicator, d.median)}${range}`];
      })
    ].join("\n")
  }));
  return Plot.plot({
    width,
    height: 220,
    marginLeft: 46,
    marginRight: 10,
    marginTop: 12,
    x: {type: "point", domain: d3.range(12), tickFormat: (i) => (width < 340 ? monthShort[i][0] : monthShort[i]), tickSize: 0, padding: 0.3, label: null},
    y: valueScale(indicator, [...rows.map((d) => d.median), ...bandRows.flatMap((d) => [d.lo, d.hi])], {label: null}),
    color: stationColor,
    marks: [
      Plot.areaY(bandRows, {x: "month", y1: "lo", y2: "hi", z: "station", fill: "station", fillOpacity: 0.13, curve: "monotone-x"}),
      Plot.lineY(rows, {x: "month", y: "median", z: "station", stroke: "station", strokeWidth: 2, curve: "monotone-x"}),
      Plot.dot(rows, {x: "month", y: "median", fill: "station", r: 2.5}),
      Plot.ruleX(hover, Plot.pointerX({x: "month", stroke: "#999", strokeOpacity: 0.5})),
      Plot.tip(hover, Plot.pointerX({x: "month", y: "top", title: "title"}))
    ]
  });
}
```

```js
display(html`<div class="grid grid-cols-2">${indicatorOrder.map((ind) =>
  chartCard(ind, `${axisLabel(ind)} · ${summaryOf.get(ind).strength.toLowerCase()} seasonal signal${sensorNote(ind)}`, (width) =>
    monthlyChart(ind, width, {band, stations: shownStations})
  )
)}</div>`);
```

<p class="chart-note">Hover a month to see each gauge’s median and band. The gauges drain very different areas: Great Falls carries roughly ten times Fox Lake’s flow. Log scales let you compare the shape of their seasonal cycles rather than their size.</p>

## 3. How much do values swing within a day?

A daily average hides the cycle inside each day. These panels show the typical gap between each day’s highest and lowest reading, by month. They give a baseline for telling a storm response apart from an ordinary day–night swing.

```js
display(stationKey());
display(html`<div class="grid grid-cols-2">${indicatorOrder.map((ind) =>
  chartCard(ind, `daily high − daily low · ${axisLabel(ind)}${sensorNote(ind)}`, (width) => monthlyChart(ind, width, {metric: "range"}))
)}</div>`);
```

<div class="takeaways">

- **Dissolved oxygen** swings most within a day in ${monthLong[summaryOf.get("Dissolved oxygen").rangeHigh]}, and **water temperature** in ${monthLong[summaryOf.get("Water temperature").rangeHigh]}. This is likely because sunlight reaches the stream before the trees leaf out. Algae add oxygen by day, respiration removes it at night, and the sun heats the shallow water.
- **Specific conductance** swings most in ${monthLong[summaryOf.get("Specific conductance").rangeHigh]}, when salty melt and runoff pulses pass through within hours.
- **Streamflow** and **turbidity** swing most in ${summaryOf.get("Streamflow").rangeHigh === summaryOf.get("Turbidity").rangeHigh ? monthLong[summaryOf.get("Streamflow").rangeHigh] : `${monthLong[summaryOf.get("Streamflow").rangeHigh]} and ${monthLong[summaryOf.get("Turbidity").rangeHigh]}`}, when short, intense thunderstorms raise and drop the stream within a day.
- **Nitrate** barely moves within a day. The typical gap between a day’s high and low is ${withUnit("Nitrate", nitrateSwing.get("South Fork"))} at South Fork and ${withUnit("Nitrate", nitrateSwing.get("Great Falls"))} at Great Falls, small next to the difference between its winter and summer levels.

</div>

<p class="chart-note">Line = median daily swing for that month; band = middle 50% of days. pH is recorded to the nearest 0.1 unit, so its daily swing moves in steps of 0.1.</p>

## 4. Is every year the same?

Pick a parameter and gauge. The shaded envelope is the typical range for each calendar date across all years, using a 31-day window centered on that date. Gray lines are individual years and the highlighted year is in color. This shows whether the average year above is a fair summary, or whether some years (droughts, wet springs, salty winters) depart from it.

```js
const paramInput = Inputs.select(indicatorOrder, {label: "Parameter", value: "Dissolved oxygen"});
const param = Generators.input(paramInput);
const siteInput = Inputs.radio(stationOrder, {label: "Gauge", value: "Great Falls"});
const site = Generators.input(siteInput);
const yearOptions = d3.sort(new Set(daily.map((d) => d.year)));
const yearInput = Inputs.radio(yearOptions, {label: "Highlight year", value: yearOptions.at(-1), format: String});
const focusYear = Generators.input(yearInput);
display(html`<div class="controls">${paramInput}${siteInput}${yearInput}</div>`);
```

```js
const series = daily.filter((d) => d.indicator === param && d.station === site).sort((a, b) => a.day - b.day);

// Typical range for each calendar date: percentiles of every value within ±15 days, all years pooled.
const envelope = (() => {
  const bins = Array.from({length: 366}, () => []);
  for (const d of series) bins[doyIndex(d.doyDate)].push(d.mean);
  return d3.range(366).map((k) => {
    const values = [];
    for (let j = -15; j <= 15; j++) values.push(...bins[(k + j + 366) % 366]);
    return {date: new Date(doyBase + k * 864e5), ...summarize(values)};
  });
})();

// Insert a break wherever a day is missing so gaps are not drawn as straight lines.
const yearLines = d3.groups(series, (d) => d.year).flatMap(([year, v]) =>
  v.flatMap((d, i) => (i > 0 && d.day - v[i - 1].day > 864e5 ? [{year, doyDate: d.doyDate, mean: NaN}, d] : [d]))
);
```

```js
const focus = series.filter((d) => d.year === focusYear).map((d) => ({...d, env: envelope[doyIndex(d.doyDate)]}));
const focusAbove = focus.filter((d) => d.mean > d.env.p90).length;
const focusBelow = focus.filter((d) => d.mean < d.env.p10).length;
```

```js
const focusColor = colorOf(site);
if (!series.length) {
  display(html`<div class="note-empty">${site} has no ${lower(param)} sensor. Choose ${stationsWith(param).join(" or ")} to see ${lower(param)}.</div>`);
} else {
display(html`<div class="key">
  <span><span class="swatch" style="background:${focusColor}; opacity:0.18"></span>Middle 80% of all years</span>
  <span><span class="swatch" style="background:${focusColor}; opacity:0.4"></span>Middle 50%</span>
  <span><span class="swatch-line" style="background:#8a8a8a"></span>Other years</span>
  <span><span class="swatch-line" style="background:${focusColor}; height:3px"></span>${focusYear}</span>
</div>`);
display(resize((width) => {
  const m = meta.get(param);
  const ok = (v) => Number.isFinite(v) && (!m.log || v > 0);
  const env = envelope.filter((d) => ok(d.p10) && ok(d.p90));
  const lines = yearLines.map((d) => (ok(d.mean) ? d : {...d, mean: NaN}));
  const points = focus.filter((d) => ok(d.mean));
  return Plot.plot({
    width,
    height: 380,
    marginLeft: 56,
    marginTop: 16,
    x: {type: "utc", domain: [new Date(doyBase), new Date(doyBase + 365 * 864e5)], tickFormat: "%b", ticks: "month", label: null},
    y: valueScale(param, [...env.flatMap((d) => [d.p10, d.p90]), ...lines.map((d) => d.mean)], {label: `↑ ${param} (${axisLabel(param)})`}),
    marks: [
      Plot.areaY(env, {x: "date", y1: "p10", y2: "p90", fill: focusColor, fillOpacity: 0.12}),
      Plot.areaY(env, {x: "date", y1: "p25", y2: "p75", fill: focusColor, fillOpacity: 0.2}),
      Plot.lineY(lines.filter((d) => d.year !== focusYear), {x: "doyDate", y: "mean", z: "year", stroke: "#8a8a8a", strokeOpacity: 0.45, strokeWidth: 1}),
      Plot.lineY(lines.filter((d) => d.year === focusYear), {x: "doyDate", y: "mean", stroke: focusColor, strokeWidth: 2}),
      Plot.ruleX(points, Plot.pointerX({x: "doyDate", stroke: "#999", strokeOpacity: 0.5})),
      Plot.dot(points, Plot.pointerX({x: "doyDate", y: "mean", fill: focusColor, stroke: "white", strokeWidth: 2, r: 5})),
      Plot.tip(points, Plot.pointerX({
        x: "doyDate",
        y: "mean",
        title: (d) => [
          fmtDate(d.day),
          `${param}: ${withUnit(param, d.mean)}`,
          `Typical for this date: ${fmt(param, d.env.p25)}–${fmt(param, d.env.p75)}`,
          `Wider normal: ${fmt(param, d.env.p10)}–${fmt(param, d.env.p90)}`
        ].join("\n")
      }))
    ]
  });
}));
}
```

```js
// An expression (not display()) so the previous sentence is always replaced, even when empty.
!series.length
  ? html`<span></span>`
  : !focus.length
  ? html`<p>There is no ${lower(param)} data at ${site} in <strong>${focusYear}</strong>.</p>`
  : html`<p>In <strong>${focusYear}</strong> at ${site}, ${focusAbove} of ${focus.length} days with data (${pct(focusAbove / focus.length)}) were above the middle-80% range for their date, and ${focusBelow} (${pct(focusBelow / focus.length)}) were below it. Across the whole record about 10% of days fall on each side by design. A year well above 10% on one side was unusual for this parameter.</p>`
```

### Monthly normal ranges

A lookup table for the selected parameter and gauge. Use P25–P75 as the everyday normal range and P10–P90 as the wider range when you flag a reading as unusual for its month.

```js
series.length === 0 ? html`<p class="chart-note">No ${lower(param)} sensor at ${site}.</p>` : Inputs.table(
  [
    {period: "All year", ...annualOf.get(`${param}|${site}`), years: new Set(series.map((d) => d.year)).size},
    ...d3.sort(monthly.filter((d) => d.indicator === param && d.station === site), (d) => d.month).map((d) => ({period: monthLong[d.month], ...d}))
  ],
  {
    columns: ["period", "p10", "p25", "median", "p75", "p90", "n", "years"],
    header: {period: "Period", p10: "P10", p25: "P25", median: "Median", p75: "P75", p90: "P90", n: "Days", years: "Years"},
    format: {
      p10: (v) => fmt(param, v),
      p25: (v) => fmt(param, v),
      median: (v) => fmt(param, v),
      p75: (v) => fmt(param, v),
      p90: (v) => fmt(param, v)
    },
    select: false,
    rows: 14
  }
)
```

## 5. How do the gauges compare?

Each bar summarizes every day in the record at one gauge. The thick bar is the middle 50% of days, the thin line is the middle 80%, and the white dot is the median. This shows typical *levels*; the sections above show *timing*.

```js
function stationRangeChart(indicator, width) {
  const rows = stationsWith(indicator).map((s) => ({...annualOf.get(`${indicator}|${s}`), station: s}));
  return Plot.plot({
    width,
    height: 130,
    marginLeft: 84,
    marginRight: 16,
    marginTop: 6,
    x: valueScale(indicator, rows.flatMap((d) => [d.p10, d.p90]), {label: null}),
    y: {domain: stationOrder, label: null, tickSize: 0},
    color: stationColor,
    marks: [
      Plot.ruleY(rows, {y: "station", x1: "p10", x2: "p90", stroke: "station", strokeWidth: 1.5, strokeOpacity: 0.7}),
      Plot.ruleY(rows, {y: "station", x1: "p25", x2: "p75", stroke: "station", strokeWidth: 10}),
      Plot.dot(rows, {x: "median", y: "station", fill: "white", stroke: "station", strokeWidth: 1.5, r: 3.5}),
      Plot.text(stationsWithout(indicator), {y: (s) => s, frameAnchor: "left", dx: 4, text: () => "No sensor at this gauge", fill: "#767676", fontSize: 11}),
      Plot.tip(rows, Plot.pointerY({
        x: "median",
        y: "station",
        title: (d) => [
          `${d.station} · ${indicator}`,
          `Median: ${withUnit(indicator, d.median)}`,
          `Middle 50%: ${fmt(indicator, d.p25)}–${fmt(indicator, d.p75)}`,
          `Middle 80%: ${fmt(indicator, d.p10)}–${fmt(indicator, d.p90)}`
        ].join("\n")
      }))
    ]
  });
}
display(html`<div class="grid grid-cols-2">${indicatorOrder.map((ind) =>
  chartCard(ind, axisLabel(ind), (width) => stationRangeChart(ind, width))
)}</div>`);
```

```js
display(html`<details><summary>Show the full table of annual normal ranges</summary>${Inputs.table(
  d3.sort(annual, (d) => indicatorOrder.indexOf(d.indicator), (d) => stationOrder.indexOf(d.station)),
  {
    columns: ["indicator", "station", "p10", "p25", "median", "p75", "p90", "n"],
    header: {indicator: "Parameter", station: "Gauge", p10: "P10", p25: "P25", median: "Median", p75: "P75", p90: "P90", n: "Days"},
    format: Object.fromEntries(["p10", "p25", "median", "p75", "p90"].map((k) => [k, (v, i, data) => withUnit(data[i].indicator, v)])),
    select: false,
    rows: annual.length + 1
  }
)}</details>`);
```

<p class="chart-note">These are comparisons of typical levels, not evidence that one gauge causes a difference at another.</p>

## 6. Do water-quality values move with streamflow?

Daily averages. Streamflow, turbidity and conductance use log scales so low and high values are visible together. Highlight a season to see whether the relationship changes through the year. These are associations, not proof of cause.

```js
const seasonInput = Inputs.radio(["Winter", "Spring", "Summer", "Fall"], {
  label: "Highlight season",
  value: "Winter",
  format: (s) => `${s} (${seasonMonths[s]})`
});
const highlightSeason = Generators.input(seasonInput);
display(html`<div class="controls">${seasonInput}</div>`);
```

```js
const flowPoints = relationships
  .filter((d) => d.flow_mean > 0)
  .map((d) => ({...d, season: seasonOf(d.day.getUTCMonth())}));

function flowScatter(field, indicator, width) {
  const pts = flowPoints.filter((d) => d[field] > 0);
  return Plot.plot({
    width,
    height: 300,
    marginLeft: 56,
    x: valueScale("Streamflow", pts.map((d) => d.flow_mean), {label: "Daily mean streamflow (ft³/s, log scale) →"}),
    y: valueScale(indicator, pts.map((d) => d[field]), {label: `↑ ${indicator} (${axisLabel(indicator)})`}),
    fx: {domain: stationsWith(indicator), label: null},
    marks: [
      Plot.frame({stroke: "#e7e7e7"}),
      Plot.dot(pts.filter((d) => d.season !== highlightSeason), {x: "flow_mean", y: field, fx: "station", fill: "#b5b5b5", fillOpacity: 0.35, r: 2}),
      Plot.dot(pts.filter((d) => d.season === highlightSeason), {x: "flow_mean", y: field, fx: "station", fill: accent, fillOpacity: 0.6, r: 2.5}),
      Plot.tip(pts, Plot.pointer({
        x: "flow_mean",
        y: field,
        fx: "station",
        title: (d) => `${fmtDate(d.day)} (${d.season})\nStreamflow: ${withUnit("Streamflow", d.flow_mean)}\n${indicator}: ${withUnit(indicator, d[field])}`
      }))
    ]
  });
}
```

```js
display(html`<div class="key">
  <span><span class="swatch" style="background:${accent}"></span>${highlightSeason} (${seasonMonths[highlightSeason]})</span>
  <span><span class="swatch" style="background:#b5b5b5"></span>Other seasons</span>
</div>`);
display(html`<div class="card chart-card"><h3>Turbidity rises with flow</h3>${resize((width) => flowScatter("turbidity", "Turbidity", width))}</div>`);
display(html`<div class="card chart-card"><h3>Specific conductance falls with flow (dilution), except for winter salt pulses</h3>${resize((width) => flowScatter("conductance", "Specific conductance", width))}</div>`);
display(html`<div class="card chart-card"><h3>Nitrate shows little overall pattern with flow, because winter is both wet and high in nitrate</h3><div class="chart-sub">South Fork and Great Falls only${sensorNote("Nitrate")}</div>${resize((width) => flowScatter("nitrate", "Nitrate", width))}</div>`);
```

### Nitrate on high-flow days

Winter has both the highest flows and the highest nitrate, which hides any storm effect when all days are pooled. This comparison removes the season: within each gauge and season, it compares typical-flow days (the middle 50% of that season’s flows) with the highest-flow 10% of days.

```js
const seasonOrder = ["Winter", "Spring", "Summer", "Fall"];

// Spearman rank correlation (average ranks for ties).
function rankCorrelation(xs, ys) {
  const rank = (v) => {
    const order = d3.range(v.length).sort((i, j) => v[i] - v[j]);
    const r = new Array(v.length);
    for (let k = 0; k < order.length; ) {
      let j = k;
      while (j + 1 < order.length && v[order[j + 1]] === v[order[k]]) j++;
      for (let m = k; m <= j; m++) r[order[m]] = (k + j) / 2;
      k = j + 1;
    }
    return r;
  };
  const a = rank(xs), b = rank(ys);
  const ma = d3.mean(a), mb = d3.mean(b);
  return d3.sum(a, (x, i) => (x - ma) * (b[i] - mb)) / Math.sqrt(d3.sum(a, (x) => (x - ma) ** 2) * d3.sum(b, (y) => (y - mb) ** 2));
}

const nitratePoints = flowPoints.filter((d) => Number.isFinite(d.nitrate));
const nitrateFlowRho = new Map(
  d3.groups(nitratePoints, (d) => d.station).map(([s, v]) => [s, rankCorrelation(v.map((d) => d.flow_mean), v.map((d) => d.nitrate))])
);
const nitrateByFlow = d3
  .flatRollup(
    nitratePoints,
    (v) => {
      const [q25, q75, q90] = [0.25, 0.75, 0.9].map((p) => d3.quantile(v, p, (d) => d.flow_mean));
      const typical = d3.median(v.filter((d) => d.flow_mean >= q25 && d.flow_mean <= q75), (d) => d.nitrate);
      const high = d3.median(v.filter((d) => d.flow_mean > q90), (d) => d.nitrate);
      return {typical, high, change: high / typical - 1, highFlow: q90, days: v.length};
    },
    (d) => d.station,
    (d) => d.season
  )
  .map(([station, season, s]) => ({station, season, ...s}));
const nitrateDrop = new Map(d3.rollups(nitrateByFlow, (v) => d3.mean(v, (d) => d.change), (d) => d.station));
```

```js
display(html`<div class="key">
  <span><span class="swatch" style="background:white; border:1.5px solid #767676; border-radius:50%"></span>Typical-flow days</span>
  <span><span class="swatch" style="background:#767676; border-radius:50%"></span>Highest-flow 10% of days</span>
</div>`);
display(html`<div class="card chart-card"><h3>Within every season, nitrate is lower on the highest-flow days</h3><div class="chart-sub">median daily nitrate · ${axisLabel("Nitrate")}</div>${resize((width) => Plot.plot({
  width,
  height: 200,
  marginLeft: 64,
  marginRight: 20,
  x: {label: "Median daily nitrate (mg/L as N) →", grid: true, nice: true, zero: true},
  y: {type: "point", domain: seasonOrder, label: null, tickSize: 0, padding: 0.6},
  fx: {domain: stationsWith("Nitrate"), label: null},
  color: stationColor,
  marks: [
    Plot.frame({stroke: "#e7e7e7"}),
    Plot.arrow(nitrateByFlow, {fx: "station", y: "season", x1: "typical", x2: "high", stroke: "station", strokeWidth: 1.5, insetStart: 6, insetEnd: 7, headLength: 6}),
    Plot.dot(nitrateByFlow, {fx: "station", y: "season", x: "typical", stroke: "station", fill: "white", strokeWidth: 1.5, r: 4.5}),
    Plot.dot(nitrateByFlow, {fx: "station", y: "season", x: "high", fill: "station", r: 4.5}),
    Plot.text(nitrateByFlow, {fx: "station", y: "season", x: "high", text: (d) => d3.format("+.0%")(d.change), dx: -9, textAnchor: "end", fill: "currentColor", fontSize: 11}),
    Plot.tip(nitrateByFlow, Plot.pointer({
      fx: "station",
      y: "season",
      x: "typical",
      title: (d) => [
        `${d.station} · ${d.season} (${seasonMonths[d.season]})`,
        `Typical-flow days: ${withUnit("Nitrate", d.typical)}`,
        `Highest-flow 10% of days (> ${withUnit("Streamflow", d.highFlow)}): ${withUnit("Nitrate", d.high)}`,
        `Change: ${d3.format("+.0%")(d.change)}`
      ].join("\n")
    }))
  ]
}))}</div>`);
```

<div class="takeaways">

- **Nitrate drops when flow is high.** On the highest-flow 10% of days, median nitrate averaged ${pct(-nitrateDrop.get("Great Falls"))} lower than on typical-flow days at Great Falls and ${pct(-nitrateDrop.get("South Fork"))} lower at South Fork, in every season. This is consistent with storm runoff diluting nitrate-rich baseflow, the same pattern conductance shows outside the salt season.
- **Pooling all days hides the drop.** Across the whole year, nitrate and flow show little relationship (rank correlation ${d3.format(".2f")(nitrateFlowRho.get("Great Falls"))} at Great Falls and ${d3.format(".2f")(nitrateFlowRho.get("South Fork"))} at South Fork, where 0 means none). Winter’s high flows coincide with its high nitrate, which offsets the storm effect.

</div>

<p class="chart-note">Daily averages blur a storm’s peak and recovery. The storm-event analysis will measure nitrate’s response at 15-minute resolution. “Change” is the median of the highest-flow days divided by the median of typical-flow days, minus 1.</p>

## 7. Data coverage and limitations

Share of calendar days with a daily value in each month. Pale cells and blank gaps mark periods that make the baseline less reliable.

```js
const noSensor = stationOrder.flatMap((station) =>
  indicatorOrder.filter((ind) => !annualOf.has(`${ind}|${station}`)).map((indicator) => ({station, indicator}))
);
display(resize((width) => Plot.plot({
  width,
  height: 80 + 3 * 22 * indicatorOrder.length,
  marginLeft: 140,
  marginRight: 90,
  x: {type: "utc", label: null},
  y: {domain: indicatorOrder, label: null, tickSize: 0},
  fy: {domain: stationOrder, label: null},
  color: {type: "linear", domain: [0, 1], range: ["#eef2f0", "#4d8061"], legend: true, label: "Share of days with data", tickFormat: "%"},
  marks: [
    Plot.barX(coverage, {x: "month", interval: "month", y: "indicator", fy: "station", fill: "coverage", inset: 0.5}),
    Plot.text(noSensor, {y: "indicator", fy: "station", frameAnchor: "left", dx: 6, text: () => "No sensor at this gauge", fill: "#767676", fontSize: 11}),
    Plot.tip(coverage, Plot.pointer({
      x: "month",
      y: "indicator",
      fy: "station",
      title: (d) => `${d.station} · ${d.indicator}\n${d3.utcFormat("%B %Y")(d.month)}: ${d.observed_days} of ${d.expected_days} days`
    }))
  ]
})));
```

Fox Lake has no nitrate sensor, so nitrate baselines exist for South Fork and Great Falls only. The current extract has observation counts and missing periods, but no sensor-deployment or maintenance history. Instrument changes therefore cannot be identified reliably from these files alone, and that should remain a stated data-quality limitation.
