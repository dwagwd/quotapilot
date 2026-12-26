import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { deadline, judge, merge, postIds, postText, postTime, publish, scan } from "../../scripts/x-watch.mjs";

// The two posts of 25 Dec 2026.
const FIRST = "2136547424890200433", SECOND = "2136595292728484104";
const TEXT = { [FIRST]: "Reset lands before 1pm PST today.", [SECOND]: "Mostly propagated. Second reset landing tomorrow by 4pm PST." };
const NOW = Date.parse("2026-12-26T00:00:00Z");
const answer = (id, text = TEXT[id], who = "thsottiaux") => ({ url: `https://x.com/${who}/status/${id}`, html: `<blockquote class="twitter-tweet"><p lang="en" dir="ltr">${text} <a href="https://t.co/a">pic</a></p>&mdash; Name</blockquote>` });
const iso = (ms) => ms === null ? null : new Date(ms).toISOString();

test("the two real posts give their time and their deadline", () => {
  assert.equal(iso(postTime(FIRST)).slice(0, 19), "2026-12-25T19:39:35");
  assert.equal(iso(deadline(TEXT[FIRST], postTime(FIRST))), "2026-12-25T21:00:00.000Z");
  assert.equal(iso(deadline(TEXT[SECOND], postTime(SECOND))), "2026-12-27T00:00:00.000Z");
  assert.deepEqual(judge("thsottiaux", SECOND, TEXT[SECOND]).notice, { provider: "chatgpt", product: "Codex", announced: "2026-12-25T22:49:48Z", by: "2026-12-27T00:00:00Z", source: `https://x.com/thsottiaux/status/${SECOND}`, sourceHandle: "@thsottiaux" });
});

test("deadlines follow the named zone, the weekday and summer time", () => {
  const at = (s, posted) => iso(deadline(s, Date.parse(posted)));
  assert.equal(at("Reset by 4:30 pm PT today", "2026-07-01T18:00:00Z"), "2026-07-01T23:30:00.000Z");
  assert.equal(at("Usage limits reset by 12am UTC Monday.", "2026-12-26T06:00:00Z"), "2026-12-28T00:00:00.000Z");
  assert.equal(at("Resets land by 5pm PST tomorrow!", "2026-12-26T05:00:00Z"), "2026-12-27T01:00:00.000Z", "tomorrow is counted from the day in California");
});

test("no notice without a clear promise to everyone", () => {
  for (const s of ["Resets are coming soon.", "Reset by 4pm PST", "Will we reset by 4pm PST today?", "We will not reset by 4pm PST today.", "We won’t reset by 4pm PST today.", "Reset landed before 1pm PST today.", "Your limit resets by 4pm PST today.",
    "If all goes well we reset by 4pm PST tomorrow.", "Reset by 4pm PST today or by 6pm PST tomorrow.", "The fix ships by 4pm PST today. No reset.", "Reset by 25pm PST today", "Reset by 1am PST today"]) assert.equal(deadline(s, postTime(SECOND)), null, s);
  assert.ok(judge("thsottiaux", SECOND, "Resets are coming soon.").review);
  assert.equal(judge("thsottiaux", SECOND, "Good morning"), null);
});

test("only recent posts of listed accounts are read, and X must name the same author", () => {
  const page = `<a href="https://x.com/thsottiaux/status/${SECOND}"> "https:\\/\\/twitter.com\\/thsottiaux\\/status\\/${FIRST}" https://x.com/someone/status/${FIRST} https://x.com/constructor/status/${FIRST} https://x.com/OpenAIDevs/status/2000000000000000000`;
  assert.deepEqual([...postIds(page, NOW).keys()].sort(), [FIRST, SECOND]);
  assert.equal(postText(answer(SECOND), "thsottiaux", SECOND), TEXT[SECOND]);
  assert.equal(postText(answer(SECOND, undefined, "faker"), "thsottiaux", SECOND), null);
  assert.equal(postText(answer(FIRST), "thsottiaux", SECOND), null);
  assert.equal(postText({}, "thsottiaux", SECOND), null);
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
  assert.deepEqual([one.pages, one.notices.length, Object.keys(state.seen)], [1, 0, [FIRST]]);
  down = false;
  assert.equal((await scan(state, NOW, get)).notices[0].by, "2026-12-27T00:00:00Z");
  assert.equal((await scan(state, NOW, get)).notices.length, 0);
});

test("a publish changes only notices.json, adds a notice once, and never forces", () => {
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
    git(work, "add", "site"); git(work, "commit", "-m", "b"); git(work, "push", "origin", "HEAD:main");
    const base = git(origin, "rev-parse", "main");
    writeFileSync(join(work, "other"), "local edit");
    assert.match(publish(work, [notice(FIRST), notice(SECOND)], NOW), /^published/);
    assert.equal(git(origin, "rev-parse", "main~1"), base);
    assert.equal(git(origin, "diff", "--name-only", base, "main"), "site/data/notices.json");
    const live = JSON.parse(git(origin, "show", "main:site/data/notices.json"));
    assert.deepEqual([live.note, live.notices.map((n) => n.source)], ["n", [notice(SECOND).source]], "old and overdue ones are not kept or added");
    assert.equal(publish(work, [notice(SECOND)], NOW), "nothing new for the site");
    assert.equal(merge(live, [notice(SECOND)], NOW), null);
  } finally {
    for (const k of Object.keys(vars)) if (k in before) process.env[k] = before[k]; else delete process.env[k];
    rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
});
