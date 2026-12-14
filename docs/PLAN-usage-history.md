# Plan: usage history for quota balancing

The maintainer: "quotapilot should be able to record, otherwise how do you balance usage". Today the app keeps `history.json`
(quota percent per window, only enough for a pace on screen), `usage-stats.json` (hourly tokens) and `usage-events.jsonl`
(Codex account observations). None of them answers the balancing question: **which work used how much of which quota window,
and where is each window heading?** This milestone adds one bounded local time series and the maths on top of it.

Design reference: the unreleased steady-burn work (`PaceEngine`, branch `codex/open-source` of the other checkout) is read only.
Its idea of "even burn" (used % against the share of the window elapsed) is reused in the forecast; its pace levels and policy are not
part of this milestone.

## 1. What is recorded

One append-only JSON Lines file, `usage-history.jsonl`, in the per-OS state folder (`Portable.stateDirectory`: Application Support on
macOS, `$XDG_STATE_HOME/quotapilot` on Linux, `%LOCALAPPDATA%\QuotaPilot` on Windows), plus `usage-history-state.json` (dedupe state)
and `usage-tags.json` (labels). Two record kinds:

| kind | fields | when |
| --- | --- | --- |
| `q` quota sample | time, agent, hashed account, window id, name, duration, used %, reset time | every poll where the reading changed, and at least every 10 minutes while it is observed |
| `t` token bucket | minute, agent, hashed session, hashed directory, model, input / cache read / cache write / output / reasoning tokens, calls | tokens used in that minute by that session |

Windows: Codex (all buckets), Claude (status-line snapshot), Antigravity, Cursor (the bridge snapshots in `providers/`). Time of a bridge
sample is the snapshot's own time, so reading an old snapshot twice records nothing.

Writers: the macOS app (on every Codex reading, bridge snapshot and log scan) and the CLI (`status`, `watch`, `route`, `record`). The
Windows and Linux tray polls `quotapilot status --json`, so each poll records without any tray change. Both writers share one
cross-process lock (an atomically created directory) and one dedupe state, so running the app and the CLI together never doubles samples.

Privacy: no prompt, output or file content is read or stored. Session ids, account ids and project directories are one-way hashes
(SHA-256 with a random per-install salt, truncated). Token usage comes from the numeric usage fields the scanner already reads. A Codex rollout contributes its working
directory (hashed) from the `session_meta` line. `quotapilot history off` (or `QUOTAPILOT_HISTORY=0`) stops recording; uninstall removes the
state folder.

Bounded size: records of the last 14 days stay as recorded; older quota samples are thinned to one per 30 minutes (keeping the samples
around every reset or drop so attribution still works), older token buckets are merged per hour; anything older than 180 days goes; a hard
ceiling of 24 MB drops the oldest records first. Compaction runs when the file exceeds 8 MB or once a day, atomically.

## 2. Attribution

For two consecutive samples of one window (same account and duration) the consumed delta is split between the sessions that used tokens of
that agent in the interval, by weighted token share:

- window grew: `delta = used2 - used1` over `(t1, t2]`;
- window reset (new reset time and the old one passed): `delta = used2` over `(reset1, t2]`, since the new window started at zero; when the old
  reset time is unknown the interval starts at `t1` and is flagged `resetEstimated`;
- a decrease with the same reset time is a source correction and is ignored (counted in `coverage.discardedCorrections`).

A one-minute token bucket belongs to the interval holding its midpoint, so each bucket is used once. Weights default to list-price ratios
(input 1, cache read 0.1, cache write 1.25, output 5) because a long agent session is mostly cache reads; `--weights tokens` uses raw totals.
With no tokens in an interval the delta is `unattributed` (other devices, web, other tools). Samples further apart than 30 minutes mark the
interval `coarse`; further than 6 hours the delta is not attributed and is reported as `skippedGapPercent`.

Labels: `quotapilot tag LABEL [--agent A] [--here]` starts a label, `quotapilot tag stop`, `quotapilot tag run LABEL -- COMMAND...` wraps a command
(and sets `QUOTAPILOT_TASK=LABEL` for it). `QUOTAPILOT_TASK` is also the default label of `quotapilot tag`. A token bucket takes the most specific tag
that covers its minute (agent and directory beat agent or directory alone beat everything), the latest start among equals; otherwise `untagged`.
Tag time ranges are in the tag file, never inferred from prompt text.

## 3. Burn rate and forecast

Per window, from its recorded samples: used %, pace in points per hour (last hour, or the average since the cycle began when there is not
enough recent data), projected use at the reset and % left at reset, when it reaches 100% before the reset, outlook (`onTrack`, `tight`,
`exhausts`), and how far use is ahead or behind an even burn (`used - share of window elapsed`). It reuses `forecastQuota` (QuotaForecast) and
`observedRate`. A window whose last sample is older than 2 hours is `stale`, one past its reset `reset`; neither gets a forecast.

## 4. CLI and data contract

```
quotapilot history [--agent A] [--window 5h|wk|...] [--since 24h|7d|date] [--by window|session|task|hour] [--weights priced|tokens] [--json|--csv]
quotapilot history export --format csv|json [--out FILE]
quotapilot history on|off|status
quotapilot record [--hours N]
quotapilot tag LABEL | stop | list | run LABEL -- COMMAND...
```

`--json` output is the stable schema `quotapilot.history/1` documented in `docs/usage-history.md` for `ops/build-pacer`: `windows[]` with
forecast, `rows[]` grouped as asked, `coverage`, `recording`. Keys are only added, never renamed, within a schema version.

## 5. UI

No new UI in this milestone. A History view in the app can read the same data later (`UsageHistoryStore`, `UsageAttribution`, `UsageForecasts`
are public in `UsageCore`). No new user-visible app strings, so there is nothing to translate; CLI text is English like the rest of the CLI.

## 6. Tests

Recording (dedupe, heartbeat, two writers, watermark and overlap, privacy: no raw ids in the file), rotation (thinning keeps reset boundaries,
hourly merge, expiry, size ceiling), attribution maths (several sessions, no tokens, gaps, reset mid interval, corrections, accounts, weights,
tags), forecasts (pace, run-out, stale, reset passed), CLI output and schema (JSON keys, CSV header, export file, on/off), tags, and the state
paths on Windows and Linux (`Portable.stateDirectory` with the Windows/Linux environment).

## 7. Not in this milestone

A History view in the app and the tray, a per-model attribution split inside one window (Codex Spark buckets share the Codex agent), other
devices' usage (they show up as `unattributed`), and any upload of history (nothing is shared).
