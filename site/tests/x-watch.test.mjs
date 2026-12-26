import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { confirm, deadline, judge, merge, postIds, postText, postTime, publish, run, scan, HANDLES } from "../../scripts/x-watch.mjs";

// The two posts of 25 Dec 2026.
const FIRST = "2136547424890200433", SECOND = "2136595292728484104";
const TEXT = { [FIRST]: "Reset lands before 1pm PST today. Hope you have a fabulous day.", [SECOND]: "Mostly propagated. Second reset landing tomorrow by 4pm PST. Enjoy the holidays." };
const NOW = Date.parse("2026-12-26T00:00:00Z");
// What X's oEmbed answered on 26 Dec, with the parts that matter replaceable.
const answer = (id, text = TEXT[id], who = "thsottiaux") => ({ url: `https://x.com/${who}/status/${id}`, author_name: "Tibo", author_url: `https://x.com/${who}`,
  html: `<blockquote class="twitter-tweet" data-dnt="true"><p lang="en" dir="ltr">${text}</p>&mdash; Tibo (@${who}) <a href="https://x.com/${who}/status/${id}?ref_src=twsrc%5Etfw">December 25, 2026</a></blockquote>\n\n` });
const iso = (ms) => ms === null ? null : new Date(ms).toISOString();

test("the two real posts give their time and their deadline", () => {
  assert.equal(iso(postTime(FIRST)).slice(0, 19), "2026-12-25T19:39:35");
  assert.equal(iso(deadline(TEXT[FIRST], postTime(FIRST))), "2026-12-25T21:00:00.000Z");
  assert.equal(iso(deadline(TEXT[SECOND], postTime(SECOND))), "2026-12-27T00:00:00.000Z");
  assert.deepEqual(judge("thsottiaux", SECOND, TEXT[SECOND]).notice, { provider: "chatgpt", product: "Codex", announced: "2026-12-25T22:49:48Z", by: "2026-12-27T00:00:00Z", source: `https://x.com/thsottiaux/status/${SECOND}`, sourceHandle: "@thsottiaux" });
});

test("deadlines follow the named zone, the weekday and summer time", () => {
  const at = (s, posted) => iso(deadline(s, Date.parse(posted)));
  assert.equal(at("Reset lands by 4:30 pm PT today", "2026-07-01T18:00:00Z"), "2026-07-01T23:30:00.000Z");
  assert.equal(at("Reset lands by 4:30 pm PDT today", "2026-07-01T18:00:00Z"), "2026-07-01T23:30:00.000Z");
  assert.equal(at("Codex usage limit resets are rolling out by 12am UTC Monday.", "2026-12-26T06:00:00Z"), "2026-12-28T00:00:00.000Z");
  assert.equal(at("We will reset all Codex usage limits by 5pm PST tomorrow!", "2026-12-26T05:00:00Z"), "2026-12-27T01:00:00.000Z", "tomorrow is counted from the day in California");
});

test("a zone that does not fit, or a time that the clock skips or repeats, gives no deadline", () => {
  const at = (s, posted) => deadline(s, Date.parse(posted));
  assert.equal(at("Reset lands by 4pm PST today", "2026-07-01T18:00:00Z"), null, "PST in July");
  assert.equal(at("Reset lands by 4pm EDT today", "2026-12-26T16:00:00Z"), null, "EDT in December");
  assert.equal(at("Reset lands by 2:30am PT tomorrow", "2026-03-07T20:00:00Z"), null, "skipped");
  assert.equal(at("Reset lands by 1:30am PT tomorrow", "2026-10-31T20:00:00Z"), null, "shown twice");
  for (const z of ["UTC+8", "GMT-5", "UTC +8", "CST", ""]) assert.equal(at(`Reset lands by 4pm ${z} tomorrow`, "2026-12-26T06:00:00Z"), null, z);
});

test("a post becomes a notice only when every sentence is understood", () => {
  for (const s of ["Resets are coming soon.", "Reset by 4pm PST", "Will we reset by 4pm PST today?", "We will not reset by 4pm PST today.", "We won’t reset by 4pm PST today.", "Reset landed before 1pm PST today.", "Your limit resets by 4pm PST today.",
    "If all goes well we reset by 4pm PST tomorrow.", "Reset lands by 4pm PST tomorrow or by 6pm PST Sunday.", "Reset lands by 4pm PST tomorrow. Reset lands by 6pm PST tomorrow.", "The fix ships by 4pm PST today. No reset.", "Reset lands by 25pm PST tomorrow", "Reset lands by 1am PST today",
    "My limit resets by 4pm PST tomorrow.", "Please reset passwords by 4pm PST tomorrow.", "Reset lands by 4pm PST tomorrow for Pro only.", "Reset lands by 4pm PST tomorrow. This is false.", "Reset lands by 4pm PST tomorrow. Pro only.",
    "Will the reset land by 4pm PST tomorrow", "Reset lands by 4pm PST tomorrow?", "“Reset lands by 4pm PST tomorrow”", "Someone said: reset lands by 4pm PST tomorrow", "Reset lands by 4pm PST tomorrow if tests pass.", "Reset might land by 4pm PST tomorrow.",
    "Sora reset lands by 4pm PST tomorrow.", "Claude reset lands by 4pm PST tomorrow.", "Not true:\nReset lands by 4pm PST tomorrow.",
    "Reset lands by 4pm PST tomorrow❓", "Reset lands by 4pm PST tomorrow 🤡", "❌ Reset lands by 4pm PST tomorrow", "Reset lands by 4pm PST tomorrow #ProOnly", "Reset lands by 4pm PST tomorrow https://t.co/a", "@someone Reset lands by 4pm PST tomorrow"]) {
    const j = judge("thsottiaux", SECOND, s);
    assert.ok(j.review && !j.notice, s);
  }
  assert.equal(judge("thsottiaux", SECOND, "Good morning"), null);
  assert.equal(judge("claudedevs", SECOND, "Claude reset lands by 4pm PST tomorrow for everyone.").notice.product, "Claude");
});

test("only recent posts of listed accounts are read, and X must name the same author", () => {
  const page = `<a href="https://x.com/thsottiaux/status/${SECOND}"> "https:\\/\\/twitter.com\\/thsottiaux\\/status\\/${FIRST}" https://x.com/someone/status/${FIRST} https://x.com/constructor/status/${FIRST} https://x.com/OpenAIDevs/status/2000000000000000000`;
  assert.deepEqual([...postIds(page, NOW)].sort(), [`thsottiaux/${FIRST}`, `thsottiaux/${SECOND}`]);
  assert.deepEqual([...postIds(`x.com/openaidevs/status/${SECOND} x.com/thsottiaux/status/${SECOND}`, NOW)].length, 2, "X decides whose post it is");
  assert.equal(postText(answer(SECOND), "thsottiaux", SECOND), TEXT[SECOND]);
  assert.equal(postText(answer(SECOND, undefined, "faker"), "thsottiaux", SECOND), null);
  assert.equal(postText(answer(FIRST), "thsottiaux", SECOND), null);
  const good = answer(SECOND), a = (o) => postText({ ...good, ...o }, "thsottiaux", SECOND);
  for (const o of [{ url: undefined }, { author_url: "https://x.com/faker" }, { author_url: undefined }, { url: good.url.replace("x.com", "x.com.evil.test") }, { html: undefined }, { html: `<p>Reset</p>${good.html}` },
    { html: good.html.replace(`status/${SECOND}`, `status/${FIRST}`) }, { html: good.html.replace("blockquote class", "div class") }]) assert.equal(a(o), null, JSON.stringify(o));
  assert.equal(postText(null, "thsottiaux", SECOND), null);
  assert.equal(a({ html: good.html.replace("(@thsottiaux)", "(@other)") }), null, "the name shown is another one");
  assert.equal(a({ html: good.html.replace("</p>", ' <a href="https://x.com/hashtag/ProOnly">#ProOnly</a></p>') }), TEXT[SECOND] + " [#ProOnly](https://x.com/hashtag/ProOnly)", "a linked word is kept");
  for (const extra of ['<img alt="❓">', '<a href="https://example.com/terms">🎉</a>', '<a href="https://example.com/">https://t.co/a1</a>', "<s>x</s>", "<!-- not true -->", "<b>", "&#10067;", "&zwj;"]) {
    const j = judge("thsottiaux", SECOND, a({ html: good.html.replace("</p>", ` ${extra}</p>`) }));
    assert.ok(j.review && !j.notice, extra);
  }
  assert.ok(judge("thsottiaux", SECOND, TEXT[SECOND] + " 🎉").notice, "a decoration changes nothing");
});

test("a scan reads each post once, and tries again after a passing failure", async () => {
  const state = { seen: {} };
  let down = true;
  const get = async (url) => {
    if (!url.includes("oembed")) { if (url.includes("codexradar")) return `https://x.com/thsottiaux/status/${SECOND} https://x.com/thsottiaux/status/${FIRST}`; throw new Error("HTTP 500"); }
    if (url.includes(FIRST)) throw Object.assign(new Error("HTTP 404"), { status: 404 });
    if (down) throw new Error("timeout");
    return JSON.stringify(answer(SECOND));
  };
  const one = await scan(state, NOW, get);
  assert.deepEqual([one.pages, one.notices.length, Object.keys(state.seen)], [1, 0, [`thsottiaux/${FIRST}`]]);
  down = false;
  assert.equal((await scan(state, NOW, get)).notices[0].by, "2026-12-27T00:00:00Z");
  assert.equal((await scan(state, NOW, get)).notices.length, 0);
});

test("a link at the end is let through only when it quotes the account's own understood promise", async () => {
  const see = async (to, quoted) => {
    const get = async (url) => {
      if (url === "https://t.co/a1") return to;
      if (!url.includes("oembed")) return `x.com/thsottiaux/status/${SECOND}`;
      return JSON.stringify(url.includes(FIRST) ? quoted ?? (() => { throw Object.assign(new Error("HTTP 404"), { status: 404 }); })() : answer(SECOND, TEXT[SECOND] + ' <a href="https://t.co/a1">https://t.co/a1</a>'));
    };
    const r = await scan({ seen: {} }, NOW, get);
    assert.deepEqual(r.errors, []);
    return [r.notices.length, r.review.length];
  };
  const own = `https://twitter.com/i/status/${FIRST}`; // as X answered on 26 Dec
  assert.deepEqual(await see(own, answer(FIRST)), [1, 0]);
  assert.deepEqual(await see(own, answer(FIRST, "Pro only.")), [0, 1]);
  assert.deepEqual(await see(own, answer(FIRST, undefined, "someone")), [0, 1]);
  assert.deepEqual(await see(own, null), [0, 1], "the quoted post is gone");
  assert.deepEqual(await see("https://openai.com/terms", answer(FIRST)), [0, 1]);
});

test("a repost is another account's words: never a notice, read once", async () => {
  const state = { seen: {} }, repost = { ...answer(SECOND), html: answer("2136595292728480000", TEXT[SECOND], "someone").html };
  const get = async (url) => url.includes("oembed") ? JSON.stringify(repost) : `x.com/thsottiaux/status/${SECOND}`;
  const r = await scan(state, NOW, get);
  assert.deepEqual([r.ok, r.notices, r.review, r.errors, Object.keys(state.seen).length], [true, [], [], [], 1]);
});

test("a scan is bounded, and only counts as good when X answers", async () => {
  const many = Array.from({ length: 60 }, (_, i) => String(BigInt(SECOND) + BigInt(i))).map((id) => `x.com/thsottiaux/status/${id}`).join(" ");
  let asked = 0, status = 403;
  const get = async (url) => { if (!url.includes("oembed")) return many; asked++; throw Object.assign(new Error(`HTTP ${status}`), { status }); };
  const state = { seen: {} }, r = await scan(state, NOW, get);
  assert.deepEqual([r.ok, asked, Object.keys(state.seen).length], [false, 40, 0], "a refusal is asked again");
  assert.match(r.errors[0], /only the newest 40/);
  status = 404;
  assert.equal((await scan(state, NOW, get)).ok, true);
  assert.equal(Object.keys(state.seen).length, 40);
  assert.equal((await scan({ seen: {} }, NOW, async () => { throw new Error("down"); })).ok, false);
  assert.equal((await scan({ seen: {} }, NOW, async (url) => url.includes("oembed") ? "{}" : many)).ok, false, "an empty answer is no answer");
  const waits = [];
  await scan({ seen: {} }, NOW, async (url, ms) => { waits.push(ms); return ""; });
  assert.ok(waits.length === 3 && waits.every((ms) => ms > 0 && ms <= 20e3), "every request has a time limit");
});

test("a waiting notice is asked again before it is published", async () => {
  const n = judge("thsottiaux", SECOND, TEXT[SECOND]).notice, ask = (f) => confirm([n], async () => f());
  assert.deepEqual(await ask(() => JSON.stringify(answer(SECOND))), { good: [n], gone: [], review: [] });
  assert.deepEqual((await ask(() => { throw Object.assign(new Error("HTTP 404"), { status: 404 }); })).gone, [n.source], "deleted");
  const changed = await ask(() => JSON.stringify(answer(SECOND, "No second reset after all.")));
  assert.deepEqual([changed.good, changed.gone, changed.review.length], [[], [n.source], 1], "corrected");
  assert.deepEqual(await ask(() => { throw new Error("timeout"); }), { good: [], gone: [], review: [] }, "unknown: neither published nor dropped");
});

test("a bad state file is left for a person to look at", async () => {
  const root = mkdtempSync(join(tmpdir(), "x-watch-state-")), path = join(root, "state.json");
  try {
    writeFileSync(path, "{ broken");
    await assert.rejects(run(path, null, NOW, async () => ""), SyntaxError);
    assert.equal(readFileSync(path, "utf8"), "{ broken");
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test("one run at a time uses a state file, and a crash leaves no lock", { skip: !existsSync("/usr/bin/lockf") && "needs macOS lockf" }, async () => {
  const root = mkdtempSync(join(tmpdir(), "x-watch-lock-")), path = join(root, "state.json"), script = decodeURIComponent(new URL("../../scripts/x-watch.mjs", import.meta.url).pathname);
  const start = () => { try { execFileSync(process.execPath, [script, "--state", path], { stdio: "ignore", env: { PATH: process.env.PATH }, timeout: 60e3 }); return 0; } catch (e) { return e.status; } };
  writeFileSync(path, "{ broken"); // a run that gets the lock stops here with 1, before any request matters
  const holder = spawn("/usr/bin/lockf", ["-k", path + ".lock", "/bin/sh", "-c", "echo held; exec sleep 60"], { stdio: ["ignore", "pipe", "ignore"], detached: true });
  try {
    await new Promise((ok) => holder.stdout.once("data", ok));
    assert.equal(start(), 75);
    process.kill(-holder.pid, "SIGKILL");
    await new Promise((ok) => holder.once("close", ok));
    assert.equal(start(), 1, "the lock went with its owner");
  } finally { try { process.kill(-holder.pid, "SIGKILL"); } catch {} rmSync(root, { recursive: true, force: true }); }
});

test("the page and the scan list the same accounts", () => {
  const w = {}; new Function("window", readFileSync(new URL("../assets/home-core.js", import.meta.url), "utf8"))(w);
  assert.deepEqual(w.AQW_HOME.VOICES, Object.fromEntries(Object.entries(HANDLES).map(([h, [p]]) => [h, p])));
});

test("a publish changes only notices.json, adds a notice once, and never forces", async () => {
  const root = mkdtempSync(join(tmpdir(), "x-watch-test-")), origin = join(root, "o.git"), work = join(root, "w");
  const vars = { GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" }, before = { ...process.env };
  Object.assign(process.env, vars);
  const git = (cwd, ...a) => execFileSync("git", a, { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  const notice = (id) => judge("thsottiaux", id, TEXT[id]).notice;
  try {
    git(root, "init", "--bare", "-b", "main", origin); git(root, "clone", origin, work);
    writeFileSync(join(work, "other"), "x"); git(work, "add", "other"); git(work, "commit", "-m", "a"); git(work, "push", "origin", "HEAD:main");
    assert.throws(() => publish(work, [notice(SECOND)], NOW), /not on main yet/);
    mkdirSync(join(work, "site/data"), { recursive: true });
    writeFileSync(join(work, "site/data/notices.json"), JSON.stringify({ note: "n", notices: [{ ...notice(FIRST), by: "2026-12-20T00:00:00Z" }] }));
    mkdirSync(join(work, "site/assets")); writeFileSync(join(work, "site/assets/home-core.js"), readFileSync(new URL("../assets/home-core.js", import.meta.url)));
    git(work, "add", "site"); git(work, "commit", "-m", "b"); git(work, "push", "origin", "HEAD:main");
    const base = git(origin, "rev-parse", "main");
    writeFileSync(join(work, "other"), "local edit");
    assert.throws(() => publish(work, [{ ...notice(SECOND), product: "Claude" }], NOW), /does not fit/);
    assert.match(publish(work, [notice(FIRST), notice(SECOND)], NOW), /^published/);
    assert.equal(git(origin, "rev-parse", "main~1"), base);
    assert.equal(git(origin, "diff", "--name-only", base, "main"), "site/data/notices.json");
    const live = JSON.parse(git(origin, "show", "main:site/data/notices.json"));
    assert.deepEqual([live.note, live.notices.map((n) => n.source)], ["n", [notice(SECOND).source]], "old and overdue ones are not kept or added");
    assert.equal(publish(work, [notice(SECOND)], NOW), "nothing new for the site");
    assert.equal(merge(live, [notice(SECOND)], NOW), null);
    assert.equal(git(work, "for-each-ref", "refs/x-watch"), "");
    // Published once, then taken off the site by a person: later runs leave it off.
    git(work, "checkout", "--", "other"); git(work, "pull", "origin", "main");
    const path = join(root, "state.json"), get = async (url) => url.includes("oembed") ? JSON.stringify(answer(url.includes(FIRST) ? FIRST : SECOND)) : `x.com/thsottiaux/status/${SECOND}`;
    const put = (m) => { writeFileSync(join(work, "site/data/notices.json"), JSON.stringify({ notices: [] })); git(work, "commit", "-am", m); git(work, "push", "origin", "HEAD:main"); };
    put("c");
    assert.equal(await run(path, work, NOW, get), 0);
    assert.equal(JSON.parse(git(origin, "show", "main:site/data/notices.json")).notices.length, 1);
    git(work, "pull", "origin", "main"); put("withdrawn");
    assert.equal(await run(path, work, NOW, get), 0);
    assert.equal(JSON.parse(git(origin, "show", "main:site/data/notices.json")).notices.length, 0);
  } finally {
    for (const k of Object.keys(vars)) if (k in before) process.env[k] = before[k]; else delete process.env[k];
    rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
});
