# 0011: Microsoft 365 work and school accounts

- **Status:** Accepted (strategy). Amended by [0024](0024-sync-through-cloudflare-d1.md): the question of whether work data may sync now applies to Cloudflare, not iCloud. Spike B3 settles the details in Phase 3.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
HQ reads Microsoft 365 mail and calendars through Microsoft Graph.
- **Personal Microsoft accounts** work with ordinary user consent.
- **Work or school (Entra ID) accounts** are harder:
  - Since November 2025, organizations on Microsoft's default consent policy stop users from granting third-party apps access to mail or calendars.
  - Basic-auth IMAP is retired in Exchange Online.
  - Microsoft is shutting off EWS between October 2026 and April 2027. The Mac's Calendar app uses EWS for Microsoft 365.
- Employers may also have policies about connecting work data to personal apps.

## Decision
Support both account types, and treat a work or school account as a ladder:
1. **Try Graph with user consent.** It works if the tenant allows it.
2. **If blocked, ask the tenant admin** to approve HQ's app registration, with the minimum scopes.
3. **If that's refused:**
   - Read the work calendar through the iPhone/iPad's built-in Exchange account via Apple's calendar store (EventKit). Work events still count as busy time for conflict checks.
   - Leave work mail in Outlook, with an "Open in Outlook" hand-off.
4. **Show the state honestly:** HQ shows "Blocked by your organization", with the next step.

Work data stays on the owner's devices by default. Whether it may sync to iCloud is the owner's call, made with their employer's policy in mind.

## Consequences
- Triage of work mail may be unavailable.
- The owner should check the employer's IT policy before connecting a work account.
- **Spike B3 tests in Phase 3:** consent, webhooks, and a 7-day run with no lost messages.
