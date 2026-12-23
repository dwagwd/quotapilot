// Home page: when did Codex or Claude last reset? Each language has its own address, so text is never re-translated here.
(function () {
  "use strict";
  const BASE = new URL("../", document.currentScript.src);
  const LANGS = window.I18N_LANGS;
  const html = document.documentElement.lang;
  const L = LANGS.find((l) => l.html === html) || LANGS[0];
  const I = window.I18N;
  const C = window.AQW_HOME;
  const $ = (s) => document.querySelector(s);
  const t = (k, v) => {
    const key = "home." + k;
    let s = (I[L.code] && I[L.code][key]) || I.en[key] || key;
    for (const n in v || {}) s = s.split("{" + n + "}").join(v[n]);
    return s;
  };

  // ---------- addresses ----------
  const known = (c) => LANGS.find((l) => l.code === c);
  function route() {
    let saved = null;
    try { saved = localStorage.getItem("aqw-lang"); } catch (e) { /* storage blocked */ }
    const to = C.destination(LANGS, L, location, saved);
    if (to !== null) location.replace(BASE.pathname + to);
    return to !== null;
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
  const DAY = C.DAY;
  const formats = new Map(); // building an Intl formatter is slow, and the calendar needs hundreds of dates
  const cached = (key, make) => { if (!formats.has(key)) formats.set(key, make()); return formats.get(key); };
  const fmt = (day, o) => {
    const opts = o || { month: "long", day: "numeric" };
    return cached(JSON.stringify(opts), () => new Intl.DateTimeFormat(L.locale, Object.assign({ timeZone: "UTC" }, opts))).format(day * DAY);
  };
  const ago = (n) => new Intl.RelativeTimeFormat(L.locale, { numeric: n < 2 ? "auto" : "always" }).format(-n, "day").replace(/(\d) /, "$1\u00a0"); // keep the number with its unit
  const days = (n) => cached("days", () => new Intl.NumberFormat(L.locale, { style: "unit", unit: "day", unitDisplay: "long" })).format(n);
  const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  const NAMES = { chatgpt: ["Codex", "OpenAI", "codex"], claude: ["Claude", "Anthropic", "claude"] };
  const WEEKS = 36, PHONE_WEEKS = 18;
  const phone = window.matchMedia("(max-width:799px)"); // same width as the .old rule in home.css
  const stop = /^(zh|ja)/.test(L.html) ? "。" : ". ";
  let data = null, failed = false, loadedAt = 0;
  // Writes only real changes, so a refresh in the background is not read out again.
  const put = (s, text) => { const e = $(s); if (e.textContent !== text) e.textContent = text; };

  function draw() {
    const p = current(), [name, v, slug] = NAMES[p], now = new Date();
    const all = $("#all");
    put("#all", t("all", { name }));
    all.href = all.getAttribute("href").replace(/[^/]*$/, slug);
    put("#ch", t("cal", { name }));
    if (data || failed) document.documentElement.classList.remove("wait");
    const list = data ? C.past(data, p, now) : [];
    if (!list.length) return blank(!data && !failed ? t("loading") : failed ? t("fail") : t("none", { name }));
    const last = list[0], first = list[list.length - 1], today = C.localDay(now);
    const ok = last.confidence === "official";
    // With only a date known, "2 days ago" would claim more than the source says.
    put("#h", t(C.headline(last), { name, ago: last.timeKnown === false ? t("on", { date: fmt(last.day) }) : ago(today - last.day) }));
    put("#s", fmt(last.day) + stop + t(ok ? "ok" : "rep", { v }) + (last.some && !ok ? (stop === "。" ? "" : " ") + t("some") + stop.trim() : ""));
    $("#siOk").toggleAttribute("hidden", !ok);
    $("#siRep").toggleAttribute("hidden", ok);

    $("#dh").textContent = fmt(last.day, { month: "long", day: "numeric", year: "numeric" });
    const textLang = last.text[L.code] ? L.code : L.code === "zh-Hans" && last.text.zh ? "zh" : "en";
    $("#dt").textContent = last.text[textLang];
    $("#dt").lang = known(textLang).html;
    $("#dn").hidden = textLang === L.code;
    if (textLang !== L.code) $("#dn").textContent = t("noteLang", { lang: new Intl.DisplayNames(L.locale, { type: "language" }).of(known(textLang).html) });
    const src = /^https:\/\//.test(last.source || "") ? last.source : "";
    $("#ds").hidden = !src;
    if (src) $("#ds").href = src;

    $("#l").replaceChildren(...list.slice(0, 4).map((r) => {
      const li = el("li"), row = el("div", "row"), d = el("div"), time = el("time", "", fmt(r.day));
      time.dateTime = r.timeKnown === false ? r.at.slice(0, 10) : r.at;
      d.append(el("b", "", t(r.kind === "banked" ? "kBanked" : "kFull")), time);
      if (r.some) d.append(el("span", "sec sub", t("some")));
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
    const from = phone.matches ? start + (WEEKS - PHONE_WEEKS) * 7 : start; // phones show fewer weeks: describe what is visible
    grid.setAttribute("aria-label", t("calAria", { n: list.filter((r) => r.day >= from).length, name, date: fmt(from), last: fmt(last.day) }));

    const uniq = [...new Set(list.map((r) => r.day))].sort((a, b) => a - b);
    const gaps = uniq.slice(1).map((d, i) => d - uniq[i]).sort((a, b) => a - b);
    const stats = [[t("since", { month: fmt(first.day, { month: "long" }) }), new Intl.NumberFormat(L.locale).format(list.length)]];
    if (gaps.length) stats.push([t("typical"), days(gaps[Math.floor(gaps.length / 2)])], [t("longest"), days(gaps[gaps.length - 1])]);
    $("#f").replaceChildren(...stats.map(([a, b]) => { const d = el("div"); d.append(el("dt", "", a), el("dd", "", b)); return d; }));
    $("#why").hidden = false;
  }

  // Nothing to show for the chosen service: clear everything that could still belong to the other one.
  function blank(message) {
    put("#h", t("title"));
    put("#s", message);
    $("#siOk").setAttribute("hidden", "");
    $("#siRep").setAttribute("hidden", "");
    $("#why").hidden = true;
    if ($("#d").open) $("#d").close();
    ["#l", "#g", "#f"].forEach((s) => $(s).replaceChildren());
    $("#g").removeAttribute("aria-label");
  }

  const buttons = [...document.querySelectorAll(".seg button")];
  const current = () => buttons.find((b) => b.getAttribute("aria-pressed") === "true").dataset.p;
  buttons.forEach((b, i) => b.addEventListener("click", () => {
    buttons.forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
    b.parentNode.dataset.i = i;
    draw();
  }));
  $("#why").addEventListener("click", () => $("#d").showModal());
  $("#close").addEventListener("click", () => $("#d").close());
  // A tap on the dimmed area closes the sheet too.
  $("#d").addEventListener("click", (e) => { if (e.target === $("#d")) $("#d").close(); });
  phone.addEventListener("change", draw);

  // ---------- loading ----------
  const STALE = 10 * 60e3;
  function load() {
    loadedAt = Date.now();
    return fetch(new URL("data/resets.json", BASE)).then((r) => { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then((j) => { data = C.read(j); failed = false; }).catch(() => { failed = !data; }) // a failed refresh keeps what is already shown
      .then(draw);
  }
  // A page left open stays right: new data when it is looked at again, and a new "today" at midnight.
  const refresh = () => { if (document.hidden) return; if (Date.now() - loadedAt > STALE) load(); else draw(); };
  document.addEventListener("visibilitychange", refresh);
  setInterval(refresh, STALE + 1000);
  (function midnight() { setTimeout(() => { draw(); midnight(); }, C.untilMidnight(new Date()) + 1000); })();
  draw();
  load();
})();
