# 0013: The owner owns and controls all of their data

- **Status:** Accepted. Amended by [0024](0024-sync-through-cloudflare-d1.md): Cloudflare, not Apple, holds the ciphertext and sees the metadata.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude
- **Amends:** [0003](0003-hybrid-sync.md) (what is encrypted before sync) and [0004](0004-companion-server.md) (server storage and backups)

## Context
The owner's requirement, in their own words: their data must never be "exposed to anyone or used for anything other than my purposes", and they want "full control over my data on the places that I am using and hosting."

A check of provider policies on 17 Dec 2026 (sources are in the [data map](../privacy/data-map.md)) found:
- **CloudKit:** without Advanced Data Protection (ADP), Apple holds the keys for ordinary CloudKit fields. Even with ADP, only `encryptedValues` fields and assets become end-to-end encrypted; plain fields and metadata stay readable by Apple. So ADP alone doesn't protect most synced data.
- **Anthropic API** (Console, Commercial Terms): no training on customer content. Inputs and outputs are deleted within about 30 days. The Commercial Terms also cover usage paid for with a subscription's included API credits, because they govern all Console use.
- **OpenAI API:** no training by default. Abuse-monitoring logs are kept for up to 30 days.
- **Consumer chat apps:** ChatGPT consumer accounts **train on chats by default**. Claude consumer accounts train only if the owner turns it on.
- **Fly.io:** volumes are encrypted at rest, with keys Fly holds. Staff access only for security, maintenance, or support with consent.
- **Litestream** (v0.5+) no longer encrypts replicas client-side.
- **Resend** keeps sent email for 30 days and doesn't train on it.
- **Google Cloud KMS** keys can't be exported, and Google staff can't see the key material.

## Decision
1. **Owner-owned accounts only.**
   - Every service HQ uses runs in an account the owner owns, protected by 2FA or a passkey.
   - Nothing runs in Claude's or anyone else's account.
   - Credentials go into the Keychain or the platform's secret store through secure prompts, never into chats or files.
2. **Encrypt personal content before it leaves the device, not just the journal.**
   - This covers task, note and journal text; habit, workout and brain-training entries; and AI chats.
   - It syncs only as ciphertext that HQ encrypts itself (CryptoKit AES-GCM), so it stays private even when Advanced Data Protection is off. CloudKit `encryptedValues` can add a second layer.
   - Keys live in iCloud Keychain (end-to-end encrypted), plus a recovery key the owner keeps.
   - Apple sees only what sync needs: record IDs, timestamps and sizes. Plaintext exists only on the owner's devices, under Data Protection or FileVault.
   - Spike C5 picks the mechanism that works with SQLiteData.
3. **The server keeps the minimum, encrypted.**
   - Sensitive fields (account tokens, email metadata, booking details) are encrypted in the application, with keys in the owner's Cloud KMS.
   - Retention: email metadata for 30 days, bookings for 12 months.
   - Backups therefore hold ciphertext. R2 also gets server-side encryption with a customer-provided key.
   - Fly snapshots keep the shortest workable retention.
4. **AI only under no-training terms.**
   - HQ's AI calls go through the owner's Anthropic Console organization, or the owner's own OpenAI API key with `store: false`.
   - Personal data never goes into provider features that keep content: files, batches, managed agents or the console playground.
   - No joining data-sharing or feedback programs.
5. **The ChatGPT and Claude tabs belong to the owner's own consumer accounts.**
   - HQ never reads or scripts them.
   - The owner turns off model training in both, and uses temporary or incognito chats for anything sensitive.
   - HQ's privacy checklist reminds them.
6. **As few third parties as possible.**
   - Prefer the owner's own channels: booking emails go out through the owner's own mailbox API where possible, with Resend only as a fallback.
   - Weather requests send coordinates rounded to about 1 km.
   - No analytics, ads, crash-reporting or tracking SDKs (unchanged).
7. **Visible and reversible.**
   - Settings → Privacy & data shows every place data can go.
   - An audit log records each outbound AI call: provider, feature and size, without content.
   - One action exports everything.
   - Disconnecting an account revokes its tokens and deletes its server data. A "delete all server data" control and a written account-closure runbook cover the rest.
8. **The [data map](../privacy/data-map.md) stays current.** An integration doesn't ship until it has a data-map entry and an in-app entry, both added in the same change.

## Consequences
- **Data layer:** Phase 0 adds an encryption layer, designed in spike C5. Key management and sync get more complex. That's the cost of keeping Apple out of the content.
- **Server:** it still never reads personal content (unchanged).
- **Residual risks, stated honestly:**
  - Providers can be legally compelled to hand over what they hold. Encryption limits that to ciphertext and metadata.
  - Fly.io staff could reach the server during maintenance, and the server must decrypt integration data to do its job.
  - AI providers keep request logs for up to about 30 days. Zero Data Retention is only available by contract.
  - When Claude Code helps build HQ, whatever it reads, including `private/` notes, goes to Anthropic under the owner's Claude plan settings.
