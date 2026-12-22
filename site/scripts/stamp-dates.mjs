// Fills the home page's "Sources checked", "Community data compiled" and footer "Data as of" dates into the static HTML,
// so crawlers, link previews and readers without JavaScript see real dates instead of "—". app.js sets the same values at runtime.
// The values match app.js: the oldest lastReviewed among the datasets, and community.generated as "YYYY-MM-DD HH:MM UTC".
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

export function datesFrom({ plans, changes, resets, models, community }) {
  const reviewed = [plans, changes, resets, models].map((d) => d && d.lastReviewed).filter(Boolean).sort()[0] || "—";
  const t = community && community.generated ? new Date(community.generated) : null;
  const compiled = t && !isNaN(t) ? t.toISOString().slice(0, 16).replace("T", " ") + " UTC" : "—";
  return { reviewed, compiled, ...priceDates(models) };
}

// Price dates: when the vendor pages behind the listed prices were checked (oldest – newest when they differ, so one
// fresh page never hides an old one), and the day a price last changed
// (pricesChanged, kept by scripts/gen-prices.py). app.js carries the same function; a test compares them.
export function priceDates(models) {
  const used = ((models && models.models) || []).filter((m) => m.input != null && m.output != null).map((m) => (models.sources[m.priceSrc] || {}).checked).filter(Boolean).sort();
  const [first, last] = [used[0], used[used.length - 1]];
  return { pricesChecked: !first ? "—" : first === last ? first : `${first} – ${last}`, pricesChanged: (models && models.pricesChanged) || "—" };
}

// The home page shows only the footer date; the tools page shows all of them (a missing one is an error).
export function stampDates(html, { reviewed, compiled, pricesChecked, pricesChanged }, { footerOnly = false } = {}) {
  const set = (h, tag, id, value) => {
    const re = new RegExp(`(<${tag} id="${id}">)[^<]*(</${tag}>)`);
    if (!re.test(h)) throw new Error(`stampDates: #${id} not found`);
    return h.replace(re, `$1${esc(value)}$2`);
  };
  let h = set(html, "span", "footReviewed", reviewed);
  if (footerOnly) return h;
  h = set(h, "strong", "reviewed", reviewed);
  h = set(h, "strong", "pricesChecked", pricesChecked);
  h = set(h, "strong", "pricesChanged", pricesChanged);
  return set(h, "strong", "comCompiled", compiled);
}
