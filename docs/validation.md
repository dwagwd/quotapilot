# Validation scope

Version 0.10.0 is tested locally on Apple Silicon macOS and by CI on macOS 15, Linux x64 and ARM64, and Windows x64. Earlier notes: 0.4.0 was tested with Swift 6.2.4 and Codex CLI 0.153.4. The package declares macOS 13+ / Swift 5.9+; minimum-supported OS/compiler combinations have not all been exercised. The 0.4.0 universal app ZIP was notarized by Apple (status Accepted), stapled, and passed Gatekeeper (`spctl`: Notarized Developer ID) after extraction with a download quarantine flag; it has not yet been opened on an Intel Mac.

## Automated

`./scripts/check.sh` runs the Swift test suite, 9 Python bridge/installer tests, release hygiene checks and, when Node.js is installed, the website (`site/`) and collector (`collector/`) tests. These cover hourly/rolling rates, idle time, independent token counters, observation bounds, resets, missing values, account/plan changes, gaps, legacy preferences/history, RGB bounds, localized strings and English fallbacks, provider timestamps/identity, normalized provider quota fields, exact Grok Build (formerly Cursor) member matching, private atomic snapshot writes, status-line preservation/idempotence, protocol failures, token endpoint compatibility, source diagnostic serialization and freshness, task lifecycle, separate account snapshots, event checkpoints, gaps, account switches, reset/correction distinctions, missing-window recovery, source failure deduplication/recovery, period-change labeling, and managed subprocess cleanup. Source export hygiene rejects likely credentials and machine-specific paths without printing matched values.

`./scripts/check-old-data.sh OLD_CLI NEW_CLI` (macOS, by hand before a release) writes settings, a reading and history with a published older command line, reads them with the new one, saves a rule with the new one and reads everything with the old one again; numbers and rules must be equal both ways. `Tests/Fixtures/before-grok-build` holds files written that way by 0.11.1.

## Manual

The card has been exercised for blank-space dragging, quota selection, collapse/expand, the settings gear, RGB validation and colors, three concurrent Codex/Spark windows, energy saving, persistence across restart, and the Japanese, English, and Chinese interfaces. New task and diagnostic labels are translated in English and Chinese and use English fallbacks in the other interface languages; the new task and usage-event menu flows still need manual visual review.

Codex quota and reset values were compared with the local app-server response. Claude Code, Antigravity CLI, and Grok Build (formerly Cursor) adapters are tested with sanitized fixtures; live accounts for these three providers have not been configured or verified. The provider guide explains this distinction.

Real sleep, physical monitor removal, cross-full-screen-Space behavior, Intel hardware, and every minimum-supported OS combination have not been exhaustively tested. Sleep/resume transport and multi-monitor geometry have deterministic coverage. Hosted CI results are recorded separately from local checks.

## Resource measurement

The native app caches rate calculations until data/settings change and updates only countdown text on clock ticks. Hidden cards invalidate their UI timer. Energy saver polls Codex every 120 seconds and updates visible countdowns every 15 seconds. Standard mode uses 60 seconds and 1 second. Optional bridge imports check file metadata every 15 seconds and parse only changed, bounded files. No model requests are sent.

Measurements below are short local observations, not guarantees for other machines or account sizes. The managed Codex app-server is included separately because it accounts for most of the memory footprint.

Observed on the development Mac over 60.1 seconds with energy saver enabled, three quota rows, custom RGB colors, and bridge imports disabled:

| Process | Peak resident memory | Average CPU during observation |
|---|---:|---:|
| Native widget | 27.1 MiB | 0.05% of one core |
| Managed Codex app-server | 67.4 MiB | 0.05% of one core |

CPU was calculated from process CPU-time differences divided by elapsed wall time; resident memory was sampled every ten seconds. This short sample may not include a full 120-second polling cycle, and startup/network bursts can be higher. These figures do not establish a controlled before/after speedup.

## First public release review

The release review covered transport lifecycle and read-only requests, account/window separation, bridge normalization and bounded input, settings persistence, source packaging, installation scripts, repository history, and public documentation. It corrected cross-provider freshness/error labels, inconsistent invalid percentage display, expired diagnostic rates, an old hardcoded protocol client version, reinstall behavior when the app was launched from a different path, and private permissions at creation time for provider settings backups/temporary files. No model turns or credential-file reads are used by the widget.

The source distribution is the supported public artifact. Prebuilt App binaries remain local ad-hoc builds and are not attached to the public release. This is a functional/code review with automated checks, not a claim of exhaustive security certification. Provider live-account and hardware limitations above remain applicable.

## Application optimization checks (2026-11-13, unreleased)

Statistics ingestion now mutates its deduplication table and quota arrays in place instead of copying the growing collections per observation. Regression tests preserve deduplication, streamed growth, encoded history and value semantics when a store is copied for the statistics window.

Compact and Bars share token/speed aggregates per whole minute and observation window. Fresh data invalidates the cache immediately, expired source buckets refresh at minute boundaries, and countdown text continues on its usual timer. Hardware sampling reads only selected fields, reuses the temperature client, and skips periodic sampling while the card is hidden or asleep. History backfill is cancellable between log lines and retains only completed-file progress, so cancelled files can be read again without skipping usage.

A local synthetic release-mode benchmark (`swiftc -O`, median of three runs, 20,000 observations) measured call ingestion at 1.084 s before and 0.00371 s after, with identical token totals. Recording 20,000 quota changes measured 0.0860 s before and 0.00103 s after. For a synthetic 20,000-call ledger, 600 summary refreshes measured 0.1078 s without caching and 0.00202 s with caching, with identical aggregate checksums. These isolate the changed routines; they are not whole-app startup, CPU, memory, energy, or live-account measurements. Real hardware performance and log sizes vary.
