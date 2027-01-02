# Architecture Decision Records (ADRs)

Each accepted decision gets one short file, `NNNN-kebab-title.md`, numbered in order. Never edit an accepted ADR to change it. Write a new one that supersedes it, and update the old one's status.

- [`../PLAN.md` §16](../PLAN.md#16-decisions) summarizes the decisions.
- Spikes (PLAN.md §12) also end in ADRs. A spike's ADR adds a **Result** section, between Decision and Consequences, with what was measured.
- **ADRs are public.** Write "the owner", and keep owner-specific details in `private/OWNER.md` ([0001](0001-public-repo-private-owner-area.md)).

Until ADR 0023 the app was called HQ, so ADRs 0001 to 0022 use that name. [ADR 0023](0023-rename-to-atrium.md) lists the old and new names.

## Template

```markdown
# NNNN: Title

- **Status:** Proposed | Accepted | Superseded by NNNN
- **Date:** YYYY-MM-DD
- **Deciders:** owner, Claude

## Context
What problem or question forced this decision?

## Options
1. Option A: pros and cons
2. Option B: pros and cons

## Decision
What we chose, in one or two sentences.

## Consequences
What becomes easier or harder, what we must now do, and what would make us revisit this.
```

## Log
| # | Title | Status |
|---|---|---|
| [0001](0001-public-repo-private-owner-area.md) | Public repository, with personal data kept in a private folder | Accepted (amended by 0023) |
| [0002](0002-native-swiftui-app.md) | A native SwiftUI app for Apple platforms | Accepted ("for now"; amended by 0024) |
| [0003](0003-hybrid-sync.md) | Hybrid sync: personal data in iCloud, integration data on the server | Partly superseded by 0024 (amended by 0013) |
| [0004](0004-companion-server.md) | A small companion server on Fly.io | Accepted (amended by 0013 and 0024; built in Phase 3) |
| [0005](0005-ai-models-and-spending.md) | AI models and spending: Opus 5.5 by default, with a hard cap | Accepted |
| [0006](0006-journal-cloud-ai-opt-in.md) | Journal text reaches cloud AI only with a per-request opt-in | Accepted |
| [0007](0007-phase-order.md) | Phase order | Accepted |
| [0008](0008-email-triage-first.md) | Email v1 is triage-first | Accepted |
| [0009](0009-notes-in-hq-database.md) | Notes live in the HQ database | Accepted (amended by 0024) |
| [0010](0010-in-house-booking.md) | Booking pages are built in-house | Accepted (built in Phase 5) |
| [0011](0011-microsoft-365-work-accounts.md) | Microsoft 365 work and school accounts | Accepted (strategy; amended by 0024) |
| [0012](0012-themeable-design-system.md) | A themeable design system, with "Glass & depth" as the default theme | Accepted |
| [0013](0013-owner-owns-and-controls-all-data.md) | The owner owns and controls all of their data | Accepted (amended by 0024) |
| [0014](0014-tests-in-docker-where-they-fit.md) | Tests run in Docker where they can | Accepted |
| [0015](0015-module-contract.md) | The module contract (spike C7) | Accepted (spike passed) |
| [0016](0016-change-to-screenshot-loop.md) | The change-to-screenshot loop (spike C6) | Accepted (spike passed) |
| [0017](0017-encrypting-synced-data.md) | Encrypting synced data on the device (spike C5) | Accepted (amended by 0024) |
| [0018](0018-encryption-keys-and-recovery-code.md) | Encryption keys and the recovery code | Accepted (amended by 0024 and 0025) |
| [0019](0019-google-rules-for-ai-tools.md) | Google's rules for AI tools (spike B2, on paper) | Accepted (go; the live check is in Phase 3) |
| [0020](0020-chatgpt-and-claude-tabs.md) | ChatGPT and Claude tabs (spike C1) | Accepted (built; the 30-day sign-in test starts when the owner signs in) |
| [0021](0021-tiptap-for-notes-and-journal.md) | Tiptap for notes and the journal (spike C2) | Accepted (the feel test on iPhone and iPad waits for a test app there) |
| [0022](0022-legible-and-smooth-glass.md) | Legible and smooth glass (spike C3) | Accepted (scrolling fixed in a follow-up) |
| [0023](0023-rename-to-atrium.md) | The app is named Atrium | Accepted |
| [0024](0024-sync-through-cloudflare-d1.md) | Personal data syncs through Cloudflare D1 | Accepted (the prototype passed; real devices to come) |
| [0025](0025-signing-in-to-the-sync-service.md) | Signing in to the sync service | Accepted (reviewed, and tested with a made-up passkey; real devices to come) |
| [0026](0026-planning-the-day.md) | How a day's plan is kept | Accepted (the rules and the data are built; the screens come next) |
