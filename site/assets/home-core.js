// Home page rules without any page access, so tests can run them (tests/home-core.test.mjs): old addresses, which resets count, and on which day.
(function (root) {
  "use strict";
  const DAY = 864e5;

  // ---------- addresses ----------
  // The calculators, community data, install box, sources and the detailed reset history moved to /tools/.
  const MOVED = ["install", "quotapilot", "features", "glance", "plans", "community", "report", "changes", "calculator", "partners", "sources", "resets", "hero", "sponsor"];
  function fragment(hash) {
    const raw = String(hash || "").replace(/^#/, "");
    try { return decodeURIComponent(raw); } catch (e) { return raw; } // malformed encoding: match it as written
  }
  // Where this visit should go instead, relative to the site root, or null to stay. One step, so nothing gets lost between redirects.
  // ?lang= wins; a saved choice only applies to the address without a language of its own.
  function destination(langs, page, at, saved) {
    const known = (c) => langs.find((l) => l.code === c);
    const q = new URLSearchParams(at.search || "");
    const asked = known(q.get("lang"));
    const want = asked || (page.path === "" ? known(saved) : null) || page;
    const tools = MOVED.includes(fragment(at.hash)) || q.get("demo") === "1";
    if (want === page && !tools) return null;
    // The English address has no language in it, so an explicit choice has to travel along or a saved language would override it.
    if (!(asked && want.path === "")) q.delete("lang");
    const rest = q.toString();
    return want.path + (tools ? "tools/" : "") + (rest ? "?" + rest : "") + (at.hash || "");
  }

  // ---------- resets ----------
  const localDay = (d) => Math.floor(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / DAY);
  // A reset with a known time belongs to the visitor's day. With only a date known it keeps the date that was reported.
  const dayOf = (r) => (r.timeKnown === false ? Math.floor(Date.parse(r.at) / DAY) : localDay(new Date(r.at)));

  // Resets that reached only part of the subscribers, from the wording of the source. A preview has a product name of its own.
  const EVERYONE = ["Codex", "Claude", "Codex + ChatGPT Work"];
  const LIMITED_AT = ["2026-06-19T02:50:28Z", "2026-04-16T20:02:04Z", "2026-09-04T20:08:45Z"];
  const limited = (r) => LIMITED_AT.includes(r.at) || (!!r.product && !EVERYONE.includes(r.product));

  const valid = (r) => !!r && typeof r === "object" && (r.provider === "chatgpt" || r.provider === "claude") && Number.isFinite(Date.parse(r.at)) && !!r.text && typeof r.text.en === "string";
  // The usable records of a loaded file. Throws when the file is not reset data at all.
  function read(json) {
    if (!json || !Array.isArray(json.resets)) throw new Error("no reset list");
    const ok = json.resets.filter(valid);
    if (json.resets.length && !ok.length) throw new Error("no readable resets");
    return ok;
  }
  // One provider's resets that have happened, newest first. A timed one counts from its moment on;
  // a date-only one from the start of that date where the visitor is, so headline, list and calendar always agree.
  function past(data, provider, now) {
    const today = localDay(now);
    return data.filter((r) => r.provider === provider).map((r) => Object.assign({}, r, { day: dayOf(r), some: limited(r) }))
      .filter((r) => (r.timeKnown === false ? r.day <= today : Date.parse(r.at) <= now.getTime()))
      .sort((a, b) => b.day - a.day || Date.parse(b.at) - Date.parse(a.at));
  }
  // Which headline is true for a reset: reported ones never read as fact, limited ones never read as everyone's.
  const headline = (r) => (r.kind === "banked" ? "banked" : "full") + (r.confidence !== "official" ? "Rep" : r.some ? "Some" : "");
  // The two lines under a reset's date. t: home text by short key; date: the day written out, or "" when it is already the headline.
  function lines(r, t, lang, date, vendor) {
    const wide = /^(zh|ja)/.test(lang), stop = wide ? "。" : ". ";
    return {
      what: (date ? date + stop : "") + t(r.kind === "banked" ? "kBanked" : "kFull"),
      proof: t(r.confidence === "official" ? "ok" : "rep", { v: vendor }) + (r.some && r.confidence !== "official" ? (wide ? "" : " ") + t("some") + stop.trim() : "")
    };
  }
  // Milliseconds until the visitor's next midnight.
  const untilMidnight = (now) => new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1).getTime() - now.getTime();

  root.AQW_HOME = { DAY, MOVED, destination, localDay, dayOf, limited, read, past, headline, lines, untilMidnight };
})(typeof window !== "undefined" ? window : globalThis);
