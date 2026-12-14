# QuotaPilot 0.10.0 — Codex Astra pre-release review

**Verdict: FAIL — hold the release.**

The principal blockers are account isolation, privacy, and the reliability of remaining-budget estimates. I also found a confirmed Avalonia interaction defect, unsafe assumptions in file handling, and Windows portability issues.

The implementation has a good foundation. The pure budget calculations, calibration thresholds, companion drawing model, and existing-user settings defaults are substantially better covered than the integration boundaries where most of the remaining defects occur.

## Review scope

| Item | Result |
|---|---|
| Baseline | `v0.9.22` |
| Reviewed HEAD | `663c1e4` |
| Diff | 140 files, 14,871 insertions, 105 deletions |
| Selected Swift tests | **95 passed, 0 failed** |
| Release hygiene script | Passed, reporting **0.9.22** |
| Generated tray localization check | Passed |
| `git diff --check` | Failed |
| Repository changes made | None |

I inspected the diff, implementation, specifications, milestone reviews and rechecks. I also checked the published rate card, Avalonia pointer-capture implementation, and relevant platform documentation.

The Swift tests ran from the existing compiled XCTest bundle. The read-only environment prevented a clean rebuild and full integration run. Windows/Linux execution, live AppKit interaction, actual filesystem race tests, and CPU/memory profiling remain unverified.

### Finding summary

| Severity | Count |
|---|---:|
| CRITICAL | 0 |
| HIGH | 8 |
| MEDIUM | 13 |
| LOW | 3 |
| **Total** | **24** |

**Confirmed** means the defect follows from inspected implementation or verified dependency behavior. **Suspected** means the risk requires additional runtime or platform-specific verification.

For concise evidence references below, `Core/` means `Sources/UsageCore/`, `Widget/` means `Sources/UsageWidget/`, `Transport/` means `Sources/UsageTransport/`, `CLI/` means `Sources/QuotaPilotCLI/`, and `Tray/` means `desktop/QuotaPilotTray/`.

---

# HIGH findings

## QP-A-1 — Accountless token buckets contaminate another account's budget

**HIGH · Confirmed · Budget engine / history / all consumers**

**Evidence**

- `Core/UsageHistory.swift:53–57,564–580`
- `Core/UsageAttribution.swift:237–242,268–283`
- `Core/ModelBudget.swift:250–268,305–313,357–380`
- `Core/BudgetReport.swift:350–372`

Quota observations carry an account hash. Token buckets do not. The budget engine infers an account boundary independently for each window ID and filters the resulting windows against the live account only after attribution and calibration.

A concrete failure sequence is:

1. Account A reports only its five-hour window and uses Luna.
2. The user switches to B.
3. B reports a weekly window for which no earlier observation exists.
4. B's computed weekly budget includes A's Luna activity if it falls within that window.

There is no earlier weekly sample to establish `accountSince`. A similar A → B → A sequence can contaminate calibration when B reports a different window. Even with identical windows, the minute-bucket midpoint can assign activity from immediately before a switch to the next account.

`newestTokenAt` is also calculated across all Codex token buckets.

**Impact:** Another account's model usage, activity timestamps, calibrated allowances and remaining-turn estimates can appear in the CLI, cached status, Stats, or tray.

**Fix:** Build a provider-wide account timeline before attribution. Associate token events with a reliably established account at recording time where possible. Exclude ambiguous intervals and buckets crossing identity changes. Apply the same account partition to calibration, split, outlook and newest-token timestamps. Treat legacy unscoped history conservatively.

**Verify:** Add A/B fixtures with different reported windows, an A → B → A sequence, same-minute switches, and activity after the last confirmed observation. Assert that no model, token count, timestamp or converted estimate crosses accounts. Exercise cold and warm caches.

## QP-A-2 — Standalone budget and doctor can combine different accounts

**HIGH · Confirmed · CLI / diagnostics**

**Evidence:** `Core/ModelBudget.swift:365–380`, `Core/BudgetReport.swift:401–416,453–455,489–495,525–530`.

`analyze` selects the latest observation separately for each window. The standalone `budget` command and doctor calibration report use those results without first selecting a common account.

A current five-hour reading from B and a still-valid weekly reading from A can therefore appear together. The budget footer describes the calibration as belonging to “this account.”

The documented historical scope explains why the command does not fetch a live identity. It does not resolve this mixing problem.

**Impact:** Users can make decisions using two unrelated allowances presented as one budget.

**Fix:** Select the latest unambiguous recorded Codex account globally before selecting windows, including when `--window` is supplied. Omit other accounts and indicate that the result is historical. Suppress ambiguous results.

**Verify:** Seed two accounts with complementary windows. Check text, JSON, both window filters, and doctor. Each report must contain at most one account's data.

## QP-A-3 — Blank transport identities can collapse separate accounts into one

**HIGH · Confirmed · Codex transport / account identity**

**Evidence:** `Transport/Client.swift:355–357,410–420,442–444`, `Core/BudgetReport.swift:342–349`.

The transport hashes an account ID whenever the optional is present. Empty and whitespace-only IDs therefore become nonempty hashes. An empty account ID also takes precedence over the fallback email or separately retrieved account identity.

The downstream budget guard checks that the already-hashed identity is nonempty, which cannot detect this condition.

**Impact:** Distinct accounts returning a blank identifier can share the same history and cache identity. The existing isolation checks then report a match.

**Fix:** Trim and validate identities before hashing. Treat blank limit-response IDs as absent, wait for the account response, use a valid fallback if available, and otherwise return an unavailable budget.

**Verify:** Use a fake app-server returning empty and whitespace-only IDs in both response orders. Switch fallback identities between requests and confirm that cache entries and history remain isolated.

## QP-A-4 — Raw provider and model strings escape the privacy boundary

**HIGH · Confirmed · Budget, companion CLI, history and cache**

**Evidence**

- `Core/ModelAccounting.swift:59–75`
- `Core/ModelBudget.swift:263–279,309–326`
- `Core/BudgetReport.swift:227–233,314–327,423–439`
- `Core/AgentModels.swift:53–60`
- `Core/BudgetRates.swift:102–105`
- `Core/CompanionMood.swift:77,99–100,124–126`
- `Core/Usage.swift:43–47`

Model normalization accepts arbitrary strings. Price lookup removes vendor/path prefixes, but the budget separately preserves the original model string as `displayName`.

For example, a private deployment identifier ending in a recognized model name can receive a valid rate while its entire original identifier is returned in JSON, written to the cache and displayed in the interface.

Unknown model names and service tiers also accept essentially arbitrary text. Companion CLI text uses the provider's free-form name, and its JSON includes the provider's supplied window identifier.

The PNG implementation has a substantially better boundary through its fixed agent-name mapping in `Core/CompanionShare.swift:43–57`.

**Impact:** Private deployment names, account-like identifiers, project names, paths and terminal control characters can appear in new outputs or persisted data.

**Fix:** Introduce a shared safe public model-name representation. Allow recognized model IDs and tightly validated family/version forms. Map unsupported identifiers to a generic label. Normalize tiers to supported values and use fixed companion agent names. Apply these rules when reading old records and caches too.

**Verify:** Inject synthetic private prefixes, paths, account-like names, multiline strings and control characters into model, tier, limit name and ID fields. Scan every output, cache, tooltip, diagnostic and share artifact for the fixture values.

## QP-A-5 — A reached quota can still show remaining credits and turns

**HIGH · Confirmed · Budget correctness / live refresh**

**Evidence**

- `Core/Usage.swift:43–47,57–58`
- `Core/WindowsPerAgent.swift:32`
- `Core/UsageHistory.swift:374–379`
- `Core/ModelBudget.swift:302–326`
- `Core/BudgetReport.swift:302–309,349`
- `Widget/main.swift:977–984,1382–1384,2141–2155`

The card and Pilot recognize the backend's independent `limitReached` flag. The history observation discards it. Budget calculations subsequently derive remaining allowance exclusively from `100 - usedPercent`.

A backend response with 80% used and a reached limit can produce a grounded Pilot alongside a budget promising additional turns.

The 120-second cache compounds this problem. Its validity does not depend on the latest live usage or limit state. On macOS, an account change also starts the budget computation before recording the newly received quota, using an earlier timestamp that excludes the incoming observation.

**Impact:** Budget projections can claim usable capacity while the provider is already refusing further work.

**Fix:** Preserve availability as an optional history field, reconcile cached projections with live quota and reset state, and suppress projections when the limit is reached. Schedule the initial macOS calculation after its quota record is committed.

**Verify:** Test a calibrated 80% window with `limitReached=true`, a warm cache followed by exhaustion, an early reset, and an account switch with no previous history. Check every presentation surface.

## QP-A-6 — Internal review material and machine diagnostics enter the public source export

**HIGH · Confirmed · Release privacy**

**Evidence:** `docs/HANDOFF-model-budget.md:194–201`, `docs/REVIEW-2026-12-14-budget-B1.md.prompt.txt:1–23`, `scripts/release_files.py:4,14–26`, `scripts/check-release.py:21–28`.

The tracked release contains internal review prompts and workstation-specific diagnostic material, including personal environment information. The source-export allowlist recursively includes `docs` and does not restrict itself to tracked public documentation.

The release checker passes this content. Its pattern checks are insufficient for the material actually present.

**Impact:** Public repository history and source archives can expose unnecessary personal and development information. A locally generated archive can also incorporate untracked review documents.

**Fix:** Remove or sanitize internal prompts, machine-specific details and private handoffs before publication. Define a deliberate public-documentation inventory and restrict packaging to the intended tracked files. Expand privacy fixtures for the release checker.

**Verify:** Inspect the final Git tree and generated archive independently. Include synthetic personal paths, hostnames, review prompts and untracked documents in packaging tests. The public inventory must reject them.

## QP-A-7 — Identifier-only ad-hoc signing weakens application identity

**HIGH · Confirmed change, suspected permission impact · macOS packaging**

**Evidence:** `scripts/build.sh:60–64`, `docs/providers.md:119`, `docs/HANDOFF-model-budget.md:197–201`.

The new ad-hoc signing commands replace the normal code-hash requirement with a designated requirement containing only an identifier. This removes the signer or code-hash distinction from that requirement.

The change aims to preserve filesystem permissions across reinstalls. The handoff explicitly records that actual permission continuity was not tested.

Apple describes designated requirements as the mechanism for recognizing genuine updates while excluding unrelated code. See [Apple Technical Note TN2206](https://developer.apple.com/library/archive/technotes/tn2206/_index.html).

**Impact:** Code relying on the designated requirement may identify an unrelated build as the same program. Whether macOS actually preserves or transfers the relevant privacy grants remains unverified.

**Fix:** Restore the normal ad-hoc identity behavior for unsigned builds. Use a stable, appropriately signed identity for builds requiring upgrade continuity. Avoid promising permission persistence until verified.

**Verify:** Test genuine upgrades and separately signed builds with identical bundle identifiers in an isolated macOS account. Confirm both identity separation and expected Files and Folders permission behavior.

## QP-A-8 — Windows cache replacement and Swift test portability

**HIGH · Confirmed replacement defect, suspected CI failure · Windows**

**Evidence**

- `Core/BudgetReport.swift:322–327`
- `Core/Portable.swift:23–36`
- `Tests/UsageCoreTests/ModelBudgetFixTests.swift:429–441`
- `Tests/UsageCoreTests/BudgetCommandTests.swift:404,687,748–765`
- `.github/workflows/ci.yml:64–78`

The cache writer requires POSIX permission attributes and uses plain `rename` to replace an existing cache. The repository already provides `Portable.atomicReplace` specifically for Windows.

The Microsoft CRT documents failure when the destination already exists. See [Microsoft `rename` documentation](https://learn.microsoft.com/en-us/cpp/c-runtime-library/reference/rename-wrename?view=msvc-170).

The new Swift tests also use unguarded `getuid()`, POSIX permission semantics and an executable Python script fixture. Windows runs `swift test` in CI.

**Impact:** Cache refresh can fail on Windows, causing repeated expensive analysis. The Swift test target may fail to compile or execute there.

**Fix:** Use the existing portable replacement primitive and Windows-appropriate private-file protections. Conditionalize POSIX-specific assertions and provide a portable fake Codex executable.

**Verify:** Require a clean Windows Swift build and test run. Exercise initial cache creation, expiry, replacement, non-ASCII state directories, and a subsequent cache hit.

---

# MEDIUM findings

## QP-A-9 — Share and health files lack consistent private-write guarantees

**MEDIUM · Confirmed · Filesystem safety**

**Evidence:** `Core/CompanionShare.swift:142–173`, `Core/AgentScanHealth.swift:62–67`, `Widget/CompanionShareWindow.swift:134–139`, `Tray/UI/ShareWindow.cs:83–96`, `Tests/UsageCoreTests/CompanionShareTests.swift:423`.

The CLI deliberately creates PNGs with mode `0644` subject to umask. This fails the requested `0600` standard and can replace a previously private image with a less restrictive one.

The CLI's exclusive temporary-file creation and no-force `link` operation are good protections. However, the force path checks the destination before a separate rename. A destination swapped to a symlink after the check can itself be replaced, although its referent is not written through by that rename.

Scan-health files and the macOS save path use ordinary atomic data writes without enforcing private file permissions. The tray save path writes directly to the selected output stream.

**Impact:** File permissions differ between surfaces. Interrupted tray writes can damage an existing image. The CLI's documented symlink guarantee is stronger than its implementation.

**Fix:** Standardize private, same-directory temporary writes with mode `0600`, Windows-equivalent protections, stable directory handles where applicable, and atomic publication. Define explicit overwrite semantics for each platform.

**Verify:** Test umasks `000` and `022`, existing private files, symlinks, concurrent replacement after validation, short writes, failed closes and interrupted saves.

## QP-A-10 — Cache publication contains a race and unsafe file reopening

**MEDIUM · Confirmed · Budget cache / concurrency**

**Evidence:** `Core/BudgetReport.swift:302–327`, `Tests/UsageCoreTests/BudgetCommandTests.swift:676–693`.

The cache checks whether an existing entry is newer, creates a temporary file, checks its permissions, reopens it by pathname, writes and renames it. These operations are not serialized.

Two writers can both pass the freshness check, allowing an older computation to replace a newer one. Cache reads also follow file paths through `Data(contentsOf:)` without a size bound or regular-file check.

**Impact:** A cold or stale entry can win concurrent publication. Unexpected filesystem entries can cause resource exhaustion or unsafe file access.

**Fix:** Serialize comparison and publication across processes. Create the temporary file exclusively with a retained handle. Use bounded regular-file reads and reject symlinks and inappropriate ownership or permissions.

**Verify:** Use barriers to force older-then-newer validation followed by newer-then-older publication. Confirm that the newest entry survives. Add symlink, oversized file, nonregular-file and canceled-write fixtures.

## QP-A-11 — Corrupted scan-health files can crash doctor or trigger unsafe cleanup

**MEDIUM · Confirmed · Diagnostics / storage**

**Evidence:** `Core/AgentScanHealth.swift:24–30,39–41,64–67`, `Transport/Doctor.swift:286–290`.

Scan-health decoding accepts the stored `by` field without checking its filename or schema version. Doctor then constructs a dictionary using `uniqueKeysWithValues`.

If the app status file is copied over the CLI status file, both can decode with the same `by` value, causing a duplicate-key trap.

The migration cleanup also invokes recursive `removeItem` on the legacy filename without confirming that it is a regular file.

**Impact:** Damaged or incorrectly restored state can terminate `doctor --json`. A directory occupying the legacy filename can be removed recursively.

**Fix:** Validate schema, component, source values and bounds. Construct dictionaries defensively. Only remove a validated legacy regular file. Move app-side status persistence off the main queue.

**Verify:** Test duplicate component values, swapped files, future schema versions, malformed files, directories and symlinks. Doctor must return usable diagnostics without terminating.

## QP-A-12 — Pilot can celebrate a previous account's reset

**MEDIUM · Confirmed · Companion / Swift and C#**

**Evidence:** `Core/CompanionArt.swift:449–452`, `Core/CompanionMood.swift:56–57,70–89`, `Widget/main.swift:1165–1189,1281–1291`, `Tray/TrayController.cs:384–387`, `Tray/Core/CompanionMood.cs:148–172`.

The reset tracker distinguishes account identity, but the companion log retains window IDs and timestamps. Mood matching uses the plain window ID. Account changes do not clear the outstanding celebration.

The celebration branch also matches against the broader set of shown-agent windows without requiring the matched window itself to be fresh and exact.

**Impact:** A switch from A to B within five minutes can give B a celebration or share offer associated with A. Stale-only or estimated readings can also retain misleading celebrations.

**Fix:** Preserve the account association in reset state. Clear pending offers and celebrations when the identity changes or becomes unknown. Require a fresh, exact matching reading while preserving the intended behavior for hidden windows in Tightest mode.

**Verify:** Test A reset → B at 10% remaining, A reset → failed poll, stale-only inputs, an estimate-only input and a legitimately hidden weekly reset. Run identical Swift and C# fixtures.

## QP-A-13 — Avalonia drag release opens the card and loses placement

**MEDIUM · Confirmed · Windows/Linux Pilot interaction**

**Evidence:** `Tray/UI/PilotWindow.cs:81–89`.

The release handler calls `e.Pointer.Capture(null)` before testing `dragging`. Its capture-lost handler immediately clears `dragging`.

Avalonia 11.3.6 raises `PointerCaptureLost` synchronously inside `Pointer.Capture`. This is visible in the [pinned Avalonia source, lines 32–48](https://raw.githubusercontent.com/AvaloniaUI/Avalonia/11.3.6/src/Avalonia.Base/Input/Pointer.cs).

Consequently, a normal release after dragging can take the click branch and skip `Dropped`.

**Impact:** Moving Pilot can unexpectedly open the card, and its new position may not persist.

**Fix:** Snapshot `wasDragging` and the final position before releasing capture. Base the resulting action on those saved values. Handle genuinely canceled captures separately.

**Verify:** Simulate pointer press, movement past the threshold and release using Avalonia's event path. Assert one drop, zero card opens and persisted placement. A real click must still open the card exactly once.

## QP-A-14 — Tray mood expiry can miss its own deadline

**MEDIUM · Confirmed · Avalonia timers / parity**

**Evidence:** `Tray/UI/CompanionController.cs:37,70–75,116–125`, `Tray/Core/CompanionMood.cs:167–172,184–194,292`.

The tray floors the clock to whole Unix seconds. Its deadline timer adds half a second, but celebration eligibility lasts through the exact 300-second boundary, and staleness uses a strict greater-than comparison.

A callback at elapsed 300.5 seconds can still evaluate as 300. The subsequent scheduler discards deadlines equal to `now`, leaving the transition without another immediate timer.

**Impact:** A celebration or apparently fresh reading can persist until another poll, especially during failed polling. Swift and C# behavior diverges.

**Fix:** Use fractional timestamps consistently and align eligibility with scheduling boundaries. Explicitly reschedule when a boundary is reached but its predicate has not yet transitioned.

**Verify:** Inject a deterministic clock. Test 299.9, 300.0, 300.5 and 301 seconds with no subsequent successful poll. Confirm a single transition and no idle timer loop.

## QP-A-15 — Tray budget survives failed reads and expired tooltip content

**MEDIUM · Confirmed · Avalonia budget lifecycle**

**Evidence:** `Tray/TrayController.cs:279–295,348–361,465–474`, `Tray/UI/CardView.cs:25–33,58–59`, `Tray/UI/BudgetWindow.cs:19–43`.

A failed CLI refresh updates the card's error state but leaves the existing budget window and prior snapshot available. The expiry timer updates the budget menu/window without rebuilding the previously installed card tooltip.

`Dispose` stops the primary timers but omits `budgetExpiry` and explicit budget-window cleanup.

**Impact:** An old account's budget can remain visible during a failed account transition. Expired figures can survive in tooltips, and timer callbacks can retain controller state longer than necessary.

**Fix:** Invalidate the live budget immediately when account confirmation fails. Refresh every budget surface on expiry. Stop and detach the expiry timer, close the budget host on disposal, and update open windows when the language changes.

**Verify:** Open the budget and card under A, force failed refreshes during a switch, advance past reset, and dispose the controller. Check the menu, window, tooltip and retained references independently.

## QP-A-16 — Budget consumers accept inconsistent conversion data

**MEDIUM · Confirmed · Cache schema / tray parser**

**Evidence:** `Core/BudgetReport.swift:280–291`, `Core/BudgetPanel.swift:97–100`, `Tray/Core/Budget.cs:25–53,100–104,137–142`.

The Swift cache validates the outer schema, account status and window ranges, but does not enforce the relationship between `converted`, calibration readiness, sample count, rate and remaining credits.

The tray parser additionally accepts an absent or inappropriate account/scope and permits missing reset timestamps. Its display builder retains windows with missing resets indefinitely.

**Impact:** Structurally valid but inconsistent cached or supplied JSON can show conversions without sufficient evidence, or retain unbounded stale data.

**Fix:** Define shared semantic invariants for `quotapilot.budget/1`. A converted window must have a ready calibration meeting thresholds, finite positive rates, compatible percentages and valid timestamps. Require current-account verification for live consumers.

**Verify:** Feed the Swift and C# parsers the same malformed fixtures, including zero samples with conversions, history scope, absent account confirmation, missing reset, negative estimates and contradictory percentages.

## QP-A-17 — Partial account mismatches defeat the cache and create UI disagreement

**MEDIUM · Confirmed · Status performance / cross-platform behavior**

**Evidence:** `Core/BudgetReport.swift:283–285,349–352,363–371`, `Core/BudgetPanel.swift:143–146`, `Core/UsageHistory.swift:182–192`, `Tray/Core/Budget.cs:25–36`.

When some historical windows belong to the live account and others belong to a previous account, the report keeps the matching windows but sets the overall account status to `mismatch`.

The Swift cache refuses that report. The macOS panel refuses it too. The tray accepts the remaining window.

Every status poll can consequently repeat full history analysis. History decoding applies the time filter only after decoding each record.

The existing benchmark in `docs/HANDOFF-model-budget.md:86–94` reports **824 ms** for direct analysis of a 25.3 MB history with a warm filesystem cache. That is the project's measurement, not a new benchmark from this review.

**Impact:** Following an account switch, the performance benefit can disappear for many polls, and the two desktop apps can disagree about visible budgets.

**Fix:** Resolve account scope before expensive analysis. Define a verified partial-result state consistently across producers and consumers, or omit the entire result consistently. Optimize cold-history access with an indexed or bounded time-range reader.

**Verify:** Benchmark repeated status calls with typical and near-ceiling histories containing a prior account's still-valid weekly window. Assert cache reuse and identical macOS/tray decisions.

## QP-A-18 — Large incomplete log lines bypass scanner safeguards

**MEDIUM · Confirmed · Agent scanner / memory and CPU**

**Evidence:** `Core/AgentTokenLedger.swift:476–495,504–552`.

The backward scanner now has explicit maximum-line and skip limits. Its initial search for the last newline can still traverse an entire incomplete file outside those limits.

The forward scanner accumulates `carry` until it finds a newline, with no equivalent maximum. It also retains an offset before the incomplete line, so subsequent scans can reread the same content repeatedly.

**Impact:** A large malformed or still-growing JSONL record can generate substantial repeated I/O, CPU load and memory allocation during otherwise idle monitoring.

**Fix:** Bound incomplete-line probing and forward accumulation. Track oversized-line discard state across polls, include all reads in scan metrics, and resume at the next complete record.

**Verify:** Use a large file containing no newline, followed by incremental appends and a valid event. Assert bounded peak memory, bounded rereads on idle scans and recovery of the valid event.

## QP-A-19 — Doctor can misdiagnose missing token history

**MEDIUM · Confirmed · Scan health / diagnostics**

**Evidence:** `Core/AgentScanHealth.swift:51–59,81–95`, `Transport/Doctor.swift:31–38,127–131`.

The newest-log calculation returns from the first dated folder containing logs. A resumed older session can have a newer modification time than every file in that folder.

The diagnostic also compares timestamps when history recording was intentionally disabled, and its remedy always describes macOS permission settings. The recovery predicate excludes the `empty → ok` transition despite referring to it.

**Impact:** Doctor can miss genuine recording gaps, warn about intentional configuration, or recommend an inappropriate permission change.

**Fix:** Use scanner-maintained modification watermarks or a bounded maximum across relevant active files. Respect recording and scanning settings, distinguish absent data from denied access, and provide platform-specific recovery guidance. Correct the recovery predicate.

**Verify:** Test a resumed older session, intentionally disabled recording, an empty-to-healthy transition, denied access and Windows/Linux diagnostics.

## QP-A-20 — Model and service-tier changes can become inconsistent

**MEDIUM · Suspected · Codex parser / rate weighting**

**Evidence:** `Core/AgentModels.swift:35–60`, `Core/AgentTokenLedger.swift:683–701`, `docs/PLAN-model-budget.md:17`.

The model parser recognizes `turn_context` and reroute events. The tier parser additionally recognizes `thread_settings_applied`.

A settings event changing both the model and service tier can therefore update the tier while retaining the preceding model until a later `turn_context` arrives.

**Impact:** If token events arrive in that interval, their cost can be attributed to the wrong model. The large difference between Astra and Luna rates makes this significant.

**Fix:** Parse a coherent model/tier context from supported settings events, or explicitly invalidate the previous model until the new context is established.

**Verify:** Replay sanitized real event sequences covering model changes, tier changes, resumed sessions and backward/forward scan boundaries. Establish whether a token event can occur before the next `turn_context`.

## QP-A-21 — Integration fixtures are not reliably isolated from real agent discovery

**MEDIUM · Suspected · Test privacy / reproducibility**

**Evidence:** `Tests/UsageCoreTests/BudgetCommandTests.swift:463–467,724–730,765,781–787`, `Core/AgentLocator.swift:245–257`, `CLI/main.swift:291–303`.

The executable tests rely on overriding `HOME` and `CODEX_HOME`. The latter can point at a directory that has not been created, allowing discovery to fall back to other candidates. The full status command also discovers other agents and reads their configured sources.

Changing `HOME` alone does not reliably redirect every Foundation home-directory lookup on macOS.

**Impact:** Integration tests can discover actual installations, walk real session directories or become unexpectedly slow and machine-dependent.

**Fix:** Inject an explicit fixture home and agent search roots, create all selected directories, supply fake or deliberately missing executables, and disable unrelated providers in these fixtures. Ensure isolation covers log discovery as well as credentials.

**Verify:** Run under a dedicated test account with sentinel files outside the fixture roots. Assert zero reads outside the approved fixtures and deterministic behavior with real agent applications installed.

---

# LOW findings

## QP-A-22 — Windows focus and style calls ignore failure semantics

**LOW · Confirmed · Windows P/Invoke / interaction**

**Evidence:** `Tray/UI/PilotSystem.cs:15–19,32–39,49–53`, `Tray/UI/PilotWindow.cs:175–184`.

The HWND and extended-style argument sizes are appropriate for these particular operations. The problem is error handling.

`GetWindowLongW` can return zero both for valid data and failure. The implementation immediately writes a modified value without distinguishing the cases. The focus-return helper also attempts to restore the previous foreground window even when the user has deliberately moved to a third window.

See [Microsoft's GetWindowLongW return-value guidance](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getwindowlongw).

**Impact:** A failed style read can lead to unintended style replacement. Closing the menu can interfere with the user's chosen focus.

**Fix:** Capture and check Win32 errors correctly, preserve existing styles on failure, and restore focus only if Pilot or its menu still owns it.

**Verify:** Test invalid handles, menu dismissal by clicking another application, Esc dismissal, rapid window destruction and activation across multiple monitors.

## QP-A-23 — Localization and estimate labeling remain incomplete

**LOW · Confirmed · CLI / history / desktop presentation**

**Evidence:** `Core/BudgetReport.swift:154–193,401–455,473–479`, `Transport/Doctor.swift:232–252`, `Core/HistoryCommand.swift:304–351`, `Core/UsageAttribution.swift:130–136`, `docs/PLAN-model-budget.md:26`.

The budget CLI, diagnostic explanations and several command errors are hardcoded in English. The project has ten-language desktop resources, but the budget specification's broader localization requirement is incomplete.

Default `history` attribution now uses rate-card or API-price weighting where possible. Its plain-text output presents percentages without identifying the estimation method. JSON and CSV provide more information.

**Impact:** CLI users receive inconsistent language support, and unchanged history commands can produce materially different percentages without clearly explaining the calculation.

**Fix:** Localize new human-facing messages across the ten supported languages. Add a short weighting and estimation explanation to history text. Preserve stable machine-readable field names and codes.

**Verify:** Run a ten-language CLI matrix covering ready, insufficient, stale, partial and failure states. Compare history output with a 0.9.22 mixed-model fixture and verify that `--weights tokens` retains its intended behavior.

## QP-A-24 — Release preparation and the rate-card age check are unfinished

**LOW · Confirmed · Release hygiene / documentation**

**Evidence:** `VERSION:1`, `.codex-plugin/plugin.json:3`, `Formula/quotapilot.rb:10–15`, `CHANGELOG.md:3–10`, `README.md:117`, `Core/BudgetRates.swift:45`, `scripts/check-release.py:13–19,131–133`, `docs/PLAN-model-budget.md:56`.

The current tracked release metadata still identifies 0.9.22. This is understandable before the release bump, but the successful release check cannot yet certify the intended 0.10.0 package.

The planned rate-card age warning is absent. README coverage of Pilot is incomplete. The diff also has whitespace issues, including `Core/BudgetRates.swift:146` and the tracked B1 review prompt.

**Impact:** A release process can pass its current checks while validating the previous version or shipping a stale rate table.

**Fix:** Complete the normal coordinated version bump, consolidate the milestone changelog into release notes, document Pilot and the new state files, add the rate-card age warning, and clean the diff.

**Verify:** Test the release checker with rate-card ages of 59, 60 and 61 days, invalid dates and a future date. Run it against the actual 0.10.0 release tree, followed by `git diff --check`.

---

# Areas that passed review

## Companion mood rule

The core Swift and C# implementations generally agree on the intended behavior.

| Condition | Expected result | Review |
|---|---|---|
| More than 50% left | Cruising | Pass |
| 20–50% left, inclusive | Alert | Pass |
| Positive amount below 20% | Worried | Pass |
| Exactly exhausted or reached limit | Grounded | Pass |
| Recent reset without a binding limit | Celebrating | Conditional, QP-A-12 |
| No usable reading | Unknown | Conditional, QP-A-12 |
| Fractional remaining percentage | Consistent rounding with minimum positive 1% | Pass |
| Multiple agents | Tightest usable window decides | Pass |
| Tightest-only hidden reset | Eligible for celebration | Pass |

Evidence includes `Core/CompanionMood.swift:53–95` and `Tray/Core/CompanionMood.cs:146–179`.

The language ports use the same basic precedence and threshold rules. The important parity defects occur in state lifetime, timer boundaries and event handling.

## Budget math and honesty

The core implementation correctly establishes several important safeguards.

- Calibration uses a ratio of summed deltas to summed credits.
- The minimum sample and total-delta thresholds are enforced by the engine.
- Flat intervals can contribute token costs to the next valid growth span.
- Unsupported models cause interval-level weighting fallback instead of mixing incompatible units.
- Estimated per-model percentages are scaled to avoid exceeding observed usage.
- Unexplained consumption remains visible.
- Conversion fields are suppressed when calibration is unusable.
- The implementation reports spread, stale data, assumed rates and partial windows.
- I found no new execution path feeding budget estimates into agent routing.

Relevant implementation includes `Core/ModelBudget.swift:88–135,282–327` and `Core/UsageAttribution.swift:279–318`.

### Rate-card verification

The 13 Standard rate entries in `Core/BudgetRates.swift:50–64` match the corresponding published [OpenAI ChatGPT rate card](https://help.openai.com/en/articles/11481834-chatgpt-rate-card-business-enterpriseedu-credit-based-pricing).

The fixed 2× Fast multiplier remains an approximation. The published card includes plan-specific temporary Fast pricing exceptions and different Ultrafast multipliers. The implementation already describes Fast pricing as an assumption, and `docs/providers.md:111` acknowledges the limitation.

I would retain the estimate wording and ensure unsupported tiers cannot silently appear authoritative. The calibration cannot guarantee the actual allowance of a subscription plan whose model ratios differ from the reference rate card.

## Settings and history compatibility

| Area | Assessment |
|---|---|
| Existing macOS user without companion setting | Off by default, `Core/CompanionArt.swift:365–367` |
| Existing tray user without companion setting | Off by default, `Tray/Core/TraySettings.cs:54–56` |
| New-install companion offer | Explicitly separated from existing-user behavior |
| Historical token records without `tier` | Remain readable through optional fields |
| History CSV | New columns appended, existing leading columns preserved |
| Raw token weighting | Explicit fallback remains available |
| `status --json` | Additive companion and budget blocks |
| Legacy `weight` field | Retains token-weight units |
| Separate credit and API-price units | Preserved in aggregation |

The history change is a **semantic compatibility consideration** even where the schema remains additive. Existing scripts comparing attributed percentages across versions should expect the change identified in QP-A-23.

## PNG privacy

The fixed agent-name mapping, exclusion of unsupported model-only windows, and structured share-content generation are sound choices. The selected PNG/privacy Swift tests passed, including multilingual dirty-input fixtures.

I found no confirmed path that renders raw account identifiers, project names, prompts or local paths into the intended share image.

The broader CLI and diagnostics privacy requirement is less complete. In addition to QP-A-4, the `--share` command prints its resolved output path at `CLI/main.swift:1174–1180`. Existing doctor JSON exposes discovered and override paths at `Transport/Doctor.swift:271–298`, and the existing status schema exposes a shortened account hash at `CLI/main.swift:304–305,529`.

Those existing schema fields deserve an explicit compatibility and privacy decision. A privacy-safe support export should avoid them while preserving documented consumers of the existing diagnostic interface.

## Apple HIG, accessibility and idle behavior

The macOS implementation contains several good design decisions:

- Nonactivating companion behavior.
- VoiceOver button semantics, press action and accessible context menu.
- Reduce Motion support.
- Accessible share image and format controls.
- A dismissible, time-limited reset offer.
- One-shot mood-expiration timers.
- Background budget analysis.
- Generation checks that discard stale asynchronous account results.

Evidence includes `Widget/CompanionWindow.swift:72,118–125,177–178`, `Widget/CompanionShareWindow.swift:49,69–83,201–212`, `Widget/main.swift:1193–1203`, and `Core/BudgetPanel.swift:152–184`.

I did not establish a sustained macOS animation loop or confirmed AppKit retain cycle. A runtime HIG or idle-resource pass still requires actual window interaction and profiling. The tray timer and scanner issues above prevent a general idle-performance signoff.

---

# Test assessment

The selected existing XCTest bundle completed successfully.

| Test area | Passed |
|---|---:|
| Budget live account state | 4 |
| Budget panel localization | 1 |
| Companion art and settings | 16 |
| Companion mood | 23 |
| Companion share and privacy | 14 |
| Model budget fixes | 15 |
| Model budget calculations | 22 |
| **Total** | **95** |

The suite is strongest on pure numerical behavior, formatting and isolated rendering. Its main remaining weakness is integration across identity changes, caches, asynchronous operations, OS-specific file semantics and real Avalonia input events.

Existing account tests check important cases, but `Tests/UsageCoreTests/ModelBudgetFixTests.swift:172–184` and `Tests/UsageCoreTests/BudgetCommandTests.swift:267–273` do not establish complete isolation across complementary window sets and accountless token buckets.

## Required release gates

I would require the following before reconsidering the verdict.

1. **Account isolation:** Resolve QP-A-1 through QP-A-3 and QP-A-12, with adversarial multi-account fixtures shared across all consumers.
2. **Privacy and identity:** Resolve QP-A-4, QP-A-6 and QP-A-7. Inspect the actual public source archive.
3. **Budget correctness:** Resolve QP-A-5 and QP-A-16. Confirm exhausted quotas never promise additional turns.
4. **Cross-platform builds:** Pass clean macOS, Linux and Windows Swift tests and the Avalonia test suite. Resolve QP-A-8 and QP-A-13.
5. **Persistence and lifecycle:** Exercise concurrent cache publication, private permissions, reset expiry, failed refreshes and controller disposal.
6. **Performance:** Measure `status --json` with the full supported history size, cache hits, partial account switches and malformed logs. Profile idle Pilot behavior on both desktop implementations.
7. **Release hygiene:** Validate the actual 0.10.0 metadata, documentation, localization, generated assets and rate-card age check.

**Final verdict: FAIL.** The release should remain unreleased until the account-isolation and privacy blockers are corrected. The successful pure-function tests provide useful confidence in the underlying implementation, but they do not establish the end-to-end guarantees required for this release.
---

## Orchestrator ruling (2026-12-14) and re-plan

Reviewer: Codex CLI gpt-6.3-astra, effort high, full diff v0.9.22..663c1e4. FAIL with 8 HIGH. Account isolation failed in three review cycles (B2, B3, now), so it is re-planned around one shared account timeline instead of more local patches.

**Re-plan, account isolation (QP-A-1, -2, -3, -5, -12, -16, -17):**
- One pure `CodexAccountTimeline` built from all Codex quota samples of every window (provider-wide). A token bucket belongs to account X only if the nearest samples before and after it (any window) are both X and the bucket does not straddle a change; otherwise it is ambiguous and excluded. New buckets get the confirmed account hash at recording time (optional `acct` on token records; legacy buckets go through the timeline). Calibration, split, outlook and `newestTokenAt` all take buckets through this one gate.
- Standalone `budget` and doctor pick the latest unambiguous account first, then its windows; other accounts are omitted (`scope: history`, account shown as "latest recorded").
- Blank/whitespace ids are absent before hashing; unknown identity = unavailable.
- `limitReached` is recorded (optional field) and a reached window shows no remaining credits or turns, on every surface, also from the cache (cache entry invalid when the live reading says reached or reset).
- Partial mismatch: keep only live-account windows, report `account: match` for them, same rule in Swift and C#; cache keyed by account so it still hits.
- Semantic invariants of `quotapilot.budget/1` (converted ⇒ ready calibration, finite positive rate, valid timestamps, live account confirmed for live consumers) shared by Swift cache, macOS panel and tray parser with the same fixtures.
- Companion reset/celebration carries the account and is cleared on identity change (Swift and C#).

**Other findings:**
- QP-A-4: ACCEPTED. Public model name allowlist: a known rate-table id, or `gpt-<version>-<astra|sol|terra|luna|codex…>` patterns after canonicalisation, else "Other model". Tiers normalised to standard/fast. Companion CLI uses fixed agent names. Applies to old records and caches.
- QP-A-6: ACCEPTED. Orchestrator untracked the B1 prompt file; builder removes machine paths/hostnames from HANDOFF and docs, release checker gains patterns for absolute home paths, hostnames and `*.prompt.txt`, and the source export uses tracked files only.
- QP-A-7: ACCEPTED. Revert the identifier-only ad-hoc requirement in scripts/build.sh; docs say ad-hoc builds need the Files and Folders grant again after reinstall (Developer ID builds keep it).
- QP-A-8, -9, -10, -11, -13, -14, -15, -18, -19, -20, -21, -22: ACCEPTED as written.
- QP-A-23: PARTIAL. The CLI is English-only by existing project policy (no change); add the weighting/estimate explanation line to `history` text output.
- QP-A-24: ACCEPTED (rate-table age warning in check-release.py at >60 days, `git diff --check` clean, README Pilot lines). Version bump happens in the release step.

Fix round 1 of 2 for B4. Then an Astra recheck (`--recheck` scope).
