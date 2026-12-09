---
title: Data health
---

# Data health

<p class="page-intro">Can I trust this data? Before acting on a number, a water manager needs to know it is current, complete and checked. Everything on this page comes from the pipeline’s own records in the warehouse.</p>

```js
import {fmtDateTime, fmtDate, pct, toET} from "./components/storms.js";

const health = await FileAttachment("data/live/pipeline_health.json").json();
```

```js
// ---- Labels -------------------------------------------------------------------------
const gaugeOf = {
  "USGS:USGS-01645704": "Fox Lake",
  "USGS:USGS-01645762": "South Fork",
  "USGS:USGS-01646000": "Great Falls",
  "USGS:USGS-385536077204401": "Glade rain gauge",
  "USGS:USGS-385655077112201": "Churchill Rd rain gauge"
};
const measureOf = {
  "USGS:00060": "Streamflow", "USGS:63680": "Turbidity", "USGS:00095": "Specific conductance", "USGS:99133": "Nitrate",
  "USGS:00300": "Dissolved oxygen", "USGS:00010": "Water temperature", "USGS:00400": "pH", "USGS:00045": "Rainfall"
};
const gaugeOrder = Object.values(gaugeOf);
const measureOrder = Object.values(measureOf);
const feedLabel = (d) => `${gaugeOf[d.station_key]} · ${measureOf[d.parameter_key]}`;
const feeds = d3.sort(health.sources, (d) => gaugeOrder.indexOf(gaugeOf[d.station_key]), (d) => measureOrder.indexOf(measureOf[d.parameter_key]));
const feedOrder = feeds.map(feedLabel);
const OK = "#3a8f5c";
const FAIL = "#c43c2c";
const fmtCount = d3.format(",");

// ---- Runs ---------------------------------------------------------------------------
const runs = health.runs.map((r) => {
  const start = new Date(`${r.requested_start_date}T00:00:00Z`);
  const end = new Date(`${r.requested_end_date}T00:00:00Z`);
  const days = (end - start) / 864e5;
  return {
    ...r,
    started: new Date(r.started_at_utc),
    finished: r.finished_at_utc ? new Date(r.finished_at_utc) : null,
    windowStart: start,
    windowEnd: end,
    type: days >= 25 ? "Monthly backfill" : days > 5 ? "Catch-up" : "Recent window",
    ok: r.status === "SUCCEEDED"
  };
});
// A failed run counts as fixed when a later successful run covered its whole window.
for (const r of runs.filter((d) => !d.ok)) {
  const fix = runs.find((d) => d.ok && d.started > r.started && d.windowStart <= r.windowStart && d.windowEnd >= r.windowEnd);
  r.fixedBy = fix ?? null;
}
const lastSuccess = d3.greatest(runs.filter((d) => d.ok), (d) => d.finished ?? d.started);
const lastSuccessAt = lastSuccess.finished ?? lastSuccess.started;
const sinceHours = (Date.now() - lastSuccessAt) / 3600e3;
const failed = runs.filter((d) => !d.ok);

// ---- Coverage: share of each day's 96 fifteen-minute slots filled ----------------------
const coverageDays = [...new Set(health.coverage.map((d) => d.day))].sort();
const lastLoadedDay = coverageDays.at(-1);
const extractedDay = d3.utcFormat("%Y-%m-%d")(toET(new Date(health.extracted_at_utc)));
const allDays = d3.utcDays(new Date(`${coverageDays[0]}T00:00:00Z`), d3.utcDay.offset(new Date(`${extractedDay}T00:00:00Z`), 1)).map(d3.utcFormat("%Y-%m-%d"));
const slotsOf = new Map(health.coverage.map((d) => [`${feedLabel(d)}|${d.day}`, d.slots]));
const cells = feeds.flatMap((f) =>
  allDays.map((day) => {
    const notLoaded = day > lastLoadedDay;
    const slots = slotsOf.get(`${feedLabel(f)}|${day}`) ?? 0;
    return {feed: feedLabel(f), day: new Date(`${day}T00:00:00Z`), dayText: day, slots, share: Math.min(1, slots / 96), notLoaded};
  })
);
// The last and first loaded days are partial (export window edges), so the 7-day figure skips the last day.
const recentDays = coverageDays.slice(-8, -1);
const recentShare = d3.mean(cells.filter((c) => recentDays.includes(c.dayText)), (c) => c.share);

// ---- Approval and corrections ---------------------------------------------------------
const total = (key) => d3.sum(feeds, (d) => d[key] ?? 0);
const readings = total("readings");
const approvedShare = total("approved") / (total("approved") + total("provisional"));
```

<div class="stat-grid">
  <div class="card"><div class="stat-label">Last successful run</div><div class="stat-value-sm">${fmtDateTime(lastSuccessAt)}</div><div class="stat-sub">${sinceHours > 36 ? html`<span class="chip chip-warn">⚠ ${Math.round(sinceHours / 24)} days ago: the scheduler has been off</span>` : `${Math.round(sinceHours)} hours ago`}</div></div>
  <div class="card"><div class="stat-label">Runs logged</div><div class="stat-value">${runs.length}</div><div class="stat-sub">${runs.length - failed.length} succeeded, ${failed.length} failed and recorded</div></div>
  <div class="card"><div class="stat-label">Feed completeness</div><div class="stat-value">${pct(recentShare)}</div><div class="stat-sub">of 15-minute readings arrived, last 7 loaded days, all 22 feeds</div></div>
  <div class="card"><div class="stat-label">Approved by USGS</div><div class="stat-value">${pct(approvedShare)}</div><div class="stat-sub">of ${d3.format(".1f")(readings / 1e6)} million readings; the rest are provisional</div></div>
</div>

## 1. Every run is logged

Each time the pipeline runs, it records the dates it asked for, how many rows it loaded, and whether it succeeded. The first runs built the record one month at a time; the daily job then loads the last few days.

```js
const byDay = d3
  .flatRollup(runs, (v) => v.length, (d) => d3.utcDay.floor(toET(d.started)), (d) => (d.ok ? "Succeeded" : "Failed"))
  .map(([day, status, n]) => ({day, status, n}));
display(html`<div class="key">
  <span><span class="swatch" style="background:${OK}"></span>✓ Succeeded</span>
  <span><span class="swatch" style="background:${FAIL}"></span>✕ Failed</span>
</div>`);
display(resize((width) => Plot.plot({
  width,
  height: 220,
  marginLeft: 44,
  x: {type: "utc", label: null},
  y: {label: "Runs per day", grid: true},
  color: {domain: ["Succeeded", "Failed"], range: [OK, FAIL]},
  marks: [
    Plot.rectY(byDay, {x: "day", y: "n", fill: "status", interval: "day", inset: 1}),
    Plot.ruleY([0]),
    Plot.tip(byDay, Plot.pointerX({x: "day", y: "n", title: (d) => `${d3.utcFormat("%b %-d, %Y")(d.day)}\n${d.n} ${d.status.toLowerCase()}`}))
  ]
})));
```

```js
const describeFailure = (r) => {
  const reason = /429/.test(r.error_message ?? "")
    ? "USGS rate limit (too many requests)"
    : /Connection|timed? ?out/i.test(r.error_message ?? "")
    ? "Could not reach USGS (connection error)"
    : (r.error_message ?? "Unknown error").split(":")[0];
  return `${reason}. ${r.fixedBy ? `Reloaded successfully on ${fmtDate(r.fixedBy.started)}.` : "Not yet reloaded: the next successful run’s overlapping window will fill it."}`;
};
display(html`<div class="takeaways"><ul>
  <li><b>${runs.length - failed.length} of ${runs.length} runs succeeded.</b> The ${failed.length} failures were recorded with their reason instead of being skipped silently:</li>
  ${failed.map((r) => html`<li class="sub-item">${fmtDate(r.started)}, window ${r.requested_start_date} to ${r.requested_end_date}: ${describeFailure(r)}</li>`)}
</ul></div>`);
```

```js
display(html`<details><summary>Show every run</summary>${Inputs.table(
  d3.sort(runs.map((r) => ({...r, note: r.ok ? "" : describeFailure(r)})), (d) => -d.started),
  {
    columns: ["started", "type", "requested_start_date", "requested_end_date", "status", "loaded_row_count", "note"],
    header: {started: "Started (Eastern)", type: "Type", requested_start_date: "From", requested_end_date: "To", status: "Result", loaded_row_count: "Rows loaded", note: "Note"},
    format: {
      started: fmtDateTime,
      status: (s) => (s === "SUCCEEDED" ? "✓ Succeeded" : "✕ Failed"),
      loaded_row_count: (v) => (v ? fmtCount(v) : "–")
    },
    select: false,
    layout: "auto",
    rows: 12
  }
)}</details>`);
```

## 2. Is every feed reporting?

Share of each day’s 96 fifteen-minute slots that received a reading, for the last 30 days. Pale cells are gaps; dashed cells are days the pipeline has not loaded yet.

```js
display(html`<div class="key">
  <span><span class="swatch" style="background:#2f7d4f"></span>All readings</span>
  <span><span class="swatch" style="background:#cfe7d8"></span>Some missing</span>
  <span><span class="swatch" style="background:#f4f6f8; border: 1px solid #d8e1e8"></span>None</span>
  <span><span class="swatch" style="background:#ffffff; border: 1px dashed #8a99a8"></span>Not loaded yet</span>
</div>`);
display(resize((width) => Plot.plot({
  width,
  height: 40 + 22 * feedOrder.length,
  marginLeft: 230,
  marginTop: 10,
  x: {type: "utc", label: null, tickFormat: "%b %-d", ticks: 6},
  y: {domain: feedOrder, label: null, tickSize: 0},
  color: {type: "linear", domain: [0, 1], range: ["#f4f6f8", "#2f7d4f"]},
  marks: [
    Plot.barX(cells.filter((c) => !c.notLoaded), {x: "day", interval: "day", y: "feed", fill: "share", inset: 0.5}),
    Plot.barX(cells.filter((c) => c.notLoaded), {x: "day", interval: "day", y: "feed", fill: "#ffffff", stroke: "#8a99a8", strokeDasharray: "2,2", inset: 1.5}),
    Plot.tip(cells, Plot.pointer({
      x: "day",
      y: "feed",
      title: (c) => `${c.feed}\n${d3.utcFormat("%a %b %-d")(c.day)}: ${c.notLoaded ? "not loaded yet" : `${c.slots} of 96 slots (${pct(c.share)})`}`
    }))
  ]
})));
```

```js
const weakFeeds = d3
  .rollups(cells.filter((c) => !c.notLoaded && c.dayText !== lastLoadedDay && c.dayText !== coverageDays[0]), (v) => d3.mean(v, (c) => c.share), (c) => c.feed)
  .filter(([, s]) => s < 0.9)
  .sort((a, b) => a[1] - b[1]);
display(html`<div class="takeaways"><ul>
  <li>${weakFeeds.length
    ? html`<b>${weakFeeds.length} feed${weakFeeds.length === 1 ? "" : "s"} missed more than 10% of readings</b> over the loaded days: ${weakFeeds.map(([f, s]) => `${f} (${pct(s)})`).join(", ")}. Gaps like these are why the dashboard shows each reading’s age and flags missing feeds instead of hiding them.`
    : html`<b>Every feed delivered at least 90% of its readings</b> over the loaded days, so gaps are rare. When one happens, the dashboard shows each reading’s age and flags the missing feed instead of hiding it.`}</li>
  <li><b>Dashed days at the end are not sensor problems.</b> They are days after the pipeline’s last successful run; the next run fills them from its overlapping window.</li>
</ul></div>`);
```

## 3. Corrections are kept, not overwritten

USGS publishes readings as provisional and may revise them after review. The warehouse never overwrites a reading: each new version is stored alongside the old one, and the dashboard reads the latest. The daily job reloads the last few days to catch those revisions.

```js
const byMeasure = d3
  .rollups(feeds, (v) => ({approved: d3.sum(v, (d) => d.approved ?? 0), provisional: d3.sum(v, (d) => d.provisional ?? 0)}), (d) => measureOf[d.parameter_key])
  .flatMap(([measure, s]) => [
    {measure, status: "Approved", n: s.approved, share: s.approved / (s.approved + s.provisional)},
    {measure, status: "Provisional", n: s.provisional, share: s.provisional / (s.approved + s.provisional)}
  ]);
display(html`<div class="grid grid-cols-2">
  <div class="card chart-card"><h3>Review status of the readings</h3><div class="chart-sub">share of each measurement’s readings, February 2023 to the latest load</div>
    <div class="key"><span><span class="swatch" style="background:#2f6f9f"></span>Approved by USGS</span><span><span class="swatch" style="background:#b9d3e6"></span>Provisional (may still change)</span></div>
    ${resize((width) => Plot.plot({
      width,
      height: 260,
      marginLeft: 150,
      x: {domain: [0, 1], tickFormat: "%", label: null, grid: true},
      y: {domain: measureOrder, label: null, tickSize: 0},
      color: {domain: ["Approved", "Provisional"], range: ["#2f6f9f", "#b9d3e6"]},
      marks: [
        Plot.barX(byMeasure, {x: "share", y: "measure", fill: "status", inset: 1}),
        Plot.tip(byMeasure, Plot.pointer(Plot.stackX({x: "share", y: "measure", fill: "status", title: (d) => `${d.measure}: ${fmtCount(d.n)} ${d.status.toLowerCase()} (${pct(d.share)})`})))
      ]
    }))}
  </div>
  <div class="card chart-card"><h3>What the warehouse has kept</h3><div class="chart-sub">all feeds, since February 2023</div>
    <dl class="health-facts">
      <div><dt>Readings</dt><dd>${fmtCount(readings)}</dd></div>
      <div><dt>Stored versions</dt><dd>${fmtCount(total("versions"))}</dd></div>
      <div><dt>Loaded more than once</dt><dd>${fmtCount(total("reloaded"))}</dd></div>
      <div><dt>Value changed by USGS</dt><dd>${fmtCount(total("value_revised"))}</dd></div>
      <div><dt>Review status changed</dt><dd>${fmtCount(total("status_changed"))}</dd></div>
      ${health.qualifiers.map((q) => html`<div><dt>Flagged ${qualifierText(q.qualifier)}</dt><dd>${fmtCount(q.readings)}</dd></div>`)}
    </dl>
  </div>
</div>`);
function qualifierText(code) {
  const c = String(code).replace(/[\[\]'"]/g, "");
  return {ESTIMATED: "as estimated by USGS", EQUIP: "for equipment problems", GREATERTHAN: "as above the sensor’s range", ICE: "for ice"}[c] ?? `“${c}”`;
}
```

<div class="takeaways">

- **Nothing is lost when USGS revises a reading.** ${fmtCount(total("reloaded"))} readings have been loaded more than once because each daily run overlaps the last; so far USGS has changed the value of ${fmtCount(total("value_revised"))} and moved ${fmtCount(total("status_changed"))} from provisional to approved, since its review usually comes months later. When it does, both versions stay in the warehouse.
- **Recent readings are the provisional ones.** Treat the last few months as preliminary, which is why the Now page shows each feed’s approval status.

</div>

## 4. Checks on every load

<div class="reading-guide">
  <ul>
    <li><strong>Validated before loading:</strong> every reading needs a valid timestamp, a numeric value, its required fields and a unique identity, or the load stops.</li>
    <li><strong>Completeness check:</strong> after each daily load, the run fails if any of the 22 feeds is missing from the window, so a quiet sensor cannot go unnoticed.</li>
    <li><strong>Dashboard refreshed only after the check passes:</strong> the pages are never updated from an incomplete load.</li>
    <li><strong>Automated tests:</strong> Python and R tests cover extraction, loading, the completeness check, the dashboard exports and the storm detector.</li>
  </ul>
  <p>For the coordinator, this means a number on this dashboard comes from a complete, checked load, with its age shown. Provisional readings can still change, and when they do, the change is kept.</p>
</div>
