// Checks that every number on the site carries a source and a date.
// Run: node scripts/validate-data.mjs [data directory]
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
const dir = process.argv[2] || fileURLToPath(new URL("../data", import.meta.url));
const load = (f) => JSON.parse(readFileSync(join(dir, f)));
const plans = load("plans.json"), models = load("models.json"), changes = load("changes.json"), resets = load("resets.json");
// Main may not have the announcements yet; everything else is required.
const notices = existsSync(join(dir, "notices.json")) ? load("notices.json") : { notices: [] };
const core = {};
new Function("window", readFileSync(fileURLToPath(new URL("../assets/home-core.js", import.meta.url)), "utf8"))(core);
const errors = [];
const isDate = (d) => /^\d{4}-\d{2}-\d{2}$/.test(d || "") && !isNaN(new Date(d)) && new Date(d).toISOString().slice(0, 10) === d;
const tomorrow = new Date(Date.now() + 86400000).toISOString().slice(0, 10); // the reviewer's day can be ahead of UTC
const isUrl = (u) => /^https:\/\//.test(u || "");
const providers = new Set(plans.providers.map((p) => p.id));

for (const p of plans.providers) for (const pl of [...p.plans, ...(p.subproducts || []).flatMap((s) => s.plans)]) {
  const id = `${p.id}/${pl.name}`;
  if (!isUrl(pl.source)) errors.push(`${id}: missing source URL`);
  if (!isDate(pl.checked)) errors.push(`${id}: missing checked date`);
  if (!["official", "reported"].includes(pl.confidence)) errors.push(`${id}: bad confidence`);
  for (const [k, v] of Object.entries(pl.fields || {})) {
    if (!["price", "multiple"].includes(k) || !["official", "reported"].includes(v)) errors.push(`${id}: bad field confidence ${k}=${v}`);
  }
  if (!pl.summary?.en || !pl.summary?.zh) errors.push(`${id}: summary needs en + zh`);
}
for (const [k, s] of Object.entries(models.sources)) {
  if (!isUrl(s.url) || !isDate(s.checked)) errors.push(`source ${k}: needs url + checked date`);
}
if (!isDate(models.lastReviewed) || models.lastReviewed > tomorrow) errors.push("models.json: lastReviewed must be a date that is not in the future");
// Written by scripts/gen-prices.py; the site shows it as the day a price last changed.
if (!isDate(models.pricesChanged) || models.pricesChanged > models.lastReviewed) errors.push("models.json: pricesChanged must be a date no later than lastReviewed (run python3 scripts/gen-prices.py)");
for (const m of models.models) {
  if (!providers.has(m.provider)) errors.push(`${m.id}: unknown provider`);
  // Benchmark scores are not republished here (third-party terms); only vendor list prices and context sizes.
  for (const k of ["intelligence", "speed", "costPerTask", "metricSrc"]) if (k in m) errors.push(`${m.id}: ${k} must not be stored`);
  if ((m.input != null || m.output != null) && !models.sources[m.priceSrc]) errors.push(`${m.id}: price without priceSrc`);
  // Cache prices (USD per million tokens) are optional; Anthropic's cacheWrite is the 5-minute write price.
  for (const k of ["cacheRead", "cacheWrite"]) {
    if (!(k in m)) continue;
    if (typeof m[k] !== "number" || !(m[k] >= 0)) errors.push(`${m.id}: ${k} must be a non-negative number`);
    if (m.input == null || !models.sources[m.priceSrc]) errors.push(`${m.id}: ${k} needs input and a priceSrc`);
    else if (m[k] > m.input * 2) errors.push(`${m.id}: ${k} is implausibly high versus input`);
  }
  if (m.priceNote && (!m.priceNote.en || !m.priceNote.zh)) errors.push(`${m.id}: priceNote needs en + zh`);
}
for (const c of changes.changes) {
  const id = `change ${c.date} ${c.provider}`;
  if (!isDate(c.date) || !isUrl(c.source)) errors.push(`${id}: needs date + source`);
  if (!providers.has(c.provider)) errors.push(`${id}: unknown provider`);
  if (!c.text?.en || !c.text?.zh) errors.push(`${id}: text needs en + zh`);
}
for (const r of resets.resets) {
  const id = `reset ${r.at}`;
  if (!providers.has(r.provider)) errors.push(`${id}: unknown provider`);
  if (isNaN(new Date(r.at)) || !isUrl(r.source)) errors.push(`${id}: needs time + source`);
  if (!["full", "banked"].includes(r.kind)) errors.push(`${id}: bad kind`);
  if (!["official", "tracker"].includes(r.confidence)) errors.push(`${id}: bad confidence`);
  if (!r.text?.en || !r.text?.zh) errors.push(`${id}: text needs en + zh`);
}
for (const n of notices.notices) {
  // The page skips what announced() refuses, so nothing unusable may go live unnoticed.
  if (!core.AQW_HOME.announced(n) || n.sourceHandle?.toLowerCase() !== "@" + n.source.split("/")[3].toLowerCase()) errors.push(`notice ${n?.source}: needs the vendor account's post, its provider and a deadline within 8 days after it`);
}
if (errors.length) { console.error(errors.join("\n")); process.exit(1); }
console.log(`OK: ${plans.providers.reduce((n, p) => n + p.plans.length, 0)} plans, ${models.models.length} models, ${changes.changes.length} changes, ${resets.resets.length} resets, all sourced and dated.`);
