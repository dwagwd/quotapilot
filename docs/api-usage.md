# API usage and cost (OpenAI and Anthropic)

QuotaPilot can show what your organization's **API** traffic used and cost, next to the plan quotas. It reads the providers' official usage and cost
endpoints with an **admin key**. It is separate from Codex and Claude plan quota, which needs no key. **It is off until you turn it on.**

## Before you turn it on

- Admin keys are **high-privilege**. Neither OpenAI nor Anthropic offers a read-only admin key, so create **a separate admin key that only QuotaPilot uses and that you can revoke**, ideally in a personal organization, and delete it when you no longer need it.
- The key is stored **only in the system secret store**: macOS Keychain, Windows Credential Manager, or the Linux Secret Service (`secret-tool`, from libsecret).
  Without one of these QuotaPilot refuses to store a key; there is no file fallback.
- The key is never written to settings, logs, `status --json`, `doctor` output, diagnostics or the usage cache (numbers only), and only its **last 4 characters** are ever shown.
- Only official endpoints are contacted, and only with your key: `https://api.openai.com/v1/organization/usage/completions` and `/costs`, `https://api.anthropic.com/v1/organizations/usage_report/messages` and `/cost_report`.
  No third-party server is involved; redirects are refused.

## Use it

- **Settings → Agents → API usage and cost** (macOS app and Windows/Linux tray): switch it on (you confirm after reading the warning), then **Set key…** per provider. **Delete** removes the key and its numbers at once.
- Command line: `quotapilot config api-usage on`, `printf '%s' "$KEY" | quotapilot api-usage key set openai --stdin` (a key is never accepted as an argument), `quotapilot api-usage [--json] [--refresh]`,
  `quotapilot api-usage key status [--json]`, `quotapilot api-usage key delete <openai|anthropic>`.
- Today's and the last seven days' tokens, requests and cost are read at most every 15 minutes and shown as one line per provider on the card/menu and in `status --json` (`apiUsage`).

## Notes

- Anthropic reports cost as a decimal string in cents; QuotaPilot converts it to dollars. OpenAI amounts in a currency other than USD are ignored.
- Usage is for the whole organization the admin key belongs to, not only for this computer.
