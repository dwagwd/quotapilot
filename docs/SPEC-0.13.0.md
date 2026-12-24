# Delivery spec: 0.13.0 (draft)

2026-12-25. Base: 0.12.0 (`v0.12.0`). Status: planned; nothing here is released.

## Items, in order

| # | Item | State |
|---|---|---|
| 1 | `doctor --json` reports folders it could not list | Written on `claude/doctor-unlisted-folders`; reviewed PASS 2026-12-25, follow-up fixes on the same branch still need a recheck |
| 2 | Gemini and Antigravity reader corrections | Only what the 2026-12-25 audit confirms against upstream sources |
| 3 | Window dollar estimate, redone | **Not in 0.13.0.** Failed its review and both rechecks; code kept on branch `claude/window-value`; plan in "Back to planning" below |
| 4 | GitHub Actions updates (Dependabot pull request 1) | Not started |
| – | Muse Code (issue 4) | Blocked: needs `muse usage --json` output from a real account |

Items 1, 2 and 4 can ship without item 3. If item 3 fails its review twice, it goes back to planning and the others ship alone.

## 1. Doctor

- 1.1 `unlistedFolders` is present for every log source, a count, 0 when all folders were listed.
- 1.3 `stats` warns on the error stream and lists `incompleteSources` in its JSON, as `stats --by` already does.
- 1.4 A changed count is saved at once, so `doctor` agrees with the warning that points to it.
- 1.5 Open question, not planned yet: `share` sends window reports even when an agent's logs could not all be read, so a shared figure can be too low. Leaving such reports out needs a rule that does not silence someone for one old unreadable file.
- 1.2 No path, folder name or account appears in the JSON.
- Verification: `testDoctorJSONReportsFoldersThatCouldNotBeListed`, the four tests added to `ScanHealthValidationTests`, CI on all platforms.

## 2. Gemini and Antigravity

The audit of 2026-12-25 read both sources (Gemini CLI `main`); it used no real account. It found no double counting, and the basic Gemini token sums are right.

Done on the branch, with tests in `GeminiRecordingTests`:

- 2.a `GEMINI_CLI_HOME` moves the recordings (`utils/paths.ts`).
- 2.b A subagent's recording counts toward its parent session (`services/chatRecordingService.ts`).
- 2.c A reply recorded without a model takes the last model named in the same recording (`core/geminiChat.ts`).
- 2.d The provider document names what the recordings leave out: model routing, web search, and the `.json` files of version 0.38 and earlier.

Still to do:

- 2.e **Prices by date (done on the branch: `DatedPrices.swift`, tests in `DatedPricesTests`).** A price had no start or end date, so a price change re-prices all earlier use. Gemini 3.8 Flash doubles on 2027-01-01 ($0.75 / $3.75 to $1.50 / $7.50), and Gemini 4 Carbon and Argon used before 2026-12-01 are priced at the newer rate. The known periods stand in a small table beside the generated one, because the daily site job rewrites the generated file; the cost is taken by the time of the use. From the change on, a table row that differs from the old price wins over the planned one. If the vendor calls the change off, remove it from the list by hand. Open: the site still shows the price in `models.json`, which the normal price review must update on 2027-01-01. This should ship before 2027-01-01, or soon after.
- 2.f **Missing prices (done on the branch for the models with one price; in `DatedPrices.swift`, so the site is unchanged).** Priced: 3 Flash, 3.5 Flash-Lite, 3.1 Flash-Lite, 2.5 Flash-Lite, 3.6 Flash. Still unpriced: 3.1 Pro and 3 Pro, 2.5 Pro, 2.5 Flash, 3.5 Flash. Original finding: Of the models Gemini CLI names itself, only 3.8 Flash (and 3.6 Flash, by date) has a price; the others show as "not priced", so the dollar total is too low. Add them from the official price page. Models whose price depends on prompt size need the size of each call, which the five-minute sums lose: leave those unpriced and say so. Test: every model id Gemini CLI names has a price or stands on a list of unpriced models.
- 2.g **Antigravity quota age (suspected, needs a real account).** The bridge stamps a reading with the time the status script ran. If the CLI sends an unchanged, cached quota again, an old reading looks new, and the router may trust it. First record what the CLI really sends over an hour of use; change the bridge only if this is seen.

- 2.h **Small points from the review of the branch (all low; done on the branch with tests).** A shorter `--hours` can clear the unreadable-file count a longer one saved, so `doctor` then says nothing: store the window with the status. A Gemini reply without a model whose last named model lies outside the last 4 MB read stays without a model (tokens are right). Add a test for a reply and its model in different chunks. A model that is priced in only one of its periods can show "not priced" or a part of its cost, depending on row order: count unpriced tokens per line. A source that already had unreadable files before the update is not logged as partial until it was whole once.

Rules for every change here:

- 2.1 Every change cites the upstream file or document it follows, and has a fixture built from that format. Fixtures are synthetic.
- 2.2 The tests fail before the change and pass after it.
- 2.3 The provider document keeps saying that these figures have not been checked against a real account until they have been.

## 3. Window dollar estimate

What it answers: what 100% of a plan-wide window would cost at API list prices, as measured on this computer.

### Back to planning (2026-12-25)

The major review, two rechecks and a closing review each found a way for a segment to cross a boundary that was seen somewhere else. The last four High findings (WV-10 to WV-13) all come from one decision: accepting a window whose length changed. The next version does not try to follow such changes:

- A limit gets an amount only when every reading of it, from every source, in the whole 22 days, has the same length. One reading with another length, or none, withholds the amount for the whole limit until it is out of the 22 days. This replaces 3.7i and removes the length bookkeeping. No window in the owner's history has more than one length, so nothing measured there is lost.
- Regression inputs: the sequences of WV-10 to WV-13, each expecting no amount at all.
- A test that makes random sequences with known resets, account, organization and length changes across one to three sources, and checks that no accepted segment crosses one. It has to exist before the next review.

### Why it was taken out

The review on 2026-12-24 (`REVIEW-2026-12-24-usage-monitor-astra3.md`) left two High findings. In both, a segment that should have been dropped still counted, so a wrong amount could be shown as if it were measured. The rule for the redo: **when it is not certain that a segment lies within one account and one reset cycle, drop it.** Showing "not enough data" is correct; showing a wrong amount is not.

### Calculation

Unchanged from the first version: readings of the last 14 days; a segment is a rise of at least 5 percentage points in the same window; value = list-price cost of the segment's tokens ÷ points × 100; the result is the weighted median with the 25th and 75th percentiles.

The code is a new pure function, split in two so that each half is tested alone:

1. `segments(readings, boundaries)` decides which segments are valid. It knows nothing about tokens or prices.
2. `value(segments, tokens, prices)` turns valid segments into an amount.

`boundaries` is one sorted list built before any segment is cut. Each entry has a reason (known reset, percentage drop, account change, organization change, unobserved gap) and the stretch of time in which it happened: after one moment, up to and including another. A reset seen only as a drop between two readings happened somewhere between them, not at the later one. A segment is valid only if it shares no time with any boundary. No state is carried from one segment to the next, which is where both High findings came from.

### Boundaries

- 3.1 Known reset: every reset time ever reported for the window is a boundary at that time, whether or not later readings repeat it. A gap in the readings never removes it. Reset times within 60 seconds of each other count as one boundary that reaches from the first to the last of them.
- 3.2 Drop: any fall in the percentage is a boundary from the earlier reading to the later one.
- 3.3 Gap: without a known reset, a gap of over 1 hour (5-hour window) or 24 hours (weekly) is a boundary from one reading to the next.
- 3.4 Account: any reading that names another account, or none where one is expected, is a boundary for all windows of that agent. The way back counts too: the boundary reaches from the last reading of one account to the first of the next, in both directions.
- 3.5 Desktop organization: the desktop parser also returns the times of samples that belong to another organization. Times only: no organization id or hash leaves the parser or is written to disk. The switch there and the switch back are both boundaries.
- 3.6 Desktop readings match a sample in the desktop file only when both time and percentage are equal, apart from rounding when stored (0.001 s and 0.001 points).
- 3.7 A desktop reading that is older than the oldest sample still in the file cannot be checked and is not used.

Decided while writing the code:

- 3.7a A gap counts as a boundary unless the readings on both sides report the same reset time.
- 3.7b A reset time that differs between two consecutive readings is a boundary between the two. Every weekly reset, reported or seen as a drop, is also projected 7 days back and ahead.
- 3.7c A segment longer than its window is dropped. Two different percentages at the same moment are not used and are a boundary.
- 3.7d The status-line and desktop readings of one Claude limit share their resets, whether reported, seen as a drop or seen as an early change of the reset time.
- 3.7e The history is read 22 days back, so that weekly resets before the 14 days still count.
- 3.7f Percentages are compared to a millionth of a point, so that a rise of exactly 5 points is not lost to binary rounding.
- 3.7g Only windows whose id ends in `primary`, `secondary` or `desktop` are listed. Any other id could carry text that must not be shown.
- 3.7h The organization of a desktop file is that of its newest sample. If that sample names none, or two samples share the newest time and differ, no reading in the file is used.
- 3.7i A window id can change its length (a plan change). Only readings with the latest length are used, and a change is a boundary from one reading to the next. Resets are still found in all readings, whatever their length.
- Known cost: after a week or more without readings that ends in a drop, the day of the weekly reset is unknown, and the week after it is not measured.
- Known cost: an idle 5-hour window that reports a sliding reset time gets extra boundaries, so fewer segments count.

### Required fixtures

Each row gives the readings and the exact expected outcome.

| Id | Readings (seconds: percent) | Expected |
|---|---|---|
| F1 (UM-02) | 0: 0%, reset 4200; 3900: 5%; 4500: 10%; 5100: 15%; 5700: 20%; no reset after the first | Valid: 4500–5100, 5100–5700. No amount |
| F2 (UM-03) | Org A 0: 0%, 600: 5%, 1200: 10%, 1800: 15%; org B 900: weekly 70%; all in one desktop file, B never recorded in the history | Valid: 0–600, 1200–1800. No amount |
| F3 | As F2 without B | Three valid segments, 15 points, an amount |
| F4 | F1 with the reset at 9000 | Valid: 3900–4500, 4500–5100, 5100–5700. The gap 0–3900 is dropped; an amount |
| F5 | Reset repeated 30 s apart by two readings | One boundary, 30 s long |
| F6 | Account changes and changes back between two readings of one window, seen only in the other window | The segment across it is dropped |
| F7 | A 14-point total rise in three segments cannot occur (3 × 5 = 15), so: two segments, 40 points | No amount |
| F8 | A segment whose tokens have no list price | Left out and counted as unpriced |
| F9 | A segment with a percentage rise and no local tokens | Left out and counted as skipped |

- 3.8 Property test: 1,000 generated series with a fixed seed and random resets, switches and gaps. No valid segment may contain a true reset or switch that some reading reveals.
- 3.9 Known-answer test: a generated history with a true value of $200 per window, reported as whole percentages, gives a median within 20% of $200. Rounding alone can shift a 5-point segment by up to one point.

### Output

- 3.10 Under 3 segments or 15 points: "not enough data" and the number of segments so far. No amount in any form, including JSON.
- 3.11 The range is always shown with the median. If the 75th percentile is more than twice the 25th, only the range is shown.
- 3.12 Text says it is an API list-price equivalent, that use on other devices or on the web makes it too low, and which date the price table is from.
- 3.13 More than 10% unpriced tokens: marked as too low. Desktop readings only: marked as estimated.
- 3.14 JSON has the same fields and no account, path or project name.
- 3.15 Gemini, Antigravity and single-model windows show nothing.
- 3.16 All ten languages; `LocalizationCompletenessTests` passes.

### Before release

- 3.17 Run on the owner's real history: record the segment count, the range and the drop reasons in the handoff, without amounts that identify the account. If the 75th percentile is more than three times the 25th for a window with 10 or more segments, the figure is not useful and item 3 is not released.
- 3.18 Dark and light screenshots of the statistics window.

## 4. Actions updates

- 4.1 One commit per action's major version, with the pinned commit hash checked against the action's own tag.
- 4.2 CI, Desktop and CodeQL pass on the branch. The release workflow cannot be fully run without a release, so its changed steps are listed in the handoff for the next release.

## Score and gate

| Area | Pass mark |
|---|---|
| Correctness | All fixtures F1–F9, 3.8 and 3.9 pass |
| Regression | Test count not below 891; no existing test weakened |
| Privacy | 1.2, 3.5 and 3.14 each have a test |
| Performance | The estimate on 14 days of history takes under 1 second in a release build, apart from reading the file |
| Copy | 3.10–3.13 checked in all ten languages |

Item 3 is a major feature, so it gets a major review; the other items get an ordinary review. Release needs PASS (or conditions fixed and rechecked), no open Critical or High finding, and CI green.
