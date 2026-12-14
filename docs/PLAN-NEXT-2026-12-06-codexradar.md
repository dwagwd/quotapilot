# Next-version plan after 0.9.19: what CodexRadar and Agent Speed do better

Checked 2026-12-06 (codexradar.com, deng.codexradar.com, github.com/zoefix/agent-speed). Concept-level notes only: we do not copy design, text, art or data. Earlier notes: project files `codexradar-comparison.md`, `codexradar-learnings.md` (2026-11-02).

## Where we stand

| | QuotaPilot | Agent Speed (CodexRadar's open-source client) |
|---|---|---|
| GitHub stars | 1 | 276 (49 forks) |
| Downloads per release | 24–45 | 3,500–4,000 (v1.9.0, v1.10.0) |
| Platforms | macOS app, Windows tray, Linux CLI | macOS, Windows, Linux (native apps) |
| Languages | 10 | 4 |
| Core question answered | How much quota is left, when it resets, which agent to use next | How fast are my agents running right now |
| Agents read | Codex, Claude Code, Claude desktop, Antigravity, Cursor, DeepSeek, Grok (display) | 13, including Grok Build, OpenCode, Gemini CLI, Kimi Code, Claude Desktop |
| Install | Homebrew, Windows installer, zip | One line: `curl … | sh` and `irm … | iex` |
| Community loop | Manual `quotapilot share`; site not deployed | Opt-in live reporting into a public leaderboard with usernames, points, daily check-in, "heroes", bets |

The site does more than a dashboard: a news feed (Codex releases, reset posts), a model IQ benchmark run every few hours, effort-choice shares from about 27,000 real requests, and weekly-quota dollar estimates per plan from 5–25 devices. Its data comes from the Agent Speed client. That client is the growth engine: a fun desktop object people keep on screen and screenshot, plus a leaderboard that rewards sharing.

## Gaps ranked by how fast they could grow users

1. **One-line install** (small). Put `curl -fsSL …/install.sh | sh` and `irm …/install.ps1 | iex` at the top of the README, verifying SHA-256 against the release's SHA256SUMS.txt. Today a new user has to pick between Homebrew, an installer and a zip. Done when a clean VM installs from the README line alone ([[verify-as-user-clean-env]]).
2. **A visual people keep on screen and share** (medium). Our desktop-pet concept is already pending. A small floating companion shows the quota left and reacts to it: calm with plenty left, worried near the limit, celebrating at a reset. Use our own original characters, never theirs. Reset moments are QuotaPilot's natural "share" moment, the way a speed record is theirs.
3. **Opt-in community board, built on what QuotaPilot already measures** (medium-large). Show remaining quota and reset timing per plan, plus "tokens a plan really gives per week" from opted-in users. It's off by default, with a preview before anything is sent and no prompts, files or project names. It needs the AI Quota Watch site to be public. GitHub Pages on the public quotapilot repo is free; deploying it needs the maintainer's yes.
4. **Reset news in the app** (small-medium). Their top content is reset announcements and Codex release news. QuotaPilot already sees a reset happen on the user's own account, so it can notify "your weekly Codex quota just reset" and link the official post. That gives users a reason to keep the app installed.
5. **More agents** (medium, one per release). Add Grok Build (local session logs from its open-source CLI), Gemini CLI, OpenCode, and Kimi Code. Read only token counts and limits that the tool writes locally.
6. **Live speed as a secondary number** (small). We already parse token logs, so add a tok/s figure on the card and in the tray tooltip. Don't turn it into a speed contest; quota stays the headline.
7. **README polish** (small). Add a hero screenshot or GIF and README translations (zh-Hant, zh-Hans, ja at least). Agent Speed's README is its storefront.

Not planned: our own model IQ benchmark (it spends a lot of quota every few hours), betting or points with value (legal risk, and the project does not run paid signals), and a pure speed race.

## Suggested order

- **0.9.20:** items 1, 4 and 7, plus Grok Build from item 5. These are small, ship fast, and lower the install barrier.
- **0.10.0:** item 2 (the companion), with original art made through the pet pipeline.
- **After the maintainer approves deploying the site:** item 3, then item 6.

Each step gets the usual review, and releases need the maintainer's push.

## How we measure it

Track downloads per release (now 24–45), stars, and `quotapilot share` reports. Revisit after 0.9.20 and 0.10.0. If the one-line install and the companion do not move downloads, stop adding features and work on distribution (posts from @aiquotawatch once the maintainer says to post).
