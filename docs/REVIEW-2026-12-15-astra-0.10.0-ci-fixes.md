# Codex Astra — QuotaPilot 0.10.0

**Verdict: CONDITIONAL PASS**

Reviewed only `2b075ef..HEAD` on `release-0.10.0`, including surrounding callers. Static review only, as requested. No CRITICAL or HIGH findings.

### ASTRA-01 — MEDIUM · Confirmed
**History lock contention can delay CLI status by 30 seconds.**

- **Evidence:** `Sources/UsageCore/UsageHistory.swift:552,569`, `Sources/QuotaPilotCLI/main.swift:307,323,1139–1141`, `Sources/UsageWidget/main.swift:107,1395`, `desktop/QuotaPilotTray/Core/CliRunner.cs:16,66`.
- **Impact:** CLI status synchronously records history before returning output. A stuck lock can therefore delay status by 30 seconds, previously five. The Windows/Linux tray has a 60-second timeout, leaving less time for provider collection. The macOS app records asynchronously on a utility queue, so its main thread remains responsive, although subsequent scans can queue behind the recorder.
- **Fix:** Give interactive recording a shorter timeout or separate recording from status delivery. Preserve the longer wait for contention-sensitive workloads.

### ASTRA-02 — MEDIUM · Confirmed
**`QUOTAPILOT_HOME` isolation remains incomplete and inconsistent across clients.**

- **Evidence:** `Sources/QuotaPilotCLI/main.swift:145,167`, `Sources/UsageWidget/main.swift:108,186,532,1623`, `Sources/UsageCore/AgentLocator.swift:212–216,233–237`, `Sources/UsageCore/ClaudeDesktopUsage.swift:82–98`.
- **Impact:** The CLI now redirects default agent roots, while the macOS app still explicitly uses the real home. Inherited `CODEX_HOME`, `CLAUDE_CONFIG_DIR`, Windows AppData variables and Linux `XDG_CONFIG_HOME` can also escape isolation. An isolated trial can still read real usage data, and clients may report different totals.
- **Fix:** Centralize home and environment resolution across both clients. Define which explicit overrides survive isolation and suppress unintended inherited paths.

I found no normal production launcher setting `QUOTAPILOT_HOME`. The release workflow sets it for smoke testing (`.github/workflows/release.yml:394`). Silent token loss during ordinary production use appears unlikely.

### ASTRA-03 — LOW · Confirmed
**Concurrent CLI coverage can now disappear behind a successful test run.**

- **Evidence:** `Tests/UsageCoreTests/BudgetCommandTests.swift:473–475,496–510,836–850`.
- **Impact:** Missing CLI executables now produce a skip instead of failing the concurrent-status test. Serialized launch still permits overlapping processes, but does not guarantee overlap. CI can pass without exercising the intended concurrency scenario.
- **Fix:** Ensure the CLI is built and discoverable in the relevant CI jobs. Require this integration test to execute there.

### ASTRA-04 — LOW · Confirmed
**The new empty-home regression test does not prove isolation.**

- **Evidence:** `Tests/UsageCoreTests/CompanionShareTests.swift:339–340,365–382`.
- **Impact:** The fixture explicitly redirects agent variables and removes inherited environment variables. Its elapsed-time assertion cannot detect fast reads from real locations or the inherited-path issue in ASTRA-02.
- **Fix:** Add deterministic fixtures with conflicting external agent and desktop paths, then assert that external records are excluded.

### Remaining checks

| Area | Assessment |
|---|---|
| `AppLog.detectTestRunner` | **PASS.** Exact executable/bundle basename matching avoids ordinary production misfires, including tray-launched `quotapilot.exe`. Explicit test flags, inherited XCTest configuration or a deliberately renamed executable remain exceptions. `AppLog.swift:65–86`. |
| `cacheClockSlack` | **PASS.** The 1 ms tolerance affects future-time acceptance and publication ordering. The 120-second TTL, window expiry and live-reading validation remain intact. Negligible correctness risk. `BudgetReport.swift:350–355,368,415–416,473`. |
| Other test changes | **PASS.** CRLF normalization, close-button selection, fixture extraction and floating-point tolerance retain their intended assertions. The warm-cache test still distinguishes recomputation ten seconds later. |

**Release recommendation:** Address ASTRA-01 and ASTRA-02 before final approval. The remaining findings are coverage improvements. No reason to reopen the previously approved feature work.

---

## Orchestrator ruling (2026-12-15)

- ASTRA-01: ACCEPTED. The CLI `status` path records with the previous short lock wait (5 s); the 30 s wait stays only for background recorders (macOS app utility queue) and the concurrency test path. A regression test pins the CLI timeout.
- ASTRA-02: DEFERRED with risk recorded. `QUOTAPILOT_HOME` is a test/trial isolation switch, never set by a production launcher (only the release smoke test); the CLI now isolates more than before and nothing reads less in normal use. Centralised home resolution for both clients is a follow-up after 0.10.0.
- ASTRA-03, ASTRA-04: DEFERRED (LOW, test coverage), follow-up.

Release proceeds after ASTRA-01 is fixed, the local suite is green and CI is green.
