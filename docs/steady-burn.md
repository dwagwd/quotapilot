# Steady burn: pace and balance work across Codex, Claude and local models

Last updated 2026-11-27. Status: **M1–M4 implemented** (unreleased; see the table at the end). Differences from the first plan are noted inline.

## Goal

People who pay for more than one coding plan (for example ChatGPT Plus for Codex and Claude Max for Claude Code)
have plans of different sizes with different reset times. Today QuotaPilot's router picks the agent with the most
headroom right now. That avoids hitting a limit, but it does not answer the question subscribers actually have:
*will I use what I paid for before it resets, without running dry in the middle of the week?*

Steady burn adds:

1. **A pace per window**: how far ahead of or behind an even burn each plan is, and what it will waste at reset.
2. **A pace level per agent**: `surge`, `normal`, `throttle`, `pause`, which scripts and agents can check before
   they start work.
3. **A balancing router mode** that sends the next task to the plan most at risk of wasting quota, while protecting
   short (5-hour) windows and a user-set reserve.
4. **Local models as a first-class lane** (Ollama, LM Studio, llama.cpp, oMLX, Strata), for people and companies who
   run online and local models side by side: overflow when clouds are low, a default for task kinds the user
   allows, and the only lane for work the user marks as local-only.

Out of scope: buying more quota, API-key (pay-per-token) budgets, any change to what QuotaPilot shares (pace
numbers are local only, never sent), and starting or stopping agent turns by itself.

## Why percentages are enough to compare different plan sizes

Every window reports `usedPercent` and `resetsAt`. "Use it all by reset" is a statement about the percentage, so a
Plus week and a Max 5x week are compared on the same scale without knowing their absolute size. Absolute size only
matters for *how much* work to send, which the level expresses as parallelism and task size, not as tokens.

## Each plan against its own reset

Plans reset at different times (a Plus week and a Max week rarely line up, and 5-hour windows drift). Every window is
paced against **its own** `resetsAt` and duration; nothing assumes a shared week. A plan that resets in 12 hours with half
its week left is `surge` while another at the same percentage with six days to go is `throttle` (test
`testEachPlanIsPacedAgainstItsOwnWeeklyReset`).

## Roles: orchestrator, build, review

- **Orchestrator** (plans, dispatches, judges reviews): always the user's choice (`quotapilot config orchestrator
  <codex|claude>`, or Agent collaboration → Orchestrator). Never routed. Automatic work leaves the orchestrator's agent
  an extra reserve (`orchestratorReserve`, default 10%) so it keeps room to plan and judge.
- **Build** (task kind `implement`, alias `build`) and **review**: each is either **Automatic** (rule `auto`: assigned from
  remaining quota by the router mode, steady recommended) or **manual** (rule `codex` / `claude`; still falls back to the
  other agent when the chosen one is low). Local rules from section 3 apply on top.
- `quotapilot roles [--json]` prints all three.

Example profile: Claude Code as the main tool, orchestrator Claude (Opus), build automatic, review Codex first:
`config orchestrator claude`, `config rule build auto`, `config rule review codex`, `config mode steady`.

## 1. Pace engine (`UsageCore/PaceEngine.swift`)

Inputs: the same `WindowItem`s the router uses, the user's settings, `now`.

For each window:

- `remaining = 100 − used` (a window whose reset time has passed counts as fresh only after a new reading, the rule
  the router already follows).
- `reserve` (settings, default 10% per agent): quota the user keeps for interactive work; automation never spends it.
- `usable = remaining − reserve`; `timeLeft = (resetsAt − now) / duration`.
- **Pace ratio** `= usable / (timeLeft × (100 − reserve))`. 1.0 means an even burn ends exactly at the reserve when
  the window resets; above 1 the plan is under-used, below 1 it is being spent faster than time passes.
- **Projected waste at reset** `= max(0, usable − burnRate × hoursLeft)` using the observed rate QuotaForecast
  already computes. Shown to the user as "about 35% of this week will expire unused at the current pace".

Levels (defaults, all configurable):

| Window | pause | throttle | normal | surge |
|---|---|---|---|---|
| short (≤ 6 h) | ≤ 5% left or limit reached | < 20% left | 20–40% | ≥ 40% left |
| long (weekly) | only the reserve left | ratio < 0.75 | 0.75–1.25 | ratio ≥ 1.25, or reset within 24 h with ≥ 10% usable |

An agent's level is the strictest of its windows; `surge` needs every window to allow it. `pause` carries
`resumeAt` = the reset time of the window that caused it. A missing window, a missing reset time, or no fresh reading
gives a conservative level (`throttle`) flagged `conservative: true`, never `surge`.

Each level maps to a policy: allowed priority tier, max parallel tasks per agent, suggested effort and task size.
Defaults: surge = all tiers, 3 Claude / 2 Codex, effort high; normal = all tiers, 2 / 1, medium; throttle = tier 1
only, 1 / 1; pause = nothing.

## 2. Balancing router mode `steady`

New `RouterMode.steady` next to `auto`, `preferCodex`, `preferClaude`:

1. Drop agents in `pause`, and agents whose short window is below the minimum headroom (today's rule).
2. Among the rest, prefer the agent with the **highest pace ratio** on its long window (the one furthest behind an
   even burn, i.e. most likely to waste quota). Ties go to the task rule (`route review` → codex, etc.).
3. Task rules still win when the preferred agent is usable, so a user who wants reviews on Codex keeps that; steady
   only decides `auto` tasks and overflow.
4. When every cloud agent is `throttle` or worse and the task kind allows local, route to a local model (section 3).

The decision keeps today's JSON shape and adds `pace` per agent, so existing scripts keep working.

## 3. Local models in the balance

Local models have no subscription window. Their limits are availability and throughput, which QuotaPilot already
measures (`LocalLLMService` health per backend, `LocalRuns` busy state, prompt/generation tokens per second).

- **Lane state**: `ready` (a configured backend answered its health check and a model is loaded or loadable),
  `busy` (a run is active and the backend serves one request at a time), `down`.
- **Per task kind rule** (settings): `cloud` (never local), `localAllowed` (local is overflow), `localFirst`
  (try local first, cloud on failure or when local is down), `localOnly` (for code or data that must not leave the
  machine; never routed to a cloud agent, and the CLI exits non-zero when no local lane is ready).
- **Overflow**: under `steady`, a `localAllowed` task goes local when clouds are `throttle`/`pause`, or when the
  clouds are ahead of pace (ratio < 1) and the local lane is ready and idle.
- **Fit check**: a local model is only offered for a task kind when its parameter size is at least a user-set
  minimum (from `LocalModelName.parse`), so a 3B model is not handed an implementation task.
- Equivalent cloud cost of local work is already computed; the pace view adds "work moved to local this week".

## 4. CLI

- `quotapilot pace [--json]`: per agent level, conservative flag, windows with ratio, projected waste, resume time;
  local lanes with state.
- `quotapilot gate --agent <codex|claude|local> [--tier N] [--json]`: exit 0 go, 75 hold (EX_TEMPFAIL). No reading is not a separate exit code: it gives the conservative `throttle` level, so tier 1 work may still start.
  Prints the policy (parallel, effort, task size, resumeAt).
- `quotapilot route <kind> --mode steady` and `quotapilot config mode steady`.
- `quotapilot config reserve <codex|claude> <0-50>`, `quotapilot config local <kind> <cloud|localAllowed|localFirst|localOnly>`.

The CLI fetches the same readings `status` does. Because the Claude usage endpoint refuses frequent polls, the CLI keeps
its last good Claude reading (percentages and reset times only) for 10 minutes and uses it when a fetch is refused.
Projected waste needs an observed rate, which only the app keeps (its history); the CLI leaves it null.

## 5. App

- Each window card gets a pace marker (ahead / on pace / behind) and the projected-waste line.
- Settings: Router mode `Steady`, reserve per agent, local rule per task kind, minimum local model size.
- A notification when an agent enters or leaves `pause` (reusing quota alerts, once per reset cycle), and a weekly
  "you are on track to waste X%" hint 24 hours before a long window resets.

## Milestones

| # | Work | Depends on | Estimate | Done when |
|---|---|---|---|---|
| M1 | PaceEngine (ratio, waste, levels, policies, conservative rules) + unit tests | — | 1–1.5 days | Table-driven tests cover every threshold, missing window, missing reset, limit reached, past reset |
| M2 | `RouterMode.steady` + local lane model and task-kind local rules + tests | M1 | 1 day | Router tests: under-used plan wins, paused agent skipped, localOnly never leaves the machine, overflow to local |
| M3 | CLI `pace`, `gate`, `route --mode steady`, config commands, docs | M1, M2 | 0.5 day | `swift test` green; CLI JSON documented in docs/features.md; exit codes tested |
| M4 | App UI: pace marker, waste line, settings, pause/resume notification, localization | M1–M3 | 1 day | Screenshots in light/dark, all ten languages have the new strings |
| M5 | Independent review (Codex CLI), fixes, release notes | M1–M4 | 0.5 day | No open CRITICAL/HIGH; CHANGELOG entry; Homebrew formula bumped at the next release |

Total about 4–4.5 working days. Order is strict; M4 can start once M3's JSON is fixed.

## Validation

- Unit tests (M1–M3) with synthetic windows; no network.
- Replay: feed a week of real `status.json` snapshots (kept locally, never committed) through PaceEngine and check
  the level sequence by hand.
- Live check on a machine with both Plus and Max: `quotapilot pace` agrees with the menu bar numbers; a forced
  conservative case (sign out of Claude Code) gives `throttle` + `conservative: true`.
- Local: Ollama and llama.cpp lanes go `ready` / `busy` / `down` as the servers start, serve and stop.

## Prior art inside this project

A machine-level script already does the pacing half of this for one user's build automation (levels, reserves,
tier gating, conservative mode, a wrapper that waits for quota before a review). It reads `quotapilot status --json`.
Once M3 ships, that script becomes a thin wrapper over `quotapilot gate`, which is the acceptance test for the CLI.

## Implementation status (2026-11-27)

| # | Status | Where |
|---|---|---|
| M1 | done | `Sources/UsageCore/PaceEngine.swift`, `Tests/UsageCoreTests/PaceEngineTests.swift` (14 tests) |
| M2 | done | `Sources/UsageCore/SteadyRouter.swift`, `RouterMode.steady` in `AgentRouter.swift`, settings `pace`, `localTaskRules`, `localMinParamsB` (9 tests) |
| M3 | done | `quotapilot pace`, `gate`, `route --mode`, `config reserve|local-rule|local-min-size` |
| M4 | done | tooltip pace lines, card marker in steady mode, local rules in Agent collaboration, pause/resume notification, `pace` in the status file; strings in `PaceLocalization.swift` |
| M5 | in progress | independent review, fixes |

Not done from the first plan: a reserve setting in the app UI (CLI `config reserve` writes the same setting), and a separate
"24 hours before reset" waste notification (the waste figure is in the tooltip instead).

## Antigravity and Cursor (researched 2026-11-27, ranked by feasibility)

What QuotaPilot already reads (docs/providers.md): Antigravity CLI quota through its official status-line bridge
(per model bucket, only while a CLI session is active), and Cursor **Teams** on-demand spend as a percentage of the
per-user cap through the Team Admin API (no reset time). Cursor individual plans and Antigravity IDE-only use are not
readable without private endpoints or cookie scraping, which this project does not do.

| Rank | Integration | Quota for pacing | Can work be routed there? | Verdict |
|---|---|---|---|---|
| 1 | **Antigravity CLI as a third lane** | Yes: bridge buckets with reset times, so PaceEngine works unchanged (stale after 5 min idle → conservative) | Yes: official headless mode `agy -p "<prompt>"` (`--output-format json`), same account quota as interactive use | Feasible. Opt-in, user-started runs only: Google's forum has open questions on whether third-party tools may drive `agy -p`, so QuotaPilot only names the lane and prints the command; the user's own scripts run it. Use a timeout (non-TTY hang reported) |
| 2 | **Cursor CLI as a budget lane** | Partial: Teams = spend % of the cap, no reset; individual plans = none. Pacing needs the user to enter the monthly budget and billing day (or Teams cycle start), then pace = spend vs days left | Yes: official headless `agent -p` (edits need `--force`); counts against the normal monthly usage; admins can disable it | Feasible with manual budget. Never pass `--force` for review; guard against agent recursion (a reported loop burned ~318M tokens) by refusing to route when already inside a Cursor agent |
| 3 | Antigravity IDE, Cursor IDE (no CLI) | No official local source | No | Not planned |

Milestones (after M5): **M6** generic agent registry (agents list from config instead of the fixed codex/claude pair;
router, PaceEngine and roles take any agent) · **M7** Antigravity lane (bridge windows → pace, `route` can print
`antigravity`, sample command in docs) · **M8** Cursor budget lane (budget + billing day settings, Teams spend import,
`route` can print `cursor`). Estimate 1 + 0.5 + 1 days. Done when routing tests cover a three-agent steady decision and
the CLI never starts an Antigravity or Cursor run by itself.

Sources: [Antigravity CLI headless mode](https://antigravity.google/docs/cli/headless),
[Antigravity status line](https://antigravity.google/docs/cli/statusline/),
[forum: third-party use of agy -p](https://discuss.ai.google.dev/t/is-invoking-the-official-antigravity-cli-agy-print-from-a-third-party-developer-tool-an-acceptable-use/175462),
[agy -p hang issue](https://github.com/google-antigravity/antigravity-cli/issues/318),
[Cursor CLI headless](https://cursor.com/docs/cli/headless),
[Cursor headless limits (forum)](https://forum.cursor.com/t/cursor-agent-headless-rpm/155798),
[Cursor recursion report](https://forum.cursor.com/t/critical-recursive-cursor-cli-agent-spawning-caused-318m-tokens-of-usage-in-33-minutes/175070),
[Cursor Team Admin API](https://prod.cursor.com/docs/account/teams/admin-api).

## Detecting quotas without a budget (2026-11-27)

Typing a budget per plan is a chore, so QuotaPilot detects what it can, most reliable first, and asks only where nothing
else exists. Everything is read only and local: no credential leaves the machine, no account page is scraped.

| # | Method | Exact? | Where it applies |
|---|---|---|---|
| 1 | The tool's own quota reading | exact % and reset | Codex (app-server), Claude Code (usage endpoint / status line), Antigravity CLI (status line), Cursor Teams (Admin API spend %) |
| 2 | A limit message in the tool's log naming the reset ("Your quota will reset after 3h12m5s", "retry after 90s") | exact reset; window counts as exhausted until then | Gemini CLI, Grok CLI (`LimitHitParser`; texts from public reports, not verified on every version) |
| 3 | Published plan numbers + local request counts | estimate | Gemini: 1,000 / 1,500 / 2,000 requests per user per day. The Google plan is not on disk, so the lowest tier is assumed and **raised automatically** when a day goes past it without a limit message; a day that hits the limit pins the nearest tier. Day boundary: midnight Pacific (Google documents a daily limit but not its hour; a limit message's reset time overrides it) |
| 4 | Capacity learned from a limit hit (tokens used in the window up to the hit, lowest kept) | estimate | Grok: paid plans share one weekly pool (xAI FAQ); stored in `learned-quota.json` (0600) |
| 5 | Manual entry | — | Only where 1–4 give nothing (Cursor individual plans) |

Estimated windows are marked `estimated`; they can slow work down or pause it, never push it to `surge`.
`quotapilot pace` and `gate --agent gemini|grok` include them when agent log collection is on.

Rejected: reading account pages after sign-in (needs browser cookies or private endpoints, against the project's
rules and the vendors' terms), and a local proxy for subscription CLIs (they talk TLS to the vendor with OAuth; counting
would need TLS interception). The metering proxy stays for local models only.

Sources: [Gemini Code Assist quotas](https://developers.google.com/gemini-code-assist/resources/quotas),
[Gemini limit message example](https://discuss.ai.google.dev/t/urgent-erroneous-multi-day-quota-lockout-on-google-ai-pro-antigravity-ide/142424),
[xAI FAQ (weekly limit)](https://docs.x.ai/grok/faq), [Cursor usage limits](https://cursor.com/help/models-and-usage/usage-limits).
