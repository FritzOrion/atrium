# 0004: A small companion server on Fly.io

- **Status:** Accepted, amended by [0013](0013-owner-owns-and-controls-all-data.md) (encrypted fields, backups and retention) and [0024](0024-sync-through-cloudflare-d1.md) (synced personal data has its own service on Cloudflare, not this server). Built in Phase 3, so nothing is deployed and no accounts are needed until then.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
Some jobs can't run on devices that sleep:
- watching mailboxes around the clock
- hosting public booking pages
- scheduled jobs such as the news pipeline and send-later
- sending push notifications
- holding OAuth refresh tokens safely

The server must stay cheap, simple for one person to run, and hold as little personal data as possible ([0003](0003-hybrid-sync.md)).

## Options
1. **Cloudflare Workers.** Free and with no servers to run, but they can't hold a long-lived IMAP IDLE connection (needed for iCloud Mail) or send Apple push notifications, per the backend research.
2. **One Fly.io machine** (shared CPU, 1 GB RAM, 3 GB volume). A long-running process at about $2–7 a month; Fly handles TLS and deploys.
3. **A Hetzner VPS.** Cheaper and more powerful per dollar, but we'd own OS updates, TLS and the firewall.
4. **The owner's Mac as the server.** It isn't always on.
5. **Managed platforms (Render, Railway).** Similar to Fly, with less control over volumes, or a higher price.

## Decision
Option 2.

| Area | Choice |
|---|---|
| Code | TypeScript on Node LTS with **Hono**; an OpenAPI contract generates the Swift client and the TS types |
| Data | SQLite, with **Litestream** continuous backups to Cloudflare R2 (or Backblaze B2) |
| Network | **Cloudflare** in front (free tier): DNS and Turnstile bot checks for booking pages |
| Region | The Fly region nearest the owner |
| Secrets | OAuth tokens encrypted with keys in **Google Cloud KMS**; refresh tokens never leave the server |
| Login | **Passkey**, plus a Secure Enclave-bound session per device |
| Email out | **Resend** (free tier) for booking emails |
| Monitoring | Healthchecks.io dead-man switches and UptimeRobot |

The server never stores journal, tasks, notes, habits, workouts or health data.

## Consequences
- Infrastructure costs about $3–8 a month, including a domain at about $10–15 a year (PLAN.md §14).
- **One machine is a single point of failure.** That's acceptable because:
  - everything personal works offline;
  - backups are continuous;
  - the target restore time is under 30 minutes, practised quarterly.
- **Revisit if** Fly's pricing or limits change, or peak memory passes 600 MB (spike B11). Hetzner is the fallback.
