# 0.11.3: reading logs without filling the memory

Measured 2026-12-24 with the released 0.11.2 command (from the Homebrew bottle), `stats --hours 168` over the real logs of the owner's Mac: peak memory footprint 4.34 GB, 81 s.

Cause: on macOS `FileHandle.read` leaves each chunk in the autorelease pool, and a command-line run drains that pool only when it exits.

Delivered: every read in `AgentLogScanner` runs in its own pool. Taken from the usage monitor branch (03ad802), only the reading part. Nothing else from 0.12.0, not even that commit's half-hour time zone fix.

| # | Pass mark | How |
|---|---|---|
| 1 | Same logs, same command, release build: peak memory footprint at most 300 MB | `/usr/bin/time -l`, 0.11.2 and 0.11.3 one after the other |
| 2 | Same output as 0.11.2 on a fixed copy of the logs | compare the `--json` output of both |
| 3 | `ScanMemoryTests` passes, and fails without the fix | run it with and without the change in `AgentTokenLedger.swift` |
| 4 | Not slower than 0.11.2 by more than 10 % | three runs each, every one right after a run of the new version, so both start with the same files cached |
| 5 | All checks green, major release review PASS, upgrade from 0.11.2 works | `scripts/check.sh`, GitHub, release review, `upgrade-test.yml` |
