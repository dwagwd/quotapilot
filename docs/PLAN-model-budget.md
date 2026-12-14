# Plan: per-model budget (model usage converted into the shared 5-hour and weekly allowance)

Written 2026-12-14. Requested by the maintainer on 2026-12-14: on ChatGPT/Codex, different models use up the weekly budget at different speeds, so QuotaPilot should convert usage per model into the shared budget and show what is left correctly. He also asked whether Antigravity and Grok Build are supported (answered in the thread: Antigravity CLI yes, desktop app no hook; Grok Build tokens only, display only).

Branch `model-budget`, cut from `companion-0.10` (f446f83). It ships in 0.10.0 together with the companion, and the 0.10.0 Codex Astra major review (C5) covers both.

## 1. Evidence

OpenAI's own pages, read 2026-12-14:

- **Rate card** (help.openai.com/en/articles/20001106, "ChatGPT Rate Card (Business, Enterprise/Edu credit-based pricing)"): credits per 1M tokens, Standard mode. Total = input x rate + cached input x rate + output x rate. Examples: GPT-6.3 Astra and GPT-6.2 Astra 200 / 10 / 1,000; GPT-6.2 Sol and GPT-6.1 Sol 50 / 2.5 / 250; GPT-6.1 Terra 25 / 1.25 / 125; GPT-6 Astra 250 / 25 / 1,250; GPT-6 Sol 50 / 5 / 250; GPT-6 Luna 2.5 / 0.25 / 12.5; GPT-5.6 Sol 125 / 12.5 / 750; GPT-5.6 Terra 50 / 5 / 300; GPT-5.6 Luna 5 / 0.5 / 30; GPT-5.3-Codex and GPT-5.2 43.75 / 4.375 / 350. "Codex does not charge for cache writes." Fast mode is usually 2x Standard. The page says a higher reasoning effort does not change the rate: the model decides it (more effort only produces more tokens).
- **Plan limits** (help.openai.com/articles/20001516): Plus/Business 5-hour estimates differ by model by two orders of magnitude (GPT-6 Astra 5–45 local messages, GPT-6 Sol 15–150, GPT-6 Luna 350–3,000). The allowance "does not correspond to a fixed number of messages". Weekly limits also apply, and both windows must have room.
- **Personal credits** (help.openai.com/en/articles/12642688): Plus and Pro share one agentic allowance across Codex, ChatGPT Work, Excel and PowerPoint. No per-token table is published for the Plus/Pro allowance itself.

What follows: OpenAI does not publish the size of the Plus/Pro weekly allowance in tokens or credits, but the relative cost of the models is public and matches the message ranges (Astra about 100x Luna). So QuotaPilot can (a) weight each model's tokens by the official rate, and (b) learn the "percent of the window per credit" for this account from its own readings: the Codex app-server reports exact used % of the 5-hour and weekly windows, and the local logs name the model and tokens of every call.

Local data check (the maintainer's Mac, December Codex logs): `turn_context` and `thread_settings_applied` lines name the model (gpt-6.3-astra, gpt-6.2-astra, gpt-6.2-sol, gpt-6-luna) and `service_tier` ("default" seen; fast is not used on this machine).

## 2. Scope

In:
1. A rate table (`BudgetRates`) for Codex models from the rate card, with the source URL and the date it was read, tolerant id matching (`ModelIdentity.canonical`) and a family fallback (an unknown `gpt-6.4-sol` uses the newest known Sol rate and is flagged as an assumed rate). Fast service tier counts 2x and is flagged.
2. Rate-weighted attribution: when a Codex window's interval is split between sessions, each bucket weighs its credits instead of the fixed `TokenWeights.priced`. If any bucket in an interval has no rate, the whole interval falls back to the current weights, so units never mix. Other agents: weight by API list-price ratio (`ModelPrices`) where every bucket is priced, else the current weights; labelled as "API price ratio", not as an official rate.
3. Calibration (`BudgetCalibration`): per account and window (5-hour, weekly), from the last 14 days of clean intervals (not coarse, nothing unattributed, every bucket rated): percent per 1,000 credits = sum of deltas / sum of credits. Needs at least 8 intervals and 5 percentage points of total delta; reports sample count and spread (median absolute deviation of per-interval ratios). Below that: "not enough data yet", nothing invented.
4. Per-model view of each Codex window (`ModelBudget`): used % split by model for the current window (credits per model since the window started x calibration; any remainder the logs do not explain, such as web or other devices, is shown as "not from this computer"), remaining % converted into remaining credits, and for each model used in the last 14 days "about N more turns" (remaining credits / that model's median credits per call) and "about N tokens". Always labelled as an estimate with the calibration time and sample count. Never fed into routing.
5. Surfaces: `quotapilot budget [--window 5h|weekly] [--json]`; `status --json` gains a `budget` block (versioned, documented); `quotapilot doctor` gets one line on calibration state; macOS card hover/Stats window section "Budget by model"; Windows/Linux tray shows the same block from `status --json`. All strings in the 10 languages.
6. Docs: providers.md (new section, sources and limits), usage-history.md (schema of the `budget` block), features.md / features.zh-TW.md, README rows, CHANGELOG.

Out (recorded, not now):
- Grok Build per-model rows (`sessions/*/usage.json` would add model names, but double counting against `unified.jsonl` needs reconciliation first; see providers.md). Grok also has no local allowance or reset, so a budget conversion is not possible there.
- Claude plan budget weights: Anthropic publishes no plan rate card; only the API-price-ratio attribution in item 2 applies.
- Gemini/Antigravity: Antigravity already reports per-model buckets itself; nothing to convert.

## 3. Milestones

| ID | Work | Depends | Done when |
|---|---|---|---|
| B1 | Core (UsageCore, pure): `BudgetRates` table + lookup + fast tier, rate-weighted attribution option, `BudgetCalibration`, `ModelBudget` computation. Recorder keeps `service_tier` on Codex token buckets (new optional field, older readers ignore it) | — | Unit tests: rate lookup incl. dots/dashes, family fallback, unknown model; attribution with mixed models (Astra vs Luna split ~ by rate), fallback when one bucket unrated; calibration thresholds, spread, account/window separation, resets; model split and remaining turns; fast 2x. `scripts/check.sh` green. Run against a copy of the local history in TMPDIR and record the calibration result (numbers only) in the review |
| B2 | CLI `budget` command, `status --json` `budget` block, doctor line, docs (providers, usage-history, features, README, CHANGELOG) | B1 | CLI tests (text + JSON), schema documented, check.sh green |
| B3 | macOS card/Stats section and Windows/Linux tray section, 10 languages, HIG check | B2 | Strings key-completeness test, tray tests (`~/.dotnet/dotnet test desktop/QuotaPilotTray.Tests`), screenshots of the mac section for the maintainer, check.sh green |
| B4 | Codex Astra `--major` review of 0.10.0 (companion C1–C4 + B1–B3), fixes, recheck, release 0.10.0 | B1–B3 | PASS or CONDITIONAL PASS with fixes rechecked; check.sh and GitHub CI green; released and reported |

Each of B1–B3 gets its own review (Codex during the 12-12 to 12-15 Codex period, independent Opus otherwise), compared with the companion-0.10 head for regressions (test count, CLI output, card behaviour). A task that fails review twice goes back to planning.

## 4. Acceptance

- With two sessions in one interval, one on GPT-6.2 Astra and one on GPT-6 Luna with equal tokens, Astra gets about 80/81 of the delta (rate ratio 80:1 on input and output), not half.
- With enough clean intervals, `quotapilot budget` prints, per window: used %, the split by model, the part not explained by this computer, remaining %, and "about N more turns" per recently used model, all marked as estimates with sample count and calibration age.
- With too little data, it says so and prints no conversion.
- Unknown models never crash or silently get a zero rate: they fall back to the family rate (flagged) or to the old weights.
- No network calls, no new files outside the state directory, no change to routing.

## 5. Risks

- The rate card is for Business/Enterprise credits; Plus/Pro may weigh models differently. Mitigation: only the ratios are used, and the calibration is per account; if the per-interval spread is high the view says "rough".
- OpenAI changes rates or model names often. Mitigation: the table carries its date and source; family fallback; a test fails when the table is older than 60 days at release time (warning only in check.sh).
- Other devices or the web use the same allowance. Mitigation: those intervals are excluded from calibration (unattributed > 0) and shown as "not from this computer".
