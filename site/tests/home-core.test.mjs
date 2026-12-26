// Behaviour of the home page rules (assets/home-core.js): where old addresses go, and which reset is shown as what.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const load = (f) => { const w = {}; new Function("window", readFileSync(new URL("../assets/" + f, import.meta.url), "utf8"))(w); return w; };
const C = load("home-core.js").AQW_HOME;
const LANGS = load("i18n.js").I18N_LANGS;
const lang = (c) => LANGS.find((l) => l.code === c);
const go = (page, search, hash, saved = null) => C.destination(LANGS, lang(page), { search, hash }, saved);
const inZone = (tz, fn) => { const old = process.env.TZ; process.env.TZ = tz; try { return fn(); } finally { if (old === undefined) delete process.env.TZ; else process.env.TZ = old; } };
const rec = (at, o = {}) => ({ at, provider: "chatgpt", product: "Codex", kind: "full", confidence: "tracker", timeKnown: true, text: { en: "x" }, ...o });

test("every old section address reaches the tools page in every language", () => {
  const old = ["install", "quotapilot", "features", "glance", "plans", "community", "report", "changes", "calculator", "partners", "sources", "resets", "hero", "sponsor"];
  for (const l of LANGS) for (const id of old) assert.equal(go(l.code, "", "#" + id), `${l.path}tools/#${id}`);
});

test("encoded, malformed and unknown fragments, and the demo", () => {
  assert.equal(go("en", "", "#%69nstall"), "tools/#%69nstall");
  assert.equal(go("en", "", "#%E0%A4%A"), null);
  for (const h of ["", "#", "#app", "#main"]) assert.equal(go("ja", "", h), null);
  assert.equal(go("de", "?demo=1", ""), "de/tools/?demo=1");
  assert.equal(go("en", "?utm_source=x", "#resets"), "tools/?utm_source=x#resets");
});

test("an explicit language beats a saved one, in one step, and the next page agrees", () => {
  for (const l of LANGS) {
    const to = go("ja", `?lang=${l.code}`, "#install", "de");
    assert.equal(to, l.code === "ja" ? "ja/tools/#install" : l.path === "" ? "tools/?lang=en#install" : `${l.path}tools/#install`);
  }
  assert.equal(go("ja", "?lang=en", "", "de"), "?lang=en");
  assert.equal(go("en", "?lang=en", "", "de"), null);
  assert.equal(go("en", "", "", "de"), "de/");
  assert.equal(go("ja", "", "", "de"), null);
  assert.equal(go("en", "?lang=xx", "", "nope"), null);
});

test("resets that have not happened yet are left out", () => {
  const now = new Date("2026-12-22T12:00:00Z");
  const data = [rec("2026-12-23T01:00:00Z"), rec("2026-12-22T12:00:01Z"), rec("2026-12-22T11:59:00Z"), rec("2026-12-20T00:00:00Z")];
  for (const tz of ["America/Los_Angeles", "Asia/Taipei", "Pacific/Kiritimati"]) inZone(tz, () => {
    const list = C.past(data, "chatgpt", now);
    assert.deepEqual(list.map((r) => r.at), ["2026-12-22T11:59:00Z", "2026-12-20T00:00:00Z"], tz);
    assert.ok(list.every((r) => r.day <= C.localDay(now)), tz);
    assert.deepEqual(C.past(data.slice(0, 2), "chatgpt", now), [], tz);
  });
});

test("a date-only reset keeps its date and never lands after the visitor's today", () => {
  const data = [rec("2026-12-15T00:00:00Z", { timeKnown: false })], day = Date.UTC(2026, 11, 15) / C.DAY;
  const at = (tz, iso) => inZone(tz, () => C.past(data, "chatgpt", new Date(iso)).map((r) => r.day));
  assert.deepEqual(at("America/Los_Angeles", "2026-12-15T05:00:00Z"), []);
  assert.deepEqual(at("America/Los_Angeles", "2026-12-15T08:00:01Z"), [day]);
  assert.deepEqual(at("Asia/Taipei", "2026-12-14T15:59:59Z"), []);
  assert.deepEqual(at("Asia/Taipei", "2026-12-14T16:00:01Z"), [day]);
  assert.deepEqual(at("Pacific/Kiritimati", "2026-12-14T10:00:01Z"), [day]);
});

test("local days across a clock change differ by exactly one", () => inZone("America/Los_Angeles", () => {
  assert.equal(C.localDay(new Date("2026-03-09T07:30:00Z")) - C.localDay(new Date("2026-03-08T08:30:00Z")), 1);
  assert.equal(C.untilMidnight(new Date("2026-03-08T08:00:00Z")), 23 * 36e5);
}));

test("the headline says who reported it and whether everyone got it", () => {
  const h = (o) => C.headline(C.past([rec("2026-12-01T00:00:00Z", o)], "chatgpt", new Date("2026-12-22T00:00:00Z"))[0]);
  assert.equal(h({ confidence: "official" }), "full");
  assert.equal(h({ confidence: "official", kind: "banked" }), "banked");
  assert.equal(h({}), "fullRep");
  assert.equal(h({ kind: "banked" }), "bankedRep");
  assert.equal(h({ confidence: undefined }), "fullRep");
  assert.equal(h({ confidence: "official", kind: "banked", product: "Claude Duet" }), "bankedSome");
  assert.equal(h({ confidence: "official", product: "Codex + ChatGPT Work" }), "full");
});

test("each language words reported and limited resets differently from confirmed ones", () => {
  for (const l of LANGS) {
    const I = l.code === "en" || l.code === "zh" ? load("i18n.js").I18N : load(`i18n-${l.code}.js`).I18N;
    const s = ["full", "fullRep", "fullSome", "banked", "bankedRep", "bankedSome"].map((k) => I[l.code]["home." + k]);
    assert.equal(new Set(s).size, 6, l.code);
    for (const x of s) assert.ok(x.includes("{name}") && x.includes("{ago}"), `${l.code}: ${x}`);
  }
});

test("bad data is refused, single bad records are skipped, an empty list is fine", () => {
  for (const j of [null, {}, { resets: null }, { resets: {} }, { resets: [{ at: "?" }] }]) assert.throws(() => C.read(j));
  assert.deepEqual(C.read({ resets: [] }), []);
  assert.equal(C.read({ resets: [rec("2026-12-01T00:00:00Z"), null, { provider: "chatgpt" }, rec("nope")] }).length, 1);
  assert.deepEqual(C.past([rec("2026-12-01T00:00:00Z")], "claude", new Date("2026-12-22T00:00:00Z")), []);
});

test("an announced reset shows until one is recorded, says so when it is late, and goes away a day later", () => {
  const w = {}; new Function("window", readFileSync(new URL("../assets/home-core.js", import.meta.url), "utf8"))(w);
  const C = w.AQW_HOME;
  const n = (by, announced = "2026-12-25T22:49:48Z", o = {}) => { const source = o.source ?? "https://x.com/thsottiaux/status/2"; return { provider: "chatgpt", product: "Codex", announced, by, source, sourceHandle: "@" + String(source.toString?.()).split("/")[3], ...o }; };
  const second = n("2026-12-27T00:00:00Z"), first = n("2026-12-25T21:00:00Z", "2026-12-25T19:39:35Z", { source: "https://x.com/thsottiaux/status/1" });
  const at = (iso, list = [], notices = [first, second], p = "chatgpt") => C.notice({ notices }, list, p, new Date(iso));
  const landed = (iso, some = false) => [{ at: iso, some }];
  assert.equal(at("2026-12-25T20:00:00Z").source, first.source);
  assert.equal(at("2026-12-26T06:00:00Z").source, second.source, "the open one wins over the late one");
  assert.equal(at("2026-12-26T06:00:00Z", landed("2026-12-25T22:49:48Z")).late, false, "the reset recorded from the same post does not settle the next one");
  assert.equal(at("2026-12-26T23:00:00Z", landed("2026-12-26T22:00:00Z")), null);
  assert.equal(at("2026-12-26T23:00:00Z", landed("2026-12-26T22:00:00Z", true)).source, second.source, "a reset for some accounts settles nothing");
  assert.equal(at("2026-12-27T00:00:00Z").late, true);
  assert.equal(at("2026-12-28T00:00:00Z"), null);
  assert.equal(at("2026-12-26T06:00:00Z", [], [second], "claude"), null);
  for (const o of [{ product: "Claude" }, { product: undefined }, { sourceHandle: "@openaidevs" }]) assert.equal(at("2026-12-26T06:00:00Z", [], [{ ...second, ...o }]), null, JSON.stringify(o));
  for (const bad of [null, {}, { notices: 1 }, { notices: [null, n("soon"), n("2026-12-27T00:00:00Z", undefined, { source: "javascript:alert(1)" }),
    n("2026-12-27T00:00:00Z", undefined, { source: {} }), n("2026-12-27T00:00:00Z", undefined, { source: Object.create(null) }), n(1798329600000), n("2026-12-27T00:00:00Z", null), n("2026-12-25T00:00:00Z"), n("2027-01-20T00:00:00Z"),
    n("2026-12-27T00:00:00Z", undefined, { source: "https://x.com/someone/status/2" }), n("2026-12-27T00:00:00Z", undefined, { source: "https://x.com/claudedevs/status/2" }), n("2026-12-27T00:00:00Z", undefined, { source: "https://x.com/constructor/status/2" })] }]) assert.equal(C.notice(bad, [], "chatgpt", new Date("2026-12-26T06:00:00Z")), null);
});
