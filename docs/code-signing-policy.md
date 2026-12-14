# Code signing policy

## What is signed

This policy covers QuotaPilot's own Windows programs: `quotapilot.exe` (command-line tool), `QuotaPilot.exe` (tray app), the installer `QuotaPilot-Setup-x64.exe` and the uninstaller it writes. The [release workflow](../.github/workflows/release.yml) builds them from the tagged source on GitHub-hosted runners and signs them there. The Swift, ICU and Visual C++ runtime DLLs shipped beside `quotapilot.exe` belong to other projects and are not re-signed.

## Signing status

Windows builds are not code-signed yet. The project is moving to a Certum Open Source Code Signing certificate (cloud, SimplySign), issued to the maintainer as an individual open source developer. The release workflow is ready for it: once the certificate is set up (see [Releasing](releasing.md#windows-code-signing-certum)), every release built after that is signed and timestamped, and a release whose signatures do not verify stays a draft. Until then Windows may show an "unknown publisher" warning; verify the download against the SHA-256 file published with each release.

An earlier application to the SignPath Foundation program (2026-11-28) was declined because the project does not yet have enough community adoption.

## How signing works

- Signing happens only in the `Release` workflow, for a version tag pushed by a maintainer (or a maintainer's manual re-run of that workflow). Only the Windows build in that workflow reads the signing secrets. Pull requests and forks do not run it, and every other workflow builds unsigned.
- The workflow signs with [`ssign`](https://docs.rs/ssign), an independent client for Certum's SimplySign cloud service, built from crates.io at a pinned version. It is not a Certum product. The signing key stays in Certum's cloud; the workflow holds only the account e-mail and the one-time-password seed, as the GitHub secrets `CERTUM_EMAIL` and `CERTUM_OTP_SEED`, and passes them to the signing tool only while it signs.
- Every signature carries an RFC 3161 timestamp from Certum, so signed releases stay valid after the certificate expires.
- After signing, the workflow checks each file with `signtool verify` and refuses to publish the release if any check fails.

## Team roles

- **Committers and reviewers** are repository members with write access, currently @dwagwd. They review every outside change in a pull request.
- **Approvers** decide what gets signed by pushing a version tag or running the `Release` workflow, the only place signing happens. Only repository members with write access can do either, currently @dwagwd.
- All team members use multi-factor authentication for GitHub and Certum.

## Privacy

The QuotaPilot Windows CLI sends nothing to other networked systems unless the user enables or invokes a feature that does. Anonymous statistics sharing is off by default. See the [privacy policy](../PRIVACY.md).
