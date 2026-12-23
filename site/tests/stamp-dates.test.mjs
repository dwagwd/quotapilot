import test from "node:test";
import assert from "node:assert/strict";
import { cpSync, readFileSync, mkdtempSync, writeFileSync } from "node:fs";
import { execFileSync, spawnSync } from "node:child_process";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { datesFrom, priceDates, stampDates } from "../scripts/stamp-dates.mjs";
import { languages, loadCore } from "../scripts/site-text.mjs";

const root = fileURLToPath(new URL("..", import.meta.url));
const ids = [["strong", "reviewed"], ["span", "footReviewed"], ["strong", "comCompiled"], ["strong", "pricesChecked"], ["strong", "pricesChanged"]];
const valueOf = (html, tag, id) => (html.match(new RegExp(`<${tag} id="${id}">([^<]*)</${tag}>`)) || [])[1];

test("datesFrom uses the oldest lastReviewed and formats community.generated", () => {
  const d = datesFrom({ plans: { lastReviewed: "2026-12-15" }, changes: { lastReviewed: "2026-12-14" }, resets: { lastReviewed: "2026-12-15" }, models: {}, community: { generated: "2026-12-14T14:19:59.000Z" } });
  assert.deepEqual(d, { reviewed: "2026-12-14", compiled: "2026-12-14 14:19 UTC", pricesChecked: "—", pricesChanged: "—" });
  assert.deepEqual(datesFrom({}), { reviewed: "—", compiled: "—", pricesChecked: "—", pricesChanged: "—" });
});

test("priceDates gives the range of checks among pages that carry a listed price", () => {
  const models = { pricesChanged: "2026-12-01", sources: { a: { checked: "2026-12-20" }, b: { checked: "2026-12-18" }, unused: { checked: "2026-01-01" } },
    models: [{ input: 1, output: 1, priceSrc: "a" }, { input: 2, output: 2, priceSrc: "b" }, { priceSrc: "unused" }] };
  assert.deepEqual(priceDates(models), { pricesChecked: "2026-12-18 – 2026-12-20", pricesChanged: "2026-12-01" });
  models.sources.a.checked = "2026-12-18";
  assert.equal(priceDates(models).pricesChecked, "2026-12-18");
});

test("stampDates is idempotent and escapes", () => {
  const src = readFileSync(join(root, "tools", "index.html"), "utf8");
  const once = stampDates(src, { reviewed: "2026-12-15", compiled: "2026-12-14 14:19 UTC" });
  assert.equal(stampDates(once, { reviewed: "2026-12-15", compiled: "2026-12-14 14:19 UTC" }), once);
  assert.equal(valueOf(stampDates(src, { reviewed: "<x>", compiled: "y" }), "strong", "reviewed"), "&lt;x&gt;");
});

test("built en and zh tools pages carry real dates, no placeholder", () => {
  const out = mkdtempSync(join(tmpdir(), "aqw-build-"));
  execFileSync(process.execPath, [join(root, "scripts", "build-pages.mjs"), out, "--base", "https://example.test/"], { stdio: "pipe" });
  for (const page of [join("tools", "index.html"), join("zh", "tools", "index.html")]) {
    const html = readFileSync(join(out, page), "utf8");
    for (const [tag, id] of ids) {
      const v = valueOf(html, tag, id);
      assert.ok(v && v !== "—", `${page} #${id} = ${v}`);
    }
    assert.match(valueOf(html, "strong", "reviewed"), /^\d{4}-\d{2}-\d{2}$/);
    assert.match(valueOf(html, "strong", "comCompiled"), /^\d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC$/);
  }
});

test("every page with prices shows both price dates, in every language it exists in", () => {
  const out = mkdtempSync(join(tmpdir(), "aqw-build-"));
  execFileSync(process.execPath, [join(root, "scripts", "build-pages.mjs"), out, "--base", "https://example.test/"], { stdio: "pipe" });
  const dates = priceDates(JSON.parse(readFileSync(join(root, "data", "models.json"), "utf8")));
  for (const lang of ["", "zh", "zh-hans", "ja", "ko", "es", "fr", "de"]) {
    const html = readFileSync(join(out, lang, "tools", "index.html"), "utf8");
    assert.equal(valueOf(html, "strong", "pricesChecked"), dates.pricesChecked, `tools ${lang}`);
    assert.equal(valueOf(html, "strong", "pricesChanged"), dates.pricesChanged, `tools ${lang}`);
  }
  const core = loadCore(root), LABELS = { en: ["Prices last checked", "Prices last changed"], zh: ["價格最後查證", "價格最後變動"] };
  for (const { code, path: lang } of languages(root)) {
    const [checked, changed] = LABELS[code] || [core.T(code).lastChecked, core.T(code).lastChanged];
    if (!LABELS[code]) assert.notEqual(checked, LABELS.en[0], `${code}: label is translated`);
    for (const page of ["index.html", "llm-api-price-comparison.html"]) {
      const html = readFileSync(join(out, lang, "models", page), "utf8");
      assert.ok(html.includes(`${checked} <strong>${dates.pricesChecked}</strong> · ${changed} <strong>${dates.pricesChanged}</strong>`), `${lang} ${page}`);
    }
  }
});

test("app.js uses the same price date rule as the static build", () => {
  const app = readFileSync(join(root, "assets", "app.js"), "utf8");
  const inApp = (app.match(/ {2}function priceDates[\s\S]*?\n {2}\}/) || [""])[0].replace(/^ {2}/gm, "");
  assert.equal(inApp, priceDates.toString());
  for (const id of ["pricesChecked", "pricesChanged"]) assert.ok(app.includes(`$("#${id}").textContent = dates.${id};`), id);
});

test("validate-data rejects missing, malformed, impossible and future price dates", () => {
  const dir = join(mkdtempSync(join(tmpdir(), "aqw-data-")), "data");
  cpSync(join(root, "data"), dir, { recursive: true });
  const file = join(dir, "models.json"), good = JSON.parse(readFileSync(file, "utf8"));
  const run = (change) => {
    writeFileSync(file, JSON.stringify({ ...good, ...change }));
    return spawnSync(process.execPath, [join(root, "scripts", "validate-data.mjs"), dir], { encoding: "utf8" });
  };
  assert.equal(run({}).status, 0);
  for (const bad of [undefined, "x", "2026-13-45", "2026-02-30", "2099-01-01"]) {
    for (const key of ["pricesChanged", "lastReviewed"]) {
      const r = run({ [key]: bad });
      assert.equal(r.status, 1, `${key} ${bad}`);
      assert.match(r.stderr, new RegExp(`${key} must be a date`));
    }
  }
  assert.equal(run({ lastReviewed: "2099-01-01", pricesChanged: "2099-01-01" }).status, 1);
});

test("the home page carries the footer date only, and a tools page without its dates is an error", () => {
  const home = readFileSync(join(root, "index.html"), "utf8");
  const dates = { reviewed: "2026-12-15", compiled: "2026-12-14 14:19 UTC" };
  assert.equal(valueOf(stampDates(home, dates, { footerOnly: true }), "span", "footReviewed"), "2026-12-15");
  assert.throws(() => stampDates(home, dates), /#reviewed not found/);
});
