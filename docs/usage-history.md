# Usage history

QuotaPilot records a local time series of quota windows and of tokens per agent session, so quota can be balanced between agents
and work: how fast each window burns, when it runs out, and which sessions or tasks used it. Design and reasoning:
[PLAN-usage-history.md](PLAN-usage-history.md).

Everything stays on the computer. Nothing in the history is shared, and `quotapilot share` does not read it.

## Recording

| Where | What records |
| --- | --- |
| macOS app | each Codex reading, each bridge snapshot (Claude status line, Antigravity, Cursor), each log scan |
| `quotapilot status`, `watch`, `route`, `record` | the same, once per run (`watch`: every cycle) |
| Windows and Linux tray | it polls `quotapilot status --json`, which records |

`quotapilot history on|off` turns recording off or on (it creates or removes a marker file). `QUOTAPILOT_HISTORY=0` in the environment also turns it off for that process and wins over the marker: `history on` does not override it (`history status` and `history on` say so). `quotapilot history status` shows the file and its size.
Uninstall removes the state folder, history included.

State folder: `~/Library/Application Support/QuotaPilot` (macOS), `$XDG_STATE_HOME/quotapilot` or `~/.local/state/quotapilot` (Linux),
`%LOCALAPPDATA%\QuotaPilot` (Windows).

| File | Content |
| --- | --- |
| `usage-history.jsonl` | the records, one JSON object per line |
| `usage-history-state.json` | what was already recorded (dedupe, newest token event) |
| `usage-tags.json` | task labels with their start and end times |
| `usage-history-salt` | the random salt for the hashes (keep private) |
| `usage-history.lock` | lock file shared by every writer |

Records are `{"k":"q", ...}` quota samples (`t`, `agent`, `acct`, `win`, `name`, `dur`, `used`, `reset`) and `{"k":"t", ...}` token buckets of one
minute (`t`, `agent`, `sess`, `cwd`, `model`, `inp`, `cr`, `cw`, `out`, `reason`, `calls`). Account, session and directory are SHA-256 hashes (truncated) made with a random per-install salt kept in `usage-history-salt` in the state folder; the salt is never exported, so the hashes cannot be looked up from a known id, and they differ between computers. They stay stable on this computer so rows can be joined.
Prompts, outputs and file contents are never read into the history. The file is not a stable interface; read it through `quotapilot history`.

Size is bounded: 14 days at full resolution, then thinned (quota samples every 30 minutes around the reset boundaries, tokens per hour), nothing after 180 days,
and a hard limit of 24 MB (oldest records go first).

## Labels

```
quotapilot tag "Sol review" --agent codex     # from now on, Codex work counts as "Sol review"
quotapilot tag builder --here                 # work in this directory (any agent)
quotapilot tag stop [LABEL]
quotapilot tag list [--json]
quotapilot tag run "Sol review" --agent codex -- codex exec ...   # label while the command runs; it also sees QUOTAPILOT_TASK
```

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
in that interval, by weighted token share (default weights follow list-price ratios: input 1, cache read 0.1, cache write 1.25, output 5; `--weights tokens` counts raw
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
  have `ratePerHour`, `rateBasis` (`recent` = the last hour, `cycle` = average since the window began, `none`) and a `forecast`. `outlook` is `onTrack`, `tight`
  (projected 90% or more at reset) or `exhausts` (`exhaustsAt` is then the epoch time it reaches 100%). `aheadOfEvenBurn` is used percent minus the percent an even
  burn would have used by now (positive = ahead of an even pace). `consumedPercent` is the percentage points of the window consumed in the range, and
  `unattributedPercent` the part no local session explains. Missing values are `null`.
- `rows[]`: percentage points consumed per `windowId` and `group` (for `--by hour`, `group` is the UTC hour start as an ISO 8601 time). `shareOfWindow` is `percent` over the window's `consumedPercent`.
- Times are Unix seconds (UTC); percentages are percentage points of the window (0 to 100), rounded to two decimals.
- Window ids: `codex:primary` and `codex:secondary` (5 hour and weekly), `claude:five_hour`, `claude:seven_day`, `antigravity:*`, `cursor:*`; Codex model buckets look like `codex_spark:primary`.

`history --csv` prints `rows` as `agent,window,window_label,by,group,percent,share_of_window,weight,input,cache_read,cache_write,output,reasoning,intervals`.

`history export --format json` prints schema `quotapilot.history.export/1`: the same object plus `intervals[]` (`agent, windowId, label, start, end, kind` (`increase` or `reset`),
`deltaPercent, coarse, resetEstimated, modelScoped, unattributedPercent, pieces[]` with `session, directory, task, percent, weight, tokens`), `quotaSamples[]` and `tokenBuckets[]`
(hashed ids; no account identifier). `--format csv` prints one line per interval piece: `start,end,agent,window,window_label,kind,delta_percent,coarse,session,directory,task,percent,weight,input,cache_read,cache_write,output`.

Exit codes: 0 done (also when nothing is recorded yet), 2 bad arguments, 1 a file could not be written.

## For a pacer

`quotapilot history --json --since 6h --by task` is enough to read per-window pace and the forecast. A window with `forecast.outlook` of `exhausts` and
`exhaustsAt` before `resetsAt` is running out; `forecast.leftAtReset` is what would remain at reset. `rows` with a `task` group answer how much a labelled job used.
