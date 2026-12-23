# npx coderation — delivery spec

Date: 2026-12-20, updated 2026-12-24. Owner: Coderation (open source).

## Deliverable
npm package `coderation` (release file names, the command and `QuotaPilot.app` keep the old name, see `rename-reduced-scope.md`) (packaging/npm/): `npx coderation [args]` downloads the matching GitHub Release CLI, verifies SHA-256, caches it, and runs it with args and exit code passed through. Zero dependencies, no postinstall, no telemetry.

## Scope
- Linux x64/arm64 (tar.gz), Windows x64 (zip): download + verify + run.
- macOS: no standalone CLI in releases; delegate to the installed app CLI (`QuotaPilot.app` in `/Applications` or `~/Applications`, or the Homebrew formula's own path; never `quotapilot` from PATH, that npm name belongs to somebody else), else print `brew` install guidance (exit 1).
- Messages in 8 languages (en, zh-Hant, zh-Hans, ja, ko, es, fr, de).
- Follows new releases by itself: the newest tag is looked up once a day (an hour after a failed look), so a normal app release needs no npm publish. Offline or after a failed check, the version already cached is used; a checksum mismatch runs nothing.
- Publishing: the owner approved it on 2026-12-23. Signing in to npm and the one-time code are the owner's own step.
- Out of scope: macOS standalone download.

## Acceptance criteria (all measurable in `node packaging/npm/test/verify.js`)
| ID | Criterion |
|---|---|
| A1-A3 | Args passed, exit code passthrough, cache hit = 0 network requests |
| B1-B2 | SHA-256 mismatch: refuses to run, exit 1, nothing cached |
| C1 | Unsupported platform: exit 1 with message |
| D1-D2 | macOS: brew guidance when no CLI; uses installed CLI when present |
| E | Error text localized (zh-TW, ja, de sampled) |
| S1-S5 | Nothing from PATH on macOS, every cached file checked, test overrides need the test switch, 128 + signal, leftovers removed |
| U1-U11 | Newest release: resolved tag, no network within a day, update after a day, offline keeps the old one, bad checksum runs nothing, only two versions kept, chosen version, malformed version refused, failed check not repeated at once, renamed repository followed, redirect loop stops |
| F1-F2 | No dependencies/install scripts; `npm pack` ships only bin, README, LICENSE, package.json |
Pass mark: every line PASS. Real files (`.github/workflows/npm.yml`): on Linux x64, Linux arm64 and Windows x64 the packed package is run through `npx` in an empty folder, prints the version of the newest release, and runs again from the cache; on macOS without the app it prints the brew command and exits 1.

## Verification method
Repeatable script against a local fake release server (no real network, no real GitHub). Must be run outside the Bash sandbox (needs localhost bind).

## Known limitations
- With a version from `QUOTAPILOT_NPX_VERSION`, old versions stay in the cache until the folder is deleted.
- Reviewer rubric: correctness, security (checksum, path handling, redirect handling), failure modes, i18n, package hygiene. Verdict PASS / CONDITIONAL / FAIL.
