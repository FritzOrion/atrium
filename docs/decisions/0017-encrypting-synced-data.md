# 0017: Encrypting synced data on the device (spike C5)

- **Status:** Accepted (the spike passed on a mock CloudKit). Amended by [0024](0024-sync-through-cloudflare-d1.md): the sealed copies sync through Cloudflare D1, have no foreign keys, and each field is signed. The `hq1` format stands.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude
- **Refines:** [0013](0013-owner-owns-and-controls-all-data.md), which left the mechanism to this spike. It also states more exactly what Apple can see.

## Context
[ADR 0013](0013-owner-owns-and-controls-all-data.md) requires personal content to sync only as ciphertext that HQ makes itself. Keys live in iCloud Keychain, plus a recovery key. Spike C5 picks a mechanism that works with SQLiteData ([ADR 0003](0003-hybrid-sync.md)).

What makes it hard:
- **SQLiteData syncs each column as a CloudKit field.** It already puts values in `encryptedValues`. Those are end-to-end encrypted only while Advanced Data Protection is on; otherwise Apple holds the keys. Version 1.13 has no hook for changing values on their way to or from CloudKit.
- **SQLiteData merges edits field by field.**
  - Each field carries its own edit time, and the latest edit wins. That's how two devices can edit different fields of one item without losing either edit.
  - Encryption must keep this working. Encrypting the same text twice gives different ciphertext, which SQLiteData would treat as a new edit.

C5 passes when conflict tests lose nothing, search over 50,000 items takes under 50 ms, and CloudKit holds only ciphertext and metadata ([PLAN.md §12](../PLAN.md#12-spikes)).

## Options
1. **A sealed copy for sync, and a plaintext copy for the app** (a "sealed mirror"). Database triggers keep the two in step.
   - Pros:
     - SQLiteData stays unmodified.
     - Merging, relationships, deletes and sign-out keep working as SQLiteData designed them.
     - Search runs on the plaintext copy.
   - Cons:
     - The device keeps two copies of synced data.
     - The triggers are code we must generate and test.
2. **Fork SQLiteData** and encrypt where it builds CloudKit records.
   - Pros: one copy of the data.
   - Cons:
     - We'd re-apply the change to every release of a fast-moving library, forever.
     - The merge code it would touch is intricate.
3. **Our own sync engine on `CKSyncEngine`.**
   - Pros: full control.
   - Cons: months of work rebuilding what SQLiteData already does (merging, relationships, deletes, sharing and sign-out), with new bugs.
4. **Encrypt each item as one sealed blob.**
   - Pros: hides field names and per-field edit times.
   - Cons: two devices editing different fields of one item would lose an edit, which fails C5.
5. **Rely on Advanced Data Protection.**
   - Pros: no work.
   - Cons: fails ADR 0013. While the setting is off, Apple can read everything.

Also considered: giving the synced tables and fields opaque names. The repo is public, so anyone could look the names up. It would only make debugging harder.

## Decision
Option 1. The owner approved it, with the recovery key and size padding below.

### How it works
- **Each synced table has two copies on the device:**
  - **The plaintext table** (for example `notes`) is what the app reads and writes, along with its search index. It never leaves the device.
  - **The sealed table** (`sealedNotes`) is what SQLiteData syncs.
    - Each content field holds HQ's own AES-GCM ciphertext, made with a 256-bit key.
    - Each value is bound to its table, field and item. A value copied to another field or item won't open.
- **Triggers keep the two in step:**
  - Saving to the plaintext table encrypts only the fields that changed. The other fields keep their ciphertext and edit time, so merging still works field by field.
  - A change SQLiteData brings from another device is decrypted into the plaintext table and the search index. That isn't a local edit, so nothing is sent back.
  - Deleting either copy deletes the other.
  - Signing out of iCloud removes both copies from the device. The data stays in iCloud.
- **When a value can't be opened** (the key hasn't reached this device yet, or the value was tampered with):
  - The item waits in a local list instead of failing the sync, and the last good copy stays.
  - An item whose parent can't be opened waits with it.
  - A short pass opens waiting items, parents first. It runs when the key arrives and after each sync batch.
- **Without the key, saving fails** rather than syncing plaintext.
- **The triggers are generated** from one description of each table, so a new table can't miss one.

### What Apple can still see
Only metadata:
- random item IDs
- item types and field names
- when items and fields were edited
- the size of each value, rounded up for text (see "Hiding sizes")
- which item belongs to which (for example, a task's list), by ID

Never the content.

### Keys
- **The content key** is one random 256-bit key.
  - The first device creates it.
  - It lives in iCloud Keychain, which is end-to-end encrypted and brings it to the owner's other devices.
- **The recovery key** is a random code that HQ shows once, at setup. The owner prints it or writes it down, and keeps it offline.
  - A copy of the content key, encrypted with the code, is stored in iCloud. A device that can't get the key from iCloud Keychain can be unlocked with the code.
  - Because the code is random, nobody can guess it, even with that copy in hand.
  - Considered instead:
    - A passphrase the owner chooses. Whoever holds the encrypted copy (Apple, while Advanced Data Protection is off) could try guesses against it, so it would be only as strong as the passphrase.
    - No recovery key. Losing iCloud Keychain would make the iCloud copy unreadable.
- **Each encrypted value records its format and key.** A new key can be added later, and old values stay readable until they're re-encrypted.

### Hiding sizes
- **Text is padded before it's encrypted,** with "Padmé" padding and a 64-byte minimum.
  - Short texts all look alike. Longer ones show only a rough size, to within about 6–12%.
  - It costs about 2% more iCloud storage on average, and at most 12%.
  - Numbers and yes/no values always have the same size, so they aren't padded.
- Considered instead:
  - Padding up to the next power of two, which shows sizes only to within a factor of two, for about 40% more storage.
  - No padding, which shows Apple each text's exact size, such as the length of a journal entry.

## Result
The spike ran as throwaway code in SQLiteData 1.13.0's own test target, against its mock CloudKit. It isn't in the repo. All 17 behavior tests pass:

| Area | What was checked |
|---|---|
| What leaves the device | CloudKit gets only ciphertext, and it opens with the key. A value moved to another field or item doesn't open. Unchanged fields keep their ciphertext. |
| Changes from other devices | Edits, new items and deletes reach the plaintext copy and search, and nothing is sent back. |
| Conflicts | Two devices edit different fields of one note at the same time, and both edits survive. |
| Deletes and sign-out | Local deletes reach CloudKit. Signing out of iCloud removes the plaintext copies. |
| Keys and tampering | Without the key, items wait and saving fails. They open once the key arrives, and nothing is uploaded again. A tampered value is set aside, and the last good copy stays. |
| Relationships | A list and its tasks arrive together. Deleting a list, here or on another device, removes its tasks. A task moved to another list follows. Tasks wait for a list that can't be opened, without failing the sync. |

Removing the "wait for the parent" check on purpose made the last test fail, so that test catches what it should.

Timings were taken on the development Mac, in two separate runs, one test at a time. They are from a debug build, so treat them as upper bounds.

| Measurement | With HQ's encryption | For comparison |
|---|---|---|
| Search 50,000 notes for a word (11,717 matches) | 9 ms | C5's target: under 50 ms |
| Prefix search over 50,000 notes | 8 ms | |
| Save 50,000 new notes | 9.1–9.7 s | 7.4–7.9 s with SQLiteData alone, with no encryption or search |
| Save one edit, with 5,000 notes | 0.6–0.8 ms | 0.5–0.6 ms with SQLiteData alone |
| Save one edit, with 50,000 notes | 2.9 ms | |
| A new device's first sync of 5,000 notes | 8.1–8.2 s | 7.3–7.5 s for plaintext with the same search index |
| Encrypt one value | about 4 µs | |
| Open all 50,000 notes at once (when the key arrives) | 4.6–4.8 s | |

- **C5's three criteria pass on the mock:** the conflict test lost nothing, search is well under 50 ms, and CloudKit holds only ciphertext and metadata.
- **Most first-sync time is SQLiteData's own work.** About 80% of it is outside SQL, and HQ's encryption adds about 10%.
- **One trap:** SQLite builds every trigger into each statement it prepares.
  - Raw SQL prepared afresh for every row took 9.9 s to save 5,000 notes, against 0.7 s with one statement reused.
  - SQLiteData's query builder reuses its statements, so app code gets the fast path.
- **Not tested yet:** real CloudKit across three devices, iCloud Keychain carrying the key, and release-build timings on iPhone. They need the Apple Developer Program, and remain part of C5.

## Consequences
- **SQLiteData stays unmodified,** so upgrades stay simple.
- **Rules for building it:**
  - App code reads and writes only the plaintext tables. The sealed tables and triggers stay inside `Persistence`.
  - Bulk writes go through SQLiteData's query builder or a reused prepared statement.
  - Relationships use `ON DELETE CASCADE` for now. `SET NULL` needs its own test first. When the server reports a deleted parent, SQLiteData changes the synced row outside a sync, and that path is untested.
  - Synced tables are `STRICT`, with no `CHECK` constraints, and each `NOT NULL` column has a default of its own type. This rule was added while building the triggers. HQ checks it each time it opens the database.
    - SQLiteData merges rows field by field, so a row from iCloud can break a `CHECK` that each device's edits kept.
    - If a trigger failed while SQLiteData saved a change, SQLiteData would drop that change on this device.
    - Values are checked in Swift instead.
  - Very long text and files will be encrypted as CloudKit assets, designed with attachments. Ciphertext is about a third larger than the text, and a CloudKit record holds at most 1 MB.
- **The device keeps two copies of synced data.** Text is small, so that's fine.
- **If the owner loses every device, iCloud Keychain and the recovery key,** the data in iCloud can't be opened, by design. HQ's export is the second safety net.
- **Revisit if:**
  - the three-device test loses data or syncs too slowly
  - a first sync on iPhone is too slow
  - SQLiteData adds a supported way to encrypt fields
