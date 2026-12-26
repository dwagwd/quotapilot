#!/usr/bin/env node
// Hourly look for announced usage resets on X, without a login, an API key or an AI (docs/SPEC-reset-notices.md).
// Usage: node scripts/x-watch.mjs --state FILE [--repo DIR --publish]
// Tracker pages give the ids of new posts; X's public oEmbed gives author and text. Only a post in which every sentence
// is understood, one of them the promise of a reset with a deadline, becomes a notice. Other posts about resets are
// listed under "review" in the state file.
import { execFileSync, spawnSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const PAGES = ["https://codexradar.com/", "https://whenaireset.com/", "https://whenaireset.com/anthropic"];
// Accounts that speak for the vendor, and what their resets are about.
export const HANDLES = {
  thsottiaux: ["chatgpt", "Codex"], openaidevs: ["chatgpt", "Codex"],
  claudedevs: ["claude", "Claude"], lydiahallie: ["claude", "Claude"]
};
const FILE = "site/data/notices.json", HOUR = 36e5, DAY = 24 * HOUR;
const iso = (ms) => new Date(ms).toISOString().replace(/\.\d+Z$/, "Z");

// The time of a post is in its id.
export const postTime = (id) => Number((BigInt(id) >> 22n) + 1288834974657n);

// Posts of listed accounts in a page as "handle/id", not older than maxAge. Two names for one id are both kept: X decides.
export function postIds(html, now, maxAge = 3 * DAY) {
  const out = new Set();
  for (const [, h, id] of html.replace(/\\\//g, "/").matchAll(/(?:x|twitter)\.com\/(\w{1,15})\/status\/(\d{15,20})/gi)) {
    const at = postTime(id);
    if (Object.hasOwn(HANDLES, h.toLowerCase()) && at <= now && now - at <= maxAge) out.add(`${h.toLowerCase()}/${id}`);
  }
  return out;
}

const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: '"', "#39": "'", nbsp: " ", mdash: "—" };
// The post's own text from an oEmbed answer, or null unless its address, its author, the name shown and the link in the embed
// all name that post. Nothing in it is dropped, because anything can limit what the post promises:
// a plain short link stays as its address, any other link as [words](address), and any other markup as it is. No sentence
// with those is understood, so the post goes to a person.
export function postText(answer, handle, id) {
  const same = (url, path) => typeof url === "string" && new RegExp(`^https://(?:x|twitter)\\.com/${path}$`, "i").test(url);
  if (!same(answer?.url, `${handle}/status/${id}`) || !same(answer.author_url, handle) || typeof answer.html !== "string") return null;
  const m = /^<blockquote class="twitter-tweet"[^>]*><p\b[^>]*>([\s\S]*?)<\/p>&mdash; [^<]*\(@(\w+)\) <a href="([^"?]*)[^"]*">[^<]*<\/a><\/blockquote>\s*$/.exec(answer.html);
  if (!m || m[2].toLowerCase() !== handle || !same(m[3], `${handle}/status/${id}`)) return null;
  return m[1].replace(/<br\s*\/?>/gi, "\n")
    .replace(/<a href="([^"]*)">([^<]*)<\/a>/g, (_, to, words) => (to === words && /^https:\/\/t\.co\/\w+$/.test(to) ? to : `[${words}](${to})`))
    .replace(/&(#?\w+);/g, (all, e) => ENTITIES[e] ?? all).trim();
}

// ---------- deadline ----------
// PST names one offset, PT whatever holds there that day. "PST" in July is a mistake we cannot resolve, so it is not used.
const LA = "America/Los_Angeles", NY = "America/New_York";
const ZONES = { PST: [LA, -8], PDT: [LA, -7], PT: [LA], EST: [NY, -5], EDT: [NY, -4], ET: [NY], UTC: ["UTC"], GMT: ["UTC"] };
const WEEK = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const wall = (ms, timeZone) => Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone, hourCycle: "h23", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric" }).formatToParts(ms).map((p) => [p.type, Number(p.value)]));
// A wall-clock time in a zone as a moment; null when the clock skips it or shows it twice that day.
function moment(y, mo, d, h, mi, [zone, offset]) {
  const want = Date.UTC(y, mo - 1, d, h, mi);
  const read = (ms) => { const w = wall(ms, zone); return Date.UTC(w.year, w.month - 1, w.day, w.hour, w.minute); };
  const fits = [...new Set([-DAY, DAY].map((o) => want - (read(want + o) - (want + o))))].filter((ms) => read(ms) === want);
  return fits.length === 1 && (offset === undefined || want - fits[0] === offset * HOUR) ? fits[0] : null;
}
const RESET = /\bresets?\b|\bresetting\b/i;
// The promise, as a whole sentence. Anything it does not cover (a plan, a condition, "my limit") leaves the post to a person.
const OWN = { chatgpt: "codex|chatgpt", claude: "claude code|claude" };
const promise = (own) => {
  const day = "(?:on )?(?<DAY>today|tonight|tomorrow|sunday|monday|tuesday|wednesday|thursday|friday|saturday)", all = "(?: (?:for|to) (?:everyone|all users))?";
  const time = "(?:by|before) (?<h>\\d{1,2})(?::(?<m>\\d\\d))? ?(?<half>am|pm) (?<zone>PST|PDT|PT|EST|EDT|ET|UTC|GMT)";
  const what = `(?:(?:the|a|another|next|first|second|third|final|full|extra|usage|rate|limits?|${own}) )*resets? (?:(?:is |are |will be )?(?:landing|coming|arriving|rolling out)|(?:will )?(?:lands?|arrives?|comes?|rolls? out))`;
  const we = `we(?:['’]re| are| will be) resetting (?:(?:all|the|usage|rate|${own}) )*limits|we(?:['’]ll| will) reset (?:(?:all|the|usage|rate|${own}) )*limits`;
  return [`${day} ${time}`, `${time} ${day}`].map((when) => new RegExp(`^(?:${what}|${we})${all} ${when}${all}$`.replace("<DAY>", "<day>"), "i"));
};
const DECORATION = /[🎉🥳🎊🎄🎁🎅🚀✨🙏😊🫡]|❤️?/gu; // any other emoji may change the meaning
// The only other sentences that may stand next to it.
const HARMLESS = /^(?:(?:mostly|fully|now) (?:propagated|rolled out)|(?:enjoy|happy|(?:hope you )?have an? (?:great|good|nice|fabulous|wonderful|lovely)) (?:the |your )?(?:holidays?|weekend|day|christmas|new year)|merry christmas|thanks|thank you)$/i;
export function deadline(text, posted, provider = "chatgpt") {
  const forms = promise(OWN[provider]), found = [];
  for (const raw of text.split(/(?<=[.!?])\s+|\n+/)) {
    const s = raw.replace(DECORATION, "").replace(/\s+/g, " ").trim().replace(/[.!]+$/, "");
    const g = forms.map((f) => f.exec(s)).find(Boolean)?.groups;
    if (!g) { if (s && !HARMLESS.test(s)) return null; continue; }
    const h = Number(g.h), mi = Number(g.m || 0), zone = ZONES[g.zone.toUpperCase()], day = g.day.toLowerCase();
    if (h < 1 || h > 12 || mi > 59) return null;
    const w = wall(posted, zone[0]), here = new Date(Date.UTC(w.year, w.month - 1, w.day)).getUTCDay(), i = WEEK.indexOf(day);
    const add = i >= 0 ? (i - here + 7) % 7 : day === "tomorrow" ? 1 : 0;
    found.push(moment(w.year, w.month, w.day + add, (h % 12) + (/pm/i.test(g.half) ? 12 : 0), mi, zone));
  }
  return found.length === 1 && found[0] > posted ? found[0] : null;
}

// What a verified post means: a notice, something for a person to read, or nothing.
export function judge(handle, id, text) {
  if (!RESET.test(text)) return null;
  const [provider, product] = HANDLES[handle];
  const posted = postTime(id), by = deadline(text, posted, provider), source = `https://x.com/${handle}/status/${id}`;
  if (by === null) return { review: { at: iso(posted), source, text } };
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
const LIMIT = { bytes: 5e6, posts: 40, ms: 5 * 60e3 };
async function get(url, ms = 20e3) {
  const short = url.startsWith("https://t.co/"); // X's short links: only where they point is of interest
  const r = await fetch(url, { redirect: short ? "manual" : "error", signal: AbortSignal.timeout(ms), headers: { "user-agent": "Mozilla/5.0 (compatible; reset-notice-check)" } });
  if (short && r.headers.get("location")) return r.headers.get("location");
  if (!r.ok) throw Object.assign(new Error(`HTTP ${r.status}`), { status: r.status });
  const parts = [];
  let size = 0;
  for await (const part of r.body) { if ((size += part.length) > LIMIT.bytes) throw new Error("page too large"); parts.push(part); }
  return Buffer.concat(parts).toString("utf8");
}

// What X says about one post now: { notice }, { review } or null. Throws when X does not answer properly.
async function look(key, fetchText, left) {
  const [h, id] = key.split("/");
  const embed = async (i) => JSON.parse(await fetchText("https://publish.x.com/oembed?omit_script=1&dnt=1&url=" + encodeURIComponent(`https://x.com/${h}/status/${i}`), left()));
  const answer = await embed(id), text = postText(answer, h, id);
  if (text === null) {
    // A repost: X answers with the other account's post. Not this account's words, and that will not change.
    const shown = /&mdash; [^<]*<a href="https:\/\/x\.com\/\w+\/status\/(\d+)/.exec(answer?.html)?.[1];
    if (shown && shown !== id) return null;
    throw new Error("X names another author or no text");
  }
  const link = /^([\s\S]*\S)\s+(https:\/\/t\.co\/\w+)$/.exec(text), j = link && judge(h, id, link[1]);
  if (!j?.notice) return judge(h, id, text);
  // A link at the end may limit the promise. It is harmless only when it quotes this account's own earlier post and that one
  // is itself a fully understood promise.
  const quoted = /^https:\/\/(?:x|twitter)\.com\/\w+\/status\/(\d{15,20})$/.exec((await fetchText(link[2], left())).trim())?.[1];
  try {
    const earlier = quoted && postText(await embed(quoted), h, quoted);
    if (earlier && postTime(quoted) < postTime(id) && judge(h, quoted, earlier)?.notice) return j;
  } catch (e) { if (e.status !== 404) throw e; }
  return judge(h, id, text);
}

export async function scan(state, now, fetchText = get) {
  const ids = new Set(), errors = [], notices = [], review = [], end = Date.now() + LIMIT.ms;
  const left = () => Math.max(1, Math.min(20e3, end - Date.now())); // one request, and never past the end of the run
  let pages = 0, asked = 0, answered = 0;
  for (const url of PAGES) {
    try { for (const key of postIds(await fetchText(url, left()), now)) ids.add(key); pages++; } catch (e) { errors.push(`${url}: ${e.message}`); }
  }
  const time = (key) => postTime(key.split("/")[1]);
  const open = [...ids].filter((key) => !state.seen[key]).sort((a, b) => time(b) - time(a));
  if (open.length > LIMIT.posts) errors.push(`${open.length} new posts, only the newest ${LIMIT.posts} are read`);
  for (const key of open.slice(0, LIMIT.posts)) {
    if (Date.now() > end) { errors.push("out of time; the rest is read next hour"); break; }
    asked++;
    try {
      const j = await look(key, fetchText, left);
      answered++;
      if (j?.notice) notices.push(j.notice);
      if (j?.review) review.push(j.review);
      state.seen[key] = iso(now);
    } catch (e) {
      errors.push(`${key}: ${e.message}`);
      if (e.status === 404) { answered++; state.seen[key] = iso(now); } // deleted; anything else is tried again while the post is recent
    }
  }
  for (const [key, at] of Object.entries(state.seen)) if (now - Date.parse(at) > 14 * DAY) delete state.seen[key];
  return { ok: pages > 0 && (!asked || answered > 0), pages, ids: ids.size, notices, review, errors };
}

// Notices from earlier runs, asked again before they are published: a post deleted or changed since is dropped, and one that
// X does not answer for waits for the next run.
export async function confirm(notices, fetchText = get) {
  const good = [], gone = [], review = [], end = Date.now() + 60e3;
  for (const n of notices) {
    if (Date.now() > end) break; // the rest waits for the next run
    try {
      const j = await look(n.source.slice("https://x.com/".length).replace("/status", ""), fetchText, () => Math.max(1, Math.min(20e3, end - Date.now())));
      if (j?.review) review.push(j.review);
      if (JSON.stringify(j?.notice) === JSON.stringify(n)) good.push(n); else gone.push(n.source);
    } catch (e) { if (e.status === 404) gone.push(n.source); }
  }
  return { good, gone, review };
}

// One commit on top of origin/main that changes FILE and nothing else. A lost race fails the push; the next run tries again.
export function publish(repo, fresh, now) {
  const git = (args, o = {}) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8", stdio: ["pipe", "pipe", "pipe"], timeout: 60e3, killSignal: "SIGKILL", ...o }).trim();
  // A ref of its own: another fetch in this clone may move FETCH_HEAD or origin/main at any time.
  const ref = `refs/x-watch/${process.pid}`;
  git(["fetch", "--quiet", "origin", `+refs/heads/main:${ref}`]);
  const base = git(["rev-parse", ref]);
  git(["update-ref", "-d", ref]);
  if (!git(["ls-tree", "--name-only", base, "--", FILE])) throw new Error(`${FILE} is not on main yet`);
  const next = merge(JSON.parse(git(["show", `${base}:${FILE}`])), fresh, now);
  if (!next) return "nothing new for the site";
  // The site's own rule for a usable notice, from the version this commit goes on top of.
  const site = {};
  new Function("window", git(["show", `${base}:site/assets/home-core.js`]))(site);
  if (!next.notices.every(site.AQW_HOME.announced)) throw new Error("refusing to publish: a notice does not fit the site's format");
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
  mkdirSync(dirname(path), { recursive: true });
  // One run at a time per state file: lockf holds a kernel lock while its child runs, so a crash leaves nothing behind. Exit 75: busy.
  if (process.env.X_WATCH_LOCKED !== path) {
    const r = spawnSync("/usr/bin/lockf", ["-k", "-s", "-t", "0", path + ".lock", process.execPath, fileURLToPath(import.meta.url), ...argv], { stdio: "inherit", env: { ...process.env, X_WATCH_LOCKED: path } });
    if (r.error) throw r.error;
    return r.status ?? 1;
  }
  return run(path, argv.includes("--publish") ? repo : null, now);
}

export async function run(path, repo, now, fetchText = get) {
  let state = { seen: {}, notices: [], review: [] };
  try { state = { ...state, ...JSON.parse(readFileSync(path, "utf8")) }; } catch (e) { if (e.code !== "ENOENT") throw e; }
  const r = await scan(state, now, fetchText);
  // Waiting to be published, until they are over. A published one is dropped here, so one that a person takes off the site stays off.
  const waiting = [...state.notices, ...r.notices].filter((n) => Date.parse(n.by) > now);
  state.notices = [...new Map(waiting.map((n) => [n.source, n])).values()];
  state.review = [...state.review, ...r.review].slice(-50);
  if (r.ok) state.lastSuccess = iso(now);
  let published = "scan only", failed = false;
  if (repo && state.notices.length) {
    const fresh = new Set(r.notices.map((n) => n.source)), old = await confirm(state.notices.filter((n) => !fresh.has(n.source)), fetchText);
    state.notices = state.notices.filter((n) => !old.gone.includes(n.source));
    state.review = [...state.review, ...old.review].slice(-50);
    const ready = state.notices.filter((n) => fresh.has(n.source) || old.good.includes(n));
    try { if (ready.length) { published = publish(repo, ready, now); state.notices = state.notices.filter((n) => !ready.includes(n)); } else published = "nothing confirmed to publish"; } catch (e) { failed = true; published = "publish failed: " + (e.stderr || e.message).trim(); }
  }
  writeFileSync(path + ".tmp", JSON.stringify(state, null, 2) + "\n");
  renameSync(path + ".tmp", path);
  console.log(JSON.stringify({ at: iso(now), ok: r.ok, pages: `${r.pages}/${PAGES.length}`, posts: r.ids, notices: r.notices, review: r.review, errors: r.errors, published }));
  return failed || !r.ok ? 1 : 0;
}
if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) process.exitCode = await main(process.argv.slice(2));
