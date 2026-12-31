# 0024: Personal data syncs through Cloudflare D1

- **Status:** Accepted. A prototype passed on Cloudflare's local runtime. Its real network, real devices and real passkeys are still to be tested, with made-up data.
- **Date:** 2026-12-25
- **Deciders:** owner, Claude
- **Replaces:** the iCloud half of [0003](0003-hybrid-sync.md). Integration data still lives on the companion server ([0004](0004-companion-server.md)).
- **Builds on:** [0017](0017-encrypting-synced-data.md) and [0018](0018-encryption-keys-and-recovery-code.md). The `hq1` and `hqr1` formats don't change.

## Context
ADR 0003 chose iCloud, synced by SQLiteData. The owner reopened that on 22 Dec 2026, before anything depended on it. They want the same data on every device, held in a central database behind a login, with nothing to run on their own machine.

What the comparison found about iCloud on 23 Dec 2026:
- **Known sync bugs.** SQLiteData 1.13.0 had nine open reports of lost, revived or stuck changes. Six of them happened to Atrium's kind of tables on the library's mock CloudKit.
- **Health rules.** Apple bars personal health information from iCloud ([guideline 5.1.3](https://developer.apple.com/app-store/review/guidelines/#health-and-health-research)). Workouts typed in by hand may count.
- **No way in from the web.** With Advanced Data Protection on, nothing but Apple devices can read the private database.
- **Hard to test.** Real sync tests need real devices. On the Mac, only a mock runs.

## Options
| | Upkeep | Undo | Price | Catch |
|---|---|---|---|---|
| **iCloud, through SQLiteData** | None | None built in | $0 | The bugs above, and guards against them that reach into the library's internals |
| **Cloudflare D1** | None | Any minute of the last 7 days (free) or 30 (paid) | $0, or $5 a month | We write the sync engine and the login |
| **SQLite on Fly.io** | One machine to look after | Daily snapshots | About $2.50 a month | The disk sits on one physical server |
| **Supabase** | None, login included | None (free), or daily for 7 days | $0, or from $25 a month | Free projects pause after a week unused |
| **Neon** | None | 6 hours (free), or up to 7 or 30 days by plan | $0, or by use | We write the login |

ADR 0004 turned Cloudflare Workers down because they can't hold a mail connection open or send Apple pushes. Syncing needs neither.

## Decision
Each device keeps the full database, as it does now. A small Cloudflare Worker with a D1 database passes sealed changes between them. The owner signs in with a passkey. On each day that a device finishes syncing, an encrypted backup goes to a second company, Backblaze B2.

**One rule decides every conflict: nothing destroys work it hadn't seen.**
- **The unit is a field.** The latest edit shows, and the service alone decides which that is.
- **Each edit names what it replaced on screen.** If the service holds something else, the text that lost is kept, and the owner can copy it back.
- **Deleting moves an item to a trash that syncs.** It stays there until the owner empties the trash by hand.
- **Erasing lists the edits its author had seen.** The service refuses it if the item holds anything newer. An edit to an erased item counts only if it names that erase, and then the whole item comes back. An edit that had already lost to one the author saw brings nothing back. Its text is kept, as if it had come before the erase.
- **A list takes with it only what the owner sees in it.** In the trash, a list hides its items, and the trash lists them by name under it. Erasing the list erases the items the trash listed. Any others show under "No list". Putting the list back returns its items, and counts as an edit to each, so an erase that hadn't heard of it can't take them. So references are optional, and sealed tables have no foreign keys.
- **A rewound database is noticed.** Every change leaves a random mark. A device whose last mark is missing knows the database went back in time, and every device then offers its data again.

**What the service can and can't do:**
- **It can't read or change content.** Values are sealed on the device, and each field is signed with a key derived from the content key.
- **It sees metadata:** random IDs, item types and field names, edit times, which device made each edit, rough sizes, which item belongs to which, and when and from what internet address a device connects. Backblaze sees the backups' dates and sizes, and the internet address of the device that uploads them.
- **If someone broke in,** they could stop syncing, hide items, show old versions to a new device, bring back an old version of an item that was erased, or replace newer text with a draft that was typed while that device's clock was ahead. They couldn't write anything new.

**The owner's choices:** the trash is emptied only by hand, the service runs on the owner's own domain, and Cloudflare's paid plan starts when real data goes in.

## Result
Throwaway code, with Atrium's real sealed tables, on Cloudflare's own runtime and D1 on one Mac. All data was made up.

| Question | Result |
|---|---|
| Do devices agree, with nothing typed lost? | Yes, in 1,000 random histories (about 291,000 edits). Each had four devices, dropped connections and overlapping syncs, and 600 also had the database rewound. In 6 of those 600 the tests reported an erased item that came back. That's the first limit below, which the tests hadn't fully allowed for. Once they did, all 6 passed. |
| Would the tests notice a mistake? | Yes. With 21 safeguards taken out one at a time, the tests failed every time. |
| Do passkeys work on Cloudflare's runtime? | Yes, with a simulated passkey. A wrong key, a wrong site and a replay are refused. |
| What does it use? | A first upload of 5,000 notes writes about 55,000 rows of the free plan's 100,000 a day. One edit writes 4. |

"Nothing typed lost" means every text is on screen, in the kept list, or was on screen when the owner replaced or erased it. The one exception is text that was in the kept list when the database was rewound.

**The first version was wrong, though its tests passed.** An independent review found that emptying the trash could destroy an item another device had just edited, and that the tests counted the loss as correct. The rule above replaced it.

**Three more reviewers tried to break the real engine on 29 Dec 2026,** each on their own, before anything went online. They found seven faults that its tests had missed, and each now has a test that fails without its fix:
- Emptying the trash could erase an item that arrived after the trash was shown.
- A list that was put back could return without its items.
- A text that an old erase replaced could leave the kept list the same day.
- Two texts in one field could get the same edit time, and then one was lost.
- An erased item could come back after a lost reply.
- A rewind in the middle of a push could go unnoticed.
- A new capital letter didn't sync in a column that ignores case.

They also showed the last two things that a break-in could do, which are listed above and stay.

## Consequences
- **Sync bugs are ours to fix.** The cases, the random histories and the deliberate breaks are in the repo with the engine. The login gets an independent review of its own before the service goes online.
- **CLAUDE.md's rule 3 changes:** a server holds personal content only as ciphertext it can't open. Apple Health data never reaches the sync service.
- **iCloud Keychain still carries the key,** and the recovery code covers its loss.
- **SQLiteData stays** as the query library. Its CloudKit sync goes unused.
- **Sizes:** D1 holds at most 2 MB in one row. A sealed value is at most about 700 KB, and photos and other files will go to Cloudflare's file storage, with the first screen that needs them.
- **Costs:** $5 a month from the day real data goes in, plus a domain, which booking needed anyway. Backups are free up to 10 GB.
- **Limits that stay:**
  - After a rewind, an item that was erased in the lost stretch can come back. Kept text from that stretch is gone.
  - A device on an older version of Atrium can't erase an item that holds something only a newer version knows.
  - With a wrong clock while offline, the wrong edit can win. Both texts survive.
  - Erased items stay, sealed, in Cloudflare's undo history for up to 30 days and in backups for up to 60. Text kept from a conflict goes 30 days after its item is erased, counted from when the service hears of it, then from the undo history up to 30 days later. A marker with the item's random ID, type and edit times stays for good, so that no device brings it back.
- **Waking a sleeping phone** waits for the Phase 3 server.
- **Before real data goes in:** three real devices agree for 7 days, a rewind and a restore have worked, and the owner says go.
- **Go back to iCloud if** the random tests or the 7-day test lose or revive even one edit, outside the limits above, and the cause isn't found and fixed.
