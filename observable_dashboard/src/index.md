---
title: Now
toc: false
---

```js
import {stationOrder, colorOf, fmtDate, fmtDateTime, pct, logScale, toET, kaplanMeier} from "./components/storms.js";
import {archived, archivedAt, now} from "./components/archive.js";

const latest = await FileAttachment("data/live/latest_series.csv").csv({typed: true});
const latestMeta = await FileAttachment("data/live/latest_meta.json").json();
const history = await FileAttachment("data/historical_daily.csv").csv({typed: true});
const thresholds = await FileAttachment("data/storm_thresholds.csv").csv({typed: true});
const pastEvents = await FileAttachment("data/storm_events.csv").csv({typed: true});
const flagSummary = await FileAttachment("data/flag_summary.csv").csv({typed: true});
```

```js
// ---- Reference tables -----------------------------------------------------------------
const stationOfKey = {"USGS:USGS-01645704": "Fox Lake", "USGS:USGS-01645762": "South Fork", "USGS:USGS-01646000": "Great Falls"};
const rainKeys = new Set(["USGS:USGS-385536077204401", "USGS:USGS-385655077112201"]);
const indicators = [
  // useLatest: storm-driven measurements are judged on the latest reading; ones with a
  // strong day–night cycle on their 24-hour average, so afternoons are not flagged.
  {key: "USGS:00060", name: "Streamflow", unit: "ft³/s", format: ",.3~r", useLatest: true},
  {key: "USGS:63680", name: "Turbidity", unit: "FNU", format: ",.3~r", useLatest: true},
  {key: "USGS:00095", name: "Specific conductance", unit: "µS/cm", format: ",.0f", useLatest: true},
  {key: "USGS:99133", name: "Nitrate", unit: "mg/L", format: ".2f", useLatest: true},
  {key: "USGS:00300", name: "Dissolved oxygen", unit: "mg/L", format: ".1f", useLatest: false},
  {key: "USGS:00010", name: "Water temperature", unit: "°C", format: ".1f", useLatest: false},
  {key: "USGS:00400", name: "pH", unit: "", format: ".1f", useLatest: false}
];
const indicatorOfKey = new Map(indicators.map((d) => [d.key, d]));
const spec = new Map(indicators.map((d) => [d.name, d]));
const fmt = (name, v) => (Number.isFinite(v) ? d3.format(spec.get(name).format)(v) : "–");
const withUnit = (name, v) => `${fmt(name, v)}${spec.get(name).unit ? ` ${spec.get(name).unit}` : ""}`;
const roles = {"Fox Lake": "Upstream", "South Fork": "Tributary", "Great Falls": "Intake site"};
const listText = (items) => new Intl.ListFormat("en", {style: "long", type: "conjunction"}).format(items);
const floors = {Turbidity: 2, "Specific conductance": 10, Nitrate: 0.1};
const monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const partOfMonth = (date) => {
  const e = toET(date);
  return `${e.getUTCDate() <= 10 ? "early" : e.getUTCDate() <= 20 ? "mid" : "late"} ${monthLong[e.getUTCMonth()]}`;
};
// Estimated times are rounded to the quarter hour; they are approximate.
const timeOnly = (t) => d3.utcFormat("%a %-I:%M %p")(toET(new Date(Math.round(+t / 900e3) * 900e3)));
const H = 3600e3;

const allObs = latest
  .filter((d) => stationOfKey[d.station_key] && indicatorOfKey.has(d.parameter_key) && Number.isFinite(d.value))
  .map((d) => ({station: stationOfKey[d.station_key], indicator: indicatorOfKey.get(d.parameter_key).name, t: d.t, value: d.value}));
const allRain = latest.filter((d) => rainKeys.has(d.station_key) && Number.isFinite(d.value)).map((d) => ({key: d.station_key, t: d.t, value: d.value}));
const windowStart = d3.min(allObs, (d) => d.t);
const dataEnd = d3.max(allObs, (d) => d.t);
const spanHours = Math.floor((dataEnd - windowStart) / H);

// Normal for a calendar date: daily values within ±15 days of it, 2023–2026.
const doyOf = (month, day) => Math.round((Date.UTC(2000, month, day) - Date.UTC(2000, 0, 1)) / 864e5);
const doyGap = (a, b) => Math.min(Math.abs(a - b), 366 - Math.abs(a - b));
const historyBy = d3.group(
  history.filter((d) => Number.isFinite(d.mean)).map((d) => ({...d, doy: doyOf(d.day.getUTCMonth(), d.day.getUTCDate())})),
  (d) => `${d.station}|${d.indicator}`
);
function normalAt(station, indicator, time) {
  const e = toET(time);
  const target = doyOf(e.getUTCMonth(), e.getUTCDate());
  const means = (historyBy.get(`${station}|${indicator}`) ?? []).filter((d) => doyGap(d.doy, target) <= 15).map((d) => d.mean).sort(d3.ascending);
  return {n: means.length, means, p10: d3.quantileSorted(means, 0.1), median: d3.quantileSorted(means, 0.5), p90: d3.quantileSorted(means, 0.9)};
}

// Storms in the record: Fox Lake → Great Falls travel time, and recovery by storm size.
const qualifying = pastEvents.filter((d) => d.qualifies_p90);
const travel = d3.median(
  d3.groups(qualifying, (d) => d.storm_id).map(([, v]) => {
    const a = v.find((d) => d.station === "Fox Lake");
    const b = v.find((d) => d.station === "Great Falls");
    return a && b ? (b.peak_time - a.peak_time) / H : NaN;
  }).filter(Number.isFinite)
);
const rainBins = [[0.1, 0.5, "under ½ inch"], [0.5, 1, "½ to 1 inch"], [1, 2, "1 to 2 inches"], [2, Infinity, "over 2 inches"]];
const binOf = (rain) => rainBins.find(([lo, hi]) => rain >= lo && rain < hi);
// Same estimate as the Storm outlook page: storms cut off before turbidity recovered still
// count for as long as they were followed (Kaplan–Meier), so recovery is not made to look faster.
function typicalRecovery(station, rain) {
  const bin = binOf(rain);
  if (!bin) return null;
  const v = qualifying.filter((d) => d.station === station && d.cause === "Rain" && d.rain_total >= bin[0] && d.rain_total < bin[1] && d.turb_responded === true);
  const km = kaplanMeier(v.map((d) => ({time: d.turb_recovery_h, recovered: d.turb_recovered})));
  return km.n >= 5 && km.median !== null ? {hours: km.median, label: bin[2], n: km.n} : null;
}
// How far a recovering gauge is back toward its pre-storm level (turbidity when it has a storm reading).
const progressOf = (r) => (r.turbidity ? r.turbidity.recovered : r.flowBack);
```

<div class="now-header">
  <h1>Difficult Run ${archived ? `on ${fmtDate(archivedAt)}` : "right now"}</h1>
  <p>Screening view for the streams feeding a hypothetical water intake at Great Falls.</p>
</div>

```js
import {lineage} from "./components/lineage.js";
display(lineage(["sensors", "airflow", "warehouse", "page"], `refreshed ${fmtDateTime(new Date(latestMeta.extracted_at_utc))} Eastern`));
```

```js
const replayInput = html`<input type="range" min="24" max="${spanHours}" step="1" value="${spanHours}" aria-label="Replay the last 10 days">`;
const replayHour = Generators.input(replayInput);
```

```js
const asOf = replayHour >= spanHours ? dataEnd : new Date(+windowStart + replayHour * H);
const replaying = replayHour < spanHours;
const ageHours = (now() - dataEnd) / H;
const [chipClass, chipText] = replaying ? ["chip chip-unusual", "⟲ Replay"]
  : archived ? ["chip chip-archived", "Archived"]
  : ageHours > 36 ? ["chip chip-warn", "⚠ Not current"]
  : ["chip chip-ok", "● Live"];
const freshness = replaying ? ""
  : archived ? " · the last daily refresh before updates ended"
  : ageHours > 36 ? ` · last refresh ${Math.round(ageHours / 24)} days ago`
  : " · refreshes every morning";
display(html`<div class="now-meta">
  <span class="${chipClass}">${chipText}</span>
  <span>Showing data as of <b>${fmtDateTime(asOf)}</b> Eastern${freshness} · ${latestMeta.sources.filter((s) => s.status === "current").length} of ${latestMeta.sources.length} feeds reported</span>
  <label class="replay">Replay the last 10 days ${replayInput}</label>
</div>`);
```

```js
// ---- Everything below is computed as of `asOf` -------------------------------------------
const obs = allObs.filter((d) => d.t <= asOf);
const seriesOf = d3.group(d3.sort(obs, (d) => d.t), (d) => d.station, (d) => d.indicator);
const rain = d3.rollups(allRain.filter((d) => d.t <= asOf), (v) => d3.mean(v, (d) => d.value), (d) => +d.t).map(([t, value]) => ({t: new Date(t), value}));
const rainSince = (hours) => d3.sum(rain.filter((d) => d.t > asOf - hours * H), (d) => d.value);

// Each gauge and measurement: last reading, and its last-24-hour average against normal for the date.
const board = indicators.flatMap(({name, useLatest}) =>
  stationOrder.map((station) => {
    const rows = seriesOf.get(station)?.get(name);
    if (!rows?.length) return {station, indicator: name, missing: true};
    const last = rows.at(-1);
    const mean24 = d3.mean(rows.filter((d) => d.t > last.t - 24 * H), (d) => d.value);
    const judged = useLatest ? last.value : mean24;
    const normal = normalAt(station, name, last.t);
    const rank = normal.n ? d3.bisectRight(normal.means, judged) / normal.n : NaN;
    return {station, indicator: name, last, mean24, judged, basis: useLatest ? "Latest reading" : "24-hour average", normal, rank, status: !normal.n ? "unknown" : judged < normal.p10 ? "low" : judged > normal.p90 ? "high" : "normal"};
  })
);
const boardOf = new Map(board.map((d) => [`${d.station}|${d.indicator}`, d]));
const unusual = board.filter((d) => d.status === "high" || d.status === "low");

// The most recent rise in flow at a gauge, found with the storm pages' rules.
function latestRise(station) {
  const flow = seriesOf.get(station)?.get("Streamflow") ?? [];
  const n = flow.length;
  if (n < 100) return {station, found: false}; // needs a day of flow for the baseline
  const ms = flow.map((d) => +d.t);
  const v = flow.map((d) => d.value);
  const base = new Array(n).fill(NaN);
  for (let i = 0, lo = 0; i < n; i++) {
    while (ms[lo] <= ms[i] - 24 * H) lo++;
    if (i - lo >= 48) base[i] = d3.median(v.slice(lo, i));
  }
  const trig = (i) => Number.isFinite(base[i]) && v[i] >= 1.5 * base[i];
  let last = -1;
  for (let i = n - 1; i >= 0; i--) if (trig(i)) { last = i; break; }
  if (last < 0) return {station, found: false};
  let first = last;
  for (let i = last - 1, gap = 0; i >= 0; i--) {
    if (trig(i)) { first = i; gap = 0; } else if (++gap > 4) break;
  }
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
  let start = segFirst;
  for (let i = segFirst; i >= Math.max(prevPeak + 1, segFirst - 24, 0); i--) if (v[i] < v[start]) start = i;
  const pre = d3.median(flow.filter((d, i) => i < start && ms[i] > ms[start] - 24 * H), (d) => d.value);
  let peak = start;
  for (let i = start; i < n; i++) if (v[i] > v[peak]) peak = i;
  let end = -1;
  for (let i = peak + 1; i < n; i++) if (v[i] <= 1.2 * pre) { end = i; break; }
  const peakT = flow[peak].t;
  const p90 = thresholds.find((d) => d.station === station && d.month === toET(peakT).getUTCMonth() + 1)?.p90;
  const startT = flow[start].t;
  const rainTotal = d3.sum(rain.filter((d) => d.t >= startT - 12 * H && d.t <= peakT), (d) => d.value);
  const turb = seriesOf.get(station)?.get("Turbidity") ?? [];
  const before = turb.filter((d) => d.t < startT && d.t > startT - 24 * H).map((d) => d.value);
  const during = turb.filter((d) => d.t >= startT);
  let turbidity = null;
  if (before.length >= 24 && during.length) {
    const preT = d3.median(before);
    const top = d3.greatest(during, (d) => d.value);
    const now = turb.at(-1).value;
    const tol = Math.max(0.2 * preT, floors.Turbidity);
    turbidity = {pre: preT, peak: top.value, now, back: now - preT <= tol, recovered: Math.max(0, Math.min(1, 1 - (now - preT) / Math.max(top.value - preT, 1e-9)))};
  }
  return {
    station, found: true, startT, peakT, endT: end >= 0 ? flow[end].t : null, pre, peakQ: v[peak], nowQ: v[n - 1], p90,
    stormSized: p90 != null && v[peak] > p90,
    rising: peak >= n - 8 && v[n - 1] >= 0.9 * v[peak],
    hoursSincePeak: (asOf - peakT) / H,
    flowBack: Math.max(0, Math.min(1, (v[peak] - v[n - 1]) / Math.max(v[peak] - pre, 1e-9))),
    rainTotal, turbidity
  };
}

// Screening level per gauge (illustrative): Storm > Watch > Recovering > Normal.
function levelOf(r) {
  if (!r.found || r.hoursSincePeak > 72) return "normal";
  if (r.rising) return r.stormSized ? "storm" : "watch";
  if (!r.stormSized) return "normal";
  if (r.flowBack < 0.5) return "storm"; // still more than halfway up from pre-storm flow
  const notBack = r.turbidity && !r.turbidity.back;
  return !r.endT || notBack ? "recovering" : "normal";
}
const rises = new Map(stationOrder.map((s) => [s, latestRise(s)]));
const levels = new Map(stationOrder.map((s) => [s, levelOf(rises.get(s))]));
const rank = {storm: 3, watch: 2, recovering: 1, normal: 0};
const rain6h = rainSince(6);
let overall = d3.greatest([...levels.values()], (l) => rank[l]);
const rainWatch = overall === "normal" && rain6h >= 0.25;
if (rainWatch) overall = "watch";
```

```js
// ---- The one-line verdict ------------------------------------------------------------------
const levelText = {normal: "● Normal", watch: "▲ Watch", storm: "■ Storm", recovering: "↘ Recovering"};
const gf = rises.get("Great Falls");
const upstream = ["Fox Lake", "South Fork"].map((s) => rises.get(s)).filter((r) => r.found && r.hoursSincePeak <= 24);
const upstreamPeak = d3.least(upstream, (r) => -r.peakT);
const gfPeakExpected = upstreamPeak && (!gf.found || gf.peakT < upstreamPeak.peakT || gf.rising) ? new Date(+upstreamPeak.peakT + travel * H) : null;
const recovery = gf.found ? typicalRecovery("Great Falls", gf.rainTotal) : null;
// Group unusual readings by measurement and direction: "streamflow high at Fox Lake and Great Falls".
const unusualGroups = d3
  .groups(unusual, (d) => `${d.indicator}|${d.status}`)
  .map(([, v]) => `${v[0].indicator === "pH" ? "pH" : v[0].indicator.toLowerCase()} ${v[0].status} at ${listText(v.map((d) => d.station))}`);
const unusualText = unusual.length
  ? `${unusual.length} reading${unusual.length === 1 ? " is" : "s are"} unusual for ${partOfMonth(asOf)}: ${unusualGroups.slice(0, 4).join("; ")}${unusualGroups.length > 4 ? `; and ${unusualGroups.length - 4} more` : ""}.`
  : `Every reading is in its normal range for ${partOfMonth(asOf)}.`;
const headline = {
  normal: "No storm under way.",
  watch: rainWatch
    ? `${d3.format(".2f")(rain6h)} inches of rain in the last 6 hours. Streams usually peak 3 to 7 hours after rain.`
    : `Flow is rising at ${stationOrder.filter((s) => levels.get(s) === "watch").join(" and ")}.${gfPeakExpected && gfPeakExpected > asOf ? ` If it continues, Great Falls would peak around ${timeOnly(gfPeakExpected)}.` : ""}`,
  storm: `Storm flow at ${stationOrder.filter((s) => levels.get(s) === "storm").join(", ")}.${gf.found && gf.hoursSincePeak <= 24 ? ` Great Falls is at ${d3.format(".1f")(gf.nowQ / gf.pre)}× its pre-storm flow${gf.turbidity ? `, turbidity ${d3.format(".0f")(gf.turbidity.now / gf.turbidity.pre)}×` : ""}.` : ""}${gfPeakExpected && gfPeakExpected > asOf ? ` Expect the Great Falls peak around ${timeOnly(gfPeakExpected)}.` : ""}`,
  // Describe Great Falls when it is the gauge still recovering; otherwise name the upstream gauge(s) that are.
  recovering: levels.get("Great Falls") === "recovering"
    ? `The storm has passed. Great Falls is ${pct(gf.flowBack)} of the way back to its pre-storm flow${gf.turbidity ? `, turbidity ${pct(gf.turbidity.recovered)}` : ""}.${recovery ? ` After ${recovery.label} of rain, it is usually back about ${Math.round(recovery.hours)} hours after the peak (around ${timeOnly(new Date(+gf.peakT + recovery.hours * H))}).` : ""}`
    : `The storm has passed and Great Falls is back to normal. ${stationOrder.filter((s) => levels.get(s) === "recovering").map((s) => `${s} is ${pct(progressOf(rises.get(s)))} of the way back`).join("; ")}.`
}[overall];
display(html`<div class="verdict verdict-${overall}">
  <div class="verdict-level">${levelText[overall]}</div>
  <div class="verdict-text"><p class="verdict-main">${headline}</p><p>${unusualText}</p></div>
</div>`);
```

```js
// ---- Suggested source-water checks (illustrative) ---------------------------------------------
// The same rules as build_flag_exports.R, which replays them over 2023–2026 (flag_summary.csv).
const SALT_MARGIN = 1.25; // salts must be 25% above the top of normal
const HALF_NITRATE_LIMIT = 5; // mg/L, half the 10 mg/L drinking-water limit
const GAP_H = 6; // a feed silent this long is a gap
const summaryOf = (flag, station = "Great Falls") => flagSummary.find((d) => d.flag === flag && d.station === station);
const rowsOf = (station, name) => seriesOf.get(station)?.get(name) ?? [];
const about = (h) => (h < 10 ? `${d3.format(".1~f")(h)} hours` : h < 36 ? `${Math.round(h)} hours` : `${d3.format(".1~f")(h / 24)} days`);
// Top of the normal range on each reading's own date (cached per Eastern date).
const topCache = new Map();
const topOfNormal = (station, name) => (t) => {
  const key = `${station}|${name}|${d3.utcFormat("%m-%d")(toET(t))}`;
  if (!topCache.has(key)) topCache.set(key, normalAt(station, name, t).p90);
  return topCache.get(key);
};
// Above the threshold for the last hour (4 readings). Breaks under 6 hours continue the run.
function above(station, name, thresholdAt, {inclusive = false} = {}) {
  const rows = rowsOf(station, name);
  if (rows.length < 4 || asOf - rows.at(-1).t > GAP_H * H) return null;
  const over = (d) => {
    const limit = thresholdAt(d.t);
    return limit > 0 && (inclusive ? d.value >= limit : d.value > limit);
  };
  if (!rows.slice(-4).every(over)) return null;
  let start = rows.length - 1;
  for (let j = start - 1, gap = 0; j >= 0 && gap <= 24; j--) {
    if (over(rows[j])) { start = j; gap = 0; } else gap++;
  }
  return {since: rows[start].t, now: rows.at(-1).value, threshold: thresholdAt(rows.at(-1).t)};
}
const runoff = above("Great Falls", "Turbidity", topOfNormal("Great Falls", "Turbidity"));
const salts = above("Great Falls", "Specific conductance", (t) => SALT_MARGIN * topOfNormal("Great Falls", "Specific conductance")(t));
const nitrateHigh = above("Great Falls", "Nitrate", () => HALF_NITRATE_LIMIT, {inclusive: true});
const upstreamRunoff = ["Fox Lake", "South Fork"].filter((s) => above(s, "Turbidity", topOfNormal(s, "Turbidity")));
const silent = ["Turbidity", "Specific conductance", "Nitrate"].filter((name) => {
  const rows = rowsOf("Great Falls", name);
  return !rows.length || asOf - rows.at(-1).t > GAP_H * H;
});
const staleData = !replaying && ageHours > 36;

const sRunoff = summaryOf("Runoff");
const sSalts = summaryOf("Salts");
const sGaps = summaryOf("Sensor gap");
const runoffSoon = !runoff && (upstreamRunoff.length > 0 || (gfPeakExpected && gfPeakExpected > asOf));
const runoffExpectedAt = gfPeakExpected ? new Date(Math.max(+asOf, +gfPeakExpected - sRunoff.before_peak_h * H)) : null;
const lower = (name) => (name === "pH" ? name : name.toLowerCase());
const checks = [
  staleData && {
    kind: "data", title: "Rely on the intake’s own monitoring",
    detail: `The newest readings here are ${Math.round(ageHours / 24)} days old, so these checks cannot see current conditions.`,
    note: "The daily pipeline refreshes this page once a day."
  },
  runoff && {
    kind: "now", title: "Test for turbidity, bacteria and organic carbon",
    detail: `Turbidity at Great Falls has been above its normal range since ${timeOnly(runoff.since)}: ${withUnit("Turbidity", runoff.now)}, against a top of normal of ${fmt("Turbidity", runoff.threshold)} for ${partOfMonth(asOf)}.`,
    note: `Muddy runoff carries germs and shields them from disinfection, and washes in leaves and soil. Past episodes lasted about ${about(sRunoff.median_h)}; 9 in 10 were over within ${about(sRunoff.p90_h)}.`
  },
  salts && {
    kind: "now", title: "Test for chloride and sodium",
    detail: `Specific conductance at Great Falls has been more than 25% above its normal range since ${timeOnly(salts.since)}: ${withUnit("Specific conductance", salts.now)}.`,
    note: "Usually road salt washing in. Chloride makes water harder on pipes; sodium matters for people on low-salt diets."
  },
  nitrateHigh && {
    kind: "now", title: "Confirm nitrate with a lab test",
    detail: `Nitrate at Great Falls is ${withUnit("Nitrate", nitrateHigh.now)}, at or above half the 10 mg/L drinking-water limit.`,
    note: "At this level, federal rules move a surface-water utility to quarterly nitrate testing."
  },
  runoffSoon && {
    kind: "soon", title: "Get ready to test for turbidity, bacteria and organic carbon",
    detail: gfPeakExpected && gfPeakExpected > asOf
      ? `Great Falls is expected to peak around ${timeOnly(gfPeakExpected)}. Muddy water usually arrives about ${about(sRunoff.before_peak_h)} before the flow peak, so ${runoffExpectedAt - asOf < 0.5 * H ? "it could arrive any time now" : `around ${timeOnly(runoffExpectedAt)}`}.`
      : `Turbidity is above normal upstream at ${listText(upstreamRunoff)}. In past storms the intake followed within 12 hours ${pct(sRunoff.followed_share)} of the time, typically ${about(sRunoff.warned_lead_h)} later.`,
    note: "Upstream gauges give a heads-up, but at Great Falls muddy water can also wash in from land near the intake."
  },
  !staleData && silent.length && {
    kind: "data", title: `Rely on the intake’s own ${listText(silent.map(lower))} readings`,
    detail: `Great Falls has not reported ${listText(silent.map(lower))} in the last ${GAP_H} hours.`,
    note: `Gaps like this happened about ${Math.round(sGaps.per_year)} times a year, often during big storms.`
  }
].filter(Boolean);
const kindText = {now: "▲ Check now", soon: "◷ Possibly soon", data: "⚠ Data gap"};
display(html`<div class="checks">
  <div class="checks-head"><h2 class="now-h2">${checks.length ? `Suggested checks at the intake (${checks.length})` : "No extra checks suggested at the intake"}</h2><a href="./guide">How the checks work →</a></div>
  ${checks.length
    ? checks.slice(0, 3).map((c) => html`<div class="check check-${c.kind}"><span class="check-tag">${kindText[c.kind]}</span><div>
        <div class="check-title">${c.title}</div><div class="check-detail">${c.detail}</div><div class="check-note">${c.note}</div></div></div>`)
    : html`<div class="check check-none"><span class="check-tag">✓ None</span><div><div class="check-title">Routine monitoring</div><div class="check-detail">Nothing at the gauges calls for extra testing of the source water right now.</div></div></div>`}
  ${checks.length > 3 ? html`<p class="check-more">and ${checks.length - 3} more: ${checks.slice(3).map((c) => c.title.toLowerCase()).join("; ")}</p>` : ""}
  <p class="checks-foot">Illustrative: what a utility drawing water at Great Falls might test. Based on the gauges’ continuous readings and how often each check would have been needed in 2023–2026.</p>
</div>`);
```

```js
// ---- One card per gauge ----------------------------------------------------------------------
function sparkline(station) {
  const rows = (seriesOf.get(station)?.get("Streamflow") ?? []).filter((d) => d.t > asOf - 72 * H && d.value > 0);
  if (rows.length < 10) return html`<div class="muted">No recent flow data</div>`;
  return Plot.plot({
    width: 260, height: 64, margin: 2, marginBottom: 4,
    x: {type: "utc", axis: null, domain: [toET(new Date(+asOf - 72 * H)), toET(asOf)]},
    y: {type: "log", axis: null},
    marks: [
      Plot.areaY(rows, {x: (d) => toET(d.t), y1: d3.min(rows, (d) => d.value) * 0.9, y2: "value", fill: colorOf(station), fillOpacity: 0.15}),
      Plot.lineY(rows, {x: (d) => toET(d.t), y: "value", stroke: colorOf(station), strokeWidth: 1.8})
    ]
  });
}
const cardFor = (station) => {
  const r = rises.get(station);
  const level = levels.get(station);
  const flow = boardOf.get(`${station}|Streamflow`);
  const turb = boardOf.get(`${station}|Turbidity`);
  const flowVsNormal = flow?.last && flow.normal.median ? flow.last.value / flow.normal.median : NaN;
  const progress = level === "recovering" ? progressOf(r) : null;
  return html`<div class="card gauge-now">
    <div class="gauge-now-head"><span class="swatch" style="background:${colorOf(station)}"></span><b>${station}</b><span class="gauge-now-role">${roles[station]}</span><span class="level level-${level}">${levelText[level]}</span></div>
    <div class="gauge-now-figs">
      <div><div class="fig-label">Flow</div><div class="fig-value">${withUnit("Streamflow", flow?.last?.value)}</div><div class="fig-sub">${Number.isFinite(flowVsNormal) ? `${d3.format(".1f")(flowVsNormal)}× typical for the date` : ""}</div></div>
      <div><div class="fig-label">Turbidity</div><div class="fig-value">${withUnit("Turbidity", turb?.last?.value)}</div><div class="fig-sub">${turb?.normal?.median ? `typical ${fmt("Turbidity", turb.normal.median)}` : ""}</div></div>
    </div>
    ${sparkline(station)}
    <div class="fig-sub">Flow, last 3 days${r.found && r.hoursSincePeak <= 72 ? ` · last peak ${timeOnly(r.peakT)}, ${d3.format(".0f")(r.peakQ / r.pre)}× pre-storm` : ""}</div>
    ${progress !== null ? html`<div class="progress" title="Share of the way back to the pre-storm level"><div style="width:${Math.round(progress * 100)}%"></div><span>${pct(progress)} back to normal</span></div>` : ""}
  </div>`;
};
display(html`<div class="gauge-now-row">${stationOrder.map(cardFor)}</div>`);
display(html`<p class="chart-note">Storms usually reach Great Falls about ${d3.format(".1f")(travel)} hours after Fox Lake. Rain: ${d3.format(".2f")(rainSince(24))} in last 24 h · ${d3.format(".2f")(rainSince(72))} in last 3 days.</p>`);
```

```js
// ---- Status board ------------------------------------------------------------------------------
const cellText = {high: "▲ High", low: "▼ Low", normal: "Normal", unknown: "–"};
display(html`<h2 class="now-h2">${unusual.length ? `${unusual.length} reading${unusual.length === 1 ? " is" : "s are"} outside the normal range for ${partOfMonth(asOf)}` : `All readings are within the normal range for ${partOfMonth(asOf)}`}</h2>
<div class="table-scroll"><table class="board stack-mobile">
  <thead><tr><th></th>${stationOrder.map((s) => html`<th><span class="swatch" style="background:${colorOf(s)}"></span>${s}</th>`)}</tr></thead>
  <tbody>${indicators.map(({name}) => html`<tr><th scope="row"><a class="board-link" href="./guide#${name.toLowerCase().replace(/[^a-z]+/g, "-")}" title="What ${name === "pH" ? name : name.toLowerCase()} tells you">${name}</a></th>${stationOrder.map((s) => {
    const d = boardOf.get(`${s}|${name}`);
    if (d.missing) return html`<td class="board-none" data-label=${s}>no sensor</td>`;
    return html`<td class="board-${d.status}" data-label=${s} title="${d.basis} ${withUnit(name, d.judged)} · normal daily average for ${partOfMonth(d.last.t)}: ${fmt(name, d.normal.p10)}–${fmt(name, d.normal.p90)} · ${d.rank >= 0.5 ? `higher than ${pct(d.rank)}` : `lower than ${pct(1 - d.rank)}`} of days">
      <span class="board-status">${cellText[d.status]}</span><span class="board-value">${withUnit(name, d.last.value)}</span></td>`;
  })}</tr>`)}</tbody>
</table></div>
<p class="chart-note">Normal = the middle 80% of daily averages within 15 days of this date, 2023–2026. Flow, turbidity, salts and nitrate are judged on the latest reading; oxygen, temperature and pH, which swing between day and night, on the last 24 hours.<span class="desktop-only"> Hover a cell for the range.</span></p>`);
```

```js
// ---- Last 10 days ---------------------------------------------------------------------------------
const xDomain = [toET(windowStart), toET(dataEnd)];
const rainHourly = d3
  .rollups(rain, (v) => d3.sum(v, (d) => d.value), (d) => +d3.utcHour.floor(d.t))
  .map(([t, value]) => ({x1: toET(new Date(t)), x2: toET(new Date(t + H)), value}));
const panel = (name, height, last, width) => {
  const rows = stationOrder.flatMap((s) => {
    const v = (seriesOf.get(s)?.get(name) ?? []).filter((d) => d.value > 0);
    return v.flatMap((d, j) => (j > 0 && d.t - v[j - 1].t > 16 * 60e3 ? [{station: s, x: toET(d.t), value: NaN}, {...d, x: toET(d.t)}] : [{...d, x: toET(d.t)}]));
  });
  return Plot.plot({
    width, height, marginLeft: 52, marginTop: 8, marginBottom: last ? 28 : 4,
    x: {type: "utc", domain: xDomain, axis: last ? "bottom" : null, label: null},
    y: logScale(rows.map((d) => d.value).filter((v) => v > 0), {label: null}),
    color: {domain: stationOrder, range: stationOrder.map(colorOf)},
    marks: [
      Plot.ruleX([toET(asOf)], {stroke: "#6a4ce2", strokeDasharray: "4,3"}),
      Plot.lineY(rows, {x: "x", y: "value", z: "station", stroke: "station", strokeWidth: 1.6}),
      Plot.tip(rows.filter((d) => Number.isFinite(d.value)), Plot.pointerX({x: "x", y: "value", title: (d) => `${d.station} · ${fmtDateTime(d.t)}\n${withUnit(name, d.value)}`}))
    ]
  });
};
display(html`<h2 class="now-h2">The last 10 days</h2>`);
display(resize((width) => html`<div class="storm-timeline">
  <div class="timeline-label">Rain (inches per hour, watershed average)</div>
  ${Plot.plot({
    width, height: 70, marginLeft: 52, marginTop: 6, marginBottom: 4,
    x: {type: "utc", domain: xDomain, axis: null},
    y: {label: null, ticks: 2, nice: true, grid: true},
    marks: [Plot.ruleX([toET(asOf)], {stroke: "#6a4ce2", strokeDasharray: "4,3"}), Plot.rectY(rainHourly, {x1: "x1", x2: "x2", y: "value", fill: "#5b6f84"})]
  })}
  <div class="timeline-label">Streamflow (ft³/s, log scale)</div>
  ${panel("Streamflow", 150, false, width)}
  <div class="timeline-label">Turbidity (FNU, log scale)</div>
  ${panel("Turbidity", 170, true, width)}
</div>`));
```

```js
// ---- Screening criteria ---------------------------------------------------------------------------
const days = d3
  .flatRollup(obs.filter((d) => d.t > asOf - 10 * 24 * H), (v) => ({min: d3.min(v, (d) => d.value), max: d3.max(v, (d) => d.value), mean: d3.mean(v, (d) => d.value)}), (d) => d.station, (d) => d.indicator, (d) => +d3.utcDay.floor(toET(d.t)))
  .map(([station, indicator, day, s]) => ({station, indicator, ...s}));
const criteria = [
  {label: "Oxygen never below 4.0 mg/L", indicator: "Dissolved oxygen", test: (d) => d.min >= 4.0},
  {label: "Oxygen daily average ≥ 5.0 mg/L", indicator: "Dissolved oxygen", test: (d) => d.mean >= 5.0},
  {label: "pH between 6.0 and 9.0", indicator: "pH", test: (d) => d.min >= 6.0 && d.max <= 9.0},
  {label: "Temperature ≤ 32 °C", indicator: "Water temperature", test: (d) => d.max <= 32}
].map((c) => ({...c, misses: days.filter((d) => d.indicator === c.indicator && !c.test(d))}));
display(html`<div class="criteria-row"><span class="criteria-title">Virginia criteria, last 10 days</span>${criteria.map((c) =>
  c.misses.length
    ? html`<span class="chip chip-fail">✕ ${c.label}: missed on ${c.misses.length} gauge-day${c.misses.length === 1 ? "" : "s"}</span>`
    : html`<span class="chip chip-ok">✓ ${c.label}</span>`
)}</div>`);
```

<details class="chart-note now-details">
  <summary>How the levels work</summary>
  <ul>
    <li><b>Watch:</b> flow at a gauge has risen to 1.5 times its previous-day median, or a quarter inch of rain fell in 6 hours.</li>
    <li><b>Storm:</b> the rise has passed that gauge’s 90th-percentile flow for the month, and flow is still more than halfway up from its pre-storm level.</li>
    <li><b>Recovering:</b> flow has dropped more than halfway back, but flow or turbidity is not yet within 20% of its pre-storm level.</li>
    <li><b>Normal:</b> none of the above in the last 3 days.</li>
  </ul>
  <p>Levels are illustrative screening cues drawn from this project’s storm analysis, not regulatory thresholds or treatment procedures. Readings are provisional.</p>
</details>
