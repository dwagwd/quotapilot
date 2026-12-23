# Usage history

Coderation records a local time series of quota windows and of tokens per agent session, so quota can be balanced between agents
and work: how fast each window burns, when it runs out, and which sessions or tasks used it. Design and reasoning:
[PLAN-usage-history.md](PLAN-usage-history.md).

Everything stays on the computer. Nothing in the history is shared, and `quotapilot share` does not read it.

## Recording

| Where | What records |
| --- | --- |
| macOS app | each Codex reading, each bridge snapshot (Claude status line, Antigravity, Grok Build), each log scan |
| `quotapilot status`, `watch`, `route`, `record` | the same, once per run (`watch`: every cycle) |
| Windows and Linux tray | it polls `quotapilot status --json`, which records |

`quotapilot history on|off` turns recording off or on (it creates or removes a marker file). `QUOTAPILOT_HISTORY=0` in the environment also turns it off for that process and wins over the marker: `history on` does not override it (`history status` and `history on` say so). `quotapilot history status` shows the file and its size. `history off` exits 0 only when recording really is off: it writes the marker, then waits for a recorder that is in the middle of a write (every recorder checks the marker again after taking the lock); if the marker cannot be written, or a recorder keeps the lock for 10 seconds, it says so and exits 1.
Uninstall removes the state folder, history included.

State folder: `~/Library/Application Support/QuotaPilot` (macOS), `$XDG_STATE_HOME/quotapilot` or `~/.local/state/quotapilot` (Linux),
`%LOCALAPPDATA%\QuotaPilot` (Windows).

| File | Content |
| --- | --- |
| `usage-history.jsonl` | the records, one JSON object per line |
| `usage-history-state.json` | what was already recorded: newest quota reading and token event per agent, and salted hashes of the calls already counted (never the provider's own session or call ids). It also holds the batch being written until the write is complete, so an interruption is finished on the next run instead of losing or doubling it. An unreadable state is rebuilt from the history file. |
| `usage-tags.json` | task labels with their start and end times |
| `budget-status-cache.json` | the `budget` block of the last `status --json`, written through a 0600 temporary file and renamed, keyed by the salted live account and reused for 120 seconds (not past a window's reset, and the recording flag is read again) so a poll does not read the whole history again; never written or read when the live account is unknown; a damaged or incomplete file is ignored; safe to delete |
| `usage-history-salt` | the random salt for the hashes (keep private) |
| `usage-history.lock` | lock file shared by every writer: an operating-system lock (`flock`, `LockFileEx` on Windows) that is released when its holder ends, so a slow holder is never pushed aside and a dead one never blocks anyone |

Records are `{"k":"q", ...}` quota samples (`t`, `agent`, `acct`, `win`, `name`, `dur`, `used`, `reset`) and `{"k":"t", ...}` token buckets of one
minute (`t`, `agent`, `sess`, `cwd`, `model`, `tier`, `inp`, `cr`, `cw`, `out`, `reason`, `calls`; `tier` is only written for a non-standard Codex service tier such as `fast`). Account, session and directory are SHA-256 hashes (truncated) made with a random per-install salt kept in `usage-history-salt` in the state folder; the salt is never exported, so the hashes cannot be looked up from a known id, and they differ between computers. They stay stable on this computer so rows can be joined.
Prompts, outputs and file contents are never read into the history. The file is not a stable interface; read it through `quotapilot history`.

If the salt file is damaged (shorter than 32 characters and not being written by another process) nothing is recorded and `tag --here` / `--dir` stop with an error, because identifiers made with a throwaway salt would never match again; delete `usage-history-salt` to start a new salt.

Size is bounded: 14 days at full resolution, then thinned (quota samples every 30 minutes around the reset boundaries, tokens per hour), nothing after 180 days,
and a hard limit of 24 MB (oldest records go first). Thinning keeps attribution intact: old token buckets are merged only within the same hour, session, directory, model, task label and the stretch between two quota samples (or reset times) of their agent, so `--by task` gives the same answer before and after. The file is replaced only after it was read completely and the new one was written completely; a read error leaves it untouched. Lines over 1 MiB are skipped, and a file bigger than four times the hard limit is read from its newest end.

## Labels

```
quotapilot tag "Sol review" --agent codex     # from now on, Codex work counts as "Sol review"
quotapilot tag builder --here                 # work in this directory (any agent)
quotapilot tag stop [LABEL]
quotapilot tag list [--json]
quotapilot tag run "Sol review" --agent codex -- codex exec ...   # label while the command runs; it also sees QUOTAPILOT_TASK
```

`tag run` ends exactly the tag it started (by id), so another job's open tag with the same label, in another directory or for another agent, stays open. `tag stop LABEL` ends every open tag with that label.

`quotapilot tag` without a label uses `$QUOTAPILOT_TASK`. A token bucket takes the most specific label covering its minute (agent and directory, then
one of them, then neither); the latest start wins between equals; no label means `untagged`. Directories match exactly (a worktree is a different directory).

## Reading it

```
quotapilot history [--agent AGENT] [--window 5h|wk|1d|N] [--since 24h|7d|2w|DATE] [--by window|session|task|hour] [--weights priced|tokens] [--json|--csv]
quotapilot history export --format csv|json [--out FILE] [same filters]
```

`--by` chooses how consumption is grouped. `window` (default) gives the per-window summary and forecast, `session` the hashed session ids, `task` the labels
(`untagged`, `unattributed` for the part no local session explains), `hour` UTC hours.

A model-specific window (`codex_spark:*`) is attributed only to sessions whose model name contains that model (`spark`); with none it is `unattributed` and the interval has `modelScoped: true`. The main Codex limit counts every Codex session. A date without a time in `--since` is local midnight.

How consumption is attributed: between two samples of one window, the percentage points it grew are split across the sessions of the same agent that used tokens
in that interval, by weighted token share (the weights depend on what is known about the models: rate-card credits for Codex, API price ratios for other agents, see "Attribution weighting" below; the legacy fixed weights are input 1, cache read 0.1, cache write 1.25, output 5; `--weights tokens` counts raw
tokens). A reset inside the interval counts from the old reset time with the new window's value. Samples more than 30 minutes apart are marked `coarse`;
more than 6 hours apart are not attributed (`skippedGapPercent`). It is an estimate: other devices and web use show as `unattributed`, and the provider's
reading is rounded and may lag.

## JSON schema `quotapilot.history/1`

`--json` prints one object. Fields are only ever added within a schema version.

```json
{
  "schema": "quotapilot.history/1",
  "generatedAt": 1800000000,
  "range": {"since": 1799913600, "until": 1800000000, "hours": 24},
  "filters": {"agent": null, "window": null},
  "by": "task",
  "weights": "priced",
  "recording": {"enabled": true, "quotaSamples": 1200, "tokenBuckets": 900, "fileBytes": 250000, "firstRecordAt": 1799000000, "lastRecordAt": 1800000000},
  "windows": [
    {
      "agent": "codex", "windowId": "codex:primary", "name": "Codex", "durationMins": 300, "label": "5h",
      "observedAt": 1800000000, "usedPercent": 34, "resetsAt": 1800007200,
      "status": "fresh",
      "ratePerHour": 24, "rateBasis": "recent", "cycleAveragePerHour": 8,
      "forecast": {"projectedUsedAtReset": 82, "leftAtReset": 18, "exhaustsAt": null, "outlook": "onTrack",
                   "elapsedShare": 0.6, "evenBurnPercent": 60, "aheadOfEvenBurn": -26},
      "consumedPercent": 24, "unattributedPercent": 0
    }
  ],
  "rows": [
    {"agent": "codex", "windowId": "codex:primary", "label": "5h", "group": "builder", "percent": 24, "shareOfWindow": 1, "weight": 51000,
     "tokens": {"input": 12000, "cacheRead": 0, "cacheWrite": 0, "output": 0, "reasoning": 0, "total": 12000}, "intervals": 12}
  ],
  "coverage": {"intervals": 12, "coarseIntervals": 0, "resetIntervals": 0, "skippedGapPercent": 0, "discardedCorrections": 0},
  "openTags": [{"label": "builder", "since": 1799990000, "agent": "codex", "directoryScoped": false}]
}
```

- `windows[]`: the latest sample of each recorded window. `status` is `fresh` (observed within 2 hours), `stale` or `reset` (its reset time passed); only `fresh` windows
  have `ratePerHour`, `rateBasis` (`recent` = the last hour, only when samples cover that hour with no gap over 30 minutes; `cycle` = average since the window began, `none`) and a `forecast`. `outlook` is `onTrack`, `tight`
  (projected 90% or more at reset) or `exhausts` (`exhaustsAt` is then the epoch time it reaches 100%). `aheadOfEvenBurn` is used percent minus the percent an even
  burn would have used by now (positive = ahead of an even pace). `consumedPercent` is the percentage points of the window consumed in the range, and
  `unattributedPercent` the part no local session explains. Missing values are `null`.
- `rows[]`: percentage points consumed per `windowId` and `group` (for `--by hour`, `group` is the UTC hour start as an ISO 8601 time). `shareOfWindow` is `percent` over the window's `consumedPercent`.
- Times are Unix seconds (UTC); percentages are percentage points of the window (0 to 100), rounded to two decimals.
- Window ids: `codex:primary` and `codex:secondary` (5 hour and weekly), `claude:five_hour`, `claude:seven_day`, `antigravity:*`, `cursor:*`; Codex model buckets look like `codex_spark:primary`.

`history --csv` prints `rows` as `agent,window,window_label,by,group,percent,share_of_window,weight,input,cache_read,cache_write,output,reasoning,intervals,credits,api_cost_usd,weighting`. The first fourteen columns are the 0.9.x columns in their old positions; the three new ones are appended.

`history export --format json` prints schema `quotapilot.history.export/1`: the same object plus `intervals[]` (`agent, windowId, label, start, end, kind` (`increase` or `reset`),
`deltaPercent, coarse, resetEstimated, modelScoped, unattributedPercent, pieces[]` with `session, directory, task, percent, weight, tokens`), `quotaSamples[]` and `tokenBuckets[]`
(hashed ids; no account identifier). `--format csv` prints one line per interval piece: `start,end,agent,window,window_label,kind,delta_percent,coarse,session,directory,task,percent,weight,input,cache_read,cache_write,output,unit_weight,weighting` (the last two are new and appended).

Exit codes: 0 done (also when nothing is recorded yet), 2 bad arguments, 1 a file could not be written.

## Attribution weighting and the new fields

How the percentage points of an interval are split between sessions depends on what is known about the models. Per interval:

- `weighting: "rateCard"` (Codex windows): every bucket has a rate on OpenAI's rate card, so tokens are weighted by credits (input, cached input and output rates; cache writes count 0; a fast service tier counts 2x; an unknown model of a known family uses the family's newest rate and sets `assumedRate`). Ratios only, see docs/providers.md "Budget by model (Codex)".
- `weighting: "apiPrice"` (other agents): every bucket's model has an API list price, so tokens are weighted by the price ratio (labelled as such; not a plan rate).
- `weighting: "tokens"`: the legacy weights (input 1, cache read 0.1, cache write 1.25, output 5), used when any bucket has no rate or price, and always with `--weights tokens`.

A summary row can carry `weighting: "mixed"` when its intervals differ. Units are never added to each other. New fields (additive; older readers ignore them):

- `rows[]` and CSV: `weight` (always the legacy token weight), `credits` (rate-card credits of the pieces that had a rate), `apiCostUSD` (six decimals; CSV column `api_cost_usd`), `weighting`. In the CSV these are appended after `intervals`, so readers that go by position keep working.
- `history export --format json`, `intervals[]`: `weighting`, `credits`, `assumedRate`, `fastTier`; `pieces[]`: `unitWeight` (the weight in the interval's own unit).
- `tokenBuckets[]` in the export: `tier` (the Codex service tier, e.g. `fast`; `null` for the standard tier). In the stored file the field `tier` is omitted for standard.
- `coverage.weightings`: how many intervals used each weighting.

## `quotapilot budget` and the `budget` block of `status --json` (schema `quotapilot.budget/1`)

`quotapilot budget --json` prints one object; `status --json` carries the same object under `budget` (older consumers ignore the key; it is additive and versioned by its own `schema`). The status block is computed at most once per 120 seconds (`generatedAt` says when), and only for the live Codex account. Fields are only ever added within a version. Everything is an estimate except `usedPercent`, `resetsAt` and `observedAt`, which are the provider's reading.

```json
{
  "schema": "quotapilot.budget/1",
  "generatedAt": 1800000000,
  "estimate": true,
  "scope": "currentAccount",
  "account": "match",
  "unavailable": null,
  "recording": {"enabled": true},
  "rateCard": {"source": "https://help.openai.com/en/articles/20001106", "title": "ChatGPT Rate Card (Business, Enterprise/Edu credit-based pricing)",
               "readAt": "2026-12-14", "use": "credit ratios between models only; the size of the allowance is learned per account"},
  "newestTokenAt": 1799999000,
  "windows": [
    {
      "id": "codex:primary", "window": "5h", "estimate": true,
      "usedPercent": 42, "remainingPercent": 58, "resetsAt": 1800007200, "observedAt": 1799999900, "readingAgeSeconds": 100,
      "partialAccountWindow": false,
      "limitReached": false,
      "calibration": {"state": "ready", "samples": 215, "samplesNeeded": 8, "totalDeltaPercent": 738, "minTotalDeltaPercent": 5,
                      "percentPer1000Credits": 501, "spread": 115, "rough": false, "assumedSamples": 0, "fastSamples": 0,
                      "calibratedAt": 1799990000, "ageSeconds": 10000, "lookbackDays": 14},
      "converted": true, "weighting": "rateCard", "scaledToUsed": false,
      "explainedPercent": 30.1, "notFromThisComputerPercent": 11.9, "remainingCredits": 115.7, "unratedTokens": 0,
      "byModel": [{"model": "gpt-6-2-sol", "displayName": "gpt-6.2-sol", "calls": 40, "tokens": 5200000, "credits": 60.1, "percent": 30.1, "assumedRate": false, "fast": false}],
      "outlook": [{"model": "gpt-6-2-sol", "displayName": "gpt-6.2-sol", "turnsLeft": 120, "tokensLeft": 3400000, "medianCreditsPerCall": 0.96, "sampleCalls": 800, "assumedRate": false, "fast": false}],
      "notes": []
    }
  ]
}
```

- `scope`: `history` for `quotapilot budget` (the recorded history; only the account of the newest recorded Codex reading, never a mix of accounts) and `currentAccount` for the `status --json` block. In the status block `account` is `match` (every window shown belongs to the live Codex account; windows recorded for another account are left out and do not change this), `mismatch` (the history holds windows of other accounts only; `unavailable` is `accountChanged`) or `unknown` (the poll named no account: no windows, `unavailable` is `noLiveAccount`). `history` reports `latestRecorded` (the newest reading names one account) or `unknown` with `unavailable` `accountUnknown` (it names none, or two at once). A consumer must not show a block whose `unavailable` is not null. `recording.enabled` says whether recording is on (off: the history only goes as far as it was last written).
- `windows[]`: `codex:primary` (`window: "5h"`) and `codex:secondary` (`"weekly"`) when a current reading exists; empty without one. A window whose reset time has passed is left out. `newestTokenAt` is the newest Codex token bucket in the part of the history that was read (the last 14 days plus the sample gap), `null` when there is none.
- `calibration.state` is `ready` or `notEnoughData`. With `notEnoughData`, `samples` of `samplesNeeded` clean samples (and `totalDeltaPercent` of `minTotalDeltaPercent` points) were found, `percentPer1000Credits`, `spread`, `calibratedAt` may be `null`, and `converted` is `false`: then `remainingCredits`, `explainedPercent`, `notFromThisComputerPercent` and every `byModel[].percent` are `null` and `outlook` is empty. Show no conversion in that case. `byModel[].credits` and `tokens` are still facts of the rate card and the logs.
- `calibration.rough` is true when the spread is large against the typical ratio. `ageSeconds` is the age of the newest clean sample.
- `byModel[]`: models that used the window up to the reading, largest first. `model` is the canonical grouping id (`gpt-6-2-sol`, `unknown` for calls the log named no model for); `displayName` is the model id as the logs spell it (the most recent spelling, `null` for `unknown`), which is what to show. `percent` is percentage points of the window. Even when `converted` is true a model without a rate card entry has `credits` and `percent` `null` and its tokens count in `unratedTokens`. `explainedPercent` is the sum of the shares. `notFromThisComputerPercent` (shown as "unexplained by local logs") is the rest of `usedPercent`: other devices or the web, tokens the logs do not show, unrated models, or calibration error; mixed local and remote use in one interval cannot be told apart. `scaledToUsed` means the shares were scaled down to fit `usedPercent`.
- `outlook[]`: only for a model with a rate that had calls in the last 14 days (since the account began, for a partial window) and a positive median credits per call; empty when `converted` is false. `turnsLeft` (remaining credits over `medianCreditsPerCall`, rounded down) and `tokensLeft` (rounded down). `fast` is true when any call behind the median ran on the fast tier (the projection mixes tiers). Turns and tokens are for that window alone; a call also needs room in the other window.
- `notes[]` codes: `roughCalibration`, `assumedRate` (a model without its own rate card row used its family's), `fastTier` (counted at 2x; also set when only the outlook includes fast calls), `scaledToUsed`, `unratedModels`, `staleCalibration` (newest clean sample older than 48 h), `partialAccountWindow`, `limitReached` (the backend reports the limit as reached: `remainingPercent` is 0, `remainingCredits` 0 and `outlook` empty), `staleReading` (reading older than 1 h), `tokenHistoryBehind` (recorded Codex tokens end more than 6 h before the reading, or none are recorded).
- Numbers: times are Unix seconds (UTC, whole seconds); percentages are percentage points rounded to two decimals; credits and rates keep six significant digits (a positive amount never rounds to zero); a value JSON cannot carry (NaN, infinity) is `null`. If the report cannot be encoded at all it is `{"schema": ..., "unavailable": "notEncodable", "windows": []}`.

`quotapilot budget [--window 5h|weekly] [--json]`: exit 0 also when nothing is recorded yet, 2 for bad arguments. `quotapilot doctor --json` has `budgetCalibration` (per window id: `state`, `samples`, `samplesNeeded`, `totalDeltaPercent`, `rough`, `calibratedAt`, `ageSeconds`, `currentWindow`: false when the window's reset time has passed, so `budget` shows nothing for it although the calibration may be ready). `quotapilot --json budget` is the same as `budget --json`.

## For a pacer

`quotapilot history --json --since 6h --by task` is enough to read per-window pace and the forecast. A window with `forecast.outlook` of `exhausts` and
`exhaustsAt` before `resetsAt` is running out; `forecast.leftAtReset` is what would remain at reset. `rows` with a `task` group answer how much a labelled job used.
