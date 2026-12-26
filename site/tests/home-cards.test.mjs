import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { loadCore, modelsPages } from "../scripts/models-pages.mjs";
import { cheapest, condition, fillCards, fillLatest, homeCards, perMaker, priced, shortDate } from "../scripts/home-cards.mjs";
import { datesFrom } from "../scripts/stamp-dates.mjs";

const read = (p) => readFileSync(new URL(p, import.meta.url), "utf8");
const run = (f) => { const w = {}; new Function("window", read("../assets/" + f))(w); return w; };
const load = (f) => JSON.parse(read("../data/" + f));
const M = run("models-core.js").AQW_MODELS, dict = run("i18n.js").I18N.en;
const models = load("models.json"), plans = load("plans.json");
const dates = datesFrom({ plans, changes: load("changes.json"), resets: load("resets.json"), models, community: load("community.json") });
const make = (over = {}) => homeCards({ dict, locale: "en", M, models, plans, dates, ...over });

test("home cards: every model tied for the lowest blended price is named, and each maker appears once", () => {
  const rows = priced(M, models), html = make();
  for (const r of rows) assert.ok(r.blended >= rows[0].blended);
  for (const r of cheapest(rows)) assert.ok(html.includes(r.name), r.name);
  const makers = perMaker(rows);
  assert.deepEqual(new Set(makers.map((r) => r.provider)), new Set(rows.map((r) => r.provider)));
  for (const r of makers) assert.ok(html.includes(`<b>${M.usd(r.blended)}</b>`), r.name);
});

test("home cards: a cheaper model in the data takes over the cheapest card without a code change", () => {
  const rows = priced(M, models), last = rows[rows.length - 1];
  const fake = { ...M, cloudRows: () => rows.map((r) => (r === last ? { ...r, blended: 0.01 } : r)) };
  const first = make({ M: fake }).split("</section>")[0];
  assert.ok(first.includes(last.name) && !first.includes(rows[0].name));
});

test("home cards: dates follow the data and the reader's language, and a range stays a range", () => {
  assert.deepEqual(shortDate("2026-12-23", "en"), { text: "Dec 23", year: "2026" });
  assert.equal(shortDate("2026-12-23", "zh-TW").text, "12月23日");
  assert.match(shortDate("2026-12-22 – 2026-12-23", "en").text, /^Dec 22\s*–\s*23$/);
  assert.match(shortDate("2026-12-31 – 2027-01-02", "en").year, /2026 – 2027/);
  const html = make({ dates: { ...dates, pricesChanged: "2026-11-05" } });
  assert.ok(html.includes("Nov 5"));
});

test("home cards: no inline styles, and filling twice gives the same page", () => {
  const cards = make(), home = read("../index.html");
  assert.doesNotMatch(cards, /style=/);
  const once = fillCards(home, cards);
  assert.equal(fillCards(once, cards), once);
  assert.throws(() => fillCards("<main></main>", cards), /markers/);
});

test("the latest reset is written into the page as a plain date, never in the future and never as fact when only reported", () => {
  const w = {}; new Function("window", readFileSync(new URL("../assets/home-core.js", import.meta.url), "utf8"))(w);
  const page = '<section class="k gr" data-card="chatgpt"><div class="live" aria-live="polite"></div></section><section class="k or" data-card="claude"><div class="live"></div></section>';
  const r = (provider, at, confidence, kind = "full", more = {}) => ({ provider, at, confidence, kind, text: { en: "x" }, ...more });
  const resets = { resets: [r("chatgpt", "2026-12-19T02:00:00Z", "reported"), r("chatgpt", "2027-02-01T00:00:00Z", "official"), r("claude", "2026-12-21", "official", "banked", { timeKnown: false })] };
  const o = { C: w.AQW_HOME, dict, lang: "en", locale: "en", resets, now: new Date("2026-12-24T00:00:00Z") };
  const out = fillLatest(page, o), [codex, claude] = out.split("</section>");
  assert.match(codex, /<small>Dec 19<\/small>/); assert.match(codex, /not confirmed by OpenAI/); assert.match(codex, /\(UTC\)/); assert.doesNotMatch(out, /Feb/);
  assert.match(claude, /<small>Dec 21<\/small>/); assert.match(claude, /<p class="what">Reset saved to use later<\/p>/); assert.match(claude, /Confirmed by Anthropic/);
  assert.equal(fillLatest(out, o), out);
  assert.match(fillLatest(page, { ...o, resets: { resets: [] } }), /<p class="n" aria-hidden="true"><\/p>/);
  assert.doesNotMatch(out, /class="next"/);
  const notices = { notices: [{ provider: "chatgpt", announced: "2026-12-23T22:00:00Z", by: "2026-12-25T00:00:00Z", source: "https://x.com/thsottiaux/status/1" }] };
  const [soon, other] = fillLatest(page, { ...o, notices }).split("</section>");
  assert.match(soon, /<p class="next"><span>A reset is announced, due by December 25[^<]*UTC[^<]*<\/span> <a [^>]*href="https:\/\/x\.com\/thsottiaux\/status\/1">/); assert.doesNotMatch(other, /class="next"/);
});

const siteRoot = new URL("..", import.meta.url).pathname.replace(/%20/g, " "), LANGS = ["en", "zh", "zh-Hans", "ja", "ko", "es", "fr", "de"];
const community = load("community.json");

test("equal prices tie even when floating point disagrees, in every place that names the cheapest", () => {
  const add = (name, provider, input, output) => ({ id: name.toLowerCase().replace(/\W/g, "-"), name, provider, input, output, context: "—", priceSrc: provider === "claude" ? "anthropic" : "openai" });
  const data = { ...models, models: [...models.models, add("Tie One", "claude", 0.15, 0.35), add("Near Miss", "chatgpt", 0.101, 0.5)] };
  assert.deepEqual(cheapest(priced(M, data)).map((r) => r.name).sort(), ["Claude Haiku 5.5", "GPT-6 Luna", "Tie One"]);
  assert.equal(M.usd(M.blended({ input: 0.101, output: 0.5 })), "$0.20", "the near miss reads the same but is not a tie");
  assert.ok(perMaker(priced(M, data)).some((r) => r.name === "Tie One"), "a tie within one maker keeps both");
  const pages = modelsPages({ lang: "en", root: siteRoot, models: data, community, base: "https://example.test/" });
  const rank = pages[0].body.split("</section>")[0], faq = JSON.stringify(pages[2].jsonLd);
  for (const text of [make({ models: data }).split("</section>")[0], rank, faq]) { assert.match(text, /Tie One/); assert.match(text, /GPT-6 Luna/); assert.doesNotMatch(text, /Near Miss/); }
  assert.equal(M.usd(0.075), "$0.08");
});

test("a price that only holds under a condition says so next to the price, in every language", () => {
  const core = loadCore(siteRoot), row = priced(core, models).find((r) => r.id === "claude-haiku-5-5");
  for (const lang of LANGS) {
    const note = condition(core, row, lang); assert.match(note, /100k/, lang);
    const pages = modelsPages({ lang, root: siteRoot, models, community, base: "https://example.test/" });
    assert.ok(pages[0].body.split("</section>")[0].includes(note), lang + " ranking");
    assert.ok(pages[2].body.split("</section>")[0].includes(note) && JSON.stringify(pages[2].jsonLd).includes(note), lang + " prices and FAQ");
  }
  assert.equal(condition(core, { priceNote: { en: "Was $1 until 2026-01-01" } }, "en"), "", "a former price is not a condition");
});

test("plan card: the baseline is the 1x plan in any order, weekly multiples say so, and a broken price is left out", () => {
  const swap = (f) => ({ ...plans, providers: plans.providers.map((p) => (p.id === "claude" ? { ...p, plans: f(p.plans) } : p)) });
  assert.equal(make({ plans: swap((l) => [...l].reverse()) }), make());
  assert.match(make(), /Usage compared with Pro/); assert.match(make(), /Ultra: weekly usage/);
  const bad = make({ plans: swap((l) => l.map((p) => (p.name === "Max" ? { ...p, priceUsd: "<b>1</b>" } : p))) });
  assert.doesNotMatch(bad, /<b>1<\/b>|NaN/);
});

test("the static reset answer is the same wherever the page is built", () => {
  const w = run("home-core.js"), page = '<section class="k or" data-card="claude"><div class="live"></div></section>', was = process.env.TZ;
  const resets = { resets: [{ provider: "claude", at: "2026-12-25T00:00:00Z", timeKnown: false, kind: "full", confidence: "official", text: { en: "x" } }, { provider: "claude", at: "2026-12-21T23:30:00Z", kind: "full", confidence: "official", text: { en: "x" } }] };
  try {
    const out = ["UTC", "Asia/Taipei", "America/Los_Angeles", "Pacific/Kiritimati"].map((tz) => { process.env.TZ = tz; return fillLatest(page, { C: w.AQW_HOME, dict, lang: "en", locale: "en", resets, now: new Date("2026-12-24T16:45:00Z") }); });
    assert.equal(new Set(out).size, 1); assert.match(out[0], /Dec 21/);
  } finally { if (was === undefined) delete process.env.TZ; else process.env.TZ = was; }
});

test("a reset for some plans says so, with its deadline, before and after it runs out", () => {
  const C = run("home-core.js").AQW_HOME, real = load("resets.json"), page = '<section class="k or" data-card="claude"><div class="live"></div></section>';
  const at = (now) => fillLatest(page, { C, dict, lang: "en", locale: "en", resets: real, now: new Date(now) });
  assert.match(at("2026-12-24T00:00:00Z"), /some users a saved reset[^<]*<[\s\S]*Some users only\. Use it by December 25 at 7:59 AM UTC\. Confirmed by Anthropic\./);
  assert.match(at("2026-12-25T08:00:00Z"), /Some users only\. The offer ended on December 25 at 7:59 AM UTC\./);
  assert.match(at("2026-11-14T00:00:00Z"), /Some users only\. Confirmed by Anthropic\./, "the Duet preview");
  const w = {}; for (const f of ["i18n.js", ...LANGS.filter((l) => l !== "en" && l !== "zh").map((l) => `i18n-${l}.js`)]) new Function("window", read("../assets/" + f))(w);
  for (const l of LANGS) { const t = (k, v) => { let s = w.I18N[l]["home." + k]; for (const n in v) s = s.replace(`{${n}}`, v[n]); return s; };
    for (const confidence of ["official", "tracker"]) { const p = C.lines({ kind: "banked", confidence, some: true, end: 1 }, t, l, "", "V", () => "D1").proof; assert.ok(p.includes(t("some")) && p.includes("D1"), l + " " + p); } }
  assert.ok(C.limited({ at: "2027-01-01T00:00:00Z", product: "Claude", text: { en: "Reset for affected users only." } }), "wording catches a record nobody has listed yet");
  assert.ok(!C.limited({ at: "2027-01-01T00:00:00Z", product: "Claude", text: { en: "Limits reset for all users." } }));
});
