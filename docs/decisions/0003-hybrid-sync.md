# 0003: Hybrid sync: personal data in iCloud, integration data on the server

- **Status:** Partly superseded by [0024](0024-sync-through-cloudflare-d1.md): personal data syncs through Cloudflare D1, not iCloud. The rest stands. Amended by [0013](0013-owner-owns-and-controls-all-data.md): all personal content, not just journal bodies, is encrypted before it syncs.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
HQ's personal data has to sync between Mac, iPhone and iPad, work offline, and stay private. That covers:
- tasks, notes, habits and the planner
- the journal
- workouts and brain-training scores
- AI chats and settings

Some features also need a server ([0004](0004-companion-server.md)): mail watching, booking pages, scheduled jobs and push.

CloudKit can't serve as the server's database:
- Server-to-server keys reach only the **public** database.
- The **private** database needs a per-user web auth token, and users with Advanced Data Protection can't get one for third-party containers.
- The CloudKit Web Services documentation has been archived.

## Options
| | (a) CloudKit only | (b) Own backend as the source of truth | (c) Hybrid |
|---|---|---|---|
| Personal data lives in | The owner's iCloud private database | Our server or a hosted service | The owner's iCloud private database |
| Can the server read personal data? | No | Yes | No, except an opt-in daily summary |
| Offline | Excellent (local SQLite) | Varies: PowerSync yes; supabase-swift and Convex's Swift client document no offline support | Excellent |
| Sync engine | Provided (`CKSyncEngine`) | Rent one or build one | Provided for personal data; a simple cursor-based pull for server data |
| Running cost | $0 | $25–49+/month (Supabase Pro, PowerSync Pro) or self-hosting work | $0 + the small server |
| If breached | Apple account | Everything in one place, journal included | Account tokens, 30 days of email metadata, bookings |
| Vendor risk | Apple | Pricing changes; free tiers pause after about a week of inactivity; PocketBase is pre-1.0 | Apple + our own code |

Also considered and rejected:
- **Firebase, Turso/libSQL, CouchDB/Couchbase:** variants of (b), with the same blast-radius problem.
- **A SQLite file in iCloud Drive or Dropbox:** corrupts under concurrent writers.
- **Peer-to-peer sync:** only syncs while devices are near each other.
- **Realm/Atlas Device Sync:** deprecated, which shows the churn risk.

## Decision
Option (c), hybrid.
- **Personal data:**
  - Lives in local SQLite through Point-Free's **SQLiteData**, synced with `CKSyncEngine` to the owner's CloudKit private database.
  - Journal bodies are encrypted on the device before they sync.
  - HealthKit data and anything derived from it never enter CloudKit.
- **Integration data:**
  - Email metadata, bookings and news live on the server.
  - Devices pull them with `GET /v1/changes?cursor=…` into a local cache.
  - Offline actions wait in an outbox with idempotency keys.
- **Server features that need personal context:**
  - By default the device merges server output with local data.
  - An opt-in "context snapshot" can send a minimal daily summary instead.

## Consequences
- Sync costs nothing, works offline and is end-to-end encrypted when Advanced Data Protection is on. No sync engine to build.
- **CloudKit schema rules:**
  - UUID primary keys and no UNIQUE constraints.
  - Additive migrations only.
  - Last-writer-wins per column.
  - An append-only `revisions` table protects long text.
- **Testing:** simulators don't sync automatically, so sync tests run on real devices (spike C5).
- **The sync layer sits behind the `Sync` module** so the backend could be swapped later.
- **Revisit if:**
  - a non-Apple client becomes a requirement ([0002](0002-native-swiftui-app.md));
  - server-side AI needs routine access to tasks or notes;
  - spike C5 shows data loss or unacceptable latency.
