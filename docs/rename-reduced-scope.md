# Reduced rename release (used only if review round 4 is FAIL)

Written 2026-12-22. If round 4 fails there is no further fix round on the full rename; this smaller release goes out instead. <!-- LEGACY-NAME -->

## Idea

People see the new name everywhere, while everything stored on their computer or called by a script keeps its old identifier. Most open review findings (state and tray migration, command alias, keychain, asset names, formula switch) come from changing those identifiers, so this release does not change them.

| Changes to Coderation | Keeps the old name (moved in a later release) |
|---|---|
| App display name, window, menu and tray text, in the app's 10 languages | Bundle id, settings and history folders, environment variables |
| Images in the README and on the site | Keychain service names |
| README, docs, release title, website | The command name and the Windows program file names |
| GitHub repository name, same day, after the release | Release asset names, Homebrew formula and tap |
| Updater accepts both repository names (required before the repository rename) | npm package: not published |

Usage features finished in other branches are not included.

Two things people may notice:

- **App icon:** unchanged. The existing gauge and paper-plane artwork carries no name, so it is kept.
- **Finder:** the app file is still `QuotaPilot.app`, and macOS shows a bundle's file name whenever it differs from the display name (checked 2026-12-23 with `FileManager.displayName(atPath:)`, also with a localized display name). Finder and `~/Applications` therefore still say QuotaPilot, while the menus and windows say Coderation. The README, the formula and the changelog say so. The file name moves together with the other identifiers in a later release.

## Build

1. New branch from `origin/main`, not from the full rename branch.
2. Take over: display strings and their translations, README, site text, `DownloadPolicy.repositoryPaths` with its test, the update notice, the rename section of `docs/releasing.md`.
3. Version 0.11.0.

## Done when

- A 0.10.2 installation updates to it on macOS (Homebrew), Windows (installer) and Linux (archive), and settings, history and saved keys are still there, with no migration code involved.
- The diff changes no identifier in the right-hand column (checked with a grep listed in the review prompt).
- `scripts/check.sh`, site tests and CI are green; an Astra `--major` review of this diff is PASS.
- The post-rename checks in `docs/releasing.md` pass.
