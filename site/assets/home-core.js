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
  // Reviewed by hand; the wording check catches later records until somebody adds them here.
  const LIMITED_AT = ["2026-06-19T02:50:28Z", "2026-04-16T20:02:04Z", "2026-09-04T20:08:45Z", "2026-11-09T19:04:19Z", "2026-11-24T18:43:00Z", "2026-12-21T19:45:12Z"];
  const LIMITED_TEXT = /\b(affected (users|subscribers)|some (users|subscribers)|waitlist|started before|business teams)\b/i;
  const limited = (r) => LIMITED_AT.includes(r.at) || (!!r.product && !EVERYONE.includes(r.product)) || LIMITED_TEXT.test(r.text.en);
  // Saved resets that run out, by the time of the reset they belong to (the deadline is in the source's text).
  const USE_BY = { "2026-12-21T19:45:12Z": "2026-12-25T07:59:00Z", "2026-11-10T21:59:58Z": "2026-12-10T22:00:00Z" };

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
  // utc: count days in UTC, so a page built anywhere in the world comes out the same.
  function past(data, provider, now, utc) {
    const day = (d) => (utc ? Math.floor(d.getTime() / DAY) : localDay(d)), today = day(now);
    return data.filter((r) => r.provider === provider)
      .map((r) => { const end = USE_BY[r.at]; return Object.assign({}, r, { day: utc ? day(new Date(r.at)) : dayOf(r), some: limited(r) }, end ? { end: Date.parse(end), ended: Date.parse(end) <= now.getTime() } : {}); })
      .filter((r) => (r.timeKnown === false ? r.day <= today : Date.parse(r.at) <= now.getTime()))
      .sort((a, b) => b.day - a.day || Date.parse(b.at) - Date.parse(a.at));
  }
  // Accounts whose posts count as the vendor's word; the same list as in scripts/x-watch.mjs.
  const VOICES = { thsottiaux: "chatgpt", openaidevs: "chatgpt", claudedevs: "claude", lydiahallie: "claude" };
  const PRODUCT = { chatgpt: "Codex", claude: "Claude" };
  // A record of data/notices.json as { provider, source, announced, by } in ms, or null when any part of it is not usable.
  function announced(n) {
    if (!n || ![n.source, n.announced, n.by].every((v) => typeof v === "string")) return null;
    const who = /^https:\/\/x\.com\/(\w+)\/status\/\d+$/.exec(n.source), a = Date.parse(n.announced), by = Date.parse(n.by);
    return who && VOICES[who[1].toLowerCase()] === n.provider && n.product === PRODUCT[n.provider] && n.sourceHandle === "@" + who[1] && n.provider && by > a && by - a <= 8 * DAY ? { provider: n.provider, source: n.source, announced: a, by } : null;
  }
  // The announced reset that is not on record yet: the one due first, or one that is overdue by less than a day.
  // list: the provider's past(); a later reset for everyone settles the announcement.
  function notice(json, list, provider, now) {
    const ms = now.getTime();
    const open = (json && Array.isArray(json.notices) ? json.notices : []).map(announced)
      .filter((n) => n && n.provider === provider && n.announced <= ms && ms < n.by + DAY && !list.some((r) => !r.some && Date.parse(r.at) > n.announced))
      .map((n) => ({ ...n, late: n.by <= ms }))
      .sort((a, b) => a.by - b.by);
    return open.find((n) => !n.late) || open.pop() || null;
  }
  // Which headline is true for a reset: reported ones never read as fact, limited ones never read as everyone's.
  const headline = (r) => (r.kind === "banked" ? "banked" : "full") + (r.confidence !== "official" ? "Rep" : r.some ? "Some" : "");
  // "December 25 at 3:59 PM GMT+8": the zone is part of it, because a deadline without one can be read hours wrong.
  const moment = (lang, timeZone) => { const f = new Intl.DateTimeFormat(lang, { timeZone, month: "long", day: "numeric", hour: "numeric", minute: "2-digit", timeZoneName: "short" }); return (ms) => f.format(ms).replace(/\[(.+?)\]/, "$1"); }; // zh-Hant puts the zone in brackets
  // The two lines under a reset's date. t: home text by short key; date: the day written out, or "" when it is already the headline;
  // write: turns a moment into a date with its time and zone. Who got it and until when belong to the answer, so they are never left to the details.
  function lines(r, t, lang, date, vendor, write) {
    const wide = /^(zh|ja)/.test(lang), stop = wide ? "。" : ". ";
    return {
      what: (date ? date + stop : "") + t(r.kind === "banked" ? "kBanked" : "kFull"),
      proof: [r.some ? t("some") + stop.trim() : "", r.end ? t(r.ended ? "ended" : "useBy", { date: write(r.end) }) : "", t(r.confidence === "official" ? "ok" : "rep", { v: vendor })].filter(Boolean).join(wide ? "" : " ")
    };
  }
  // Milliseconds until the visitor's next midnight.
  const untilMidnight = (now) => new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1).getTime() - now.getTime();

  root.AQW_HOME = { moment, DAY, MOVED, destination, localDay, dayOf, limited, read, past, VOICES, announced, notice, headline, lines, untilMidnight };
})(typeof window !== "undefined" ? window : globalThis);
