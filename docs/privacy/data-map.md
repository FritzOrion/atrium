# Data map: every place Atrium's data can go

This is the canonical list behind [ADR 0013](../decisions/0013-owner-owns-and-controls-all-data.md). **Any change that adds an integration updates this file and the in-app list (Settings → Privacy & data) in the same commit.** Provider facts were checked against official pages on 17 Dec 2026 (sources at the end). "Planned" rows arrive with the phase shown. Each row's ID matches its entry in the app's list, and a test checks that the two lists match.

## Where data lives
| ID | Place | What Atrium puts there | Who can read it | Kept for | Owner's controls |
|---|---|---|---|---|---|
| `devices` | **The owner's Mac, iPhone and iPad** | Everything. Plaintext exists only here, in Atrium's database. iPhone and iPad keep that database out of device backups, so it never reaches iCloud Backup ([ADR 0018](../decisions/0018-encryption-keys-and-recovery-code.md#where-hqs-database-lives)). The Assistant's tabs keep their sign-ins, website data and sign-in record here too, also out of device backups ([ADR 0020](../decisions/0020-chatgpt-and-claude-tabs.md#where-the-tabs-data-lives)). | The owner: device passcode, Face ID/Touch ID, Data Protection or FileVault | Until deleted | Export, delete, journal lock |
| `sync` | **Atrium sync service** (Cloudflare Workers and D1, the owner's account; Phase 0) | Personal content, and a copy of Atrium's key locked with the owner's recovery code, all encrypted on the device first ([format](encryption-format.md)). For signing in: the public half of the owner's passkey, and each device's public key, its kind (Mac, iPhone or iPad), and when it signed in and was last seen ([ADR 0025](../decisions/0025-signing-in-to-the-sync-service.md)). Cloudflare sees only metadata: random item IDs, item types and field names, edit times, which device made each edit, rough sizes, which item belongs to which, and when and from what internet address a device connects ([ADR 0024](../decisions/0024-sync-through-cloudflare-d1.md)). | Nobody can read the content | Until erased, then up to 30 days in Cloudflare's undo history. Text kept from a conflict can last up to 60 days after its item is erased. A marker with the item's random ID, type and edit times stays, and so does the entry of a removed device. Cloudflare keeps the service's log for up to 7 days: what was asked, the result and counts, never content or an internet address. | Empty the trash; remove kept text; remove a device; delete the databases |
| `sync-backup` | **Sync backups** (Backblaze B2, the owner's account; Phase 0) | The same encrypted content, on each day a device finishes syncing. Backblaze sees dates, sizes and the internet address of the device that uploads. | Nobody without the owner's key or recovery code | 60 days. For the first 30, a copy can't be deleted without closing the Backblaze account. | Delete the bucket once its locks end, or close the account |
| `keychain` | **iCloud Keychain** | Atrium's encryption keys, and the passkey that signs in devices to sync | Only the owner's devices (end-to-end encrypted) | Until deleted | Recovery key kept by the owner |
| `server` | **Atrium companion server** (Fly.io, the owner's account; Phase 3) | Account tokens and email metadata, encrypted with KMS keys; triage results (30 days); bookings (12 months); news | The server process. Fly staff only for maintenance or security. | Per the limits shown | Disconnect an account (deletes its data), delete all server data, destroy the app |
| `backups` | **Server backups** (Cloudflare R2, the owner's account; Phase 3) | Copies of the server database. Sensitive fields are already encrypted, and R2 adds customer-key encryption. | Nobody without the owner's keys | Rolling window | Delete the bucket |
| `kms` | **Google Cloud KMS** (the owner's project; Phase 3) | The keys that protect the server vault | Never exported; Google staff can't see key material | Until destroyed (30-day undo) | Disable or destroy keys |
| `anthropic` | **Anthropic API** (the owner's Console organization; Phase 2) | Prompts and responses for Atrium's AI features. Journal text only with a per-request opt-in. | Anthropic, for abuse monitoring only. Commercial Terms: no training. | Deleted within about 30 days | Spend limits, model per feature, audit log |
| `openai` | **OpenAI API** (only if the owner adds a key) | The same, for GPT features | OpenAI, for abuse monitoring only. No training by default; Atrium sends `store: false`. | Up to 30 days | Off unless a key is added |
| `on-device-ai` | **Apple on-device models and Private Cloud Compute** | Small AI tasks: titles, tags, wording | Nobody; Private Cloud Compute doesn't keep requests | Not kept | — |
| `chat-tabs` | **ChatGPT and Claude tabs** (the Assistant, in the owner's consumer accounts; in use since spike C1) | Whatever the owner types, says or uploads there. Atrium never reads or scripts these pages. Each tab keeps its sign-in and website data in a store of its own on the device. Atrium's sign-in record, also on the device, holds only the site, what happened (a sign-in page appeared, the owner signed in, or the tab was used that day) and the date: never an address, page content or anything typed ([ADR 0020](../decisions/0020-chatgpt-and-claude-tabs.md)). | OpenAI or Anthropic, under the owner's consumer settings | Per those settings. A tab's sign-in, website data and record stay on the device until the owner forgets the sign-in. | Turn off model training; use temporary or incognito chats; Forget Sign-in in the Assistant |
| `accounts` | **Google, Microsoft and iCloud mail and calendars** (source accounts; Phase 3) | Nothing new. Atrium reads, and writes only what the owner approves. | The providers, as today | — | Revoke Atrium's access at any time |
| `booking-email` | **Booking emails** (Phase 5) | Confirmations to guests, sent from the owner's own mailbox where possible. Resend is a fallback. | The mail provider (and Resend if used: no training) | Resend: 30 days | Keep emails minimal; no tracking |
| `weather` | **Apple WeatherKit** (Phase 1) | Coordinates rounded to about 1 km | Apple, not tied to identity | Not stated | Use a fixed city instead |
| `push` | **Apple Push Notification service** (Phase 3) | Encrypted alert payloads | Nobody can read the content | In transit only | Notification settings |
| `github` | **GitHub** (public repo) | Source code only. No personal data; hooks block it. | Everyone | Until deleted | `scripts/privacy-check.sh` |
| `testflight` | **TestFlight and Xcode Cloud** (Apple) | App builds made from the public code | Apple | 90 days per build | — |
| `uptime` | **Uptime monitoring** (Phase 3) | Pings with no personal data | — | — | — |
| `claude-code` | **Claude Code** (while Atrium is being built) | Files the agent reads, including the owner's `private/` notes | Anthropic, under the owner's Claude plan privacy settings | Per those settings | Model training off; real data never goes into fixtures |

## What never leaves the owner's devices unencrypted
- Journal, notes, tasks, habits, workouts, brain-training scores and AI chats (ADR 0013).
- Apple Health data. It never reaches iCloud, the sync service or its backups at all. The Mac gets summaries only through the end-to-end encrypted relay (ADR 0003).

## Owner settings that complete the picture
| Where | Setting | Why |
|---|---|---|
| Apple account | Advanced Data Protection **on** | End-to-end encryption for the rest of iCloud |
| ChatGPT | Settings → Data controls → "Improve the model for everyone" **off**; Temporary Chat for sensitive topics; review Memory | ChatGPT trains on chats by default |
| Claude | Settings → Privacy → model-improvement toggle **off**; Incognito for sensitive chats; avoid rating personal chats | Covers the Claude apps and Claude Code. Ratings are kept for up to 5 years. |
| Anthropic Console (Phase 2) | Don't join the Development Partner Program; keep personal text out of the playground | Keeps API data out of any program |

## Sources (checked 17 Dec 2026)
- Anthropic API data retention: https://platform.claude.com/docs/en/manage-claude/api-and-data-retention and https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data
- Anthropic Consumer Terms (the Commercial Terms govern Console and API use): https://www.anthropic.com/legal/consumer-terms
- Claude consumer retention and training: https://privacy.claude.com/en/articles/10023548-how-long-do-you-store-my-data
- OpenAI API data controls: https://developers.openai.com/api/docs/guides/your-data
- ChatGPT data controls: https://help.openai.com/en/articles/7730893
- Apple Advanced Data Protection and CloudKit: https://support.apple.com/en-us/102651
- Fly.io security questionnaire: https://fly.io/legal/security-questionnaire/
- Cloudflare R2 data security: https://developers.cloudflare.com/r2/reference/data-security/
- Cloudflare Workers Logs (checked 31 Dec 2026): https://developers.cloudflare.com/workers/observability/logs/workers-logs/
- Cloudflare D1's undo history (Time Travel, checked 23 Dec 2026): https://developers.cloudflare.com/d1/reference/time-travel/
- Backblaze B2 Object Lock (checked 23 Dec 2026): https://www.backblaze.com/docs/cloud-storage-object-lock
- Litestream configuration: https://litestream.io/reference/config/
- Resend data retention: https://resend.com/security/gdpr
- Google Cloud KMS: https://docs.cloud.google.com/docs/security/key-management-deep-dive
- WeatherKit: https://developer.apple.com/weatherkit/
