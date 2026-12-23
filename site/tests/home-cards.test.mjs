import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { cheapest, fillCards, fillLatest, homeCards, perMaker, priced, shortDate } from "../scripts/home-cards.mjs";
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
  assert.equal(new Set(makers.map((r) => r.provider)).size, makers.length);
  assert.equal(makers.length, new Set(rows.map((r) => r.provider)).size);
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
});
