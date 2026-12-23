// Every language in I18N_LANGS gets its own home page and tools page with the right lang, canonical, hreflang set, translated text and dictionary.
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, existsSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const site = fileURLToPath(new URL("..", import.meta.url));
const window = {};
new Function("window", readFileSync(join(site, "assets/i18n.js"), "utf8"))(window);
const LANGS = window.I18N_LANGS;

test("eight languages are declared", () => {
  assert.deepEqual(LANGS.map((l) => l.code), ["en", "zh", "zh-Hans", "ja", "ko", "es", "fr", "de"]);
});

test("each locale home and tools page is built with its own lang, canonical, hreflang and dictionary", () => {
  const out = mkdtempSync(join(tmpdir(), "aqw-locales-"));
  const base = "https://example.test/";
  try {
    execFileSync(process.execPath, [join(site, "scripts/build-pages.mjs"), out, "--base", base], { stdio: "pipe" });
    const sitemap = readFileSync(join(out, "sitemap.xml"), "utf8");
    for (const [dir, up, pickers] of [["", "", 1], ["tools/", "../", 2]]) {
    const en = readFileSync(join(site, dir, "index.html"), "utf8");
    const enTitle = en.match(/<title>([^<]*)<\/title>/)[1];
    for (const L of LANGS.filter((l) => l.code !== "en")) {
      const file = join(out, L.path, dir, "index.html");
      assert.ok(existsSync(file), `${L.path}${dir}index.html exists`);
      const html = readFileSync(file, "utf8");
      assert.match(html, new RegExp(`<html lang="${L.html}"`), `${L.code} html lang`);
      assert.match(html, new RegExp(`<link rel="canonical" href="${base}${L.path}${dir}">`), `${L.code} canonical`);
      for (const other of LANGS) assert.match(html, new RegExp(`hreflang="${other.html}" href="${base}${other.path}${dir}"`), `${L.code} lists ${other.code}`);
      assert.match(html, /hreflang="x-default"/);
      assert.match(html, new RegExp(`<option value="${L.code}" lang="${L.html}" selected>`), `${L.code} option is selected`);
      assert.equal((html.match(/ selected>/g) || []).length, pickers, `${L.code}: only its own option is selected in every picker`);
      assert.notEqual(html.match(/<title>([^<]*)<\/title>/)[1], enTitle, `${L.code} title is translated`);
      assert.ok(html.includes(`src="../${up}assets/i18n.js"`), `${L.code} loads the shared dictionary`);
      if (L.code !== "zh") {
        assert.ok(html.includes(`src="../${up}assets/i18n-${L.code}.js"`), `${L.code} loads its dictionary`);
        assert.doesNotMatch(html, new RegExp(`href="${up}(plans|resets)/`), `${L.code} plan and reset links point at the English pages`);
      }
      if (L.code !== "en") {
        assert.ok(html.includes(`href="${up}models/`), `${L.code} links its own model pages`);
        assert.ok(!html.includes(`href="../${up}models/`), `${L.code} does not link the English model pages`);
      }
      assert.ok(sitemap.includes(`<loc>${base}${L.path}${dir}</loc>`), `sitemap lists ${L.path}${dir}`);
    }
    }
  } finally { rmSync(out, { recursive: true, force: true }); }
});
