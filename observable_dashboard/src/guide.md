---
title: Guide
toc: false
---

# Guide

```js
import {lineage, recordText} from "./components/lineage.js";
display(lineage(["sensors", "airflow", "warehouse", "analysis", "page"], `checks replayed over ${recordText(new Date(summary[0].record_start), new Date(summary[0].record_end))}`));
```

```js
import {toET, pct} from "./components/storms.js";
import {now} from "./components/archive.js";

const summary = await FileAttachment("data/flag_summary.csv").csv({typed: true});
const flagEpisodes = await FileAttachment("data/flag_episodes.csv").csv({typed: true});
const history = await FileAttachment("data/historical_daily.csv").csv({typed: true});
const events = await FileAttachment("data/storm_events.csv").csv({typed: true});
```

```js
const s = (flag, station = "Great Falls") => summary.find((d) => d.flag === flag && d.station === station);
const runoff = s("Runoff");
const salts = s("Salts");
const nitrate = s("Nitrate");
const nitrateSF = s("Nitrate", "South Fork");
const gaps = s("Sensor gap");
const years = runoff.years;
const monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const about = (h) => (h < 10 ? `${d3.format(".1~f")(h)} hours` : h < 36 ? `${Math.round(h)} hours` : `${d3.format(".1~f")(h / 24)} days`);
const perYear = (v) => (v >= 10 ? Math.round(v) : d3.format(".1~f")(v));
const intake = flagEpisodes.filter((d) => d.station === "Great Falls");
// Months in which a flag was raised, as a range ("December–April") when they wrap around winter.
function monthSpan(flag) {
  const months = new Set(intake.filter((d) => d.flag === flag).map((d) => d.month));
  if (!months.size) return null;
  const order = d3.range(12).map((i) => ((i + 6) % 12) + 1); // Jul … Jun keeps winter together
  const used = order.filter((m) => months.has(m));
  return `${monthLong[used[0] - 1]}–${monthLong[used.at(-1) - 1]}`;
}
const busiest = (flag) => {
  const counts = d3.rollups(intake.filter((d) => d.flag === flag), (v) => v.length, (d) => d.month).sort((a, b) => b[1] - a[1]);
  return counts.slice(0, 3).map(([m]) => m).sort(d3.ascending).map((m) => monthLong[m - 1]);
};
const gapFeeds = d3.rollups(intake.filter((d) => d.flag === "Sensor gap"), (v) => v.length, (d) => d.feed).sort((a, b) => b[1] - a[1]);
```

```js
display(html`<div class="outlook">
  <div class="outlook-head">Replayed over ${d3.format(".1f")(years)} years of 15-minute readings, the intake would have needed a <b>runoff check about ${perYear(runoff.per_year)} times a year</b>, a <b>salt check about ${Math.max(1, Math.round(salts.per_year))}</b>, and <b>no nitrate check</b>.</div>
  <div class="outlook-tiles">
    <div class="outlook-back"><div class="fig-label">Start early</div><div class="fig-value">${pct(runoff.before_peak_share)}</div><div class="fig-sub">of runoff checks began before the flow peaked, a median ${about(runoff.before_peak_h)} earlier</div></div>
    <div><div class="fig-label">Upstream warning</div><div class="fig-value">${pct(runoff.warned_share)}</div><div class="fig-sub">came after above-normal turbidity upstream, a median ${about(runoff.warned_lead_h)} ahead</div></div>
    <div><div class="fig-label">False alarms upstream</div><div class="fig-value">${pct(1 - runoff.followed_share)}</div><div class="fig-sub">of upstream alerts never reached the intake within 12 hours</div></div>
    <div><div class="fig-label">How long</div><div class="fig-value">${about(runoff.median_h)}</div><div class="fig-sub">typical runoff check; 9 in 10 over within ${about(runoff.p90_h)}</div></div>
  </div>
  <div class="outlook-foot">Illustrative checks for a hypothetical utility drawing water at Great Falls, ${d3.utcFormat("%B %Y")(new Date(runoff.record_start))} to ${d3.utcFormat("%B %Y")(new Date(runoff.record_end))}.</div>
</div>`);
```

```js
display(html`<h2 class="now-h2">Each check: what raises it, what to test, and how often it came up</h2>`);
display(html`<div class="table-scroll"><table class="status-table guide-table check-table stack-mobile stack-block">
  <thead><tr><th>Check</th><th>Raised when</th><th>Test the source water for</th><th>Why</th><th>How often, 2023–2026</th></tr></thead>
  <tbody>
    <tr><th scope="row">Runoff</th>
      <td data-label="Raised when">Turbidity at Great Falls above its normal range for an hour</td>
      <td data-label="Test the source water for">Turbidity, bacteria (E. coli), organic carbon</td>
      <td data-label="Why">Muddy runoff carries germs and shields them from disinfection, and washes in leaves and soil.</td>
      <td data-label="How often, 2023–2026"><b>~${perYear(runoff.per_year)} a year</b>, most in ${busiest("Runoff").join(", ")}; typically ${about(runoff.median_h)}</td></tr>
    <tr><th scope="row">Possibly soon</th>
      <td data-label="Raised when">Storm flow or above-normal turbidity upstream before the intake responds</td>
      <td data-label="Test the source water for">Get ready for the runoff check</td>
      <td data-label="Why">Fox Lake and South Fork respond first, but muddy water can also wash in near the intake.</td>
      <td data-label="How often, 2023–2026">Upstream turbidity came first for <b>${pct(runoff.warned_share)}</b> of runoff checks; ${pct(runoff.followed_share)} of upstream alerts reached the intake</td></tr>
    <tr><th scope="row">Salts</th>
      <td data-label="Raised when">Specific conductance 25% above the top of its normal range</td>
      <td data-label="Test the source water for">Chloride, sodium</td>
      <td data-label="Why">Usually road salt. Chloride makes water harder on pipes; sodium matters for people on low-salt diets.</td>
      <td data-label="How often, 2023–2026"><b>~${perYear(salts.per_year)} a year</b>, all ${monthSpan("Salts")}; typically ${about(salts.median_h)}</td></tr>
    <tr><th scope="row">Nitrate</th>
      <td data-label="Raised when">Nitrate at or above 5 mg/L, half the 10 mg/L drinking-water limit</td>
      <td data-label="Test the source water for">Nitrate, confirmed by a lab</td>
      <td data-label="Why">At this level, federal rules move a surface-water utility to quarterly nitrate testing.</td>
      <td data-label="How often, 2023–2026"><b>Never</b> at Great Falls (highest ${d3.format(".1f")(nitrate.max_value)} mg/L); ${nitrateSF.episodes} brief times upstream at South Fork</td></tr>
    <tr><th scope="row">Data gap</th>
      <td data-label="Raised when">A Great Falls water-quality feed silent for 6 hours, or this page’s data over 36 hours old</td>
      <td data-label="Test the source water for">The missing measurement, with the intake’s own instruments</td>
      <td data-label="Why">The early warning only works while the sensors report.</td>
      <td data-label="How often, 2023–2026"><b>~${perYear(gaps.per_year)} a year</b>, most often ${gapFeeds[0][0]}; typically ${about(gaps.median_h)}</td></tr>
  </tbody>
</table></div>
<p class="chart-note">Why salts need a margin: “above normal” alone would have raised a salt check ${perYear(salts.without_margin_per_year)} times a year, most only a few percent above normal during dry spells. Requiring 25% above left the road-salt pulses.</p>`);
```

```js
const flagOrder = ["Runoff", "Salts", "Nitrate", "Sensor gap"];
const label = {Runoff: "Runoff", Salts: "Salts", Nitrate: "Nitrate", "Sensor gap": "Data gap"};
const byMonth = flagOrder.flatMap((flag) =>
  d3.range(1, 13).map((m) => {
    const n = intake.filter((d) => d.flag === flag && d.month === m).length;
    return {flag: label[flag], month: monthShort[m - 1], n, rate: n / years};
  })
);
display(html`<h2 class="now-h2">Runoff checks come all year, most in summer storms; salt checks only in winter</h2>`);
display(resize((width) => Plot.plot({
  width,
  height: 200,
  marginLeft: 80,
  padding: 0.06,
  x: {domain: monthShort, label: null, axis: "top", tickSize: 0},
  y: {domain: flagOrder.map((f) => label[f]), label: null, tickSize: 0},
  color: {type: "linear", domain: [0, d3.max(byMonth, (d) => d.rate)], range: ["#eef4f8", "#2f6f9f"]},
  marks: [
    Plot.cell(byMonth, {x: "month", y: "flag", fill: (d) => (d.n ? d.rate : null), stroke: "#d8e1e8", strokeWidth: 0.5, rx: 3}),
    Plot.text(byMonth, {x: "month", y: "flag", text: (d) => (d.n ? d3.format(".1f")(d.rate) : "–"), fill: (d) => (d.rate > 2 ? "white" : "#3d4d5c"), fontSize: 11}),
    Plot.tip(byMonth, Plot.pointer({x: "month", y: "flag", title: (d) => `${d.flag}, ${d.month}\n${d.n} time${d.n === 1 ? "" : "s"} in ${d3.format(".1f")(years)} years (${d3.format(".1f")(d.rate)} a year)`}))
  ]
})));
display(html`<p class="chart-note">Checks raised per year in each month at Great Falls.</p>`);
```

```js
// ---- Measurement cards -------------------------------------------------------------------------
const today = toET(now()); // the last refresh while archived
const doyOf = (month, day) => Math.round((Date.UTC(2000, month, day) - Date.UTC(2000, 0, 1)) / 864e5);
const target = doyOf(today.getUTCMonth(), today.getUTCDate());
const normalNow = (indicator) => {
  const v = history
    .filter((d) => d.station === "Great Falls" && d.indicator === indicator && Number.isFinite(d.mean))
    .filter((d) => {
      const gap = Math.abs(doyOf(d.day.getUTCMonth(), d.day.getUTCDate()) - target);
      return Math.min(gap, 366 - gap) <= 15;
    })
    .map((d) => d.mean)
    .sort(d3.ascending);
  return v.length ? [d3.quantileSorted(v, 0.1), d3.quantileSorted(v, 0.9)] : null;
};
const gfStorms = events.filter((d) => d.station === "Great Falls" && d.qualifies_p90);
const med = (key) => d3.median(gfStorms, (d) => d[key]);
const dateText = d3.utcFormat("%B %-d")(today);
const measures = [
  {name: "Streamflow", unit: "ft³/s", format: ",.3~r", what: "How much water is moving past the gauge.",
    storm: `Peaks at about ${Math.round(med("peak_ratio"))}× its pre-storm level.`,
    why: "A sudden rise is the clearest sign a storm has arrived, and it brings most of the other changes with it."},
  {name: "Turbidity", unit: "FNU", format: ",.3~r", what: "How cloudy or muddy the water is.",
    storm: `Rises to about ${Math.round(1 + med("turb_change_pct"))}× its pre-storm level, often before the flow peaks.`,
    why: "Muddy water is harder to treat, and particles can shelter germs from disinfection. Triggers the runoff check."},
  {name: "Specific conductance", unit: "µS/cm", format: ",.0f", what: "How much salt and other minerals are dissolved.",
    storm: `Usually falls about ${pct(-med("cond_change_pct"))} as rainwater dilutes the stream; jumps in winter when road salt washes in.`,
    why: "A stand-in for chloride and sodium, which the gauges cannot measure directly. Triggers the salt check."},
  {name: "Nitrate", unit: "mg/L", format: ".2f", what: "A form of nitrogen, from fertilizer, wastewater and soils.",
    storm: `Usually falls about ${pct(-med("nitrate_change_pct"))}, diluted by rainwater.`,
    why: "Drinking water has a 10 mg/L limit to protect infants. Here it stays far below it. Triggers the nitrate check."},
  {name: "Dissolved oxygen", unit: "mg/L", format: ".1f", what: "Oxygen available to fish and stream life.",
    storm: null, why: "A broad sign of stream health. Virginia’s criteria are shown on the Now page."},
  {name: "Water temperature", unit: "°C", format: ".1f", what: "How warm the water is.",
    storm: null, why: "Warm water holds less oxygen and changes how treatment chemicals behave."},
  {name: "pH", unit: "", format: ".1f", what: "How acidic or basic the water is (7 is neutral).",
    storm: null, why: "Affects how well treatment and disinfection work."}
];
const slug = (name) => name.toLowerCase().replace(/[^a-z]+/g, "-");
display(html`<h2 class="now-h2">What each measurement tells you</h2>`);
display(html`<div class="measure-cards">${measures.map((m) => {
  const normal = normalNow(m.name);
  return html`<div class="card measure-card" id="${slug(m.name)}">
    <h3>${m.name}${m.unit ? html` <span class="measure-unit">${m.unit}</span>` : ""}</h3>
    <p>${m.what}</p>
    <dl>
      ${normal ? html`<div><dt>Normal at Great Falls around ${dateText}</dt><dd>${d3.format(m.format)(normal[0])}–${d3.format(m.format)(normal[1])}${m.unit ? ` ${m.unit}` : ""}</dd></div>` : ""}
      ${m.storm ? html`<div><dt>In a storm at Great Falls</dt><dd>${m.storm}</dd></div>` : ""}
      <div><dt>Why a water plant cares</dt><dd>${m.why}</dd></div>
    </dl>
  </div>`;
})}</div>`);
```

<details class="chart-note now-details">
  <summary>How the checks were tested</summary>
  <ul>
    <li>Each rule was replayed on every 15-minute reading at Great Falls from February 2023 to November 2026. A check counts once it holds for an hour; breaks shorter than 6 hours continue the same check.</li>
    <li>“Normal range” is the middle 80% of daily averages within 15 days of the date, the same baseline as the rest of the dashboard. It was built from the same years, so the counts show how often the checks fire, not how well they would have predicted anything.</li>
    <li>Storm responses are medians over ${gfStorms.length} storm events at Great Falls.</li>
    <li>The checks are illustrations of what a utility might test, not regulatory triggers or treatment procedures. A real utility would set its own levels and its own sampling budget.</li>
  </ul>
</details>
