---
title: Why it matters
toc: false
---

# Why it matters

<p class="page-intro">What is the point of a data pipeline and a data warehouse? This page answers with a hypothetical: if these streams supplied a town’s drinking water, how could the people running the water plant use what this project collects?</p>

```js
import {stationOrder, colorOf, accent, stationOfCode, fmtDate, pct, keyHtml, logScale, toET} from "./components/storms.js";

const latestMeta = await FileAttachment("data/live/latest_meta.json").json();
const events = await FileAttachment("data/storm_events.csv").csv({typed: true});
const storms = await FileAttachment("data/storms.csv").csv({typed: true});
const stormRain = await FileAttachment("data/storm_rain.csv").csv({typed: true});
const seriesFiles = new Map([
  [2023, FileAttachment("data/storm_series_2023.csv")],
  [2024, FileAttachment("data/storm_series_2024.csv")]
]);
```

<div class="story-block">
  <p><strong>Where this started.</strong> A few years ago my city sent a notice about my tap water. It made me realize how little I knew about what happens to water before it reaches the tap, and how much depends on someone noticing changes upstream in time to act.</p>
</div>

<div class="scope-note">
  <strong>A hypothetical, not an operational tool.</strong> Difficult Run flows into the Potomac River, a drinking-water source for much of the Washington region, but tracing that connection is beyond this project. Instead, imagine these streams fed a town’s water intake directly. This page shows how the data could support that town’s water managers. It is an illustration: a real utility would need far more measurements and its own procedures.
</div>

## 1. What a data pipeline does

Without a pipeline, someone would have to download each sensor’s readings by hand every day, check them for gaps and errors, and paste them into spreadsheets. The pipeline does that automatically, and the warehouse keeps everything in one place so that today can be compared with the past.

```js
const wh = latestMeta.warehouse;
const sinceText = wh ? d3.utcFormat("%B %Y")(new Date(wh.first_observation_utc)) : "February 2023";
const fmtCount = d3.format(",");
const millions = (n) => `${d3.format(".1f")(n / 1e6)} million`;
display(html`<div class="flow-diagram">
  <div class="flow-step">
    <div class="flow-num">1</div>
    <h3>Sensors</h3>
    <p class="flow-big">${latestMeta.sources.length} measurements</p>
    <p>USGS gauges on three streams and two rain gauges record flow, rain, turbidity, salts, nitrate, oxygen, temperature and pH every 5 to 15 minutes.</p>
  </div>
  <div class="flow-arrow" aria-hidden="true">→</div>
  <div class="flow-step">
    <div class="flow-num">2</div>
    <h3>Pipeline</h3>
    <p class="flow-big">Every morning</p>
    <p>An automated job collects the newest readings, checks that every sensor reported, and records each run. ${wh ? html`It has logged <strong>${fmtCount(wh.pipeline_runs)} runs</strong>, ${fmtCount(wh.successful_runs)} of them successful.` : ""}</p>
  </div>
  <div class="flow-arrow" aria-hidden="true">→</div>
  <div class="flow-step">
    <div class="flow-num">3</div>
    <h3>Warehouse</h3>
    <p class="flow-big">${wh ? millions(wh.readings) : "Millions of"} readings</p>
    <p>Every reading since ${sinceText}, in one organized place, with corrections from USGS tracked. This history is what defines “normal” and lets a new storm be compared with hundreds of past ones.</p>
  </div>
  <div class="flow-arrow" aria-hidden="true">→</div>
  <div class="flow-step">
    <div class="flow-num">4</div>
    <h3>Dashboard</h3>
    <p class="flow-big">Answers</p>
    <p>Turns those numbers into questions people can act on: is anything unusual right now, is a storm coming through, and when will things be back to normal?</p>
  </div>
</div>`);
```

<p class="chart-note">Counts update each time the pipeline refreshes this dashboard${latestMeta.warehouse ? `, most recently ${fmtDate(new Date(latestMeta.extracted_at_utc))}` : ""}.</p>

## 2. One storm, hour by hour

A real storm from the record, replayed as a water manager would have seen it. The numbered moments mark what the data showed and what a plant downstream could have done (hypothetically). Pick a storm:

```js
const featured = [
  {id: 78, label: "Nov 21, 2023", note: "a heavy fall storm"},
  {id: 89, label: "Jan 9, 2024", note: "a winter storm that washed in road salt"},
  {id: 84, label: "Dec 17, 2023", note: "the highest flow at Great Falls in the record, with sensor gaps"}
];
const pickInput = Inputs.radio(featured, {format: (d) => html`<span><strong>${d.label}</strong> · ${d.note}</span>`, value: featured[0]});
const pick = Generators.input(pickInput);
display(html`<div class="controls">${pickInput}</div>`);
```

```js
const seriesCache = new Map();
function seriesForYear(year) {
  if (!seriesCache.has(year)) seriesCache.set(year, seriesFiles.get(year).csv({typed: true}));
  return seriesCache.get(year);
}
```

```js
const storm = storms.find((s) => s.storm_id === pick.id);
const t0 = +storm.window_start;
const series = (await seriesForYear(storm.year))
  .filter((d) => d.storm_id === pick.id)
  .map((d) => ({...d, station: stationOfCode[d.station], t: new Date(t0 + d.h * 3600e3)}));
const rain = stormRain.filter((d) => d.storm_id === pick.id).map((d) => ({t: new Date(t0 + d.h * 3600e3), rain: d.rain}));
const ev = events.filter((d) => d.storm_id === pick.id);
const eventAt = (s) => ev.find((d) => d.station === s);
```

```js
// ---- The storm's key moments, read from the event table ----------------------------------
const H = 3600e3;
const fmtWhen = (t) => d3.utcFormat("%a %b %-d, %-I:%M %p")(toET(t));
const hoursText = (h) => (h < 1.5 ? "about an hour" : h < 36 ? `about ${Math.round(h)} hours` : `about ${d3.format(".1f")(h / 24)} days`);
const listText = (items) => new Intl.ListFormat("en", {style: "long", type: "conjunction"}).format(items);
const capitalize = (text) => text.charAt(0).toUpperCase() + text.slice(1);
// Derived times (peak + hours) are rounded to the 15-minute grid for display.
const onGrid = (t) => new Date(Math.round(+t / 900e3) * 900e3);
const times = (v) => `${d3.format(",.3~r")(v)}×`;
const num = (v) => d3.format(",.3~r")(v);
const has = (v) => v !== null && v !== undefined && Number.isFinite(v);

const gf = eventAt("Great Falls");
const upstream = ev.filter((d) => d.station !== "Great Falls");
const rainStart = rain.find((d) => d.rain >= 0.01)?.t ?? d3.min(ev, (d) => d.start);
const firstRise = d3.least(upstream, (d) => d.start);
const upPeak = d3.least(upstream, (d) => d.peak_time);
const lead = (gf.peak_time - upPeak.peak_time) / H;
const condRose = has(gf.cond_change_pct) && gf.cond_change_pct > 0;

// Water quality is "back to normal" once every measured parameter at Great Falls recovered.
const followUps = [
  ["turbidity", gf.turb_recovery_h, gf.turb_recovered],
  ["conductance", gf.cond_recovery_h, gf.cond_recovered],
  ["nitrate", gf.nitrate_recovery_h, gf.nitrate_recovered]
].filter(([, h]) => has(h));
const allRecovered = followUps.length > 0 && followUps.every(([, , ok]) => ok === true);
const normalAfterH = d3.max(followUps, ([, h]) => h);

const gapStations = (field, stations) => stations.filter((s) => eventAt(s) && !has(eventAt(s)[field]));
const gaps = [
  ["turbidity", gapStations("turb_pre", stationOrder)],
  ["nitrate", gapStations("nitrate_pre", ["South Fork", "Great Falls"])]
]
  .filter(([, stations]) => stations.length)
  .map(([name, stations]) => `${name} at ${listText(stations)}`);
const riseDelay = (firstRise.start - rainStart) / H;
const gfTurbPeak = has(gf.turb_extreme_h) ? new Date(+gf.peak_time + gf.turb_extreme_h * H) : null;
// Was the follow-up at Great Falls cut short by the next storm there?
const followEnd = has(normalAfterH) ? +gf.peak_time + normalAfterH * H : null;
const nextAtFalls = d3.min(events.filter((d) => d.station === "Great Falls" && d.start > gf.peak_time), (d) => d.start);
const cutByNextStorm = followEnd !== null && nextAtFalls && Math.abs(nextAtFalls - followEnd) < 2 * H;
const recoveredNames = followUps.map(([name]) => (name === "conductance" ? "salts" : name));

const moments = d3.sort(
  [
    {
      t: rainStart,
      title: "Rain begins",
      see: `The Reston and McLean rain gauges start recording. About ${d3.format(".1f")(storm.rain_total)} inches fall in this storm, with up to ${d3.format(".2f")(storm.rain_peak_1h)} inches in a single hour.`,
      act: "Check the forecast and the upstream gauges, and get ready to collect extra samples."
    },
    {
      t: firstRise.start,
      title: `${firstRise.station} starts rising`,
      see: `Flow in ${firstRise.station}, a small upstream stream, starts to climb ${riseDelay < 0.5 ? "almost as soon as the rain begins" : `${hoursText(riseDelay)} after the rain began`}.`,
      act: "Start watching the upstream gauges closely: the streams are responding to the rain."
    },
    {
      t: upPeak.peak_time,
      title: `${upPeak.station} peaks`,
      see: `Flow there reaches ${times(upPeak.peak_ratio)} its pre-storm level${has(upPeak.turb_change_pct) ? `, and turbidity (muddiness) ${times(1 + upPeak.turb_change_pct)}` : ""}.`,
      act: lead <= 0
        ? "The small streams and Great Falls peak at nearly the same time in this storm, so the head start is short."
        : gfTurbPeak && gfTurbPeak < upPeak.peak_time
        ? `The flood peak reaches Great Falls ${hoursText(lead)} later, a head start for sampling and treatment changes. But Great Falls’ muddiest water had already passed, washed in from land nearby: upstream gauges warn about the flood, not always about the mud.`
        : `The surge reaches Great Falls ${hoursText(lead)} later. That is the head start: time to increase sampling and prepare treatment changes.`
    },
    ...(has(gf.turb_change_pct)
      ? [{
          t: gfTurbPeak,
          title: "Muddiest water at Great Falls",
          see: `Turbidity reaches ${num(gf.turb_extreme)} FNU, ${times(1 + gf.turb_change_pct)} its pre-storm ${num(gf.turb_pre)} FNU${gf.turb_extreme_h < -0.25 ? `, ${hoursText(-gf.turb_extreme_h)} before the flow peaks` : ""}.`,
          act: "Muddier water needs more treatment chemicals and closer watch on the filters. A plant with stored water might pause its intake through the peak."
        }]
      : []),
    {
      t: gf.peak_time,
      title: "Highest flow at Great Falls",
      see: `${num(gf.q_peak)} cubic feet per second, ${times(gf.peak_ratio)} the pre-storm flow.`,
      act: "The most water, and usually the most sediment and debris, passes the intake."
    },
    ...(has(gf.cond_change_pct)
      ? [{
          t: onGrid(new Date(+gf.peak_time + gf.cond_extreme_h * H)),
          title: condRose ? "Salt washes in" : "Rainwater dilutes the stream",
          see: condRose
            ? `Specific conductance (dissolved salts) jumps ${pct(gf.cond_change_pct)}, from ${num(gf.cond_pre)} to ${num(gf.cond_extreme)} µS/cm: winter road salt running off, before rain dilutes the stream${has(gf.cond_min) ? ` to ${num(gf.cond_min)} µS/cm` : ""}.`
            : has(gf.nitrate_change_pct)
            ? `Dissolved salts fall ${pct(-gf.cond_change_pct)} and nitrate ${pct(-gf.nitrate_change_pct)} as rainwater, which carries little of either, takes over the stream.`
            : `Dissolved salts fall ${pct(-gf.cond_change_pct)} as rainwater, which carries little of them, takes over the stream.`,
          act: condRose
            ? "Saltier water is harder on pipes, and sodium matters to people on low-salt diets. A plant might review its corrosion control during salt season."
            : "A sign that runoff has arrived, not a problem in itself."
        }]
      : []),
    {
      t: has(normalAfterH) ? onGrid(new Date(+gf.peak_time + normalAfterH * H)) : null,
      title: allRecovered ? "Back to normal" : "Still recovering",
      see: allRecovered
        ? `${capitalize(listText(recoveredNames))} at Great Falls are back within 20% of their pre-storm levels, ${hoursText(normalAfterH)} after the peak.${gf.flow_recovered === false ? " Flow stays above its pre-storm level for longer, as soaked ground keeps draining." : ""}`
        : `${capitalize(listText(followUps.filter(([, , ok]) => ok !== true).map(([name]) => (name === "conductance" ? "salts" : name))))} at Great Falls had not yet returned to pre-storm levels ${cutByNextStorm ? "when the next storm arrived" : "when the data broke off"}, ${hoursText(normalAfterH)} after the peak.`,
      act: allRecovered
        ? "Back to normal operations. The storm is now part of the warehouse history, ready to compare with the next one."
        : "Stay on heightened watch, since the next storm will start from an unsettled stream."
    }
  ].filter((m) => m.t),
  (m) => m.t
).map((m, i) => ({...m, n: i + 1}));
```

```js
const xs = [...series.map((d) => d.t), ...moments.map((m) => m.t), new Date(+rainStart - 6 * H)];
const xDomain = [toET(d3.min(xs)), toET(new Date(+d3.max(xs) + 6 * H))];
const momentX = moments.map((m) => ({...m, x: toET(m.t)}));
const rules = Plot.ruleX(momentX, {x: "x", stroke: "#9a9a9a", strokeDasharray: "3,3"});
function panel(key, label, {log = false, last = false, height = 120} = {}, width) {
  const ok = (v) => Number.isFinite(v) && (!log || v > 0);
  const data = series.filter((d) => ok(d[key])).map((d) => ({...d, x: toET(d.t)}));
  const lines = d3.groups(data, (d) => d.station).flatMap(([, v]) => v.flatMap((d, j) => (j > 0 && d.h - v[j - 1].h > 0.25 ? [{...d, [key]: NaN}, d] : [d])));
  return html`<div class="timeline-label">${label}</div>${Plot.plot({
    width,
    height: last ? height + 24 : height,
    marginLeft: 60,
    marginTop: 6,
    marginBottom: last ? 30 : 6,
    x: {type: "utc", domain: xDomain, label: null, axis: last ? "bottom" : null},
    y: log ? logScale(data.map((d) => d[key]), {label: null}) : {label: null, grid: true, nice: true, ticks: 3},
    color: {domain: stationOrder, range: stationOrder.map(colorOf)},
    marks: [rules, Plot.lineY(lines, {x: "x", y: key, z: "station", stroke: "station", strokeWidth: 1.8})]
  })}`;
}
display(keyHtml([...stationOrder.map((s) => [s, colorOf(s)]), ["Numbered moment", "#9a9a9a", "swatch-line"]]));
// Stack badges that would overlap onto separate rows above the rain chart.
function badgeRows(width) {
  const minGap = (24 / Math.max(1, width - 80)) * (xDomain[1] - xDomain[0]);
  const lastInRow = [];
  return momentX.map((m) => {
    let row = 0;
    while (lastInRow[row] !== undefined && +m.x - lastInRow[row] < minGap) row++;
    lastInRow[row] = +m.x;
    return {...m, row};
  });
}
display(resize((width) => {
  const badges = badgeRows(width);
  const rows = d3.max(badges, (d) => d.row) + 1;
  return html`<div class="storm-timeline">
  <div class="timeline-label">Rain (inches per 15 minutes) and the numbered moments</div>
  ${Plot.plot({
    width,
    height: 84 + rows * 24,
    marginLeft: 60,
    marginTop: 8 + rows * 24,
    marginBottom: 6,
    x: {type: "utc", domain: xDomain, label: null, axis: null},
    y: {label: null, grid: true, ticks: 2, nice: true},
    marks: [
      rules,
      Plot.rectY(rain.map((d) => ({x1: toET(d.t), x2: toET(new Date(+d.t + 0.25 * H)), rain: d.rain})), {x1: "x1", x2: "x2", y: "rain", fill: "#5b6f84"}),
      ...d3.range(rows).flatMap((r) => [
        Plot.dot(badges.filter((d) => d.row === r), {x: "x", frameAnchor: "top", dy: -14 - r * 24, r: 10, fill: accent, stroke: "white", strokeWidth: 1.5}),
        Plot.text(badges.filter((d) => d.row === r), {x: "x", frameAnchor: "top", dy: -14 - r * 24, text: "n", fill: "white", fontWeight: 700, fontSize: 11})
      ])
    ]
  })}
  ${panel("flow", "Streamflow (ft³/s, log scale)", {log: true}, width)}
  ${panel("turbidity", "Turbidity, or muddiness (FNU, log scale)", {log: true}, width)}
  ${panel("conductance", "Specific conductance, or dissolved salts (µS/cm)", {last: true}, width)}
</div>`;
}));
```

```js
display(html`<ol class="moment-list">${moments.map((m) => html`<li class="moment">
  <div class="moment-num">${m.n}</div>
  <div>
    <div class="moment-when">${fmtWhen(m.t)}</div>
    <h3>${m.title}</h3>
    <p><span class="moment-tag">What the data show</span> ${m.see}</p>
    <p><span class="moment-tag moment-tag-act">What a water manager could do</span> ${m.act}</p>
  </div>
</li>`)}</ol>`);
if (gaps.length) {
  display(html`<div class="note-gap"><strong>Sensor gap.</strong> During this storm, ${gaps.join(" and ")} stopped reporting or reported too little to measure. Sensors often fail in big storms, exactly when the data matter most. The pipeline’s checks flag gaps like these instead of hiding them.</div>`);
}
```

<p class="chart-note">Times are Eastern. “Pre-storm level” is the median of the 24 hours before the storm began at that gauge. The suggested actions are illustrations of the kinds of steps a utility might consider, not operating procedures.</p>

## 3. What each measurement can tell you

<div class="table-scroll">
<table class="status-table guide-table">
  <thead><tr><th>Measurement</th><th>What it measures</th><th>Why someone downstream might care</th></tr></thead>
  <tbody>
    <tr><th scope="row">Streamflow</th><td>How much water is moving past the gauge</td><td>A sudden rise is the clearest sign a storm has arrived, and it brings most of the other changes with it.</td></tr>
    <tr><th scope="row">Rainfall</th><td>Rain at two gauges in the watershed</td><td>Gives the earliest warning, before the streams respond.</td></tr>
    <tr><th scope="row">Turbidity</th><td>How cloudy or muddy the water is</td><td>Muddy water is harder to treat, and particles can shelter germs from disinfection.</td></tr>
    <tr><th scope="row">Specific conductance</th><td>How much salt and other minerals are dissolved</td><td>A drop shows rainwater arriving. A winter jump suggests road salt, which can be harder on pipes.</td></tr>
    <tr><th scope="row">Nitrate</th><td>A form of nitrogen, from fertilizer, wastewater and soils</td><td>Drinking water has a federal limit for nitrate to protect infants. Here it stays well below that and drops during storms.</td></tr>
    <tr><th scope="row">Water temperature</th><td>How warm the water is</td><td>Warm water holds less oxygen and changes how treatment chemicals behave.</td></tr>
    <tr><th scope="row">Dissolved oxygen</th><td>Oxygen available to fish and stream life</td><td>A broad sign of stream health; very low oxygen can signal pollution.</td></tr>
    <tr><th scope="row">pH</th><td>How acidic or basic the water is</td><td>Affects how well treatment and disinfection work.</td></tr>
  </tbody>
</table>
</div>

## 4. What this isn’t

<div class="reading-guide">
  <ul>
    <li><strong>Not a complete monitoring system.</strong> A utility also tracks things these gauges do not measure, such as bacteria, organic matter and many chemicals, and samples the water at its own intake.</li>
    <li><strong>Not an alarm system.</strong> The moments and actions above are illustrations drawn from this project’s data, not thresholds or procedures a water plant uses.</li>
    <li><strong>Not real-time.</strong> The pipeline refreshes once a day, recent readings are provisional, and the scheduler runs on a personal computer.</li>
  </ul>
  <p>What it does show is the part that makes the rest possible: dependable, automatically collected data with enough history to tell normal from unusual. That is the job of a data pipeline and a data warehouse.</p>
</div>
