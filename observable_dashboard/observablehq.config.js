const pages = [
  {name: "Now", path: "/"},
  {name: "Storm outlook", path: "/storm-outlook"},
  {name: "Normal ranges", path: "/normal-ranges"},
  {name: "Gauges", path: "/gauges"},
  {name: "Data health", path: "/data-health"},
  {name: "Guide", path: "/guide"}
];

export default {
  title: "Difficult Run Watershed",
  root: "src",
  style: "styles.css",
  // Every page is one click away in the menu across the top, so the side menu is off.
  sidebar: false,
  pages,
  // Site name plus a menu of all pages; the current page is highlighted.
  header: ({path}) => {
    const here = path.replace(/\/index$/, "/");
    return `<a class="topnav-brand" href="/">Difficult Run Watershed</a>
<nav class="topnav" aria-label="Pages">${pages
      .map((p) => `<a href="${p.path}"${p.path === here ? ' aria-current="page"' : ""}>${p.name}</a>`)
      .join("")}</nav>`;
  }
};
