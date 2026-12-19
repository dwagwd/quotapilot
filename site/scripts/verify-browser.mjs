// Repeatable browser check (Playwright): language switching under root and /quotapilot/ prefix, anchor offset, desktop nav fit.
// Usage: node scripts/verify-browser.mjs [shots-dir]   (needs playwright; skips with exit 0 if unavailable)
import { createRequire } from "node:module";
import { createServer } from "node:http";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, existsSync, statSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, extname } from "node:path";
import { fileURLToPath } from "node:url";

const require = createRequire(process.env.PW_FROM ? process.env.PW_FROM : import.meta.url);
let chromium;
try { ({ chromium } = require("playwright")); } catch { console.log("SKIP: playwright not available"); process.exit(0); }
const site = fileURLToPath(new URL("..", import.meta.url));
const shots = process.argv[2];
if (shots) mkdirSync(shots, { recursive: true });
const out = mkdtempSync(join(tmpdir(), "aqw-browser-"));
execFileSync(process.execPath, [join(site, "scripts/build-pages.mjs"), out, "--base", "http://127.0.0.1/"], { stdio: "pipe" });
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".xml": "application/xml" };
function serve(prefix) {
  return new Promise((res) => {
    const s = createServer((req, rsp) => {
      let p = decodeURIComponent(req.url.split("?")[0]);
      if (prefix) { if (!p.startsWith(prefix)) { rsp.writeHead(404).end(); return; } p = "/" + p.slice(prefix.length); }
      let f = join(out, p); // assets/data come from the source tree, pages from the build
      if (!existsSync(f) || (statSync(f).isDirectory() && !existsSync(join(f, "index.html")))) f = join(site, p);
      if (existsSync(f) && statSync(f).isDirectory()) f = join(f, "index.html");
      if (!existsSync(f)) { rsp.writeHead(404).end("nf"); return; }
      rsp.writeHead(200, { "content-type": types[extname(f)] || "application/octet-stream" }).end(readFileSync(f));
    }).listen(0, "127.0.0.1", () => res(s));
  });
}
let fail = 0;
const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fail++; };
const browser = await chromium.launch(process.env.PW_CHANNEL ? { channel: process.env.PW_CHANNEL } : {});
for (const prefix of ["", "/quotapilot"]) {
  const s = await serve(prefix); const origin = `http://127.0.0.1:${s.address().port}`;
  // The built pages use base http://127.0.0.1/ for canonicals only; runtime SITE_BASE comes from the script src.
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  await page.goto(`${origin}${prefix}/#plans`); await page.waitForSelector("[data-lang-select]");
  for (const code of ["ja", "de", "zh-Hans", "en"]) {
    const prev = page.url();
    await page.selectOption("[data-lang-select] >> nth=0", code);
    await page.waitForURL((u) => u.href !== prev, { timeout: 5000 }).catch(() => {});
    await page.waitForLoadState("load"); await page.waitForSelector("[data-lang-select]");
    const u = new URL(page.url());
    const want = code === "en" ? `${prefix}/` : `${prefix}/${code.toLowerCase()}/`;
    ok(u.pathname === want, `[${prefix || "root"}] ${code} -> ${u.pathname} (want ${want})`);
    ok(u.hash === "#plans", `[${prefix || "root"}] ${code} keeps hash`);
    ok(!u.search.includes("lang="), `[${prefix || "root"}] ${code} no ?lang=`);
    ok(await page.evaluate(() => document.documentElement.lang) !== "", `[${prefix || "root"}] ${code} html lang set`);
  }
  await page.close(); s.close();
}
{ // anchors on mobile + nav on desktop widths, root prefix
  const s = await serve(""); const origin = `http://127.0.0.1:${s.address().port}`;
  const m = await browser.newPage({ viewport: { width: 390, height: 844 } });
  for (const id of ["install", "plans", "community", "resets"]) {
    await m.goto(`${origin}/#${id}`); await m.waitForTimeout(600);
    const r = await m.evaluate((id) => { const e = document.getElementById(id); const h = document.querySelector(".topbar").getBoundingClientRect().bottom; return e ? { top: e.getBoundingClientRect().top, h } : null; }, id);
    ok(r && r.top >= r.h - 1, `mobile #${id} below header (top ${r && Math.round(r.top)} >= ${r && Math.round(r.h)})`);
    if (shots && id === "install") await m.screenshot({ path: join(shots, "mobile-install-anchor.png") });
  }
  await m.close();
  for (const lang of ["fr", "es", "de"]) for (const w of [861, 900, 1024]) {
    const d = await browser.newPage({ viewport: { width: w, height: 800 } });
    await d.goto(`${origin}/${lang}/`); await d.waitForTimeout(400);
    const r = await d.evaluate(() => {
      const bar = document.querySelector(".topbar"); const nav = document.querySelector(".nav"); const act = document.querySelector(".topbar-actions");
      const links = [...nav.querySelectorAll("a")].map((a) => a.getBoundingClientRect());
      const ar = act.getBoundingClientRect(); const nr = nav.getBoundingClientRect();
      return { overflow: document.documentElement.scrollWidth - innerWidth, overlap: nr.right > ar.left + 1 && nr.bottom > ar.top && nr.top < ar.bottom, outside: links.some((l) => l.right > innerWidth + 1 || l.left < -1), h: bar.getBoundingClientRect().height };
    });
    ok(r.overflow <= 0 && !r.overlap && !r.outside, `${lang}@${w}: no overflow/overlap (bar ${Math.round(r.h)}px)`);
    if (shots && w === 861) await d.screenshot({ path: join(shots, `nav-${lang}-861.png`), clip: { x: 0, y: 0, width: w, height: 160 } });
    await d.close();
  }
  s.close();
}
await browser.close();
console.log(fail ? `FAILED: ${fail}` : "ALL PASSED");
process.exit(fail ? 1 : 0);
