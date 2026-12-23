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
      if (!extname(p) && existsSync(join(out, p + ".html"))) p += ".html"; // pretty links, as on the live host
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
  // The tools page keeps the old home's sections (and their anchors); the home and model pages are cards.
  for (const [dir, hash] of [["", ""], ["tools/", "#plans"], ["models/", ""], ["models/llm-api-price-comparison.html", ""]]) {
  await page.goto(`${origin}${prefix}/${dir}${hash}`); await page.waitForSelector("[data-lang-select]");
  for (const code of ["ja", "de", "zh-Hans", "en"]) {
    const prev = page.url();
    await page.selectOption("[data-lang-select] >> nth=0", code);
    await page.waitForURL((u) => u.href !== prev, { timeout: 5000 }).catch(() => {});
    await page.waitForLoadState("load"); await page.waitForSelector("[data-lang-select]");
    const u = new URL(page.url());
    const want = code === "en" ? `${prefix}/${dir}` : `${prefix}/${code.toLowerCase()}/${dir}`;
    ok(u.pathname.replace(/\.html$/, "") === want.replace(/\.html$/, ""), `[${prefix || "root"}] ${code} -> ${u.pathname} (want ${want})`);
    ok(u.hash === hash, `[${prefix || "root"}] ${dir} ${code} keeps hash`);
    ok(!u.search.includes("lang="), `[${prefix || "root"}] ${code} no ?lang=`);
    ok(await page.evaluate(() => document.documentElement.lang) !== "", `[${prefix || "root"}] ${code} html lang set`);
  }
  }
  await page.close(); s.close();
}
{ // anchors on mobile + nav on desktop widths, root prefix
  const s = await serve(""); const origin = `http://127.0.0.1:${s.address().port}`;
  const m = await browser.newPage({ viewport: { width: 390, height: 844 } });
  for (const id of ["install", "plans", "community", "resets"]) {
    await m.goto(`${origin}/tools/#${id}`); await m.waitForTimeout(600);
    const r = await m.evaluate((id) => { const e = document.getElementById(id); const h = document.querySelector(".topbar").getBoundingClientRect().bottom; return e ? { top: e.getBoundingClientRect().top, h } : null; }, id);
    ok(r && r.top >= r.h - 1, `mobile tools/#${id} below header (top ${r && Math.round(r.top)} >= ${r && Math.round(r.h)})`);
    if (shots && id === "install") await m.screenshot({ path: join(shots, "mobile-install-anchor.png") });
  }
  await m.close();
  for (const lang of ["fr", "es", "de"]) for (const w of [861, 900, 1024]) {
    const d = await browser.newPage({ viewport: { width: w, height: 800 } });
    await d.goto(`${origin}/${lang}/tools/`); await d.waitForTimeout(400);
    const r = await d.evaluate(() => {
      const bar = document.querySelector(".topbar"); const nav = document.querySelector(".nav"); const act = document.querySelector(".topbar-actions");
      const links = [...nav.querySelectorAll("a")].map((a) => a.getBoundingClientRect());
      const ar = act.getBoundingClientRect(); const nr = nav.getBoundingClientRect();
      return { overflow: document.documentElement.scrollWidth - innerWidth, overlap: nr.right > ar.left + 1 && nr.bottom > ar.top && nr.top < ar.bottom, outside: links.some((l) => l.right > innerWidth + 1 || l.left < -1), h: bar.getBoundingClientRect().height };
    });
    ok(r.overflow <= 0 && !r.overlap && !r.outside, `${lang}/tools@${w}: no overflow/overlap (bar ${Math.round(r.h)}px)`);
    if (shots && w === 861) await d.screenshot({ path: join(shots, `nav-${lang}-861.png`), clip: { x: 0, y: 0, width: w, height: 160 } });
    await d.close();
  }
  s.close();
}
{ // Card pages: every language and width, light and dark
  const s = await serve(""); const origin = `http://127.0.0.1:${s.address().port}`;
  const paths = ["", "models/", "models/llm-api-price-comparison.html", "models/local-llm-speed-by-mac-chip.html"], langs = ["", "zh/", "zh-hans/", "ja/", "ko/", "es/", "fr/", "de/"];
  // Runs in the page: sideways scroll, small text, small targets, low contrast.
  const inspect = () => {
    const seen = (e) => e.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true }) && e.getClientRects().length && !e.closest(".vh,.skip");
    const cv = document.createElement("canvas").getContext("2d", { willReadFrequently: true });
    const rgba = (c) => { cv.clearRect(0, 0, 1, 1); cv.fillStyle = c; cv.fillRect(0, 0, 1, 1); const d = cv.getImageData(0, 0, 1, 1).data; return [d[0], d[1], d[2], d[3] / 255]; };
    const over = (f, b) => [0, 1, 2].map((i) => f[i] * f[3] + b[i] * (1 - f[3])).concat(1);
    const lum = (c) => [0, 1, 2].map((i) => { const v = c[i] / 255; return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }).reduce((a, v, i) => a + v * [0.2126, 0.7152, 0.0722][i], 0);
    const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
    // Backgrounds behind an element: a gradient counts with each of its colours, the worst one decides.
    const backs = (e) => { let stack = []; for (let n = e; n; n = n.parentElement) { const st = getComputedStyle(n); const g = st.backgroundImage.match(/(?:rgba?|color|oklch|oklab)\([^()]*\)/g); if (g) { stack.push(g.map(rgba)); if (g.every((c) => rgba(c)[3] === 1)) break; } const c = rgba(st.backgroundColor); if (c[3]) stack.push([c]); if (c[3] === 1) break; }
      let out = [[255, 255, 255, 1]]; for (const layer of stack.reverse()) out = layer.flatMap((c) => out.map((b) => over(c, b))); return out; };
    const small = [], low = [], tiny = [], name = (e) => `${e.tagName}.${e.className}:${(e.textContent || "").trim().slice(0, 24)}`;
    const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    for (let t; (t = walk.nextNode());) { const e = t.parentElement; if (!t.data.trim() || !seen(e) || e.closest("option,script,noscript,svg")) continue; const st = getComputedStyle(e), px = parseFloat(st.fontSize);
      if (px < 12) tiny.push(`${px} ${name(e)}`);
      const r = Math.min(...backs(e).map((b) => ratio(over(rgba(st.color), b), b))), need = px >= 24 || (px >= 18.66 && +st.fontWeight >= 700) ? 3 : 4.5;
      if (r < need) low.push(`${r.toFixed(2)} ${name(e)}`); }
    for (const e of document.querySelectorAll("a,button,select,input:not([type=hidden]),summary,textarea")) { if (!seen(e)) continue; const r = e.getBoundingClientRect(), a = getComputedStyle(e, "::after"), cover = a.position === "absolute" && a.content !== "none"; if (!cover && (r.height < 43.5 || r.width < 43.5)) small.push(`${Math.round(r.width)}x${Math.round(r.height)} ${name(e)}`); }
    return { over: document.documentElement.scrollWidth - innerWidth, tiny: [...new Set(tiny)].slice(0, 4), low: [...new Set(low)].slice(0, 4), small: [...new Set(small)].slice(0, 4) };
  };
  for (const scheme of ["light", "dark"]) {
    const p = await browser.newPage({ colorScheme: scheme }); const cdp = await p.context().newCDPSession(p); const errors = []; p.on("pageerror", (e) => errors.push(e.message));
    for (const l of langs) for (const path of paths) {
      const bad = [];
      await p.goto(`${origin}/${l}${path}`); await p.waitForTimeout(120);
      for (const w of scheme === "light" ? [360, 390, 768, 1280, 1440] : [390, 1280]) {
        await p.setViewportSize({ width: w, height: 900 }); const r = await p.evaluate(inspect);
        if (r.over > 0) bad.push(`${w}px scrolls ${r.over}`); for (const k of ["tiny", "low", "small"]) if (r[k].length) bad.push(`${w}px ${k}: ${r[k].join(" | ")}`);
      }
      if (scheme === "light") { // 200% text: the browser's own text size setting, which em breakpoints follow
        await cdp.send("Page.setFontSizes", { fontSizes: { standard: 32, fixed: 26 } });
        for (const w of [390, 1280]) {
          await p.setViewportSize({ width: w, height: 900 }); await p.reload(); await p.waitForTimeout(120);
          const o = await p.evaluate(() => ({ size: getComputedStyle(document.documentElement).fontSize, over: document.documentElement.scrollWidth - innerWidth, clipped: [...document.querySelectorAll(".k")].filter((k) => k.scrollWidth > k.clientWidth + 1).length }));
          if (parseFloat(o.size) < 32 || o.over > 0 || o.clipped) bad.push(`200% text at ${w}px (${o.size}): scrolls ${o.over}, ${o.clipped} cards cut`);
        }
        await cdp.send("Page.setFontSizes", { fontSizes: { standard: 16, fixed: 13 } });
      }
      ok(!bad.length && !errors.length, `${scheme} /${l}${path} ${[...bad, ...errors.splice(0)].join("; ")}`);
    }
    await p.close();
  }
  for (const l of ["", "ja/"]) { // the old home, now under /tools/
    const p = await browser.newPage(); await p.goto(`${origin}/${l}tools/`); await p.waitForTimeout(300);
    // The committed community file is empty; the live one fills this list, where a long Japanese unit once widened the page.
    await p.evaluate(() => { const li = '<li><span class="com-name">Claude Max 20x · 5h</span><span class="com-bar"></span><span class="com-val">≈4,400,000 <small>トークン／ウィンドウ · n=1</small></span></li>'; const ul = document.createElement("ul"); ul.className = "com-list"; ul.innerHTML = li; document.querySelector("#community").append(ul); });
    for (const w of [360, 390, 768, 1280]) { await p.setViewportSize({ width: w, height: 900 }); const o = await p.evaluate(() => document.documentElement.scrollWidth - innerWidth); ok(o <= 0, `/${l}tools/@${w}: no sideways scroll (${o})`); }
    const tiny = await p.evaluate(() => [...new Set([...document.querySelectorAll("body *")].filter((e) => e.checkVisibility() && [...e.childNodes].some((c) => c.nodeType === 3 && c.data.trim()) && !e.closest("svg") && parseFloat(getComputedStyle(e).fontSize) < 12).map((e) => e.className || e.tagName))]);
    ok(!tiny.length, `/${l}tools/: no text under 12px (${tiny.slice(0, 6).join(", ")})`);
    await p.close();
  }
  const p = await browser.newPage({ viewport: { width: 1280, height: 900 } }); await p.goto(`${origin}/ja/models/`); await p.waitForSelector("#calc:not([hidden])");
  const all = await p.locator("#rankBody tr").count(); await p.selectOption("#fProvider", "grok"); const some = await p.locator("#rankBody tr").count();
  ok(some > 0 && some < all, `filter by provider: ${all} -> ${some} rows`); await p.click("#fReset"); ok(await p.locator("#rankBody tr").count() === all, "reset shows every row");
  await p.focus("#rankTable th[data-col=input] button"); await p.keyboard.press("Enter"); ok(/scending/.test(await p.getAttribute("#rankTable th[data-col=input]", "aria-sort") || ""), "sort by keyboard sets aria-sort");
  ok(await p.evaluate(() => document.activeElement.closest("th")?.dataset.col) === "input", "sorting keeps keyboard focus");
  await p.fill("#inTok", "3"); await p.fill("#outTok", "1"); ok(await p.locator("#resBody tr").count() > 1, "usage calculator lists costs");
  await p.goto(`${origin}/`); const stops = []; for (let i = 0; i < 12; i++) { await p.keyboard.press("Tab"); stops.push(await p.evaluate(() => { const e = document.activeElement, st = getComputedStyle(e, e.matches(".cover") ? "::after" : null); return e !== document.body && (st.outlineStyle !== "none" || st.boxShadow !== "none"); })); }
  ok(stops.every(Boolean), `keyboard: 12 stops all show focus (${stops.map(Number).join("")})`); await p.close();
  const nojs = await browser.newContext({ javaScriptEnabled: false }); const n = await nojs.newPage();
  await n.goto(`${origin}/models/`); ok(await n.locator("#rankBody tr").count() === all && (await n.locator(".dt .n").allInnerTexts()).every((t) => /\d/.test(t)), "no JavaScript: ranking and dates readable");
  await n.goto(`${origin}/`); ok(/\$\d/.test(await n.locator("main").innerText()) && (await n.locator(".dt .n").allInnerTexts()).every((t) => /\d/.test(t)), "no JavaScript: home shows price and dates");
  ok((await n.locator(".live .n").allInnerTexts()).every((t) => /\d/.test(t)) && /UTC/.test(await n.locator(".live").first().innerText()), "no JavaScript: home shows the date of the latest resets");
  const MOVED = ["install", "quotapilot", "features", "glance", "plans", "community", "report", "changes", "calculator", "partners", "sources", "resets", "hero", "sponsor"];
  const LAND = { install: "tools/#install", quotapilot: "tools/#install", hero: "tools/#install", sponsor: "tools/#install", glance: "tools/#features", plans: "plans/claude", resets: "resets/codex" };
  for (const id of MOVED) { await n.goto(`${origin}/`); await n.goto(`${origin}/#${id}`); await n.waitForTimeout(60); const want = LAND[id] || `tools/#${id}`; const near = await n.evaluate(([x, w]) => { const e = document.getElementById(x); if (!e) return "missing"; return [...document.querySelectorAll(`a[href="${w}"]`)].some((k) => { const r = k.getBoundingClientRect(); return r.height && r.top < innerHeight && r.bottom > 0; }) ? "" : `no link to ${w} on screen`; }, [id, want]); ok(!near, `no JavaScript: old address /#${id} ${near}`); }
  await nojs.close();
  { const q = await browser.newPage(); await q.goto(`${origin}/#install`); await q.waitForURL("**/tools/#install", { timeout: 5000 }).catch(() => {}); ok(q.url().endsWith("/tools/#install"), `old address /#install opens the tools page (${q.url().replace(origin, "")})`); await q.close(); }
  { // The answer already on the page survives a failed load, and the page asks again once the connection is back.
    const q = await browser.newPage(); let down = true; await q.route("**/data/resets.json", (r) => (down ? r.abort() : r.continue()));
    await q.goto(`${origin}/`); await q.waitForSelector(".stale"); const texts = await q.locator(".live").allInnerTexts();
    ok(texts.length === 2 && texts.every((t) => /\d/.test(t)) && await q.locator(".stale").count() === 2, "failed load: dates stay, with a note");
    down = false; await q.evaluate(() => window.dispatchEvent(new Event("online"))); await q.waitForSelector("#g i"); ok(await q.locator(".stale").count() === 0, "back online: loads again and drops the note"); await q.close();
  }
  { // A slow old answer must not replace a newer one.
    const q = await browser.newPage(); await q.clock.install(); let first, n2 = 0; const body = (at) => JSON.stringify({ resets: [{ provider: "claude", at, kind: "full", confidence: "official", text: { en: "x" }, url: "https://example.com/" }, { provider: "chatgpt", at, kind: "full", confidence: "official", text: { en: "x" }, url: "https://example.com/" }] });
    const iso = (d) => new Date(Date.now() - d * 864e5).toISOString().slice(0, 19) + "Z";
    await q.route("**/data/resets.json", (r) => { if (!n2++) first = r; else return r.fulfill({ contentType: "application/json", body: body(iso(3)) }); });
    await q.goto(`${origin}/`); await q.clock.runFor(16e3); await q.evaluate(() => window.dispatchEvent(new Event("online"))); await q.waitForSelector("#g i");
    const now = await q.locator("[data-card=claude] .n").innerText(); await first.fulfill({ contentType: "application/json", body: body(iso(9)) }).catch(() => {}); await q.waitForTimeout(150);
    ok(n2 >= 2 && await q.locator("[data-card=claude] .n").innerText() === now, `a request that hangs is dropped and asked again (${n2} requests)`); await q.close();
  }
  { // An open page stops saying "use it by" when the offer ends, without being touched.
    const q = await browser.newPage({ timezoneId: "Asia/Taipei" }); await q.clock.install({ time: new Date("2026-12-25T07:58:00Z") }); await q.goto(`${origin}/`); await q.clock.runFor(2000); await q.waitForSelector("#g i");
    const line = () => q.locator("[data-card=claude] .proof").innerText(), before = await line(); await q.clock.runFor(70e3); const after = await line();
    ok(/Use it by December 25 at 3:59.PM GMT\+8/.test(before) && /ended on December 25/.test(after), `deadline: "${before}" becomes "${after}"`); await q.close();
  }
  { // The details sheet: focus goes in, Escape closes it, focus comes back.
    const q = await browser.newPage(); await q.goto(`${origin}/`); await q.waitForSelector("#g i"); const b = q.locator("button.info[data-p=claude]"); await b.focus(); await q.keyboard.press("Enter");
    const open = await q.evaluate(() => { const d = document.querySelector("dialog[open]"); return !!d && d.contains(document.activeElement); }); await q.keyboard.press("Escape");
    ok(open && await q.evaluate(() => !document.querySelector("dialog[open]") && document.activeElement?.dataset.p === "claude"), "details sheet: focus in, Escape closes, focus back"); await q.close();
  }
  // The date written into the page takes the same room as the live answer, so nothing below moves when the data arrives.
  for (const l of ["", "zh/", "zh-hans/", "ja/", "ko/", "es/", "fr/", "de/"]) for (const w of [360, 390, 768, 1280]) {
    const q = await browser.newPage({ viewport: { width: w, height: 900 } }); let go; const gate = new Promise((r) => { go = r; });
    await q.route("**/data/resets.json", async (r) => { await gate; await r.continue(); });
    await q.goto(`${origin}/${l}`); const size = () => q.evaluate(() => [...document.querySelectorAll("[data-card]")].map((e) => e.offsetHeight).join());
    const before = await size(), first = await q.locator("[data-card=chatgpt] .n").innerText(); go(); await q.waitForSelector("#g i"); const after = await size();
    // One line of text may be added: a deadline names the visitor's own zone, which can be longer than "UTC".
    const grew = after.split(",").map((h, i) => h - before.split(",")[i]);
    ok(/\d/.test(first) && grew.every((h) => h >= -1 && h <= 23), `/${l}@${w}: cards keep their size, give or take one line, when the data arrives (${before} -> ${after})`); await q.close();
  }
  s.close();
}
await browser.close();
console.log(fail ? `FAILED: ${fail}` : "ALL PASSED");
process.exit(fail ? 1 : 0);
