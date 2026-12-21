// Fills the home page's "Sources checked", "Community data compiled" and footer "Data as of" dates into the static HTML,
// so crawlers, link previews and readers without JavaScript see real dates instead of "—". app.js sets the same values at runtime.
// The values match app.js: the oldest lastReviewed among the datasets, and community.generated as "YYYY-MM-DD HH:MM UTC".
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

export function datesFrom({ plans, changes, resets, models, community }) {
  const reviewed = [plans, changes, resets, models].map((d) => d && d.lastReviewed).filter(Boolean).sort()[0] || "—";
  const t = community && community.generated ? new Date(community.generated) : null;
  const compiled = t && !isNaN(t) ? t.toISOString().slice(0, 16).replace("T", " ") + " UTC" : "—";
  return { reviewed, compiled };
}

export function stampDates(html, { reviewed, compiled }) {
  const set = (h, tag, id, value) => {
    const re = new RegExp(`(<${tag} id="${id}">)[^<]*(</${tag}>)`);
    if (!re.test(h)) throw new Error(`stampDates: #${id} not found`);
    return h.replace(re, `$1${esc(value)}$2`);
  };
  let h = set(html, "strong", "reviewed", reviewed);
  h = set(h, "span", "footReviewed", reviewed);
  return set(h, "strong", "comCompiled", compiled);
}
