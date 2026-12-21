# Spec: percentage on the Windows/Linux tray icon

## Problem
The macOS menu bar shows the quota percentage as text. A Windows notification-area icon cannot have a text title,
so the tray app shows only a static logo and the number is visible only on hover.

## Deliverable
`desktop/QuotaPilotTray` draws the headline percentage into the tray icon itself and keeps it current.

## Acceptance criteria
| ID | Criterion | Verified by |
|----|-----------|-------------|
| A1 | Icon number comes from the same window as the tooltip (tightest window, then the Claude estimate fallback) | unit tests on every fixture |
| A2 | Follows the used / remaining setting; `LimitReached` counts as 100% used | unit tests |
| A3 | Background colour follows severity of the *used* percentage (ok < 75, warning >= 75, critical >= 90); colours from `UI/Theme.cs` | unit tests |
| A4 | Estimates use the grey "unknown" colour so they do not look measured | unit test |
| A5 | No data shows the original logo; a failed read shows a grey "!" | unit tests |
| A6 | Icon updates after every refresh, language change and display-setting change | code review + headless test where possible |
| A7 | "100" fits, digits readable at 16, 20, 24 and 32 px | rendered PNGs inspected by a human-style check |
| A8 | The bitmap is re-created only when number or colour changes; old bitmaps are disposed | unit test + review |
| A9 | All existing tests still pass | `dotnet test` |

No new user-visible strings, so no localisation changes. Text is the bare number (no `%`): there is no room at 16 px.

## Out of scope
A taskbar band/deskband (removed from Windows 11), a settings toggle, macOS changes.

## Plan
1. `Core/TrayIconModel.cs` (pure) + `UI/TrayIconRenderer.cs` + tests and render evidence (Antigravity).
2. Wire into `TrayController` (Antigravity).
3. `dotnet test`, render inspection, independent review, version 0.10.1, CI, release.

Only a real Windows machine can confirm the look in the actual notification area; that is the one check left to the owner.

## 0.10.2 addendum: Windows fixes (Always on top, language switch, clipping)

Reported on a real Windows machine on 2026-12-19.

| ID | Criterion | Verified by |
|----|-----------|-------------|
| W1 | With Always on top on, the card stays Topmost after repeated Present calls | `AlwaysOnTopKeepsTheCardTopmostAcrossRepeatedPresents` |
| W2 | Switching through all eight languages with the card open never throws | `SwitchingThroughEightLanguagesWithTheCardOpenNeverThrows` |
| W3 | A failing step does not stop the next step and is logged; an unhandled UI-thread exception does not end the process | `GuardSwallowsAStepFailureSoTheNextStepStillRuns`, handler in `App.cs` |
| W4 | No card text overflows the card width in any language | `NoTextInTheCardOverflowsItsWidthInAnyLanguage` |
| W5 | All earlier tests still pass | `dotnet test`: 921/921 |
| W6 | The tray icon number and tooltip follow the agent chosen under "Show first" (pinned); with none chosen, or no data for it, the tightest of all as before | `PinnedTrayTests` (5 tests) |

Open risk: the exact throwing step of the language crash and the clipping cause were found by code reading and headless tests only (DPI 1). Needs a look on a real Windows desktop at high DPI.
