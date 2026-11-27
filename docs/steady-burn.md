# Steady burn: pace and balance work across Codex, Claude and local models

Last updated 2026-11-27. Status: **plan** (nothing below is implemented in the app yet).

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
- `quotapilot gate --agent <codex|claude|local> [--tier N] [--json]`: exit 0 go, 75 hold (EX_TEMPFAIL), 3 no data.
  Prints the policy (parallel, effort, task size, resumeAt).
- `quotapilot route <kind> --mode steady` and `quotapilot config mode steady`.
- `quotapilot config reserve <codex|claude> <0-50>`, `quotapilot config local <kind> <cloud|localAllowed|localFirst|localOnly>`.

All of it reads the same local readings; nothing new is fetched, so it adds no load on the Claude usage endpoint
(which rate-limits frequent polling).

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
