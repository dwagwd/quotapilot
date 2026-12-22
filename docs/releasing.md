# Release checklist

**From 0.6.3 no signed app is published; the only prebuilt macOS package is the Homebrew bottle built on GitHub's runners.** Bump `VERSION`, the plugin manifest, the CLI `version` constant, `CHANGELOG.md` and the `tag:` in [`Formula/quotapilot.rb`](../Formula/quotapilot.rb) (its `revision:` stays the all-zero placeholder until the tag exists), run `./scripts/check.sh`, then tag and pin as described in [Source-only release steps](#source-only-release-steps). Homebrew compiles the app on each user's Mac, so nothing is signed with a personal Developer ID and no binary carries the maintainer's machine paths. The signed-build notes below are kept only for a future organization account.

**CI does the heavy work on GitHub's free macOS runners (public repository):** pushing the `vX.Y.Z` tag runs `.github/workflows/release.yml` (checks, source archive, SHA-256, notes from this CHANGELOG section, GitHub Release, Linux and Windows command-line builds, the Windows installer `QuotaPilot-Setup-x64.exe` (Inno Setup, per user), and the Homebrew bottle: built from the tag, installed again from the bottle, signature and build-path checks). Pull requests that touch the app or the formula run the same bottle build and install against the commit under test in `.github/workflows/formula.yml`. CodeQL (JavaScript and Swift) and Dependabot (pinned actions) run from `.github/workflows/codeql.yml` and `.github/dependabot.yml`.


## Renaming the GitHub repository (same day as 0.11.0, after it)

Installed 0.9.16 to 0.10.2 apps accept a release only if its page is under `/dwagwd/quotapilot/`. After the rename GitHub redirects their request but answers with links under the new name, so they drop every release and report no update. 0.11.0 and later accept both names (`DownloadPolicy.repositoryPaths`).

The owner chose the release day for the rename (decided 2026-12-22): it happens on the day 0.11.0 goes out, after steps 1 and 2 have passed. Steps, in order:

1. Publish 0.11.0 while the repository still has its old name. Its notes open with the request to update now and the manual download link; older apps show the start of the notes. Add the same request to the top of the 0.10.2 release page.
2. Before renaming, finish the whole release and check it. Write the result of each line, per system, into `docs/WORKLOG.md`:
   - the formula is pinned and the bottle block is added and pushed ([Source-only release steps](#source-only-release-steps), steps 4 to 8);
   - `windows-clean-test.yml` run with `tag=v0.11.0` and `previous_tag=v0.10.2` is green (upgrade over a running tray; setting, history, saved key and start at login kept; clean uninstall);
   - macOS: a real 0.10.2 sees 0.11.0, `brew update && brew upgrade dwagwd/quotapilot/quotapilot` installs it, and settings, history and keys are still there;
   - Linux: the 0.10.2 archive replaced by the 0.11.0 one with `install.sh` keeps settings, history and saved keys (Secret Service);
   - `quotapilot update check --json` from 0.11.0 reports `latest` = `0.11.0` and `url` = `https://github.com/dwagwd/quotapilot/releases/tag/v0.11.0`; 0.10.2 with the same command reports the same two values.
3. Rename the repository, then check each of these. Manual, keep the output:
   - old web address, old release page, an old download link and the old API address reach the right page through the whole redirect chain, with a real GET and not only the first answer: `curl -sL -o /dev/null -w '%{http_code} %{num_redirects} %{url_effective}\n' <address>` ends in 200; compare the downloaded file with `SHA256SUMS.txt`;
   - `git fetch` with the old remote address;
   - `brew update && brew upgrade dwagwd/quotapilot/quotapilot` on the existing tap, and a fresh tap and install;
   - `quotapilot update check --json` (0.11.0) reports `latest` = `0.11.0` and `url` = `https://github.com/dwagwd/coderation/releases/tag/v0.11.0` exactly;
   - `install.sh` and `install.ps1` from the old raw address, and once more with the GitHub API unavailable, so that the tag comes from `releases/latest` (which then redirects twice);
   - an installed 0.11.0 Windows tray still finds the newest release (`windows-clean-test.yml` with a previous tag covers the installer);
   - a CI run on `main` is green, and the site deploys.
4. If a check fails and cannot be fixed at once, rename the repository back to its old name; GitHub allows it as long as nothing took that name.
5. Never create another repository under the old name: that ends the redirects.
6. The GitHub Pages project address is not redirected. The live site is on Cloudflare Pages and does not depend on the repository name.
7. Before the next release, make the bottle address consistent: `release.yml` builds it from `GITHUB_REPOSITORY` (the new name), while `scripts/bottle_block.py` and `scripts/check-release.py` expect the old one.
8. Change the repository links in the code and docs in a normal, reviewed commit for the next release.

Anyone still on an older app after step 3 has to download the new version by hand (Windows, Linux) or use Homebrew (macOS).

## Source-only release steps

The formula lives in this repository, so it cannot contain the hash of the commit that includes it. The tag therefore points at the release commit, and the next commit pins the formula to it:

1. Bump the versions and `CHANGELOG.md`. In the formula set `tag: "vX.Y.Z"` and keep `revision: "0000000000000000000000000000000000000000"`.
2. Run `./scripts/check.sh`. `scripts/check-release.py` accepts the placeholder only while the `vX.Y.Z` tag does not exist locally.
3. Commit and create the tag on that release commit: `git tag vX.Y.Z`.
4. Run `./scripts/pin-formula.sh vX.Y.Z`. It resolves `git rev-parse "vX.Y.Z^{commit}"`, rewrites both `tag:` and `revision:` in the formula, and refuses to run if the tag does not exist.
5. Commit the pinned formula (for example `Pin formula to vX.Y.Z`) and run `./scripts/check.sh` again; it now requires the formula's revision to equal the tag's commit.
6. Push `main` and the tag.
7. Wait for the `Release` workflow. The release is created as a **draft** and stays one until every build has attached its files; the last job (`publish`) then writes `SHA256SUMS.txt` from the finished files with `scripts/release_tools.py sums` (it refuses when the source archive, installer or a command-line archive is missing or disagrees with its `.sha256`), uploads it and publishes the release. Nobody who checks for updates sees a release without its installer or with a list that does not cover it; if a build fails, the draft stays and a re-run of the workflow (`workflow_dispatch` with the tag) completes it. A re-run on a draft completes it; a re-run on an already published release stops at once and changes nothing (fix a published release with a new version). A tag with `-rc.N` (for example `v0.9.16-rc.1`, with `VERSION` set to the same) is published as a pre-release, builds no Homebrew bottle and leaves the formula on the newest stable tag, so only the Latest channel offers it. Also in this step: Its `bottle` job builds the Homebrew bottle on GitHub's macOS runner (ad-hoc signed there, no personal identity), installs it again to prove it pours, and uploads it with `quotapilot-bottle.json` to the release.
8. Run `./scripts/add-bottle.sh vX.Y.Z`. It downloads that JSON and writes the `bottle do` block (release URL and SHA-256) into the formula. Run `./scripts/check.sh`, commit (for example `Add the vX.Y.Z bottle`) and push `main`. From then on `brew install` downloads the bottle in seconds on the Macs it covers (Apple Silicon, the runner's macOS version or newer); other Macs keep building from source.

When bumping to the next version (step 1), delete the `bottle do` block: it belongs to the previous release, and `scripts/check-release.py` fails while it points at another version. Between steps 6 and 8 the formula has no bottle, so installs build from source; nothing breaks.

Never move or re-create a published tag. Homebrew refuses a tag/revision mismatch, and the check fails if the revision no longer matches.

## Local preparation

- Run `./scripts/check.sh` and `./scripts/package.sh` on macOS.
- Keep `VERSION`, the base version of `.codex-plugin/plugin.json`, and `CHANGELOG.md` aligned.
- Inspect both ZIPs. The source exporter includes only public source/documentation directories and strips local Codex cachebuster suffixes.
- App ZIP names include the architecture of the build machine. Do not describe a single-architecture package as universal.
- Exercise language settings, invalid/valid intervals, both rate units, account/plan changes, restart, and unsupported-token behavior.
- Keep remaining limitations documented in `docs/validation.md`.

## Before first public launch

- The public source repository is `dwagwd/quotapilot`. Publishing a release requires maintainer authorization, a tested commit, and reviewed release assets.
- Enable GitHub private vulnerability reporting and configure branch protection after CI is available.
- Verify GitHub Actions on the chosen repository; local validation does not mean hosted CI has passed.
- Review the license, project description, screenshots, and source archive for personal data.
- Upload only Developer ID signed, notarized, stapled App ZIPs (see below). Never attach an ad-hoc-signed App ZIP as a ready-to-install asset.

## Signed, notarized app builds

One-time setup on the release Mac:

1. Create a **Developer ID Application** certificate (Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application). Only the team's Account Holder can create it. `Apple Development` and `Apple Distribution` certificates cannot be used outside the Mac App Store.
2. Save notarization credentials in the keychain: `xcrun notarytool store-credentials codex-widget --apple-id <Apple ID> --team-id <team ID>` and enter an app-specific password from appleid.apple.com.

Then build a universal, signed, notarized, stapled app ZIP:

```sh
QUOTAPILOT_UNIVERSAL=1 \
QUOTAPILOT_SIGN_IDENTITY="Developer ID Application: <name> (<team ID>)" \
QUOTAPILOT_NOTARY_PROFILE=codex-widget \
./scripts/package.sh
```

The script stops if notarization fails and checks the result with `spctl`. It prints the ZIP's SHA-256 for the release notes and a future Homebrew cask (the repo currently ships a build-from-source formula instead). The app bundle includes the `quotapilot` CLI at `Contents/Helpers/quotapilot`; after installing with Homebrew on a clean Mac, run `quotapilot share --json` to confirm the website's install steps work. Download the uploaded ZIP on a second Mac and open it once before announcing the release.

## Windows code signing (Certum)

The `Release` workflow signs the Windows programs and installer when the repository has two secrets; without them it builds unsigned, as before. See the [code signing policy](code-signing-policy.md) for what is signed.

One-time setup:

1. Get a Certum **Open Source Code Signing** certificate, cloud version (SimplySign), and finish Certum's identity check. The certificate is issued to your legal name.
2. Activate SimplySign as Certum describes. The one-time-password seed is the secret behind the codes the SimplySign mobile app shows; [`ssign`'s documentation](https://docs.rs/ssign) explains how to obtain it. Treat it like a private key: with the e-mail it can sign as you.
3. Before adding it to CI, sign one test file on your own computer with the same pinned version (`cargo install ssign --version 0.1.12 --locked`, then `ssign -e <e-mail> -T <code from the app> test.exe`) and check it on Windows with `signtool verify /pa /tw /v test.exe`, which must report a valid signature and a timestamp. This is the same check the release job runs. (ssign 0.1.1 to 0.1.11 wrote timestamps Windows does not read and broke the signature of files whose size is not a multiple of 8, so do not pin an older version.)
4. Add the repository secrets (Settings → Secrets and variables → Actions): `CERTUM_EMAIL` (the SimplySign account e-mail) and `CERTUM_OTP_SEED` (the seed from step 2).

From the next tag on, the Windows job installs `ssign`, signs `quotapilot.exe` and the tray app before they are zipped, has Inno Setup sign the installer and its uninstaller, and checks every signature with `signtool verify`. A failed signature keeps the release a draft. Windows SmartScreen builds reputation for a new certificate over downloads, so the first signed releases may still show a warning for a while.

When the certificate is renewed nothing changes in the workflow; when the account or seed changes, update the two secrets. To stop signing, delete either secret.

## Publication

The `Package artifacts` workflow is manual and only uploads build artifacts. It does not publish a GitHub release, create tags, or push source. Create version tags/releases only when the maintainer explicitly chooses to publish. Do not embed local marketplace paths in public instructions.

No public repository, remote, tag, or release is created by the build scripts.
