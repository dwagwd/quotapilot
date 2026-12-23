import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, mkdtempSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { datesFrom, priceDates, stampDates } from "../scripts/stamp-dates.mjs";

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
    models: [{ input: 1, priceSrc: "a" }, { input: 2, priceSrc: "b" }, { priceSrc: "unused" }] };
  assert.deepEqual(priceDates(models), { pricesChecked: "2026-12-18 – 2026-12-20", pricesChanged: "2026-12-01" });
  models.sources.a.checked = "2026-12-18";
  assert.equal(priceDates(models).pricesChecked, "2026-12-18");
});

test("stampDates is idempotent and escapes", () => {
  const src = readFileSync(join(root, "index.html"), "utf8");
  const once = stampDates(src, { reviewed: "2026-12-15", compiled: "2026-12-14 14:19 UTC" });
  assert.equal(stampDates(once, { reviewed: "2026-12-15", compiled: "2026-12-14 14:19 UTC" }), once);
  assert.equal(valueOf(stampDates(src, { reviewed: "<x>", compiled: "y" }), "strong", "reviewed"), "&lt;x&gt;");
});

test("built en and zh home pages carry real dates, no placeholder", () => {
  const out = mkdtempSync(join(tmpdir(), "aqw-build-"));
  execFileSync(process.execPath, [join(root, "scripts", "build-pages.mjs"), out, "--base", "https://example.test/"], { stdio: "pipe" });
  for (const page of ["index.html", join("zh", "index.html")]) {
    const html = readFileSync(join(out, page), "utf8");
    for (const [tag, id] of ids) {
      const v = valueOf(html, tag, id);
      assert.ok(v && v !== "—", `${page} #${id} = ${v}`);
    }
    assert.match(valueOf(html, "strong", "reviewed"), /^\d{4}-\d{2}-\d{2}$/);
    assert.match(valueOf(html, "strong", "comCompiled"), /^\d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC$/);
  }
});
