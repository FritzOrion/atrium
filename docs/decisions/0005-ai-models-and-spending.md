# 0005: AI models and spending: Opus 5.5 by default, with a hard cap

- **Status:** Accepted
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
HQ uses AI for:
- the assistant chat (with tools)
- email triage
- news ranking and summaries
- the morning briefing
- small private tasks: titles, tags, quick-capture parsing and dashboard wording

Prices per million tokens (input/output):
- **Claude Opus 5.5:** $4 / $20
- **Claude Sonnet 5.5:** $2 / $10
- **Claude Haiku 5.5:** $0.10 / $0.50
- **Apple's on-device model:** free, but small (about 4K tokens of context)

Some Claude subscription plans include monthly API credits, which can pay for HQ's own API usage. A third-party app can't use a subscription login directly.

## Options (monthly AI cost, from PLAN.md §9)
1. **Lean:** Haiku everywhere. About $2–3.
2. **Balanced:** Haiku first, Sonnet for escalations and chat, Opus for the briefing. About $17–22.
3. **Quality:** Sonnet for triage and chat, Opus for escalations, briefings and ranking. About $40–45.
4. **Max:** Opus 5.5 for everything. About $60, or about $90 with heavy chat.

## Decision
**Max.**
- **Cloud jobs:** `claude-opus-5-5` for every cloud AI job.
- **On-device:** Apple's model for the small private tasks.
- **Per-feature model picker:** every feature has one in Settings. A default changes only with the owner's OK and an update here. Never downgrade a model for cost on our own initiative.
- **Monthly hard cap:**
  - Enforced in two places: the Anthropic workspace spend limit, and inside the app.
  - Alerts at 50%, 80% and 100%.
  - At the cap, HQ falls back to rules and on-device AI, and never silently overspends.
  - The cap's value lives in private config.
- **Request patterns:**
  - adaptive thinking, with `output_config.effort` set explicitly
  - `output_config.format` for structured output
  - no forced `tool_choice`
  - server-side `fallbacks: "default"`
  - prompt caching with stable prefixes
- **Usage logging:** every call's `usage` is logged and priced locally.
- **SDKs:** Anthropic's official ones only. `@anthropic-ai/sdk` on the server; Anthropic's Claude for Foundation Models package in the app, with App Attest so there's no key in the binary.
- **OpenAI is optional** and needs its own pay-as-you-go API key.

## Consequences
- The best available quality in every feature.
- The list-price cost is above the cheap presets, so the hard cap and the per-call cost log are mandatory, not nice-to-haves.
- Phase 2 measures real usage for two weeks (spike B9) and re-prices these numbers.
- Journal text has its own rule ([0006](0006-journal-cloud-ai-opt-in.md)).
