# 0.10.0 plan: the quota companion

Written 2026-12-10 after 0.9.22. Source: item 2 of `PLAN-NEXT-2026-12-06-codexradar.md`.

## Why this, and how we judge it

Downloads per release stay flat at 26–45 (0.9.17–0.9.22), with 1 star, even after the one-line install, README translations and reset notifications shipped in 0.9.20. The competitor's growth comes from a desktop object people keep on screen and screenshot. QuotaPilot's natural screenshot moment is a quota reset.

Goal: a small floating companion that shows the tightest quota at a glance, reacts to it, and turns a reset into a shareable image.

Measure: downloads of 0.10.0 and 0.10.x against the 26–45 baseline, plus stars. If 0.10.x does not beat the baseline, stop adding features and switch to distribution (posts from @aiquotawatch, HN/Reddit) — that needs the maintainer's yes.

## Scope

In:
- An original character drawn in code (vector paths, no bitmap art, nothing borrowed): a small paper plane with eyes, "Pilot". It needs no asset pipeline and looks the same on macOS and Windows.
- Moods from the tightest remaining share among the agents shown on the card (the same `QuotaWindowSelection` rule as 0.9.22: exact readings first, never summed):
  - cruising: more than 50% left
  - alert: 20–50% left
  - worried: under 20% left
  - grounded: a limit reached (sleeping, with the reset countdown)
  - celebrating: a reset seen within the last few minutes (reuses the 0.9.20 reset detection)
  - unknown: no fresh reading (greyed, still)
- A floating, transparent, draggable window, sizes S/M/L, remembers its position, stays above other windows (an option), never takes focus. Hover shows the agent, window and reset time. A click opens the card.
- A share image: at a reset, or on demand from the companion's menu, render a PNG (character + "Codex weekly quota reset" + the app name and site). Copy it or save it. Nothing is uploaded. No account e-mail, plan IDs, paths or token counts.
- Settings: Show companion (off by default for existing users; new installs are offered it once), size, always on top, share image on reset.
- All ten languages, Apple HIG for menus and settings, Reduce Motion (static poses, no loops), VoiceOver labels, dark/light.

Out: points, leaderboards, betting, uploads, any character or art from other products, sound.

## Milestones

| ID | Work | Depends on | Done when |
|---|---|---|---|
| C1 | Mood model in UsageCore: pure `Companion.state(items:ticked:current:mode:resets:now:isStale:)` returning the `CompanionMood` and its deciding window; `status --json` gains `companion.mood`; CLI `quotapilot companion` prints the mood | 0.9.22 selection rule | Unit tests for every mood boundary, stale/estimate, limit reached, reset window; check.sh green |
| C2 | macOS companion window: vector drawing for each mood, gentle animation (off with Reduce Motion), drag, sizes, position memory, hover/click, settings, strings | C1 | Builds; snapshot tests render each mood to PNG offscreen (these PNGs are the screenshots for review); HIG/accessibility checked |
| C3 | Share image: offscreen renderer, copy/save, offered on reset and from the menu; privacy test that the PNG text contains no account data | C2 | PNG snapshot test; privacy test; manual check on the test Mac |
| C4 | Windows tray parity (Avalonia): same moods and drawing, window, settings, share image | C1–C3 | CI Desktop job green (no dotnet locally) |
| C5 | Major review (Codex Astra, `--major`) of 0.10.0, fixes, recheck, release | C1–C4 | PASS or CONDITIONAL PASS with fixes rechecked; check.sh and CI green; released |

Each milestone gets its own review (independent Opus) before the next starts, compared with 0.9.22 for regressions (tests, card behaviour). A task that fails review twice goes back to planning.

## Risks

- A cute character can look cheap. Keep it minimal: a few strokes, system colours, soft motion. Review the snapshot PNGs before C3.
- A second floating window costs CPU. Animate only on mood change and briefly; idle at 0% CPU (check with Activity Monitor numbers in the review).
- Windows drawing is only verified in CI. Keep the C# drawing a direct port of the Swift paths, with a render test.

## C2 as built (for C3 and C4)

- Drawing: `CompanionDrawing.make(mood)` (UsageCore/CompanionArt.swift) returns plain shapes on a 100 x 100 canvas, y down: path commands (move, line, quad, cubic, close, ellipse), a fill and/or stroke ink and a line width. `CompanionPalette.color(ink, mood, appearance)` gives the sRGB values (Apple system colours, light and dark). The C# port copies these two functions and draws the same shapes; `CompanionRenderer` (CoreGraphics, macOS only) is the reference renderer and `CompanionRenderer.pngData(mood:points:appearance:scale:)` the starting point for the C3 share image.
- Window: `CompanionController` (UsageWidget/CompanionWindow.swift). Sizes 40/64/96 pt (`CompanionSize`); one spot per screen keyed by display UUID (`CompanionPlacement`), stored in the app's defaults (`companionPositions`, `companionLastScreen`), not in the shared settings.
- Settings: `companion`, `companionSize`, `companionOnTop` in the shared settings (`quotapilot config companion|companion-size|companion-on-top`). First run: `CompanionOffer.isNewInstall` = no saved settings, first-run dialog never answered, no `lastRunVersion`; checked at launch before anything is stored, offered once (ticked) in the first-run dialog, then `companionOffered` is set.
- Resets: the app now always takes the resets `QuotaResetTracker.observe` finds (notification setting or not) and keeps them five minutes for `celebrating`.

## C3 as built (for C4 and the review)

- Text model: `CompanionShareContent.make(state, language:)` (UsageCore/CompanionShare.swift, portable) returns the headline, window tag, wordmark and address, or nil for `unknown`. A celebrating state is a reset headline (weekly / N-hour / generic via `QuotaResetWindowKind`); every other mood is "`{agent} {window}: {left}% left`" (grounded: "limit reached"). The agent is a fixed name taken from the window id (`AgentRouter.agentID`), never `WindowItem.name` or the plan; that is the privacy boundary, tested with dirty fixtures in ten languages. The C# port reads the same keys (`share.*`) and draws the same strings.
- Address: `ProjectLinks.repository` without the scheme (`github.com/dwagwd/quotapilot`), because the website's Pages host is offline and the repository is the one public address that always resolves.
- Renderer: `CompanionShareRenderer` (CoreGraphics + CoreText, macOS only, same guard style as `CompanionRenderer`). 1200 x 630 wide and 1080 x 1080 square at 1x (exact pixel sizes, about 60-95 KB PNG), opaque, light or dark, Pilot on a round plate of its mood's accent colour, headline shrunk from 64 pt down to 34 pt over at most three lines (an ellipsis only beyond that), tag pill above it. Layout numbers are in the file; the golden fixture covers Pilot, not the card layout.
- App: `ShareImageWindowController` and `CompanionOfferBubble` (UsageWidget/CompanionShareWindow.swift). The bubble is a non-activating child panel of Pilot's window (`CompanionPlacement.offerFrame` places it); a reset sets `shareOfferPending` in `checkQuotaResets` and the next `updateCompanion` shows the bubble only if the mood is celebrating, Pilot is shown and `companionShare` (default on) allows it.
- Halo: `CompanionInk.halo` is replaced by `haloLight` and `haloDark`; `CompanionDrawing.haloInk(for:mood:)` picks by the mark's luma (threshold 0.58, light-appearance colour; a test checks the other appearance agrees). The C# port must copy the threshold and both inks (the golden fixture was regenerated).
- Not done in C3: manual checks of the preview window, the bubble (VoiceOver, Reduce Motion, multi-display) and Copy/Save on the test Mac; they need a separately built copy, not the installed app.

## C4 as built (for the review)

- Core (pure, `desktop/QuotaPilotTray/Core`): `CompanionMood.cs` (rule, windows from a `StatusSnapshot`, next change, share state, tag and countdown text, agent ids, reset log), `CompanionArt.cs` (shapes, palette, poses, halo threshold 0.58, sizes, `GoldenText()`), `CompanionShare.cs` (share text model with the privacy rule, offer rule, first-run offer rule, placement per screen, share formats). Names that would clash with `TraySettings` properties: rule class `Companion`, sizes class `CompanionSizes`.
- UI (`desktop/QuotaPilotTray/UI`): `PilotView.cs` (`PilotArt` draws the shared paths with `StreamGeometry`, ellipses as four cubics), `PilotWindow.cs` (window, context menu, drag by pointer capture, one animation; the 45 s offer card), `ShareImage.cs` and `ShareWindow.cs` (layout of the Swift renderer in y-down coordinates, `RenderTargetBitmap` to PNG, save dialog), `CompanionController.cs` (owns the windows, the mood, the next-change timer, placement, offer, first-run question), `PilotSystem.cs` (Windows no-activate flags, reduce-motion detection). `TrayController` hands it every good reading and every reset it finds (before the reset-notify switch is read).
- Settings: `CompanionEnabled` (default off), `CompanionSize`, `CompanionOnTop`, `CompanionShareOnReset`, `CompanionOffered`, `CompanionPositions`, `CompanionLastScreen` in `TraySettings`; a new install (no `tray-settings.json`, no stored last-run version) is asked once through the existing consent window.
- Differences from macOS: no Copy button (Avalonia 11.3.6 has `SetTextAsync`/`SetDataObjectAsync` only); the orphan-word fix of the headline layout is not ported (Avalonia wraps and shrinks the headline); the non-activating flags apply on Windows only; reduce motion is detected on Windows and GNOME only; no VoiceOver-style checks beyond an automation name on the Pilot window; "sleeping" (the Mac's idle state) does not exist in the tray.
- Not run locally: the Mac has no .NET SDK, so none of the C# was compiled or tested before the push; the Desktop CI job is the first compile.
