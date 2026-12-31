# 0018: Encryption keys and the recovery code

- **Status:** Accepted, and built and tested on the Mac and the simulators. iCloud Keychain carried a made-up key from the Mac to the iPhone on 25 Dec 2026, in signed builds. Amended by [0024](0024-sync-through-cloudflare-d1.md) and [0025](0025-signing-in-to-the-sync-service.md): the locked copy of the keys travels through the sync service, not iCloud, and devices sign it. The service, not iCloud, tells a new device that another one came first.
- **Date:** 2026-12-19
- **Deciders:** owner, Claude
- **Builds on:** [0017](0017-encrypting-synced-data.md), whose "Keys" section chose one content key in iCloud Keychain and a random recovery code kept offline.

## Context
ADR 0017 left these open:
- the recovery code's format
- how a device knows whether to make the key or wait for it
- when the copy of the key locked with the code is saved, and how the owner checks or replaces the code
- what happens if two devices each make a key
- what the owner sees while the key is missing
- how rows that waited for the key open without holding up the owner's edits

The owner approved the plan and the screens in [`docs/design/encryption-mockup.html`](../design/encryption-mockup.html) before this was built.

## Options
1. **The code:**
   - **28 characters**, 26 random and 2 check characters, in 7 groups of 4. 130 random bits, and most typos are caught before HQ tries the code. **Chosen.**
   - Fewer characters: quicker to write, but less margin.
   - A list of words: easier to read aloud, but longer to write down, and it needs a word list in the format.
2. **Making sure the code is written down:**
   - **Typing back 2 of its 7 groups.** It catches a code that wasn't copied, in about a minute. **Chosen.**
   - Typing all of it: surer, but slow enough that people skip it.
   - No check: a code nobody kept would still look like a backup.
3. **Whether a device makes the key or waits for it:**
   - **Asking "Have you used HQ on another device?"** **Chosen** until sync exists.
   - Detecting it: a locked copy in iCloud means HQ was set up before. That needs sync, so it comes in step 4.

## Decision

### The recovery code
- **The format** is in [the spec](../privacy/encryption-format.md#the-recovery-code): Crockford's Base32, read forgivingly (any case, no spaces or dashes needed, O as 0, and I and L as 1).
- **The code is never stored.** Only the copy of the keys locked with it goes to iCloud, as the one row of the `keyBackup` table.
- **That copy is saved only after the owner passes the check,** so a code they never wrote down never works.
- **Making a new code needs Face ID, Touch ID or the device's passcode.** A device with no passcode has nothing to check, so HQ lets the owner through.
  - A new code locks a new copy, which replaces the old one, so the old code stops working.
  - Stopping halfway changes nothing, and the old code keeps working.
- **The code shows only while it's new:**
  - It hides while HQ isn't in front, so the app switcher's picture never holds it.
  - On iPhone and iPad it also hides while the screen is recorded or shared.
  - A screenshot brings a warning to delete it, since Photos syncs through iCloud.
  - Printing makes one page, in memory only.
- **Settings can check a code,** which changes nothing, or make a new one.

### Keys
- **Each key is a synchronizable item in iCloud Keychain:**
  - It's readable after the device's first unlock, so HQ can open data in the background.
  - It has a random account, so adding a key never replaces another.
  - Its label names the key's ID, and it records when the key was made.
- **The oldest key seals new values.** A tie goes to the lowest key ID, so every device with the same keys picks the same one. The others only open older values.
- **HQ never deletes a key on its own.**
- **If a second key is ever made by mistake,** such as on two devices before either has seen the other's key:
  - HQ keeps both and can read everything.
  - Today then asks for a new recovery code that covers both.
  - A locked copy holds up to 16 keys.
- **Keys recovered with the code** get dates just before the code was made, in the copy's order. The key that sealed new values when the code was made still does.

### Setting up a device
A device with no key asks "Have you used HQ on another device?" once:
- **"No, this is my first"** makes the key, shows a new code, and asks for 2 of its groups.
  - If setup stops before the check, Today shows "Finish your recovery code".
- **"Yes, I have"** waits for the key from iCloud Keychain. HQ looks for it every 5 seconds, and the screen closes when it arrives. From there:
  - "Use my recovery code" types the code instead.
  - "Look around meanwhile" closes the screen, and Today shows a notice until the key arrives.
  - "Back" returns to the question, for an owner who chose wrong.
- **"Not sure? Choose Yes":** waiting is always safe, while a second key means making a new code.
- **The answer is remembered on the device,** so the question doesn't return after HQ restarts. It never syncs.

### What Today and Settings show
- **Today shows one notice at most.** Each says in words what it means, so color is never the only signal:
  - "Waiting for your key"
  - "Finish your recovery code"
  - "Make a new recovery code"
  - "HQ can't reach its key"
  - "HQ couldn't open its database"
- **Settings › Privacy & data › Encryption** (a tab of its own on the Mac) shows:
  - whether HQ encrypts
  - the keys' IDs, and that they're kept in iCloud Keychain
  - how the recovery code stands
- **A missing key never blocks reading.** Data that's already open stays readable. Saving fails until the key arrives, rather than syncing plaintext ([ADR 0017](0017-encrypting-synced-data.md)).

### Opening rows that waited
- **When keys arrive, the key manager opens the waiting rows in the background, in batches of 250.**
  - Each batch is a write of its own, so an edit waits for one batch at most.
  - A pass asked for while one runs follows it, so rows that start to wait meanwhile get their turn.
  - Cancelling stops the pass between batches.
- **`HQDatabase.open` no longer runs the pass.** The key manager does, once it has the keys, off the main thread.
- **HQ opens its database off the main thread** too.

### Where HQ's database lives
- **The path is `Application Support/HQ/HQ.sqlite`,** inside the app's sandbox on the Mac. It moves to the App Group container when widgets need it.
- **On iPhone and iPad, the folder is excluded from device backups,** so readable copies of synced data never reach iCloud Backup. iCloud Backup isn't end-to-end encrypted unless Advanced Data Protection is on.
- **On the Mac, Time Machine copies** stay on disks the owner controls.

### Made-up states for screenshots and tests
- **`-HQEncryption <state>`** starts HQ with a made-up key in memory and a throwaway database: `ready`, `setup`, `code`, `check`, `waiting`, `recover`, `banner`, `finish` or `unavailable`.
- **A value HQ doesn't know shows `ready`,** so a typo never reaches the keychain or the owner's database.
- **Screenshots always pass one,** and the snapshot tests use the same states.

## Result
What building it showed:
- **Without the app's keychain entitlements, the keychain doesn't say so when it's read.** A read finds nothing, as if there were no key yet (`errSecItemNotFound`), and only writes fail (`errSecMissingEntitlement`).
  - So when a read finds nothing, the key store checks whether it could write before it reports "no key".
  - The Mac build has no application identifier until the app is signed through the Apple Developer Program. So on the Mac, HQ shows "Not available in this build" instead of offering setup, and makes no key.
  - Xcode gives simulator builds a stand-in application identifier. So in the simulator the real app offers setup, and makes its key in that simulator's keychain.
- **Opening waiting rows took about 0.13 ms per row** on the development Mac, in a debug build, one test at a time. A batch of 250 holds the writer for about 33 ms, so an edit waits that long at most.
- **Snapshot tests found two layout problems,** both fixed:
  - At accessibility text sizes, the actions pinned at the bottom covered much of the screen. They now come after the content.
  - Inside a form, a status label's icon moved to the form's icon column.

## Consequences
- **Waiting for the Apple Developer Program:**
  - the real iCloud Keychain
  - the key reaching other devices
  - the locked copy reaching iCloud
  - Until then, the Mac app shows "Not available in this build", and a key made in the simulator stays in that simulator's keychain. The made-up states show every screen.
- **Recovering on another device needs sync** (step 4), because the locked copy reaches that device as a synced row.
- **Step 4 will also:**
  - detect a first device: no locked copy in iCloud after the first sync means HQ wasn't set up before
  - hold the question until that first sync has looked
- **A leaked code stays a risk until the key changes.** Whoever has a code and a saved copy of what it locked can read the keys inside, even after a new code. Only a new content key, with every value sealed again, would undo that. It's future work, needed only if a code is ever exposed.
- **Restoring an iPhone or iPad from a backup doesn't bring back HQ's data,** since it isn't in the backup. From step 4, sync brings it back once the key arrives. Until then nothing real is stored, so nothing is lost.
- **Revisit if:**
  - the owner finds 28 characters too long to write down
  - two keys turn up in practice
  - Apple adds a better way to back up keys, end-to-end encrypted
