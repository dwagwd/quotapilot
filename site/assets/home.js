// Home page: when did Codex or Claude last reset? Each language has its own address, so text is never re-translated here.
(function () {
  "use strict";
  const BASE = new URL("../", document.currentScript.src);
  const LANGS = window.I18N_LANGS;
  const html = document.documentElement.lang;
  const L = LANGS.find((l) => l.html === html) || LANGS[0];
  const I = window.I18N;
  const $ = (s) => document.querySelector(s);
  const t = (k, v) => {
    const key = "home." + k;
    let s = (I[L.code] && I[L.code][key]) || I.en[key] || key;
    for (const n in v || {}) s = s.split("{" + n + "}").join(v[n]);
    return s;
  };

  // ---------- addresses ----------
  // The calculators, community data, install box and sources moved to /tools/. Old links to those sections keep working.
  const MOVED = ["install", "quotapilot", "features", "glance", "plans", "community", "report", "changes", "calculator", "partners", "sources"];
  const q = new URLSearchParams(location.search);
  function route() {
    const id = location.hash.slice(1);
    if (MOVED.includes(id) || q.get("demo") === "1") { location.replace(BASE.pathname + L.path + "tools/" + location.search + location.hash); return true; }
    return false;
  }
  const known = (c) => LANGS.find((l) => l.code === c);
  let saved = null;
  try { saved = localStorage.getItem("aqw-lang"); } catch (e) { /* storage blocked */ }
  // ?lang= wins; a saved choice only applies to the address without a language of its own.
  const want = known(q.get("lang")) || (L.path === "" ? known(saved) : null);
  if (want && want.code !== L.code) {
    q.delete("lang");
    const rest = q.toString();
    location.replace(BASE.pathname + want.path + (rest ? "?" + rest : "") + location.hash);
    return;
  }
  if (route()) return;
  window.addEventListener("hashchange", route);
  document.querySelectorAll("[data-lang-select]").forEach((sel) => {
    sel.value = L.code;
    sel.addEventListener("change", () => {
      const to = known(sel.value);
      if (!to) return;
      try { localStorage.setItem("aqw-lang", to.code); } catch (e) { /* ignore */ }
      location.assign(BASE.pathname + to.path);
    });
  });

  // ---------- dates ----------
  // Days are counted in the visitor's time zone, or in UTC when only the date of a reset is known.
  const DAY = 864e5;
  const localDay = (d) => Math.floor(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / DAY);
  const dayOf = (r) => { const d = new Date(r.at); return r.timeKnown === false ? Math.floor(d / DAY) : localDay(d); };
  const fmt = (day, o) => new Intl.DateTimeFormat(L.locale, Object.assign({ timeZone: "UTC" }, o || { month: "long", day: "numeric" })).format(day * DAY);
  const ago = (n) => new Intl.RelativeTimeFormat(L.locale, { numeric: n < 2 ? "auto" : "always" }).format(-n, "day").replace(/(\d) /, "$1\u00a0"); // keep the number with its unit
  const days = (n) => new Intl.NumberFormat(L.locale, { style: "unit", unit: "day", unitDisplay: "long" }).format(n);
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const NAMES = { chatgpt: ["Codex", "OpenAI", "codex"], claude: ["Claude", "Anthropic", "claude"] };
  const WEEKS = 36, PHONE_WEEKS = 18;
  let data = [];

  function draw(p) {
    const [name, v, slug] = NAMES[p];
    const list = data.filter((r) => r.provider === p).map((r) => Object.assign({ day: dayOf(r) }, r)).sort((a, b) => (a.at < b.at ? 1 : -1));
    if (!list.length) return fail();
    const last = list[0], first = list[list.length - 1], today = localDay(new Date());
    const ok = last.confidence === "official";
    $("#h").textContent = t(last.kind === "banked" ? "banked" : "full", { name, ago: ago(Math.max(0, today - last.day)) });
    $("#s").textContent = fmt(last.day) + (/^(zh|ja)/.test(L.html) ? "。" : ". ") + t(ok ? "ok" : "rep", { v });
    $("#siOk").toggleAttribute("hidden", !ok);
    $("#siRep").toggleAttribute("hidden", ok);

    $("#dh").textContent = fmt(last.day, { month: "long", day: "numeric", year: "numeric" });
    const textLang = last.text[L.code] ? L.code : L.code === "zh-Hans" && last.text.zh ? "zh" : "en";
    $("#dt").textContent = last.text[textLang];
    $("#dt").lang = known(textLang).html;
    const src = /^https:\/\//.test(last.source || "") ? last.source : "";
    $("#ds").hidden = !src;
    if (src) $("#ds").href = src;

    $("#l").replaceChildren(...list.slice(0, 4).map((r) => {
      const li = el("li"), row = el("div", "row"), d = el("div"), time = el("time", "", fmt(r.day));
      time.dateTime = r.timeKnown === false ? r.at.slice(0, 10) : r.at;
      d.append(el("b", "", t(r.kind === "banked" ? "kBanked" : "kFull")), time);
      row.append(el("i", "m " + (r.kind === "banked" ? "banked" : "full")), d, el("span", "sec sub", t(r.confidence === "official" ? "tOk" : "tRep")));
      li.append(row);
      return li;
    }));

    const marks = new Map();
    list.forEach((r) => { if (marks.get(r.day) !== "full") marks.set(r.day, r.kind === "banked" ? "banked" : "full"); });
    const start = today - new Date(today * DAY).getUTCDay() - (WEEKS - 1) * 7;
    const grid = $("#g"), cells = [];
    let prev = "";
    for (let w = 0; w < WEEKS; w++) {
      const old = w < WEEKS - PHONE_WEEKS ? "old" : "";
      const month = fmt(start + w * 7 + 6, { month: "short" });
      cells.push(el("em", old, month !== prev && w > 0 && w < WEEKS - 1 ? month : ""));
      prev = month;
      for (let i = 0; i < 7; i++) {
        const day = start + w * 7 + i, kind = marks.get(day);
        const c = el("span", [kind, old, day > today ? "off" : ""].filter(Boolean).join(" "));
        c.title = fmt(day) + (kind ? ": " + t(kind === "full" ? "kFull" : "kBanked") : "");
        cells.push(c);
      }
    }
    grid.replaceChildren(...cells);
    grid.setAttribute("aria-label", t("calAria", { n: list.length, name, date: fmt(first.day), last: fmt(last.day) }));
    $("#ch").textContent = t("cal", { name });

    const uniq = [...new Set(list.map((r) => r.day))].sort((a, b) => a - b);
    const gaps = uniq.slice(1).map((d, i) => d - uniq[i]).sort((a, b) => a - b);
    const stats = [[t("since", { month: fmt(first.day, { month: "long" }) }), new Intl.NumberFormat(L.locale).format(list.length)]];
    if (gaps.length) stats.push([t("typical"), days(gaps[Math.floor(gaps.length / 2)])], [t("longest"), days(gaps[gaps.length - 1])]);
    $("#f").replaceChildren(...stats.map(([a, b]) => { const d = el("div"); d.append(el("dt", "", a), el("dd", "", b)); return d; }));

    const all = $("#all");
    all.textContent = t("all", { name });
    all.href = all.getAttribute("href").replace(/[^/]*$/, slug);
    $("#why").hidden = false;
  }

  function fail() {
    $("#s").textContent = t("fail");
    $("#why").hidden = true;
    $("#l").replaceChildren();
    $("#g").replaceChildren();
    $("#f").replaceChildren();
  }

  const buttons = [...document.querySelectorAll(".seg button")];
  buttons.forEach((b, i) => b.addEventListener("click", () => {
    buttons.forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
    b.parentNode.dataset.i = i;
    if (data.length) draw(b.dataset.p);
  }));
  $("#why").addEventListener("click", () => $("#d").showModal());
  $("#close").addEventListener("click", () => $("#d").close());
  // A tap on the dimmed area closes the sheet too.
  $("#d").addEventListener("click", (e) => { if (e.target === $("#d")) $("#d").close(); });

  const current = () => buttons.find((b) => b.getAttribute("aria-pressed") === "true").dataset.p;
  fetch(new URL("data/resets.json", BASE)).then((r) => { if (!r.ok) throw new Error(r.status); return r.json(); })
    .then((j) => { data = j.resets; draw(current()); })
    .catch(fail);
})();
