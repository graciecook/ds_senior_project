// Shared helpers for the storm pages: gauge colors, storm labels, the storm
// timeline chart, and a Kaplan–Meier recovery curve.
import * as Plot from "npm:@observablehq/plot";
import * as d3 from "npm:d3";
import {html} from "npm:htl";

export const stationOrder = ["Fox Lake", "South Fork", "Great Falls"];
export const stationColors = ["#257de0", "#f47230", "#00b894"]; // validated for color-vision deficiency
export const stationColor = {domain: stationOrder, range: stationColors};
export const colorOf = (station) => stationColors[stationOrder.indexOf(station)];
export const stationOfCode = {FL: "Fox Lake", SF: "South Fork", GF: "Great Falls"};
export const accent = "#6a4ce2";
export const seasonOrder = ["Winter", "Spring", "Summer", "Fall"];
export const seasonMonths = {Winter: "Dec–Feb", Spring: "Mar–May", Summer: "Jun–Aug", Fall: "Sep–Nov"};

// The gauges are in Virginia, so times are shown in Eastern time whatever the
// viewer's time zone. toET returns a Date whose UTC fields read as Eastern
// wall-clock time; charts plot these on "utc" scales and format with utcFormat.
const easternParts = new Intl.DateTimeFormat("en-US", {
  timeZone: "America/New_York",
  year: "numeric",
  month: "numeric",
  day: "numeric",
  hour: "numeric",
  minute: "numeric",
  hourCycle: "h23"
});
const offsetByHour = new Map();
export function toET(date) {
  const ms = +date;
  const hour = Math.floor(ms / 3600e3);
  if (!offsetByHour.has(hour)) {
    const p = Object.fromEntries(easternParts.formatToParts(new Date(hour * 3600e3)).map((x) => [x.type, x.value]));
    offsetByHour.set(hour, Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute) - hour * 3600e3);
  }
  return new Date(ms + offsetByHour.get(hour));
}
export const fmtDate = (d) => d3.utcFormat("%b %-d, %Y")(toET(d));
export const fmtDateTime = (d) => d3.utcFormat("%b %-d, %Y %-I:%M %p")(toET(d));
export const fmtHours = (h) => (h == null || !Number.isFinite(h) ? "–" : h < 48 ? `${d3.format(".1~f")(h)} h` : `${d3.format(".1~f")(h / 24)} days`);
export const pct = d3.format(".0%");
export const signedPct = d3.format("+.0%");

export function stormLabel(storm) {
  return `${fmtDate(storm.first_peak)} · ${d3.format(".2f")(storm.rain_total)} in rain · ${storm.gauges_p90} gauge${storm.gauges_p90 === 1 ? "" : "s"}`;
}

export function keyHtml(items) {
  return html`<div class="key">${items.map(
    ([label, color, kind = "swatch"]) =>
      html`<span><span class="${kind}" style="background:${color}"></span>${label}</span>`
  )}</div>`;
}

// Sparse log-axis ticks (1–2–5, then 1–3, then powers of ten).
function logTicks(values) {
  const [lo, hi] = d3.extent(values.filter((x) => x > 0));
  if (lo === undefined) return [];
  for (const steps of [[1, 2, 5], [1, 3], [1]]) {
    const ticks = [];
    for (let k = Math.floor(Math.log10(lo)); k <= Math.ceil(Math.log10(hi)); k++) {
      for (const s of steps) {
        const t = +(s * 10 ** k).toPrecision(3);
        if (t >= lo && t <= hi) ticks.push(t);
      }
    }
    if (ticks.length >= 2 && ticks.length <= 6) return ticks;
  }
  return d3.ticks(lo, hi, 3);
}

// Log scale built on a linear scale, so tick labels read as plain numbers.
export function logScale(values, extra = {}) {
  return {
    type: "linear",
    transform: Math.log10,
    ticks: logTicks(values).map(Math.log10),
    tickFormat: (t) => d3.format(",~g")(+(10 ** t).toPrecision(3)),
    grid: true,
    ...extra
  };
}

const panelSpecs = [
  {key: "flow", title: "Streamflow", unit: "ft³/s", log: true},
  {key: "turbidity", title: "Turbidity", unit: "FNU", log: true},
  {key: "conductance", title: "Specific conductance", unit: "µS/cm", log: false},
  {key: "nitrate", title: "Nitrate", unit: "mg/L as N", log: false}
];

// Stacked panels sharing one time axis: watershed rain, an event-window strip,
// and one panel per measured series, colored by gauge. Dashed rules mark each
// gauge's flow peak.
export function stormTimeline({storm, series, rain, events, width, panels = ["flow"]}) {
  const t0 = +storm.window_start;
  const toTime = (h) => new Date(t0 + h * 3600e3);
  // `t` is the real time (for labels); `x` is the Eastern wall-clock time that is plotted.
  const rows = series.map((d) => {
    const t = toTime(d.h);
    return {...d, station: stationOfCode[d.station], t, x: toET(t)};
  });
  const xDomain = d3.extent(rows, (d) => d.x);
  const rainRows = rain.map((d) => ({...d, t: toTime(d.h), x: toET(toTime(d.h)), x2: toET(toTime(d.h + 0.25))}));
  const peaks = events.map((e) => ({station: e.station, x: toET(e.peak_time)}));
  const windows = events.map((e) => ({...e, xStart: toET(e.start), xPeak: toET(e.peak_time), xEnd: toET(e.end)}));
  const x = {type: "utc", domain: xDomain, label: null};
  const common = {width, marginLeft: 64, marginRight: 16};
  const peakRules = Plot.ruleX(peaks, {x: "x", stroke: "station", strokeDasharray: "4,3", strokeOpacity: 0.8});

  const charts = [];
  charts.push(html`<div class="timeline-label">Rain (watershed average, inches per 15 minutes)</div>`);
  charts.push(
    Plot.plot({
      ...common,
      height: 80,
      marginTop: 6,
      marginBottom: 6,
      x: {...x, axis: null},
      y: {label: null, grid: true, ticks: 2, nice: true},
      marks: [
        Plot.rectY(rainRows, {x1: "x", x2: "x2", y: "rain", fill: "#5b6f84"}),
        Plot.ruleY([0], {stroke: "#c2c2c2"}),
        Plot.tip(rainRows, Plot.pointerX({x: "x", y: "rain", title: (d) => `${fmtDateTime(d.t)}\n${d.rain} in`}))
      ]
    })
  );
  charts.push(html`<div class="timeline-label">Event window at each gauge (start → end, dot = flow peak)</div>`);
  charts.push(
    Plot.plot({
      ...common,
      height: 24 + 18 * events.length,
      marginTop: 4,
      marginBottom: 6,
      x: {...x, axis: null},
      y: {domain: stationOrder.filter((s) => events.some((e) => e.station === s)), label: null, tickSize: 0},
      color: stationColor,
      marks: [
        Plot.ruleY(windows, {y: "station", x1: "xStart", x2: "xEnd", stroke: "station", strokeWidth: 6, strokeOpacity: 0.35}),
        Plot.dot(windows, {y: "station", x: "xPeak", fill: "station", stroke: "white", r: 4.5}),
        Plot.tip(windows, Plot.pointer({
          y: "station",
          x: "xPeak",
          title: (e) => [
            `${e.station}${e.qualifies_p90 ? "" : " (below the monthly 90th percentile)"}`,
            `Start ${fmtDateTime(e.start)}`,
            `Peak ${fmtDateTime(e.peak_time)}: ${d3.format(",.3~r")(e.q_peak)} ft³/s (${d3.format(".1f")(e.peak_ratio)}× pre-event)`,
            `End ${fmtDateTime(e.end)} · ${e.end_reason.toLowerCase()}`
          ].join("\n")
        }))
      ]
    })
  );

  panels.forEach((key, i) => {
    const spec = panelSpecs.find((p) => p.key === key);
    const ok = (v) => Number.isFinite(v) && (!spec.log || v > 0);
    const data = rows.filter((d) => ok(d[key]));
    // Break each gauge's line wherever readings are missing, so gaps are not drawn across.
    const lineData = d3.groups(data, (d) => d.station).flatMap(([, v]) =>
      v.flatMap((d, j) => (j > 0 && d.h - v[j - 1].h > 0.25 ? [{...d, [key]: NaN}, d] : [d]))
    );
    const last = i === panels.length - 1;
    charts.push(html`<div class="timeline-label">${spec.title} (${spec.unit}${spec.log ? ", log scale" : ""})</div>`);
    if (!data.length) {
      charts.push(html`<div class="note-empty">No ${spec.title.toLowerCase()} data during this storm.</div>`);
      return;
    }
    const values = data.map((d) => d[key]);
    charts.push(
      Plot.plot({
        ...common,
        height: last ? 150 : 128,
        marginTop: 8,
        marginBottom: last ? 30 : 6,
        x: last ? x : {...x, axis: null},
        y: spec.log ? logScale(values, {label: null}) : {label: null, grid: true, nice: true, ticks: 4},
        color: stationColor,
        marks: [
          peakRules,
          Plot.lineY(lineData, {x: "x", y: key, z: "station", stroke: "station", strokeWidth: 1.8}),
          Plot.tip(data, Plot.pointerX({
            x: "x",
            y: key,
            title: (d) => `${d.station} · ${fmtDateTime(d.t)}\n${spec.title}: ${d3.format(",.3~r")(d[key])} ${spec.unit}`
          }))
        ]
      })
    );
  });
  return html`<div class="storm-timeline">${charts}</div>`;
}

// Kaplan–Meier estimate of the share of events not yet recovered.
// rows: [{time, recovered}] where recovered = false means followed for `time` hours
// without recovering (censored).
export function kaplanMeier(rows) {
  const sorted = d3.sort(rows.filter((d) => Number.isFinite(d.time)), (d) => d.time);
  let atRisk = sorted.length;
  let survival = 1;
  const curve = [{time: 0, survival, atRisk}];
  for (const [time, group] of d3.groups(sorted, (d) => d.time)) {
    const recovered = group.filter((d) => d.recovered).length;
    if (recovered > 0 && atRisk > 0) {
      survival *= 1 - recovered / atRisk;
      curve.push({time, survival, atRisk});
    }
    atRisk -= group.length;
  }
  const lastTime = d3.max(sorted, (d) => d.time) ?? 0;
  if (curve.at(-1).time < lastTime) curve.push({time: lastTime, survival, atRisk: 0});
  const median = curve.find((d) => d.survival <= 0.5)?.time ?? null;
  return {curve, median, n: sorted.length, censored: sorted.filter((d) => !d.recovered).length};
}

// Spearman rank correlation (average ranks for ties).
export function rankCorrelation(xs, ys) {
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
