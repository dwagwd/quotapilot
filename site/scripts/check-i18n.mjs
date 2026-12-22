// Checks that every language dictionary has exactly the English keys and the same {placeholders}.
// en and zh live in assets/i18n.js; the other languages in assets/i18n-<code>.js. Run: node scripts/check-i18n.mjs
import { readFileSync, existsSync } from "node:fs";
const read = (f) => readFileSync(new URL(`../assets/${f}`, import.meta.url), "utf8");
const window = {};
new Function("window", read("i18n.js"))(window);
const langs = (window.I18N_LANGS || []).map((l) => l.code);
for (const code of langs) {
  if (code === "en" || code === "zh") continue;
  const file = `i18n-${code}.js`;
  if (!existsSync(new URL(`../assets/${file}`, import.meta.url))) { console.error(`missing assets/${file}`); process.exit(1); }
  new Function("window", read(file))(window);
}
const enDict = window.I18N.en, en = Object.keys(enDict);
const holes = (s) => [...String(s).matchAll(/\{[a-zA-Z0-9_]+\}/g)].map((m) => m[0]).sort().join(",");
const problems = {};
for (const code of langs.filter((c) => c !== "en")) {
  const d = window.I18N[code];
  if (!d) { problems[code] = "dictionary not registered"; continue; }
  const keys = new Set(Object.keys(d));
  const missing = en.filter((k) => !keys.has(k)), extra = [...keys].filter((k) => !(k in enDict));
  const placeholders = en.filter((k) => keys.has(k) && holes(d[k]) !== holes(enDict[k]));
  const empty = en.filter((k) => keys.has(k) && !String(d[k]).trim() && String(enDict[k]).trim());
  if (missing.length || extra.length || placeholders.length || empty.length) problems[code] = { missing, extra, placeholders, empty };
}
const html = ["index.html", "tools/index.html"].map((f) => readFileSync(new URL(`../${f}`, import.meta.url), "utf8")).join("\n");
const app = read("app.js");
// home.js adds the "home." prefix itself; some keys are picked by a condition inside t(…).
const home = [...read("home.js").matchAll(/\bt\(([^)]*)/g)].flatMap((m) => [...m[1].split(", {")[0].matchAll(/"([A-Za-z]+)"/g)].map((k) => k[1])).filter((k) => k !== "official").map((k) => "home." + k);
// data-i18n="key" sets text; data-i18n-title="key" etc. set attributes. t("key") is the runtime lookup in app.js.
const used = [...html.matchAll(/data-i18n(?:-[a-z-]+)?="([^"]+)"/g), ...app.matchAll(/\bt\("([^"]+)"\)/g)].map((m) => m[1]).concat(home).filter((k) => !(k in enDict));
if (used.length) problems.undefinedInHtml = used;
if (Object.keys(problems).length) { console.error(JSON.stringify(problems, null, 2)); process.exit(1); }
console.log(`OK: ${en.length} strings in ${langs.length} languages (${langs.join(", ")}).`);
