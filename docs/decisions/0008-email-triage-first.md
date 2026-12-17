# 0008: Email v1 is triage-first

- **Status:** Accepted
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
A full mail client is a large product: composing, attachments, rules, offline mail and search across providers. The owner's main need is for **important email to reach them, and nothing else to**.

## Options
1. **Triage-first.** Sort mail into Important, Other, Feed, Paper Trail and Screener, with a reason for each. Read threads safely, take quick actions and send quick replies. Hand off to Mail, Gmail or Outlook for the rest.
2. **A full mail client in v1.**

## Decision
Option 1 for v1. A full client comes in V2.
- Triage runs rules first, then Claude in a quarantined call with no tools and schema-constrained output.
- Email HTML renders in a locked-down web view:
  - non-persistent data store
  - JavaScript off
  - remote content blocked
  - sanitized HTML

## Consequences
- Phase 3 stays achievable.
- The "open in…" hand-off must be smooth.
- Triage quality becomes the measure of success: after two weeks of feedback, the owner trusts it.
