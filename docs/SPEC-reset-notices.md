# Spec: hourly X scan and announced resets (2026-12-26)

Why: on 25 Dec 19:39 UTC @thsottiaux announced a Codex reset and at 22:49 UTC a second one, due by 27 Dec 00:00 UTC.
The daily job (once a day) recorded it 5 h 42 min after the first post, and the second reset was visible only inside a note.

## Delivered
1. `scripts/x-watch.mjs`: hourly, no AI and no login. Finds new posts of listed vendor accounts on public tracker pages,
   then reads each post from X's public oEmbed. Both must agree: the tracker gives the post id, X gives author and text.
   The post time comes from the id. A post that names a reset and an explicit deadline becomes a notice.
   Any other post about a reset is listed for review and never published.
2. `site/data/notices.json`: written only by that script (`resets.json` stays with the daily job).
   `publish-site-data.sh` carries main's copy, so the daily job can neither remove nor overwrite it.
3. Home page: the card shows "A reset is announced, due by <time and zone>", with a link to the post, in 8 languages.
   It goes away when a later reset for everyone is recorded. After the deadline it says that the reset is not confirmed
   here yet, for 24 hours, then it goes away.
4. A launchd job (hourly). Without `--publish` it only scans and logs. `--publish` needs the owner's OK.

## Acceptance
| # | Check | Pass mark | How |
|---|---|---|---|
| 1 | The two real posts | deadlines 2026-12-25T21:00Z and 2026-12-27T00:00Z | `site/tests/x-watch.test.mjs` |
| 2 | Wording without a deadline, questions, denials, past tense, personal limits | 0 notices | same |
| 3 | Another author, or a post missing at X | 0 notices | same |
| 4 | Live run on 26 Dec with an empty state | finds the second reset | run output |
| 5 | A publish changes one file | only `site/data/notices.json`, no force push | publish test on a local remote |
| 6 | The daily publish keeps main's notices | unchanged after a publish from a branch without the file | `publish-guard.test.mjs` |
| 7 | Notice states: before, fulfilled, late, gone, bad data | as in 3 | `home-core.test.mjs` |
| 8 | The page works when notices.json is missing | reset cards unchanged | browser check |
| 9 | 8 languages, light, dark and 375 px | no overflow, link at least 44 px high | screenshots |
| 10 | `npm test` | all pass, no fewer tests than main | output |

## Not included
Deciding with a model whether a reset has landed: the daily job still records resets that happened.
The `/tools/` ledger and the `/resets/` pages do not show notices.
