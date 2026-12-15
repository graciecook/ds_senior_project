// One line at the top of each page showing where its numbers come from:
// USGS sensors → daily Airflow pipeline → BigQuery warehouse (→ R analysis) → this page.
import * as d3 from "npm:d3";
import {html} from "npm:htl";
import {archiveBanner} from "./archive.js";

const steps = {
  sensors: {label: "USGS sensors", title: "3 stream gauges and 2 rain gauges in the watershed, reporting every 5 to 15 minutes"},
  airflow: {label: "Daily Airflow pipeline", title: "Each morning: loads the last few days, checks that every feed reported, logs the run", href: "./data-health"},
  warehouse: {label: "BigQuery warehouse", title: "Every reading since February 2023, with each USGS revision kept", href: "./data-health"},
  analysis: {label: "R analysis", title: "Storm events, normal ranges and the check replay, computed from the warehouse record"},
  page: {label: "This page"}
};

// `path`: step keys in order. `note`: when the data was refreshed or which record it covers.
export function lineage(path, note, {links = true} = {}) {
  const pill = (key) => {
    const s = steps[key];
    const cls = `lineage-step${key === "page" ? " lineage-here" : ""}`;
    return links && s.href
      ? html`<a class=${cls} href=${s.href} title=${s.title}>${s.label}</a>`
      : html`<span class=${cls} title=${s.title ?? ""}>${s.label}</span>`;
  };
  // Every page starts with this line, so the archive note goes here too.
  return html`${archiveBanner()}<div class="lineage" role="note" aria-label="Where this page’s data comes from">${path.flatMap((key, i) =>
    i ? [html`<span class="lineage-arrow" aria-hidden="true">→</span>`, pill(key)] : [pill(key)]
  )}${note ? html`<span class="lineage-note">${note}</span>` : ""}</div>`;
}

export const recordText = (from, to) => `${d3.utcFormat("%b %Y")(from)} – ${d3.utcFormat("%b %Y")(to)}`;
