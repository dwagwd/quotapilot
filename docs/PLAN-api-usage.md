# Plan: API usage and cost from the official OpenAI and Anthropic usage APIs

The maintainer approved the design. This reads usage and cost for an organization's API traffic with an **admin key** and shows it next to the plan
quotas. It is separate from plan quota (Codex / Claude subscriptions), which needs no key.

## Rules (non-negotiable; Sol review focus)

1. **Keys live only in the operating system's secret store**: macOS Keychain, Windows Credential Manager (`CredWriteW`/`CredReadW`, DPAPI-protected by Windows),
   Linux Secret Service through `secret-tool` (libsecret). When no secret store is available, storing a key is **refused** with a plain message; nothing falls back to a file.
2. A key is **never** written to settings or config files, logs, `status --json`, `doctor` output, diagnostics, crash text, error text or the usage cache.
   It never appears in a command line (the tray hands it to the CLI on standard input). Error text passes through a redactor that also removes anything shaped like a key.
3. Only the official endpoints are contacted: `https://api.openai.com/v1/organization/{usage/completions,costs}` and
   `https://api.anthropic.com/v1/organizations/{usage_report/messages,cost_report}`. The host and scheme are checked before every request, redirects are refused (so the
   key header cannot follow one), and no third-party server is involved. The ephemeral network session keeps no cache, cookies or credential storage.
4. The UI shows only the **last 4 characters** of a stored key and has a **one-click Delete**.
5. The feature is **off by default**. Turning it on is the user's action, and the UI explains that admin keys are high-privilege, recommends a **separate key created only for reading usage**
   (ideally in a personal organization), and that the key is stored in the system secret store and sent only to the provider.
6. A test scans every output (summary, status JSON, cache file, settings, doctor text, errors, a failing transport that echoes the key) for the key material.

## Design

- `UsageCore/ApiUsage.swift`: `ApiUsageProvider` (host, endpoints), `SecretStore` (+ Keychain, Windows Credential Manager, `secret-tool`, unavailable, in-memory for tests),
  `ApiKeyRules` (trim, shape check, mask to last 4), `ApiUsageParser` (pure parsing of the four responses into tokens/requests/cost for today and the last 7 days),
  `ApiUsageService` (builds the requests, injected transport, redactor, summary cache `api-usage.json` holding numbers only).
- Settings: `apiUsageEnabled` (default off). Key presence and the last 4 characters come from the secret store, never from settings.
- CLI: `quotapilot api-usage [--json]` (fetch if due and print), `quotapilot api-usage key set <openai|anthropic> --stdin`, `key delete <provider>`, `key status [--json]`
  (store available, provider, `••••abcd`), `config api-usage <on|off>`. `status --json` gets an `apiUsage` object (numbers only) when enabled and cached.
- macOS: Settings → Agents section "API usage and cost" (switch with the consent text, per provider masked key, Set key…, Delete); the app fetches in-process (at most every 15 minutes) and
  shows a line in the menu/card text and in the status file.
- Tray: the same section in Settings → Agents; the key box is a password field handed to `quotapilot api-usage key set … --stdin`; the card shows a muted line from `status --json`.
- Strings in all ten languages in the Swift tables, exported for the tray.

## Milestones and done-conditions

1. Core + CLI: parsers, store, redactor, service, commands. Done: Swift tests (parsing fixtures for both providers, host/redirect checks, redaction, off-by-default, refuse without store, key-material scan) pass.
2. macOS Settings and app wiring. Done: builds; the section behaves (off by default, consent, mask, delete).
3. Tray: model, UI, CLI stdin hand-off, card line. Done: dotnet tests (key never in args/errors/diagnostics, masking, delete, parsing) and PNG of the Agents tab.
4. CHANGELOG, docs (`docs/api-usage.md`), all suites green.

Not verifiable here: live calls to the two providers (no admin keys are used in development); the response shapes follow the providers' public documentation and are covered by fixtures.
The Windows Credential Manager store is compiled only on Windows (CI).
