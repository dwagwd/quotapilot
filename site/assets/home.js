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
  const WEEKS = 16;
  const stop = /^(zh|ja)/.test(L.html) ? "。" : ". ";
  let data = null, notices = null, failed = false, loadedAt = 0;
  // Writes only real changes, so a refresh in the background is not read out again.
  const put = (e, text) => { if (e.textContent !== text) e.textContent = text; };
  const cards = [...document.querySelectorAll("[data-card]")];
  const listOf = (p) => (data ? C.past(data, p, new Date()) : []);
  const lines = (r, date, v) => C.lines(r, t, L.html, date, v, C.moment(L.html));
  const proof = (r, v) => lines(r, "", v).proof;

  function draw() {
    if (data || failed) document.documentElement.classList.remove("wait");
    cards.forEach(drawCard);
    atDeadline();
    if ($("#d").open) fillSheet($("#d").dataset.p);
  }

  function drawCard(card) {
    const p = card.dataset.card, [name, v] = NAMES[p], list = listOf(p), today = C.localDay(new Date());
    const at = (s) => card.querySelector(s), big = at(".n");
    at(".info").hidden = !list.length;
    if (p === "chatgpt") calendar(list, name, today);
    // Until the data is here, the date written into the page by home-cards.mjs stays. If loading fails it is still the last known answer.
    if (!data && big.textContent) {
      const note = at(".stale");
      if (failed && !note) at(".live").append(el("p", "stale", t("fail")));
      return;
    }
    if (at(".stale")) at(".stale").remove();
    announce(at(".live"), C.notice(notices, list, p, new Date()));
    if (!list.length) {
      put(at(".vh"), "");
      put(big, "");
      put(at(".what"), !data && !failed ? t("loading") : failed ? t("fail") : t("none", { name }));
      return put(at(".proof"), "");
    }
    const last = list[0], n = today - last.day;
    // With only a date known, "2 days ago" would claim more than the source says.
    const dated = last.timeKnown === false;
    const parts = dated ? [{ type: "literal", value: fmt(last.day, { month: "short", day: "numeric" }) }] : new Intl.RelativeTimeFormat(L.locale, { numeric: n < 2 ? "auto" : "always" }).formatToParts(-n, "day");
    put(at(".vh"), t(C.headline(last), { name, ago: dated ? t("on", { date: fmt(last.day) }) : ago(n) }));
    if (big.textContent !== parts.map((x) => x.value).join("")) big.replaceChildren(...parts.map((x) => (x.type === "literal" ? el("small", "", x.value) : document.createTextNode(x.value))));
    big.classList.toggle("word", parts.every((x) => x.type === "literal"));
    const text = lines(last, dated ? "" : fmt(last.day), v);
    put(at(".what"), text.what);
    put(at(".proof"), text.proof);
  }

  // The line about an announced reset, with the post it comes from.
  function announce(live, n) {
    const old = live.querySelector(".next");
    if (!n) {
      const focused = old && old.contains(document.activeElement);
      if (old) old.remove();
      if (focused) live.closest("[data-card]").querySelector(".info").focus(); // keyboard and VoiceOver users keep their place
      return;
    }
    const line = old || el("p", "next");
    if (!old) {
      const a = el("a", "txt", t("open"));
      a.target = "_blank"; a.rel = "noopener";
      line.append(el("span"), " ", a);
    }
    const date = C.moment(L.html)(n.by), a = line.querySelector("a");
    put(line.querySelector("span"), n.late ? t("late", { date }) : t("next", { date }));
    if (a.href !== n.source) a.href = n.source;
    if (!old) live.append(line); // complete when it appears, so it is read out once
  }

  function calendar(list, name, today) {
    const grid = $("#g");
    if (!list.length) { grid.replaceChildren(); return grid.removeAttribute("aria-label"); }
    const marks = new Map();
    list.forEach((r) => { if (marks.get(r.day) !== "full") marks.set(r.day, r.kind === "banked" ? "banked" : "full"); });
    const start = today - new Date(today * DAY).getUTCDay() - (WEEKS - 1) * 7;
    grid.replaceChildren(...Array.from({ length: WEEKS * 7 }, (_, i) => {
      const day = start + i, kind = marks.get(day), c = el("i", [kind, day > today ? "off" : ""].filter(Boolean).join(" "));
      c.title = fmt(day) + (kind ? ": " + t(kind === "full" ? "kFull" : "kBanked") : "");
      return c;
    }));
    grid.setAttribute("aria-label", t("calAria", { n: list.filter((r) => r.day >= start).length, name, date: fmt(start), last: fmt(list[0].day) }));
  }

  // The sheet behind a card's info button: the latest reset, its source, the usual gap and the ones before it.
  function fillSheet(p) {
    const [name, v, slug] = NAMES[p], list = listOf(p);
    if (!list.length) return $("#d").close();
    const last = list[0], first = list[list.length - 1];
    put($("#dh"), t("cal", { name }));
    put($("#dd"), fmt(last.day, { month: "long", day: "numeric", year: "numeric" }) + stop + proof(last, v));
    const textLang = last.text[L.code] ? L.code : L.code === "zh-Hans" && last.text.zh ? "zh" : "en";
    put($("#dt"), last.text[textLang]);
    $("#dt").lang = known(textLang).html;
    $("#dn").hidden = textLang === L.code;
    if (textLang !== L.code) put($("#dn"), t("noteLang", { lang: new Intl.DisplayNames(L.locale, { type: "language" }).of(known(textLang).html) }));
    const src = /^https:\/\//.test(last.source || "") ? last.source : "";
    $("#ds").hidden = !src;
    if (src) $("#ds").href = src;

    $("#l").replaceChildren(...list.slice(0, 4).map((r) => {
      const li = el("li", "row"), d = el("div"), time = el("time", "", fmt(r.day));
      time.dateTime = r.timeKnown === false ? r.at.slice(0, 10) : r.at;
      d.append(el("b", "", t(r.kind === "banked" ? "kBanked" : "kFull")), time);
      if (r.some) d.append(el("span", "sec sub", t("some")));
      li.append(el("i", "m " + (r.kind === "banked" ? "banked" : "full")), d, el("span", "sec sub", t(r.confidence === "official" ? "tOk" : "tRep")));
      return li;
    }));
    const uniq = [...new Set(list.map((r) => r.day))].sort((a, b) => a - b);
    const gaps = uniq.slice(1).map((d, i) => d - uniq[i]).sort((a, b) => a - b);
    const stats = [[t("since", { month: fmt(first.day, { month: "long" }) }), new Intl.NumberFormat(L.locale).format(list.length)]];
    if (gaps.length) stats.push([t("typical"), days(gaps[Math.floor(gaps.length / 2)])], [t("longest"), days(gaps[gaps.length - 1])]);
    $("#f").replaceChildren(...stats.map(([a, b]) => { const d = el("div"); d.append(el("dt", "", a), el("dd", "", b)); return d; }));
    const all = $("#all");
    put(all, t("all", { name }));
    all.href = all.getAttribute("href").replace(/[^/]*$/, slug);
  }

  document.querySelectorAll(".info").forEach((b) => {
    b.setAttribute("aria-label", NAMES[b.dataset.p][0] + ": " + t("why"));
    b.addEventListener("click", () => { const d = $("#d"); d.dataset.p = b.dataset.p; fillSheet(b.dataset.p); d.showModal(); d.scrollTop = 0; });
  });
  $("#close").addEventListener("click", () => $("#d").close());
  // A tap on the dimmed area closes the sheet too.
  $("#d").addEventListener("click", (e) => { if (e.target === $("#d")) $("#d").close(); });

  // ---------- loading ----------
  const STALE = 10 * 60e3, PATIENCE = 15e3;
  let turn = 0;
  function load() {
    const mine = ++turn, stopper = new AbortController(), timer = setTimeout(() => stopper.abort(), PATIENCE);
    loadedAt = Date.now();
    // Announcements are an extra: they never hold up the resets, and without a new answer the page keeps the ones it has.
    fetch(new URL("data/notices.json", BASE), { signal: AbortSignal.timeout(PATIENCE) }).then((r) => { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then((j) => { if (mine === turn) { notices = j; if (data) draw(); } }).catch(() => {});
    return fetch(new URL("data/resets.json", BASE), { signal: stopper.signal }).then((r) => { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then((j) => { const next = C.read(j); if (mine === turn) { data = next; failed = false; } }) // only the newest request may answer
      .catch(() => { if (mine === turn) { failed = !data; loadedAt = 0; setTimeout(() => { if (!loadedAt) refresh(); }, 30e3); } }) // a failed refresh keeps what is shown and is tried again soon
      .then(() => { clearTimeout(timer); if (mine === turn) draw(); });
  }
  // A page left open stays right: new data when it is looked at again, and a new "today" at midnight.
  const refresh = () => { if (document.hidden) return; if (Date.now() - loadedAt > STALE) load(); else draw(); };
  document.addEventListener("visibilitychange", refresh);
  window.addEventListener("online", () => { if (!loadedAt) load(); });
  setInterval(refresh, STALE + 1000);
  // The card stops saying "use it by" the moment the offer is over, and "announced" the moment that is due.
  let due;
  function atDeadline() {
    clearTimeout(due);
    const left = cards.flatMap((c) => { const p = c.dataset.card, list = listOf(p), n = C.notice(notices, list, p, new Date()); return [(list[0] || {}).end, n && n.by, n && n.by + DAY]; }).map((ms) => ms - Date.now()).filter((ms) => ms > 0);
    if (left.length) due = setTimeout(draw, Math.min(...left, 864e5) + 500); // a day at most: longer timers overflow
  }
  (function midnight() { setTimeout(() => { draw(); midnight(); }, C.untilMidnight(new Date()) + 1000); })();
  draw();
  load();
})();
