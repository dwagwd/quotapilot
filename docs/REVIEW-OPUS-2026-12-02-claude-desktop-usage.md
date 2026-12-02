# Review: Claude desktop-app usage source (534fba5..57c3ea8, branch claude-desktop-usage)

Reviewer: Claude Opus (independent, read-only). Files read with `git show 57c3ea8:<path>`; no tests run. The parser was checked against the real `plan-usage-history.json` on this Mac, reading only its structure and value ranges: version 2, keys `t/org/u{fh,sd}`, integer 0-100, one org, sorted, median gap about 4.7 h. It matches the parser.

## Verdict: CONDITIONAL PASS

Compliance is fine. Estimates are kept out of the router, alerts, share, stats and forecasts on all three surfaces. Fix the two must-fix items (M1, M2) before release.

## Compliance summary (PASS)
- The code makes no network calls, uses no OAuth, and reads no credentials, keychain, cookies or tokens. The only Claude app file it opens is `plan-usage-history.json` (`ClaudeDesktopUsage.load`, regular file, 8 MB cap). It does not use the Free/Pro/Max credentials, and it calls no undocumented Anthropic endpoint. Reading a local file the user owns is not "accessing the Services". The format is undocumented, so treat this as best-effort; the code already does, by accepting version 2 only.
- The org id is salted with a per-process UUID and hashed to 16 hex characters (ClaudeDesktopUsage.swift:81-82). `Anchor.organization` is internal, and nothing places it in the JSON output, the CLI text, `claude-desktop-calibration.json`, the control status or the export. In the history it shows up only as `HistoryKeys.account(<per-run hash>)`, which cannot be reversed. M1 below covers a side effect of that.
- Disclosure: PRIVACY, README, README.zh-TW, providers.md and CHANGELOG are honest and specific about what is read and what is not, and providers.md admits that only the macOS path was verified. Gap: there is no opt-out other than pointing the env var at a missing file, and `doctor` does not show the source (S2).

## Must fix

**M1 (High): duplicate anchor records in the usage history on every CLI run.** UsageHistory.swift:547-548 together with ClaudeDesktopUsage.swift:228/232 and QuotaPilotCLI/main.swift:298. Each `status`/`status --json` process records every anchor again with `account: anchor.organization`. That value is salted per process, so `last.acct == account` is never true across processes. Because `obs.time < last.t` lets an equal time through, the newest anchor (both windows) gets appended again on every run. The Windows/Linux tray polls `status --json`, so this happens about 2 records per poll, without end. The same thing happens when the macOS app and the CLI take turns writing. The `acct` value also changes on every run, which looks like account switching to anything that groups by acct.
Fix: record desktop anchors with `account: nil`, or a stable key such as a constant `"claude-desktop"`, since org separation already happens in `parse`. Also skip `obs.time <= last.t` for `source != nil`. Add a test that records the same anchors twice with different `account` strings and expects 0 new records.

**M2 (Medium, privacy setting): macOS keeps reading Claude logs after the agent-log setting is turned off.** UsageWidget/main.swift:160. `lazy var desktopEstimator = ClaudeDesktopEstimator(scanner: { [support, settings] in ... settings.agentLogsEnabled ...})` captures a copy of `settings` the first time it is used, and the scanner it builds is kept for the life of the process (`ensureTokens` only rebuilds when `from < scannedFrom`). Scenario: the user turns "Local agent logs" off, and the estimator keeps tailing `~/.claude/projects` until the app restarts. In the other direction, turning it on later has no effect. PRIVACY promises the setting controls this reading.
Fix: read `self.settings` when the scanner is built (`[weak self]`). Reset `scanner`, `tokens` and `seen` whenever `agentLogsEnabled` or the overrides change, and delete or ignore the calibration cache then (see L7).

## Should fix

**S1 (Medium): the seven-day estimate cannot see a weekly reset it never observed.** ClaudeDesktopUsage.swift:193-198, 216. `resetSince` only learns about resets from the status line's stored `resetsAt`. The users this feature is for (desktop app only) have no status line, so an anchor up to 7 days old is used even when the weekly reset has passed since. The chance of that is roughly age/7d: about 43% for a 3-day-old anchor. When it happens the card shows, say, "≈85%" while the real value is about 10%. The five-hour window has the same problem within 5 h.
Fix:
- (a) Infer the reset cadence from a drop in `sd` between consecutive anchors. Seven-day resets fall at a fixed weekly time, so project that bracket forward by 7 d and refuse anchors from before the projected reset.
- (b) Also project the status line's last `resetsAt` forward by k*duration (today only `reset <= now` is checked, not `reset + 7d`).
- (c) If neither works, cap the seven-day anchor age (for example 24 h) or show the anchor date prominently.
- Whichever you pick, document the limitation in providers.md.

**S2 (Medium, transparency): no opt-out, and the source is invisible in diagnostics.** QuotaPilotCLI/main.swift:132-139 and UsageWidget/main.swift:609. The CLI and the Windows/Linux tray read the file whenever it exists. macOS gates it on `options.bridges`, so the surfaces disagree. The consent text says integrations are "off until you turn them on", and this source is not covered by that.
Fix: add a setting or flag, for example `claudeDesktopEstimate` (default on is acceptable since it is documented, or off to match the consent model), and honour it in both the CLI and the macOS app. Accept `QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE=off`. Have `doctor` print the resolved path, whether it exists, the anchor count, the newest anchor age and the calibration state, without the org.

**S3 (Medium, performance): log scans that cannot produce a reading, on every tray poll.** ClaudeDesktopUsage.swift:296-307. On a cache hit a fresh CLI process scans from `max(newest.time, now-8d)`. With an anchor that is days old, every `status --json` poll rescans days of `~/.claude/projects`. With an anchor older than 7 d, no reading is possible, yet up to 8 d still get scanned. A cache miss scans 8 d inside a tray poll.
Fix: return early, without scanning, when the newest anchor is older than 7 d, when both calibrations are nil, or when the status line wins for every window that has an anchor. Then run the 5 h and 7 d gates before `ensureTokens`.

**S4 (Low): "estimate · Estimate · ..." on the macOS card.** UsageWidget/main.swift:912. `l.text("estimate") + " · " + l.text("claudeDesktopEstimate")`, and the second string already begins with "Estimate ·" in all 10 languages. The observation label (928) repeats the note a third time. Fix: drop the `l.text("estimate")` prefix.

## Low / nice to have
- **L1:** future anchors. `parse` accepts anchors up to now+300 s, but `estimate` then requires `age >= 0`, so a newest anchor 1-300 s in the future (clock skew) blanks that window instead of falling back. Fix: clamp the age with `max(0, now - anchor.time)`, or choose `last(where: time <= now)` (ClaudeDesktopUsage.swift:97, 202-204).
- **L2:** calibration edge. Anchors from `from - 5h` are allowed (line 303), but tokens are only scanned from `from`. A pair that straddles `from` undercounts tokens, so tokens-per-percent comes out too low and the estimate overshoots. Fix: filter anchors to `>= from`.
- **L3:** a pair that spans an unseen reset (old 60%, then reset, then new 70% within the gap) inflates the ratio. The median helps, but a pair should be rejected when its tokens imply a rise much larger than the observed one, or when a status-line reset falls between the two anchors.
- **L4:** the macOS estimator's `tokens` and `seen` grow for the life of the app and are never pruned below `now - calibrationLookback` (ClaudeDesktopUsage.swift:263-272).
- **L5:** `writeStatus` control JSON (UsageWidget/main.swift:2634): when the selected item is an estimate, `usedPercent` is published without a flag (only `windows[].estimate` carries it). Add `selectedIsEstimate`, or publish null.
- **L6:** older builds that read the shared history (for example a macOS app older than the CLI) ignore `src`. They would treat `claude:*:desktop` samples as exact Claude quota in attribution and forecasts. Consider a different record kind (`k:"qe"`) so old readers skip these records.
- **L7:** the calibration cache is keyed only by `anchorAt`. A nil calibration computed while logs were off stays until the next anchor. Add an `agentLogsEnabled` / sources fingerprint to `Cache`.
- **L8:** Windows: a Store/MSIX install of Claude keeps its data under `%LOCALAPPDATA%\Packages\<pkg>\LocalCache\Roaming\Claude\`. Probe that path as a fallback, or say in the docs that the env override covers it.
- **L9:** `samples.suffix(maxSamples)` runs before sorting. In an unsorted file it could drop the newest samples. The real file is sorted, so this is cosmetic.
- **L10:** in the tray (CardModel.cs), `card.claude.hint` (connect the status line) is hidden whenever an estimate exists. That hides the route to exact data. Consider keeping a shortened hint.
- **L11:** the CLI text line and the JSON `note` are English only (consistent with the rest of the CLI; OK).

## Verified OK
- Router: `headroom` and `routableAgents` skip `isEstimate`. The CLI and tray never put estimates in `windows`, so `routerObject`, `share`, MCP and alerts never see them.
- macOS: alerts (`checkQuotaAlerts`, including the advice list), `statsStore.recordQuota`, `currentShareReports` (the community comparison too) and `recordLimitSightings` all exclude estimates; `limitReached` is false and `resetsAt` is nil. The rate is shown as unavailable.
- History command: pace, attribution and forecasts use `quota` filtered by `!isEstimate`. The export lists estimates separately as `estimateSamples` (CSV export leaves them out).
- Tray: estimate rows have `Used = null`, `Severity.Unknown`, `Stale = true`, and an "≈" prefix. `QuotaAlerts` iterates `snapshot.Windows` only. The parser clamps values to 0-100 and requires `asOf` and `id`.
- Calibration math: requires a rise of at least 2 and `t2 > t1`, uses only positive token sums, guards `calibration > 0`, caps at 100, and needs at least 2 pairs (median of the newest 6). There is no division by zero and negative deltas are skipped.
- Status line wins: the macOS app and CLI return early when the status line is fresh and covers both windows. Per window, a status reading that is fresh or newer than the anchor suppresses the estimate. A status-observed reset after the anchor drops the anchor.
- Strings: `claudeDesktopEstimate` / `card.claude.estimate` exist in all 10 languages (en, zh-Hant, zh-Hans, ja, ko, es, fr, de, pt-BR, it) on both macOS and the tray, and the map entry was added.

## Test gaps that matter
1. History dedupe across processes (M1): record the same anchors twice with different account values and expect no growth.
2. The agent-log setting toggled at runtime on macOS (M2): the estimator must stop reading.
3. A seven-day anchor with a reset between it and now, both with and without a status line (S1).
4. A newest anchor a few seconds in the future (L1).
5. A calibration pair that straddles a reset or the lookback edge (L2, L3).
6. A guard test that the estimator does not scan logs when the anchor is older than 7 d (S3).
7. A Windows path test with `APPDATA` unset (falls back to home) is present, but nothing covers the MSIX location.

## Ruling (builder, 2026-12-02)

| Item | Ruling | Where / test |
|---|---|---|
| M1 | Fixed. Anchors are recorded with no account (organizations are already separated by `parse`), and an estimate sample whose time is not newer than the last recorded one is skipped. | `ClaudeDesktopUsage.historyObservations`, `UsageHistoryRecorder.record`; `testNoRecordIsAppendedTwiceForTheSameAnchorsWhateverAccountOrRun` |
| M2 | Fixed. The estimator takes a `Configuration` (enabled, log sources or nil) that the macOS app and the CLI set from the settings before every call; a change drops the scanner, tokens and seen set; nil sources read no log. | `ClaudeDesktopEstimator.current`; end-to-end test, M2 part |
| S1 | Fixed as asked: the weekly cadence is inferred from a drop of `sd` between anchors (or the status line's `resetsAt`) and projected forward by whole weeks; an anchor from before a possible reset is refused; without a cadence a seven-day anchor is capped at 24 h. Remaining limitation (documented in docs/providers.md): the five-hour window has no fixed reset, so a five-hour anchor can describe a window that ended within its 5 h; usage outside the Claude Code logs is only added at the next anchor. | `Cadence`, `weeklyCadence`, `estimate`; `testSevenDayAnchorFromBeforeAnInferredWeeklyResetIsRefused`, `testSevenDayAnchorIsRefusedWhenTheStatusLinesWeeklyResetProjectsPastIt`, `testCadenceArithmetic` |
| S2 | Fixed. `quotapilot config claude-desktop on\|off` (default on), honoured by the CLI, the macOS app (Settings → Privacy) and the tray (Settings, via the CLI); `QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE=off`; a `doctor` section (path, exists, samples, newest age, calibration; text and JSON). Strings in all 10 languages. | `testSwitchedOffEstimatorReadsNothingAndHasNoAnchors`, `testDoctorDiagnostics...`, `testDoctorReportPrintsTheDesktopLine`, `testTheSettingDefaultsToOnAndRoundTrips`, C# `ClaudeDesktopSettingParsesFromConfigAndDefaultsToOn` |
| S3 | Fixed. `current` returns before any scan when the newest anchor is older than 7 d, when the status line wins every window, when logs are off, or when the saved calibration is empty. | `testNoLogIsReadWhenNoReadingIsPossible` |
| S4 | Fixed (macOS card: one note, not three). UI-only, no automated test. | `UsageWidget/main.swift` render |
| L1 | Fixed: the newest anchor that is not in the future is used. | `testAnchorAFewSecondsInTheFutureIsSkippedNotBlanking` |
| L2 | Fixed: calibration uses only anchors inside the scanned range. | `estimator.current`; covered with L3 by the calibration tests |
| L3 | Fixed for seven-day pairs a reset may fall inside; five-hour pairs are already limited to 5 h gaps. | `testCalibrationIgnoresAPairThatMayContainAReset` |
| L4 | Fixed: tokens and the seen set are pruned to the 8-day lookback. | `ensureTokens` |
| L5 | Fixed: the control status carries `selectedIsEstimate`. UI-side, no automated test. | `writeStatus` |
| L6 | Deferred. A separate record kind (`k:"qe"`) touches compaction, state rebuild and every reader of `isQuota`; the risk of a mistake there is higher than the gain. Older builds that read the shared history see `claude:*:desktop` windows as extra Claude windows, labelled "(estimate)" in their name and with no reset time; the `src` field marks them for new readers. Revisit when the history schema next changes. | none |
| L7 | Fixed: the calibration cache carries the log-source key; a different key recomputes. | M2 part of the end-to-end test |
| L8 | Documented (providers.md): MSIX path is unverified; the environment override covers it. | docs |
| L9 | Fixed: samples are sorted before the cap is applied. | `testTheNewestSamplesSurviveAnUnsortedOverlongFile` |
| L10 | Fixed: the tray keeps the connect hint next to an estimate. | C# `CardShowsEstimates...` |
| L11 | Accepted as is (CLI text stays English like the rest of the CLI). | none |
