import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (p) => readFileSync(new URL(p, import.meta.url), "utf8");
const run = (file) => { const w = {}; new Function("window", read("../assets/" + file))(w); return w; };
const cfg = run("config.js").SITE_CONFIG;
const S = run("community-state.js").AQW_STATE;
const html = read("../tools/index.html");

test("sponsor url is empty or https, and the page would use it as-is", () => {
  assert.equal(typeof cfg.sponsor, "object");
  const url = cfg.sponsor.url;
  assert.ok(url === "" || url.startsWith("https://"), url);
  if (url) assert.equal(S.sponsorHref(cfg), new URL(url).href);
  assert.equal(typeof cfg.sponsor.label, "string");
});

test("ads have no placeholder switch and are off unless explicitly enabled", () => {
  assert.equal("showPlaceholders" in cfg.ads, false);
  assert.equal(typeof cfg.ads.enabled, "boolean");
});

test("install box commands come from config and match the static fallback in tools/index.html", () => {
  const cmds = cfg.install.commands;
  assert.ok(Array.isArray(cmds) && cmds.length >= 1);
  for (const c of cmds.slice(0, 2)) assert.match(c, /^brew /);
  assert.equal(cmds.at(-1), 'quotapilot open --link');
  const pre = html.match(/<pre id="installCmd"[^>]*><code>([\s\S]*?)<\/code><\/pre>/);
  assert.ok(pre, "installCmd block present");
  assert.equal(pre[1].trim(), cmds.join("\n"));
  for (const k of ["notesUrl", "sourceUrl"]) assert.ok(S.safeHttps(cfg.install[k]), k);
});

test("direct download links point at this repo's GitHub releases", () => {
  const links = [...html.matchAll(/href="([^"]+)"[^>]*data-dl/g)].map((m) => m[1]);
  assert.equal(links.length, 3);
  for (const l of links) assert.match(l, /^https:\/\/github\.com\/dwagwd\/quotapilot\/releases\/latest\/download\/quotapilot-(linux|windows)-(x64|arm64)\.(tar\.gz|zip)$/);
});

test("affiliate links stay empty or https", () => {
  for (const [k, v] of Object.entries(cfg.affiliates)) assert.ok(v === "" || v.startsWith("https://"), k);
});

test("plan field sources, when present, are https links for a known field", async () => {
  const plans = JSON.parse(readFileSync(new URL("../data/plans.json", import.meta.url), "utf8"));
  const rows = plans.providers.flatMap((p) => [...p.plans, ...(p.subproducts || []).flatMap((s) => s.plans)]);
  for (const pl of rows) for (const [k, v] of Object.entries(pl.fieldSources || {})) {
    assert.ok(["price", "multiple", "limits"].includes(k), `${pl.name}: unknown field ${k}`);
    assert.ok(S.safeHttps(v.url), `${pl.name}.${k} needs an https url`);
  }
});

test("the Windows install command stops at a failed download, checks the hash and only waits for the installer", () => {
  const lines = cfg.install.platforms.windows;
  const text = lines.join("\n");
  const at = (needle) => { const i = lines.findIndex((l) => l.includes(needle)); assert.ok(i >= 0, needle); return i; };
  assert.equal(lines[0], "$ErrorActionPreference = 'Stop'", "a failed download ends the whole pasted line");
  assert.ok(lines.every((l) => !l.includes(" && ")), "the copy button splits on ' && ' and joins with '; '");
  // One release tag for both files, and a new empty folder, so a same-named file from before is never started.
  assert.match(text, /releases\/latest\)\.tag_name/);
  assert.equal((text.match(/releases\/download\/\$tag/g) || []).length, 1);
  assert.ok(at("NewGuid") < at("QuotaPilot-Setup-x64.exe\" -OutFile"));
  assert.ok(at("SHA256SUMS.txt\" -OutFile") < at("Get-FileHash"), "the list is fetched before the check");
  assert.ok(at("Get-FileHash") < at("Start-Process"), "the hash is checked before the installer starts");
  assert.ok(at("Start-Process") < at("ExitCode -ne 0") && at("ExitCode -ne 0") < at("quotapilot.exe"), "status runs after a clean exit only");
  assert.ok(!text.includes("-Wait"), "-Wait would also wait for the tray the installer starts; WaitForExit waits for the installer only");
  assert.ok(text.includes("WaitForExit()"));
  assert.ok(!/-OutFile QuotaPilot-Setup-x64\.exe/.test(text), "no fixed file name in the current folder");
  // What a paste runs: the lines as the copy button joins them.
  const pasted = lines.join(" && ").split(" && ").join("; ");
  assert.ok(pasted.startsWith("$ErrorActionPreference = 'Stop'; $tag = "));
});
