// The senior project ended in December 2026 and the daily refresh was switched off.
// While `archived` is true, every page reads as it did on its last refresh: freshness and
// "today" are judged against `archivedAt` instead of the visitor's clock, so the pages do not
// warn that the data is days (or years) old, and each page says it is an archive.
// To make the dashboard live again, set `archived` to false and turn the Airflow Dag back on.
import {html} from "npm:htl";

export const archived = true;

// Just after the last daily export the pipeline published (latest_meta.json and
// pipeline_health.json, both exported 2026-12-11 13:27 UTC).
export const archivedAt = new Date("2026-12-11T13:28:00Z");

// The moment pages treat as "now".
export const now = () => (archived ? archivedAt : new Date());

export const blogUrl = "https://graciecook.github.io/aboutme/posts/";

export function archiveBanner() {
  if (!archived) return "";
  return html`<div class="archive-banner" role="note">
    <b>Archived project.</b> This was the live dashboard for my senior data science project at BYU–Idaho.
    Its daily updates have ended, so every page shows the data as of the last refresh on December 11, 2026.
    <a href=${blogUrl}>Read about the project →</a>
  </div>`;
}
