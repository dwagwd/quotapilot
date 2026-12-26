// The price, plan and download cards on the home page, written into the static HTML between two markers, so readers without
// JavaScript and crawlers see real numbers. build-pages.mjs calls this once per language; running it again gives the same page.
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const START = "<!-- cards:start (scripts/home-cards.mjs) -->", END = "<!-- cards:end -->";

// Models with a price, cheapest first by the same blended price as the ranking page.
export const priced = (M, models) => M.cloudRows(models, {}).filter((r) => r.blended != null).sort((a, b) => a.blended - b.blended || (a.name < b.name ? -1 : 1));
export const cheapest = (rows) => rows.filter((r) => r.blended === rows[0].blended);
// The cheapest model of every maker, with all of them when some cost the same.
export const perMaker = (rows) => rows.filter((r) => r.blended === rows.find((x) => x.provider === r.provider).blended);
// What limits or will change a listed price ("prompts up to 100k tokens", "doubles in January"). What it cost before is not a condition.
export const condition = (M, r, lang) => (r.priceNote && !/^Was /.test(r.priceNote.en || "") ? M.noteText(r.priceNote, lang) : "");

// "2026-12-22 – 2026-12-23" (stamp-dates.mjs) as a short date in the reader's language, and the year on its own.
export function shortDate(value, locale) {
  const [a, b] = value.split(" – "), day = (s) => new Date(s + "T00:00:00Z");
  if (isNaN(day(a))) return { text: value, year: "" };
  const f = new Intl.DateTimeFormat(locale, { month: "short", day: "numeric", timeZone: "UTC" });
  const y = new Intl.DateTimeFormat(locale, { year: "numeric", timeZone: "UTC" });
  return { text: b ? f.formatRange(day(a), day(b)) : f.format(day(a)), year: b && b.slice(0, 4) !== a.slice(0, 4) ? `${y.format(day(a))} – ${y.format(day(b))}` : y.format(day(b || a)) };
}

const bar = (provider, share) => `<svg class="track" aria-hidden="true"><rect class="p-${esc(provider)}" width="${Math.min(100, share * 100).toFixed(1)}%" height="10" rx="5"/></svg>`;

export function homeCards({ dict, lang, locale, M, models, plans, dates }) {
  const t = (k, v) => { let s = dict[k.includes(".") ? k : "home." + k]; if (s == null) throw new Error("home card text missing: " + k); for (const n in v || {}) s = s.split(`{${n}}`).join(v[n]); return esc(s); };
  const rows = priced(M, models), low = cheapest(rows), makers = perMaker(rows), top = Math.max(...makers.map((r) => r.blended));
  const claude = plans.providers.find((p) => p.id === "claude");
  const tiers = claude.plans.filter((p) => Number(p.priceUsd) > 0 && Number(p.multiple) > 0).sort((a, b) => a.multiple - b.multiple), most = Math.max(...tiers.map((p) => p.multiple));
  const checked = shortDate(dates.pricesChecked, locale), changed = shortDate(dates.pricesChanged, locale);
  const base = tiers.find((p) => p.multiple === 1) || tiers[0], weekly = tiers.filter((p) => p !== base && /\bweekly\b/i.test(p.summary?.en || ""));
  const notes = (list) => list.map((r) => [r, condition(M, r, lang)]).filter(([, n]) => n).map(([r, n]) => `<p class="sm">${esc(r.name)}: ${esc(n)}</p>`).join("");
  const at = (...ids) => ids.map((id) => `<span id="${id}"></span>`).join(""); // old addresses still land near the right link when scripts are off
  const link = (href, text) => `<h2><a class="cover" href="${href}">${text}</a></h2>`;
  const meter = (name, left, tone) => `<u><svg class="track" aria-hidden="true"><rect class="${tone}" width="${left}%" height="8" rx="4"/></svg></u><span>${left}%</span>`;
  const line = (who, win, left, time, tone = "ok") => `<div class="wr"><b>${who}</b><span>${t(win)}</span>${meter(who, left, tone)}<span class="r">${time}</span></div>`;
  return `
      <section class="k">${link("models/", t("cheap"))}<p class="n">${M.usd(low[0].blended)}</p><p>${low.map((r) => esc(r.name)).join("<br>")}</p><p class="sm">${t("cheapD")}</p>${notes(low)}</section>
      <a class="k nv x2" href="tools/#install" aria-label="${t("mock")}: ${t("allSvc")}. ${t("appCta")}"><div class="wt"><b>${t("allSvc")}</b><span>${t("mock")}</span></div>${line("Claude", "h5", 62, "4h 42m")}${line("", "week", 86, "4d 15h")}${line("Codex", "week", 29, "2d 3h", "low")}</a>
      <section class="k x2">${link("models/llm-api-price-comparison", t("makers"))}<ul class="bars">${makers.map((r) => `<li class="bar"><span><i class="dot p-${esc(r.provider)}"></i>${esc(r.name)}</span>${bar(r.provider, r.blended / top)}<b>${M.usd(r.blended)}</b></li>`).join("")}</ul><p class="sm">${t("cheapD")}</p>${notes(makers)}</section>
      <section class="k dt"><h2>${t("calc.pricesChecked")}</h2><p class="n">${esc(checked.text)}</p><p>${esc(checked.year)}</p><p class="sm">${t("checkedD")}</p></section>
      <section class="k dt"><h2>${t("calc.pricesChanged")}</h2><p class="n">${esc(changed.text)}</p><p>${esc(changed.year)}</p><p class="sm">${t("changedD")}</p></section>
      <section class="k x2" id="plans">${link("plans/claude", t("planUse", { name: claude.name }))}<ul class="bars">${tiers.map((p) => `<li class="bar"><span>${esc(p.name)} $${Number(p.priceUsd)}</span>${bar("claude", p.multiple / most)}<b>${t("times", { n: Number(p.multiple) })}</b></li>`).join("")}</ul><p class="sm">${t("planD", { plan: base.name })}</p>${weekly.map((p) => `<p class="sm">${t("planWeek", { plan: p.name })}</p>`).join("")}</section>
      <section class="k ap x2" id="app"><h2>${at("install", "quotapilot", "hero", "sponsor")}${t("appTitle")}</h2><p>${t("dlD")}</p><a class="btn" href="tools/#install">${t("dl")}</a></section>
      `;
}

export function fillCards(html, cards) {
  const a = html.indexOf(START), b = html.indexOf(END);
  if (a < 0 || b < a) throw new Error("home page: card markers not found");
  return html.slice(0, a + START.length) + cards + html.slice(b);
}

// The latest reset of each provider as a plain date, so it can be read at first paint and without JavaScript, and the card does not grow
// when the data arrives. home.js turns the date into "4 days ago" in the visitor's own time zone; until then the day is the UTC one.
const VENDOR = { chatgpt: ["Codex", "OpenAI"], claude: ["Claude", "Anthropic"] };
export function fillLatest(html, { C, dict, lang, locale, resets, notices, now }) {
  const t = (k, v) => { let s = dict["home." + k]; if (s == null) throw new Error("home text missing: " + k); for (const n in v || {}) s = s.split(`{${n}}`).join(v[n]); return s; };
  const list = C.read(resets);
  return html.replace(/(<section class="k [^"]*" data-card="(\w+)"[\s\S]*?<div class="live"[^>]*>)[\s\S]*?<\/div>/g, (m, head, p) => {
    const [name, vendor] = VENDOR[p], all = C.past(list, p, now, true), last = all[0], next = C.notice(notices, all, p, now);
    if (!last) return `${head}<p class="vh"></p><p class="n" aria-hidden="true"></p><p class="what"></p><p class="proof"></p></div>`;
    const day = Math.floor(Date.parse(last.at) / C.DAY) * C.DAY, dated = last.timeKnown === false;
    const f = (o) => new Intl.DateTimeFormat(locale, { timeZone: "UTC", day: "numeric", ...o }).format(day);
    const long = f({ month: "long" }), text = C.lines(last, t, lang, dated ? "" : long, vendor, C.moment(locale, "UTC"));
    const utc = dated ? "" : "<noscript> (UTC)</noscript>";
    return `${head}<p class="vh">${esc(t(C.headline(last), { name, ago: t("on", { date: long }) }))}</p><p class="n word" aria-hidden="true"><small>${esc(f({ month: "short" }))}</small></p><p class="what">${esc(text.what)}${utc}</p><p class="proof">${esc(text.proof)}</p>${next ? `<p class="next"><span>${esc(t(next.late ? "late" : "next", { date: C.moment(locale, "UTC")(next.by) }))}</span> <a class="txt" target="_blank" rel="noopener" href="${esc(next.source)}">${esc(t("open"))}</a></p>` : ""}</div>`;
  });
}
