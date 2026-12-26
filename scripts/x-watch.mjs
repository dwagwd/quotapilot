#!/usr/bin/env node
// Hourly look for announced usage resets on X, without a login, an API key or an AI (docs/SPEC-reset-notices.md).
// Usage: node scripts/x-watch.mjs --state FILE [--repo DIR --publish]
// Tracker pages give the ids of new posts; X's public oEmbed gives author and text. Only a post that names a reset
// and a deadline becomes a notice. Other posts about resets are listed under "review" in the state file.
import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const PAGES = ["https://codexradar.com/", "https://whenaireset.com/", "https://whenaireset.com/anthropic"];
// Accounts that speak for the vendor, and what their resets are about.
const HANDLES = {
  thsottiaux: ["chatgpt", "Codex"], openaidevs: ["chatgpt", "Codex"],
  claudedevs: ["claude", "Claude"], lydiahallie: ["claude", "Claude"]
};
const FILE = "site/data/notices.json", HOUR = 36e5, DAY = 24 * HOUR;
const iso = (ms) => new Date(ms).toISOString().replace(/\.\d+Z$/, "Z");

// The time of a post is in its id.
export const postTime = (id) => Number((BigInt(id) >> 22n) + 1288834974657n);

// Ids of listed accounts in a page, not older than maxAge.
export function postIds(html, now, maxAge = 3 * DAY) {
  const out = new Map();
  for (const [, h, id] of html.replace(/\\\//g, "/").matchAll(/(?:x|twitter)\.com\/(\w{1,15})\/status\/(\d{15,20})/gi)) {
    const at = postTime(id);
    if (Object.hasOwn(HANDLES, h.toLowerCase()) && at <= now && now - at <= maxAge) out.set(id, h.toLowerCase());
  }
  return out;
}

const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: '"', "#39": "'", nbsp: " ", mdash: "—" };
// The post's own text from an oEmbed answer, or null when it is not by that account.
export function postText(answer, handle, id) {
  const m = /^https:\/\/(?:x|twitter)\.com\/(\w+)\/status\/(\d+)$/.exec(answer?.url || "");
  if (!m || m[1].toLowerCase() !== handle || m[2] !== id) return null;
  const p = /<p\b[^>]*>([\s\S]*?)<\/p>/.exec(answer.html || "");
  return p && p[1].replace(/<br\s*\/?>/gi, "\n").replace(/<a\b[^>]*>[\s\S]*?<\/a>/g, "").replace(/<[^>]+>/g, "")
    .replace(/&(#?\w+);/g, (all, e) => ENTITIES[e] ?? all).trim();
}

// ---------- deadline ----------
const ZONES = { PST: "America/Los_Angeles", PDT: "America/Los_Angeles", PT: "America/Los_Angeles", EST: "America/New_York", EDT: "America/New_York", ET: "America/New_York", UTC: "UTC", GMT: "UTC" };
const WEEK = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const wall = (ms, timeZone) => Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone, hourCycle: "h23", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric" }).formatToParts(ms).map((p) => [p.type, Number(p.value)]));
// A wall-clock time in a zone as a moment.
function moment(y, mo, d, h, mi, zone) {
  const want = Date.UTC(y, mo - 1, d, h, mi);
  let ms = want;
  for (let i = 0; i < 2; i++) { const w = wall(ms, zone); ms += want - Date.UTC(w.year, w.month - 1, w.day, w.hour, w.minute); }
  return ms;
}
const RESET = /\bresets?\b|\bresetting\b/i;
const DUE = /\b(?:by|before)\s+(\d{1,2})(?::(\d\d))?\s*(am|pm)\s*(PST|PDT|PT|EST|EDT|ET|UTC|GMT)\b/gi;
// Not a promise to everyone: questions, denials, conditions, things already done, and a reader's own limit.
const NOT = /\?|\b(?:no|not|never|cannot|without|if|unless|might|may|maybe|could|hope|hoping|hopefully|landed|done|completed|was|were|did|already|cancell?ed|delayed|your|expires?|some|affected)\b|n['’]t\b/i;
export function deadline(text, posted) {
  const found = [];
  for (const s of text.split(/(?<=[.!?])\s+|\n+/)) {
    const due = [...s.matchAll(DUE)];
    if (!due.length || !RESET.test(s)) continue;
    if (due.length > 1 || NOT.test(s)) return null;
    const [, hour, minute, half, z] = due[0], h = Number(hour), mi = Number(minute || 0), zone = ZONES[z.toUpperCase()];
    if (h < 1 || h > 12 || mi > 59) return null;
    const days = [...s.matchAll(/\b(today|tonight|tomorrow|sunday|monday|tuesday|wednesday|thursday|friday|saturday)\b/gi)].map((m) => m[1].toLowerCase());
    if (days.length !== 1) return null; // without a day the deadline would be a guess
    const w = wall(posted, zone), here = new Date(Date.UTC(w.year, w.month - 1, w.day)).getUTCDay(), i = WEEK.indexOf(days[0]);
    const add = i >= 0 ? (i - here + 7) % 7 : days[0] === "tomorrow" ? 1 : 0;
    found.push(moment(w.year, w.month, w.day + add, (h % 12) + (/pm/i.test(half) ? 12 : 0), mi, zone));
  }
  return found.length === 1 && found[0] > posted ? found[0] : null;
}

// What a verified post means: a notice, something for a person to read, or nothing.
export function judge(handle, id, text) {
  if (!RESET.test(text)) return null;
  const posted = postTime(id), by = deadline(text, posted), source = `https://x.com/${handle}/status/${id}`;
  if (by === null) return { review: { at: iso(posted), source, text } };
  const [provider, product] = HANDLES[handle];
  return { notice: { provider, product, announced: iso(posted), by: iso(by), source, sourceHandle: "@" + handle } };
}

// main's file with the new notices. Old ones leave when a new one arrives, so an expiry alone is no commit.
export function merge(file, fresh, now) {
  const have = new Set(file.notices.map((n) => n.source));
  const add = fresh.filter((n) => !have.has(n.source) && Date.parse(n.by) > now);
  if (!add.length) return null;
  return { ...file, notices: [...file.notices.filter((n) => Date.parse(n.by) + DAY > now), ...add].sort((a, b) => (a.by < b.by ? -1 : 1)) };
}

// ---------- network and git ----------
async function get(url) {
  const r = await fetch(url, { signal: AbortSignal.timeout(20e3), headers: { "user-agent": "Mozilla/5.0 (compatible; reset-notice-check)" } });
  if (!r.ok) throw Object.assign(new Error(`HTTP ${r.status}`), { status: r.status });
  return r.text();
}

export async function scan(state, now, fetchText = get) {
  const ids = new Map(), errors = [], notices = [], review = [];
  let pages = 0;
  for (const url of PAGES) {
    try { for (const [id, h] of postIds(await fetchText(url), now)) ids.set(id, h); pages++; } catch (e) { errors.push(`${url}: ${e.message}`); }
  }
  for (const [id, h] of ids) {
    if (state.seen[id]) continue;
    const post = `https://x.com/${h}/status/${id}`;
    try {
      const text = postText(JSON.parse(await fetchText("https://publish.x.com/oembed?omit_script=1&dnt=1&url=" + encodeURIComponent(post))), h, id);
      if (text === null) throw new Error("X names another author or no text");
      const j = judge(h, id, text);
      if (j?.notice) notices.push(j.notice);
      if (j?.review) review.push(j.review);
      state.seen[id] = iso(now);
    } catch (e) {
      errors.push(`${post}: ${e.message}`);
      if (e.status === 404 || e.status === 403) state.seen[id] = iso(now); // deleted or protected; anything else is tried again
    }
  }
  for (const [id, at] of Object.entries(state.seen)) if (now - Date.parse(at) > 14 * DAY) delete state.seen[id];
  return { pages, ids: ids.size, notices, review, errors };
}

// One commit on top of origin/main that changes FILE and nothing else. A lost race fails the push; the next run tries again.
export function publish(repo, fresh, now) {
  const git = (args, o = {}) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8", stdio: ["pipe", "pipe", "pipe"], ...o }).trim();
  git(["fetch", "--quiet", "origin", "main"]);
  const base = git(["rev-parse", "FETCH_HEAD"]);
  if (!git(["ls-tree", "--name-only", base, "--", FILE])) throw new Error(`${FILE} is not on main yet`);
  const next = merge(JSON.parse(git(["show", `${base}:${FILE}`])), fresh, now);
  if (!next) return "nothing new for the site";
  const dir = mkdtempSync(join(tmpdir(), "x-watch-")), env = { ...process.env, GIT_INDEX_FILE: join(dir, "index") };
  try {
    const blob = git(["hash-object", "-w", "--stdin"], { input: JSON.stringify(next, null, 2) + "\n" });
    git(["read-tree", base], { env });
    git(["update-index", "--cacheinfo", `100644,${blob},${FILE}`], { env });
    const tree = git(["write-tree"], { env });
    const changed = git(["diff", "--name-only", base, tree]);
    if (changed !== FILE) throw new Error("refusing to publish: would change " + changed);
    const commit = git(["commit-tree", tree, "-p", base, "-m", `Site data: announced reset ${iso(now).slice(0, 10)}`]);
    git(["push", "--quiet", "origin", `${commit}:refs/heads/main`]);
    return "published " + commit;
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

async function main(argv) {
  const opt = (n) => { const i = argv.indexOf(n); return i < 0 ? null : argv[i + 1]; };
  const path = opt("--state"), repo = opt("--repo"), now = Date.now();
  if (!path || (argv.includes("--publish") && !repo)) { console.error("usage: x-watch.mjs --state FILE [--repo DIR --publish]"); return 2; }
  let state = { seen: {}, notices: [], review: [] };
  try { state = { ...state, ...JSON.parse(readFileSync(path, "utf8")) }; } catch (e) { if (e.code !== "ENOENT") throw e; }
  const r = await scan(state, now);
  // Kept until they are over, so a failed publish is tried again in an hour.
  const live = [...state.notices, ...r.notices].filter((n) => Date.parse(n.by) > now);
  state.notices = [...new Map(live.map((n) => [n.source, n])).values()];
  state.review = [...state.review, ...r.review].slice(-50);
  if (r.pages) state.lastSuccess = iso(now);
  let published = "scan only", failed = false;
  if (argv.includes("--publish") && state.notices.length) {
    try { published = publish(repo, state.notices, now); } catch (e) { failed = true; published = "publish failed: " + (e.stderr || e.message).trim(); }
  }
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path + ".tmp", JSON.stringify(state, null, 2) + "\n");
  renameSync(path + ".tmp", path);
  console.log(JSON.stringify({ at: iso(now), pages: `${r.pages}/${PAGES.length}`, posts: r.ids, notices: r.notices, review: r.review, errors: r.errors, published }));
  return failed || !r.pages ? 1 : 0;
}
if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) process.exitCode = await main(process.argv.slice(2));
