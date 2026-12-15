---
title: Data health
toc: false
---

# Data health

```js
import {lineage} from "./components/lineage.js";
display(lineage(["sensors", "airflow", "warehouse", "page"], `pipeline records exported ${fmtDateTime(new Date(health.extracted_at_utc))} Eastern`, {links: false}));
```

```js
import {fmtDateTime, fmtDate, pct, toET} from "./components/storms.js";
import {archived, now} from "./components/archive.js";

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
const reasonOf = (r) =>
  /429/.test(r.error_message ?? "")
    ? "USGS rate limit"
    : /Connection|timed? ?out/i.test(r.error_message ?? "")
    ? "connection error"
    : (r.error_message ?? "unknown error").split(":")[0];
const lastSuccess = d3.greatest(runs.filter((d) => d.ok), (d) => d.finished ?? d.started);
const lastSuccessAt = lastSuccess.finished ?? lastSuccess.started;
const sinceHours = (now() - lastSuccessAt) / 3600e3; // 0 at the last refresh while archived
const failed = runs.filter((d) => !d.ok);
const unfixed = failed.filter((d) => !d.fixedBy);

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
const weakFeeds = d3
  .rollups(cells.filter((c) => !c.notLoaded && c.dayText !== lastLoadedDay && c.dayText !== coverageDays[0]), (v) => d3.mean(v, (c) => c.share), (c) => c.feed)
  .filter(([, s]) => s < 0.9)
  .sort((a, b) => a[1] - b[1]);

// ---- Approval and corrections ---------------------------------------------------------
const total = (key) => d3.sum(feeds, (d) => d[key] ?? 0);
const readings = total("readings");
const approvedShare = total("approved") / (total("approved") + total("provisional"));

// ---- Verdict --------------------------------------------------------------------------
// Unreloaded failures only leave a hole once later days have loaded; until then they are just staleness.
const stale = sinceHours > 36;
const complete = recentShare >= 0.95 && (stale || unfixed.length === 0);
const daysOld = Math.round(sinceHours / 24);
const age = `${daysOld} day${daysOld === 1 ? "" : "s"} old`;
const verdict = archived
  ? complete ? "complete and checked as of the last refresh" : "from the last refresh, with some gaps"
  : stale
  ? complete ? `complete and checked, but ${age}` : `${age} and has gaps`
  : complete ? "current, complete and checked" : "current, but has gaps";
```

```js
display(html`<div class="outlook">
  <div class="outlook-head">Can the numbers be trusted? <b>The data is ${verdict}.</b></div>
  <div class="outlook-tiles">
    <div><div class="fig-label">Last successful load</div><div class="fig-value">${d3.utcFormat("%b %-d")(toET(lastSuccessAt))}</div><div class="fig-sub">${archived ? "the final daily run" : stale ? html`<span class="chip chip-warn">⚠ ${daysOld} days ago</span>` : sinceHours < 1 ? "less than an hour ago" : `${Math.round(sinceHours)} hour${Math.round(sinceHours) === 1 ? "" : "s"} ago`}</div></div>
    <div><div class="fig-label">Runs succeeded</div><div class="fig-value">${runs.length - failed.length} of ${runs.length}</div><div class="fig-sub">${unfixed.length ? `${unfixed.length} failed window not yet reloaded` : "every failed window reloaded"}</div></div>
    <div class="outlook-back"><div class="fig-label">Readings arrived</div><div class="fig-value">${pct(recentShare)}</div><div class="fig-sub">last 7 loaded days, all ${feeds.length} feeds</div></div>
    <div><div class="fig-label">Approved by USGS</div><div class="fig-value">${pct(approvedShare)}</div><div class="fig-sub">the rest are provisional</div></div>
  </div>
  <div class="outlook-foot">From the pipeline’s own records in the warehouse, exported ${fmtDateTime(new Date(health.extracted_at_utc))}.</div>
</div>`);
```

```js
const byDay = d3
  .flatRollup(runs, (v) => v.length, (d) => d3.utcDay.floor(toET(d.started)), (d) => (d.ok ? "Succeeded" : "Failed"))
  .map(([day, status, n]) => ({day, status, n}));
const reasons = d3.rollups(failed, (v) => v.length, reasonOf).map(([reason, n]) => `${n} ${reason}${n === 1 ? "" : "s"}`);
display(html`<h2 class="now-h2">${runs.length - failed.length} of ${runs.length} runs succeeded; ${unfixed.length ? `${unfixed.length} failed window is waiting for the next run` : "every failure was reloaded"}</h2>`);
display(html`<div class="key">
  <span><span class="swatch" style="background:${OK}"></span>✓ Succeeded</span>
  <span><span class="swatch" style="background:${FAIL}"></span>✕ Failed</span>
</div>`);
display(resize((width) => Plot.plot({
  width,
  height: 200,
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
display(html`<p class="chart-note">Failures: ${reasons.join(", ")}. Each was logged with its reason; a later run reloads the same days.</p>`);
```

```js
const describeFailure = (r) =>
  `${reasonOf(r)[0].toUpperCase()}${reasonOf(r).slice(1)}. ${r.fixedBy ? `Reloaded ${fmtDate(r.fixedBy.started)}.` : "Not yet reloaded."}`;
display(html`<details class="chart-note now-details"><summary>Show every run</summary>${Inputs.table(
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

```js
display(html`<h2 class="now-h2">${weakFeeds.length
  ? `${weakFeeds.length} of ${feeds.length} feeds missed more than 10% of readings since ${d3.utcFormat("%b %-d")(new Date(`${coverageDays[0]}T00:00:00Z`))}`
  : `Every feed delivered at least 90% of its readings since ${d3.utcFormat("%b %-d")(new Date(`${coverageDays[0]}T00:00:00Z`))}`}</h2>`);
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
display(html`<p class="chart-note">Share of each day’s 96 fifteen-minute readings that arrived.${weakFeeds.length ? ` Weakest: ${weakFeeds.slice(0, 3).map(([f, s]) => `${f} (${pct(s)})`).join(", ")}.` : ""} Dashed days are not sensor problems: the pipeline has not loaded them yet.</p>`);
```

```js
const byMeasure = d3
  .rollups(feeds, (v) => ({approved: d3.sum(v, (d) => d.approved ?? 0), provisional: d3.sum(v, (d) => d.provisional ?? 0)}), (d) => measureOf[d.parameter_key])
  .flatMap(([measure, s]) => [
    {measure, status: "Approved", n: s.approved, share: s.approved / (s.approved + s.provisional)},
    {measure, status: "Provisional", n: s.provisional, share: s.provisional / (s.approved + s.provisional)}
  ]);
display(html`<h2 class="now-h2">${pct(approvedShare)} of readings are approved by USGS; the newest are still provisional</h2>`);
display(html`<div class="grid grid-cols-2">
  <div class="card chart-card"><h3>Review status by measurement</h3>
    <div class="key"><span><span class="swatch" style="background:#2f6f9f"></span>Approved</span><span><span class="swatch" style="background:#b9d3e6"></span>Provisional (may change)</span></div>
    ${resize((width) => Plot.plot({
      width,
      height: 240,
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
  <div class="card chart-card"><h3>Revisions are kept, not overwritten</h3>
    <dl class="health-facts">
      <div><dt>Readings</dt><dd>${fmtCount(readings)}</dd></div>
      <div><dt>Stored versions</dt><dd>${fmtCount(total("versions"))}</dd></div>
      <div><dt>Value changed by USGS</dt><dd>${fmtCount(total("value_revised"))}</dd></div>
      <div><dt>Moved to approved</dt><dd>${fmtCount(total("status_changed"))}</dd></div>
      ${health.qualifiers.map((q) => html`<div><dt>Flagged ${qualifierText(q.qualifier)}</dt><dd>${fmtCount(q.readings)}</dd></div>`)}
    </dl>
  </div>
</div>`);
function qualifierText(code) {
  const c = String(code).replace(/[\[\]'"]/g, "");
  return {ESTIMATED: "as estimated", EQUIP: "for equipment problems", GREATERTHAN: "as above sensor range", ICE: "for ice"}[c] ?? `“${c}”`;
}
```

<details class="chart-note now-details">
  <summary>What is checked on every load</summary>
  <ul>
    <li><b>Before loading:</b> every reading needs a valid timestamp, a numeric value and a unique identity, or the load stops.</li>
    <li><b>After loading:</b> the daily run fails if any of the 22 feeds is missing from its window.</li>
    <li><b>Dashboard refresh:</b> only after that check passes, so the pages never show an incomplete load.</li>
    <li><b>Revisions:</b> each daily run reloads the last few days; a changed reading is stored as a new version and the dashboard reads the latest.</li>
    <li><b>Tests:</b> Python and R tests cover extraction, loading, the completeness check, the dashboard exports and the storm detector.</li>
  </ul>
</details>
