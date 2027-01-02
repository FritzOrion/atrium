# Atrium's encryption format

How Atrium seals each synced value on the device before it goes to the sync service ([ADR 0017](../decisions/0017-encrypting-synced-data.md)), how it dates and signs each edit ([ADR 0024](../decisions/0024-sync-through-cloudflare-d1.md)), how the recovery code locks a copy of its keys ([ADR 0018](../decisions/0018-encryption-keys-and-recovery-code.md)), and how a backup file holds all of it.

The format is public on purpose. Its security rests on the key alone, so anyone with the key and this page could read their data without Atrium.

- **Versions:** `hq1` for sealed values, `as1` for signatures, `hqr1` for the locked copy of the keys, and `ab1` for backups. Edit times have no version.
- **Code:** `Packages/AtriumKit/Sources/Sealing`, and `Backup.swift` in `Packages/AtriumKit/Sources/Persistence`
- **Checked by:** `SealingTests`, against the [test vectors](#test-vectors). Independent implementations written from this page produced them: [`scripts/sealing-reference.py`](../../scripts/sealing-reference.py), in Python with pyca/cryptography, and [`scripts/planning-reference.py`](../../scripts/planning-reference.py) for shared codes.
- **Frozen:** data already sealed, edits already dated and signed, and codes on paper depend on this page. A change needs a new version, such as `hq2` or `as2`.
- **Not frozen yet:** [backups](#backups). No real backup exists, so `ab1` can still change. It's frozen from the moment the first one is made. The same goes for [what shared codes are used for](#shared-codes), from the moment the owner's first real plan exists ([CLAUDE.md](../../CLAUDE.md), "Status").

## Keys
- **The content key** is 32 random bytes from the system's secure random generator.
- **The key ID** is the first 4 bytes of HKDF-SHA256 of the content key, with the info `HQ key ID v1`, written as 8 lowercase hex digits.
  - Every sealed value records it, so a device can tell which key opens the value.
  - It reveals nothing useful about the key.
- **The value key** is 32 bytes of HKDF-SHA256 of the content key, with the info `HQ sealed values v1`.
  - Values are sealed with this key, never with the content key itself.
  - That way, other uses of the content key added later get keys of their own.
- **The signing key** is 32 bytes of HKDF-SHA256 of the content key, with the info `Atrium sync signature v1`. It makes and checks [signatures](#signatures).
- **The shared-code key** is 32 bytes of HKDF-SHA256 of the content key, with the info `Atrium shared codes v1`. It makes [shared codes](#shared-codes).
- A [backup](#backups) has a key of its own, also made from the content key.
- The key ID, the value key, the signing key and the shared-code key use no salt (zero length). [RFC 5869](https://www.rfc-editor.org/rfc/rfc5869) treats that as 32 zero bytes, and the content key is already random.

## Plaintext
A value keeps its SQLite storage class. Its first byte, the tag, says which class it is:

| Tag | Value | What follows the tag |
|---|---|---|
| `0x00` | NULL | the marker and padding |
| `0x01` | integer | 8 bytes: the signed 64-bit integer, big-endian |
| `0x02` | real | 8 bytes: the bits of the IEEE 754 double, big-endian |
| `0x03` | text | its UTF-8 bytes, then the marker and padding |
| `0x04` | blob | its bytes, then the marker and padding |

- **Numbers** are always 9 bytes, so they aren't padded.
- **NULL, text and blobs are padded.** They end with the marker byte `0x80`, then `0x00` bytes up to the padded length *P(n)*. Here *n* counts the tag, the bytes and the marker.
  - *P(n)* = 64 when *n* ≤ 64.
  - Above 64, *P(n)* uses "Padmé" padding (Nikitin et al., 2019).
    - Let *E* = ⌊log₂ *n*⌋ and *S* = ⌊log₂ *E*⌋ + 1.
    - *P(n)* is *n* rounded up to a multiple of 2^(*E* − *S*).
  - For example, 5 → 64, 65 → 72, 100 → 104, 300 → 304, 1,200 → 1,216 and 5,000 → 5,120.
  - So short values all look alike, and a longer one shows its size only to within about 3–12%.
  - Padding NULL as well hides whether a text field is empty.
- **The longest plaintext** is 524,288 bytes (512 KiB), padding included. The sync service's database, Cloudflare D1, holds at most 2 MB in one row, so larger values will go to file storage instead.
- **A reader rejects anything else:**
  - an unknown tag
  - a number that isn't 9 bytes long
  - a missing marker, or a nonzero byte after it
  - a length other than *P(n)*
  - a NULL with bytes before the marker
  - text that isn't valid UTF-8

## Encryption
- **The cipher** is AES-256-GCM with the value key, a random 12-byte nonce and a 16-byte tag.
- **The additional authenticated data** binds the value to its field and key. It's these five parts, joined by single zero bytes (`0x00`):
  1. the format version, `hq1`
  2. the key ID
  3. the table: the sealed table's name, which the sync service sees too (for example `sealedNotes`)
  4. the column: the column's name, which the sync service sees too
  5. the row ID: the row's UUID, in lowercase with hyphens
- **Table and column names** contain only ASCII letters, digits and underscores, and don't start with a digit. So they can't contain the zero byte, and no two fields share additional data.

## The sealed value
The sealed table stores, and the sync service receives, this text:

```
hq1.<key ID>.<base64 of the nonce, the ciphertext and the tag>
```

- Base64 is the standard alphabet ([RFC 4648, section 4](https://www.rfc-editor.org/rfc/rfc4648#section-4)), with `=` padding and no line breaks.
- A reader accepts only the exact text a writer makes. Another spelling of the same bytes is rejected.

## Opening a value
1. **Read the text.** If its first part names another version, such as `hq2`, a newer Atrium sealed it.
2. **Find the key.** If no key on the device has the value's key ID, the value waits until the key arrives.
3. **Open the box** with the field's additional data.
   - If more than one key has that ID, try each. It happens only by chance, about once in 4 billion pairs of keys.
   - If none opens it, the value was changed, damaged or copied from another field, and it's set aside.
4. **Read the plaintext.**

## The recovery code
The recovery code unlocks a copy of the content keys that syncs with the owner's data. A device that can't get the keys from iCloud Keychain gets them back with it.

- **The characters** are the 32 of Crockford's Base32: `0123456789ABCDEFGHJKMNPQRSTVWXYZ`. Each stands for its position, 0 to 31. There's no I, L, O or U, so nothing looks like 1 or 0.
- **A code** is 28 characters:
  - The first 26 are random. Each is drawn uniformly from the 32 with the system's secure random generator, so a code holds 130 random bits.
  - The last 2 are check characters.
- **Atrium writes it** in 7 groups of 4, joined by hyphens, such as `0123-4567-89AB-CDEF-GHJK-MNPQ-RSWX`.

### Check characters
They catch a mistyped code before Atrium tries it.
- **The arithmetic** is in GF(32), the field of polynomials over GF(2) modulo x⁵ + x² + 1 (`0x25`):
  - Adding is XOR.
  - α is the polynomial x, the value 2. It generates every nonzero value.
- **For a code's values** c₀ to c₂₇, both of these sums are 0:
  - c₀ + c₁ + … + c₂₇
  - c₀ + α·c₁ + α²·c₂ + … + α²⁷·c₂₇
- **So the check characters are:**
  - c₂₆ = (B + α²⁷·A) / (α²⁶ + α²⁷)
  - c₂₇ = A + c₂₆
  - Here A = c₀ + c₁ + … + c₂₅, and B = c₀ + α·c₁ + … + α²⁵·c₂₅.
- **What they catch:**
  - always: one wrong character, two swapped characters, and any other mistake in at most two places
  - all but about 1 in 1,024 larger mistakes

### Reading a typed code
1. Go through the text one Unicode code point at a time. Skip every one that isn't an ASCII letter or digit, such as spaces, line breaks, hyphens, dashes and accents.
2. Read letters in either case. Read O as 0, and I and L as 1. U isn't valid.
3. There must be exactly 28 characters, and both sums must be 0.

### The recovery key
- **The recovery key** is 32 bytes of HKDF-SHA256 of the code.
  - The input is the code's 28 characters in capitals, without hyphens, in ASCII.
  - There's no salt, and the info is `HQ recovery code v1`.
- **No slow password hash is needed.** The code is random, so slowing down each guess would add nothing.

## The locked copy of the keys
Each device keeps a locked copy of the content keys for every recovery code that still works, usually one. It syncs as this text:

```
hqr1.<key IDs>.<base64 of the nonce, the ciphertext and the tag>
```

- **The key IDs** belong to the keys inside, in order, joined by `+`. The first is the key that seals new values. The others only open older ones.
- **The plaintext** is each key's 32 bytes, in the same order. A copy holds 1 to 16 keys.
- **The cipher** is AES-256-GCM with the recovery key, a random 12-byte nonce and a 16-byte tag.
- **The additional authenticated data** is the text before the last `.`, in ASCII: `hqr1.` and the key IDs.
- **Base64** is written as for sealed values, and a reader accepts only the exact text a writer makes.
- **A reader rejects** a copy that doesn't open, and a copy whose keys don't have the IDs it lists, in order.
- **One code locks one copy.** A new code locks a new copy, which [replaces the ones that its device knew](#when-a-copy-goes). Their codes then open nothing any more.

### Signing the locked copy
The sync service holds the locked copies too, each with when its code was made, the copies that it replaces, and a signature. A device that has a key can then tell the owner's copies from those that someone else wrote there.

- **A copy's name** is the first 32 hex digits, in lowercase, of the SHA-256 of its text.
- **What it replaces** is a list of up to 100 names, in alphabetical order, with one space between two. It's empty for the first code.

Each signature is an ordinary [`as1` signature](#signatures) of an edit. Its parts are:
- **The table** is `keyBackup`, **the row ID** `00000000-0000-4000-8000-00000000b0c0`, and **the column** `lockedKeys`.
- **The edit time** is when the code was made, in 13 digits of milliseconds since 1970, with the counter `000000` and 16 zeros for the random digits. For example, `1798156800123-000000-0000000000000000`. It has no random digits because the copy syncs with its milliseconds alone.
- **The value** is the list, a line feed (`0x0A`), then the copy's text. With an empty list, it starts with the line feed.

**Every key inside the copy that the device has signs it,** so that whoever has one of them can check it, and so can whoever its code lets in. The service holds the copy once for each of them, with that key's signature.
- If a newer Atrium locked the copy, the device can't tell which keys are inside, so all of its keys sign.
- If the device has none of the keys inside, or the copy is damaged, it doesn't send the copy.

**A device looks after what its own keys signed,** and leaves alone what another key signed. Two devices with different keys may know different things about the same copy. This way they never undo each other's work.

**Each is checked by its own signature,** as an edit is. It's:
- **the owner's** if one of the device's keys made the signature
- **not the owner's** if the signature is wrong
- **not clear yet** otherwise, because the key or an update may still arrive

### When a copy goes
**A copy goes only once another copy names it in its list and lists all of its keys.** Until then every device and the service keep it, and its code works.
- **A new code's list** names the copies on its device and those that it saw on the service, then what all of these had replaced, 100 at most. One that it couldn't check isn't in the list, because anyone may have written it.
- **A copy that goes leaves its list behind.** A copy that replaces another also takes over all the names in that one's list, in alphabetical order, until it has 100. That goes on until no list grows. So a code that was replaced once stays replaced.
- The device looks at the service just before. If it can't, it may not know of a code that the owner made on another device. Then neither replaces the other, and both codes work until the owner makes one more.
- No date decides which copy counts, because any clock may be wrong. A date tells the owner how old a code is. It also dates the keys that the code brings back, because the oldest key seals new values.
- If two devices together know more than 100 names, the first 100 in alphabetical order count, on both.
- If two devices know different things about the same copy, the later date and the names of both count.
- A copy that the owner didn't sign is never saved, and the device removes it from the service. One that it can't check yet stays there, unless a copy on the device replaces it and its signature names no key inside it. Otherwise a device that has that key still has to learn its list.
- What the device has goes there again if it's missing.

**A device without a key** can't check any signature. It tries the owner's code on each copy, the latest first. It keeps them out of its database until the code has opened one. A copy that someone else made doesn't open with that code.
- **It keeps the copy that opened,** before it stores the keys, even if someone changed what stands beside it. If none of the keys inside signed that, the date becomes the device's own time, and the list is empty. Otherwise whoever wrote an early date there could choose the key that seals what the owner types.
- **It checks the others** with the keys from inside.

**If only some of the keys get stored,** the copy lists one that isn't on the device. Atrium then says that a key is missing, and the same code brings it. Until it's there, a new code doesn't have that key, so the copy stays beside the new one.

[The service's contract](../../server/sync/README.md#post-v1key-copy) says when a device looks, and what it does in each case.

## Edit times
Every edit and every erase has a time, and the latest edit to a field wins. A time is this text:

```
<milliseconds>-<counter>-<random digits>
```

- **The milliseconds** are 13 digits: the milliseconds since the start of 1970 in UTC, with zeros in front if needed.
- **The counter** is 6 digits, with zeros in front.
- **The random digits** are 16 lowercase hex digits. A device draws them with the system's secure random generator, new ones for every change. So no two changes have the same time, whether they were made on two devices, on one that was restored from the other's backup, or on one whose clock is behind. There are two exceptions. A [value that every device works out](#shared-codes) has digits that come from the value. A change that Atrium makes by itself, such as skipping a missed day, has 16 zeros. It's dated as if the clock said 1970, so it comes right after what it replaces and before any change of the owner's. Two devices that make it write the same value.
- **Times sort as text.** Every part has a fixed width, and in ASCII the digits come before the letters. So comparing two times byte by byte compares their milliseconds, then their counters, then their random digits.
- **A reader accepts only this exact text,** 37 characters long.

### Making a time
A new time depends only on the device's clock, its own random digits, and the time of what the change replaces, if anything:
- An edit replaces the field's last edit, or the erase it undoes.
- An erase replaces the latest of the edits it lists.

The steps:
1. **Read the clock** in whole milliseconds since 1970. A clock before 1970 counts as 0, and one past 13 digits as 9999999999999.
2. **If nothing is replaced, or the clock is past the milliseconds of what is,** use the clock's milliseconds and the counter `000000`.
3. **Otherwise,** use the milliseconds of what is replaced, and its counter plus one. After `999999` comes the next millisecond, with the counter `000000`.
4. **Nothing comes after `9999999999999-999999`.** A change that replaces a time with those parts can't have one, so the app refuses it.

So a change is always later than what it replaces, even if the clock was set back or another device's clock is ahead. A clock that was wrong and is put right affects only the fields that were edited meanwhile.

## Signatures
Each edit and erase is signed with a key that only the owner's devices have. A signature is this text:

```
as1.<key ID>.<base64 of the code>
```

- **The code** is 32 bytes: HMAC-SHA256 with the signing key.
- **It covers these six parts,** in UTF-8, joined by single zero bytes (`0x00`):
  1. the key ID of the content key that the signing key comes from
  2. the table: the sealed table's name
  3. the row ID: the row's UUID, in lowercase with hyphens
  4. the column: the column's name, or nothing for an erase
  5. the edit time
  6. the value: the letter `v` and then the value, or only the letter `n` for NULL
- **An edit's value** is exactly what the sync service gets: a sealed value, another item's ID, or NULL.
- **An erase's value** is the exact text that lists what its author had seen, which the service calls `seen`. It's a JSON object from each column to its edit time, or to `""` for a value the device couldn't show. If the owner erased the item on two devices, it can list what either had seen.
- **No two changes give the same bytes.** The first five parts can't contain the zero byte, so the value begins after the fifth one, whatever it holds. No column's name is empty, so an edit never looks like an erase.
- **Base64** is written as for sealed values, and a reader accepts only the exact text a writer makes.

### Checking a signature
1. **Read the text.** If its first part names another version, such as `as2`, a newer Atrium made it.
2. **Find the key** with the signature's key ID.
3. **Make the code again** with that key, and compare the two in constant time. If more than one key has that ID, try each.

There are three answers:
- **Signed by the owner:** one of the keys gives the same code.
- **Can't tell yet:** no key on the device has that ID, or a newer Atrium made the signature. The key or an update may still arrive, so the change waits.
- **Not signed by the owner:** anything else, including text that isn't a signature.

## Shared codes
Some things must come out the same on every device, though the devices haven't heard from each other. Ticking this Tuesday's trash on two devices must change one row, not make two ([ADR 0026](../decisions/0026-planning-the-day.md)).

**A shared code** is HMAC-SHA256 of a text in UTF-8, with the shared-code key of the content key that seals new values. So every device with that key gets the same 32 bytes, and nobody else can work them out or check a guess.

Each use starts its text with a name of its own. IDs are written in lowercase with hyphens:

| What | The text | What's used |
|---|---|---|
| The ID of something that repeats, made from a task | `Atrium repeat v1 <ID>`, with the ID of the task | 16 bytes, as an ID |
| Its seed, which is sealed like any other value | `Atrium repeat seed v1 <ID>`, with its own ID | all 32 bytes, in base64 |
| The edit time of a value that every device works out | `Atrium worked-out value v1 <table> <row ID> <column> <value>`, with the table's own name, not the sealed one's, and the value as SQL writes it | 8 bytes, as the random digits |

- **The ID of a day** comes from the seed: the first 16 bytes of HMAC-SHA256 of `Atrium day v1 <ID of what repeats> <day>`, with the seed's base64 text as the key. So a day keeps its ID if the owner's content key is ever another one.
- **16 bytes become an ID** as [RFC 9562](https://www.rfc-editor.org/rfc/rfc9562#section-5.8) asks of version 8: the first 4 bits of byte 6 are `1000`, and the first 2 bits of byte 8 are `10`, counted from 0.
- **A value that every device works out** has `0000000000000-000000` in front of its digits. So it's older than any edit, and two devices that work out the same value give it the same time. Each then counts as having seen what the other wrote.
- **SQL writes** NULL as `NULL`, a number as its digits, and a text between `'` characters, with each `'` inside it doubled.

## Backups
A backup is one file. With it and the recovery code, a new device gets everything back, even if every other device and the sync service's data are gone.

**It holds what syncs, and nothing else:** every sealed table, the record of each field's last edit, and the list of erased items. A device restored from it is one that was offline since the backup was made. The readable tables aren't in it, nor is anything Atrium keeps on one device only.

The file is a text header, then a sealed body.

### The header
Lines of ASCII, each ending in a line feed (`0x0A`). After the first one comes a line for each content key of the writing device, then one for each recovery code that still works, usually one. An empty line ends each of the two lists:

```
ab1.<base64 of the salt>
<key ID> <base64 of the body key, sealed with that key>

<when its code was made> <the locked copy of the keys> <what it replaces>

```

- **The salt** is 32 random bytes, new for each backup. Base64 is written as for sealed values.
- **Each content key opens the file on its own.** The body key is sealed once with each of them, so a code opens the file if it covers any one of them.
  - The key that seals new values comes first. There are 1 to 16.
  - The body key is sealed with AES-256-GCM and a key of its own: 32 bytes of HKDF-SHA256 of the content key, with the salt and the info `Atrium backup v1`. The nonce is 12 zero bytes, and there's no additional authenticated data.
  - It's written as the ciphertext, then the 16-byte tag: 48 bytes.
- **A locked copy** is the [text that syncs](#the-locked-copy-of-the-keys), as it is. It's here because someone with only the file and the recovery code needs it to get the key.
  - It's 1 to 4,000 characters from `!` to `~` (`0x21` to `0x7E`), so it's one line.
  - It may be a later version than `hqr1`. A reader needs to understand it only to unlock it.
- **When its code was made** is in milliseconds since the start of 1970 in UTC: 1 to 13 digits, with no zeros in front, or `0`. One space parts it from the copy.
- **What it replaces** is the [list of names](#signing-the-locked-copy), after another space. If the list is empty, the line ends with the copy. A restored device needs it, so that a code that was replaced doesn't start to work again.
- **There are 16 copies at most,** the latest first. There are none if there's no recovery code yet. Only a device that has one of the keys can open such a backup.
- **The header is at most 131,072 bytes.** A reader needs no more of the file than that to find its end.
- A reader accepts only the exact text a writer makes.

**A key that a code doesn't cover** is among the first lines too. If the code covers another one, it still opens the file. What the first key sealed waits until that key arrives.

**A code that covers none of the device's keys** opens nothing in the file. That happens only while a key is missing on that device, which Atrium says there. The same code then brings the key.

### The body
- **The body key** is 32 random bytes, new for each backup. The header holds it, sealed.
- **The plaintext is cut into chunks** of 1,048,576 bytes (1 MiB). The last chunk may be shorter, but it's never empty.
- **Each chunk is sealed** with AES-256-GCM and the body key, and written as its ciphertext, then its 16-byte tag. Nothing comes between chunks.
- **A chunk's nonce** is 12 bytes: the chunk's number as 11 bytes, big-endian, counting from 0, then one byte that is `0x01` for the last chunk and `0x00` for every other.
- **The additional authenticated data** of every chunk is the whole header, with every line feed.

This is the STREAM construction (Hoang, Reyhanitabar, Rogaway and Vizár, 2015), as the [age file format](https://github.com/C2SP/C2SP/blob/main/age.md) uses it. A chunk opens only in its own place, and the last one only as the last. So a file doesn't open if it was cut off, if anything follows its last chunk, or if any byte of it changed, the header's included.

### Inside the body
The plaintext is one raw DEFLATE stream ([RFC 1951](https://www.rfc-editor.org/rfc/rfc1951)) with no zlib or gzip wrapper. It holds JSON Lines: UTF-8 text in which each line is a JSON value and ends in a line feed.

- **A table starts with an object,** which names it and its columns: `{"table":"sealedTasks","columns":["id","listID","title"]}`
- **Each of its rows follows as an array,** with a value for each of those columns, in that order. A value is `null`, a string, or a 64-bit signed integer. The largest integers don't fit in a double, so a reader must not go through one.
- **A table with no rows** is only its object.

The tables come in this order, and a reader saves them in it:

1. **`erasedRows`:** the items erased for good. It comes first because an item whose list was erased opens with no list, but one whose list is only missing waits for it.
2. **Each sealed table,** after the tables its items refer to. A sealed value is its `hq1` text, a reference to another item is that item's ID, and `id` is the item's own.
3. **`versions`:** the last edit of each field.
4. **`syncState`:** what the device knew about the sync service, in one row.

| Table | Column | What it holds |
|---|---|---|
| `erasedRows` | `tableName`, `id` | the sealed table and the item |
| | `time` | the erase's [edit time](#edit-times), or `""` if this device never learned it |
| | `seen` | what its author had seen, as in [Signatures](#signatures) |
| | `state` | 0 if the sync service has the erase, 1 if it hasn't been sent, 2 if it was sent once and is to be offered again |
| `versions` | `tableName`, `id`, `columnName` | the field |
| | `time` | the time of its last edit |
| | `base` | the time of what an unsent edit replaced on screen or of the erase it undoes, or `""` |
| | `state` | 0 if the sync service has the edit, 1 if it hasn't been sent, 2 if it was sent once and is to be offered again |
| `syncState` | `id` | 1 |
| | `epoch`, `mark`, `cursor` | what the device sends back to the sync service ([its contract](../../server/sync/README.md)) |
| | `shape` | the keys, formats, tables and columns that the device could read |
| | `lastSynced` | when a sync last finished, or up to five minutes before that, in UTC, or `null` |
| | `seenKept` | the service's names for the kept texts that the owner has seen on this device, as JSON, or empty text |

### Opening a backup
1. **Read the header.** If the file starts with another version, such as `ab2.`, a newer Atrium made it. If it doesn't start with `ab1.`, it isn't a backup.
2. **Open the body key** with any content key that the header lists. If the device has none of them, a recovery code gets one from one of the header's locked copies. If more than one key has the same ID, try each. If the device has a listed key and none opens the body key, the backup is damaged.
3. **Open the chunks in order.** The one that the file ends with is the last. If any doesn't open, the backup is damaged or cut off, and nothing from it is kept.
4. **Decompress them and read the lines.**
   - A table or column the reader doesn't know means a newer Atrium made the backup. The reader refuses it, because leaving something out would lose it silently.
   - A table or column that the reader knows and the backup lacks is normal: an older Atrium made it. The column takes its default.

Atrium restores only into an Atrium with nothing in it, and all at once or not at all.

## What this protects, and what it doesn't
- **Protected:** what every sealed value contains.
  - Nobody without the key can read it or change it unnoticed.
  - A value copied into another field, item or table doesn't open.
- **Protected:** what the signatures cover. Nobody without the key can make an edit or an erase, or change one unnoticed: its value, its time, or the field or item it belongs to.
- **Protected:** the locked copy of the keys. The recovery code holds 130 random bits, so nobody can guess it, even with the locked copy in hand. Nobody without the code or a key can make a copy that a device accepts, whether it has a key or is getting one back.
- **Protected:** everything in a backup's body, the names of tables and the IDs of items included. Nobody without the key can read it, change it or cut it short unnoticed.
- **Visible in a backup without the key:** its header and its size. The header shows the IDs of the keys, each locked copy with the IDs of the keys inside, when its recovery code was made, and the names of the copies that it replaced. Those reveal nothing about the keys. The size shows roughly how much there is.
- **Visible to the sync service:** metadata ([ADR 0024, "What the service can and can't do"](../decisions/0024-sync-through-cloudflare-d1.md#decision)). That includes each value's rough size, and so whether a number field is empty. The time of a value that every device works out shows that it is one, so the service can tell a day of something that repeats from other tasks. It can't tell which day it is, or of what. The locked copy shows the IDs of the keys inside, which reveal nothing about the keys.
- **Not prevented:**
  - Someone who can write to the sync service's database could put back an older value of the same field, with the time and signature it had. It still opens, and its signature is still good. A device that has a later edit can tell. A new device can't.
  - They could also hide an edit or an erase, or pass it on late. A signature proves what the owner wrote, not that nothing is missing.
  - A signature doesn't say which device made it. Anyone with the content key can make one.
  - They could delete the locked copies, or put others there. The owner's devices that have a key keep their own, and put it back when they next look, which is once an hour while Atrium is in use. They also count what the owner never signed among the changes that Atrium refused, so the owner hears of it. While the owner's copy is gone, the code opens nothing on a device without a key. A copy put beside it changes nothing, but 64 of them hide it just as well, until the owner's devices have put theirs back. If no other device is left, only a [backup](#backups) has the copy.
  - They could put back an older locked copy, with the signature it had. A device that has the one that replaced it removes it again. Until then, the older code opens it on a device without a key. They could also hide the newer copy meanwhile, which that device then doesn't learn of until it's back.
  - They could do that and spoil the signatures of the newer copy. A device that gets its key back with the newer code then can't tell that it replaced the older one, so it keeps both. If no other device is left, the older code works until the owner makes another one. That gives whoever has the older code nothing that they couldn't read before. The same happens if they delete a copy before the owner's other devices have learned its list.
  - They could tell a new device that it's the first. The device then asks the owner whether they've used Atrium on another one, and makes a key only if they say no. A device that had a key once, and so has a locked copy of its own, doesn't ask.
  - Whoever has a recovery code and a saved copy of what it locked can read the keys inside. A new code doesn't change the keys, so it doesn't undo that. Only a new content key would ([ADR 0018](../decisions/0018-encryption-keys-and-recovery-code.md)).
  - Every backup is such a saved copy. One made before a new code still opens with the old code.
  - Whoever stores the backups could pass off an older one as the latest. It still opens, and gives back what it held. The newest edit time inside shows about how old it is.
- **Nonces:** random 12-byte nonces stay safe for about 4 billion (2³²) values per key ([NIST SP 800-38D](https://csrc.nist.gov/pubs/sp/800/38/d/final), section 8.3). Atrium seals a value each time a field is saved, so it would need over 100,000 saves a day for a century to get there. A new key starts the count again.
- **A backup's nonces** count up from 0 in every file. That's safe because each file has a random body key of its own. The body key itself is sealed with a nonce of zeros. That's safe because each file's random salt gives each content key another key to do it with, and that key seals nothing else.

## Test vectors
They use:
- **Content key:** the 32 bytes `00 01 02 … 1f`, whose key ID is `9170e41f`
- **Nonce:** the 12 bytes `a0 a1 a2 … ab`

The vectors reuse one nonce only so they can be repeated. Atrium never reuses a nonce.

### Sealed values
For table `sealedNotes`, column `title` and row `6f9619ff-8b86-d011-b42d-00c04fc964ff`:

| Value | Sealed value |
|---|---|
| The text `Hello, HQ` | `hq1.9170e41f.oKGio6SlpqeoqaqrHr7tqHW5BIzdsdSuEifo7XzB2gSO7/UnDttz7ba8Du7CSaEUIwxv9iyPtINScLrQWHFeYzMEjmGMXOPFHsNHDxflUov7NN5sswn1SXVuDmk=` |
| The integer 42 | `hq1.9170e41f.oKGio6SlpqeoqaqrHPaIxBnWKKy/GBMnXRoqbrApOE6AOk4P4g==` |
| NULL | `hq1.9170e41f.oKGio6SlpqeoqaqrHXaIxBnWKKyV4FSuEifo7XzB2gSO7/UnDttz7ba8Du7CSaEUIwxv9iyPtINScLrQWHFeYzMEjmGMXOPFHsNHD/mnLua7HtmI9J5VdatWV8A=` |

`SealingTests` also checks longer and padded values, and every kind of value that must be rejected.

### Edit times
With the random digits `0123456789abcdef`:

| Clock, in milliseconds | Replaces | Edit time |
|---|---|---|
| `1798156800123` | nothing | `1798156800123-000000-0123456789abcdef` |
| `1798156800123` | `1798156800122-000005-ffffffffffffffff` | `1798156800123-000000-0123456789abcdef` |
| `1798156800123` | `1798156800123-000000-ffffffffffffffff` | `1798156800123-000001-0123456789abcdef` |
| `1798156800123` | `1798160400000-000041-ffffffffffffffff` | `1798160400000-000042-0123456789abcdef` |
| `1798156800123` | `1798160400000-999999-ffffffffffffffff` | `1798160400001-000000-0123456789abcdef` |
| `1798156800123` | `9999999999999-999998-ffffffffffffffff` | `9999999999999-999999-0123456789abcdef` |
| `1798156800123` | `9999999999999-999999-0000000000000000` | none |
| `-1` | nothing | `0000000000000-000000-0123456789abcdef` |
| `10000000000000` | nothing | `9999999999999-000000-0123456789abcdef` |

The first clock reads 00:00:00.123 UTC on 25 December 2026. `SealingTests` also checks clocks with no date that fits, the order of thousands of times, and texts that must be rejected.

### Signatures
For the same table, row and content key as the sealed values, at `1798156800123-000000-0123456789abcdef`:

| Column | Value | Signature |
|---|---|---|
| `title` | the sealed text `Hello, HQ` above | `as1.9170e41f.eiXiMUWbMITHbKLlA4WR/etoZiL2VX6CNxCTZ5jSeRs=` |
| `title` | NULL | `as1.9170e41f.S7MHVb7dNgREqIfaxIeJPFLuyLS4/qnOrMiCd+xpBpA=` |
| `title` | the text `"Café ☕" n'est pas {"sealed"}` | `as1.9170e41f.Vw9gVBNjzKMN3eejdZk+Vo7bpK0f8dPslDtGCBULMho=` |
| `folderID` | the item's ID `0f8fad5b-d9cb-469f-a165-70867728950e` | `as1.9170e41f.aEuAmhknk6AHYNQeWGI28YxOI902Y3DCjyw/TF8pegE=` |
| none, an erase | `{"title":"1798156800122-000005-ffffffffffffffff","body":""}` | `as1.9170e41f.WPcL2IHKYeqnXl1QiDGkzxqx1cFjbS2AKdqJSjXHUbk=` |

`SealingTests` also checks empty text, a change to each part, keys that share an ID, and signatures that must be rejected.

### Shared codes
| What | Result |
|---|---|
| The shared code of `Atrium test v1 café` | `c997a6623f9279e0cf30b88f82fb8ae4ab828b3332b74533b0c74a9ca1863742` |
| What the task `6c62272e-07bb-4142-a2b8-21756295c58d` becomes when it repeats | `bf3201b7-8405-8b38-8d47-dd0e9869d3a7` |
| The seed of something that repeats with the ID `6c62272e-07bb-4142-a2b8-21756295c58d` | `3OkdvLWigKgcUl2Y4JXsSwEqBqNKTddMeiC6KVmU3mc=` |
| The ID of its day 2027-03-04 | `a171e382-a01a-830a-89d8-abc0c6814450` |
| The edit time of that day's `plannedFor`, which holds the text `2027-03-04` | `0000000000000-000000-2a9107a266a161eb` |

`KeyringTests` and `PlannerStoreTests` check these.

### Recovery codes
| Random values c₀ to c₂₅ | Code |
|---|---|
| 0, 1, 2, …, 25 | `0123-4567-89AB-CDEF-GHJK-MNPQ-RSWX` |
| 26 zeros | `0000-0000-0000-0000-0000-0000-0000` |
| 26 values of 31 | `ZZZZ-ZZZZ-ZZZZ-ZZZZ-ZZZZ-ZZZZ-ZZEE` |
| 5, 6, 7, …, 30 | `5678-9ABC-DEFG-HJKM-NPQR-STVW-XYMF` |

The first code's recovery key is `f9229100628cea9e1440d20aea3462af7d9acf173a381649383d02cdffd47550`.

Reading typed codes:

| Typed | Read as |
|---|---|
| `0123 4567 89ab cdef ghjk mnpq rswx` | the first code |
| `Ol23-4567-89AB-CDEF-GHJK-MNPQ-RSWX` | the first code |
| `0122456789ABCDEFGHJKMNPQRSWX` | a typo (one wrong character) |
| `0123465789ABCDEFGHJKMNPQRSWX` | a typo (two characters swapped) |
| `0123456789UBCDEFGHJKMNPQRSWX` | not valid (U) |
| `0123456789ABCDEFGHJKMNPQRSW` | the wrong length |

`SealingTests` also checks line breaks, dashes, lowercase o, i and l, an empty code, and characters outside ASCII.

### The locked copy
Locking with the first code above and the nonce:
- **The content key alone** gives `hqr1.9170e41f.oKGio6Slpqeoqaqr5Cz4CiFvYeNG7muwx1zdcgirPXMoqxqaE4c3UdRia+n17b/vMMHYKlnhlTCtO53H`
- **It and a second key,** the 32 bytes `20 21 22 … 3f` with key ID `ad2b5c52`, give `hqr1.9170e41f+ad2b5c52.oKGio6Slpqeoqaqr5Cz4CiFvYeNG7muwx1zdcgirPXMoqxqaE4c3UdRia+kLPBdwEBfxP3pW+nu+vpBb3y/Q3GgqpyvcJuFp1q1O2IOek+yVgaEQuyqBZu3LIsE=`

[Signing them](#signing-the-locked-copy) with each key inside. The first copy's name is `fa2b48590f88839d8f9f6d52b5ac02d6`, and the second's is `1b834902ed024ae375148f29fe852ec2`:

| Copy | Its code was made at | It replaces | Signed with | Signature |
|---|---|---|---|---|
| the first | `1798156800123` | nothing | the content key | `as1.9170e41f.pNOxlgxWogaUS972snzwfwSf+ppf7jtrG7SFr5GYlO0=` |
| the second | `5` | the first | the content key | `as1.9170e41f.7unDoLwB+q4/85AdRwTgCTMVNB0GCF7qlUkOY6Z+51s=` |
| | | | the second key | `as1.ad2b5c52.qOt/5vFve+4S/2SaBMAFlLfYLY7fcJ2zmqxt/KCX+HY=` |
| the second | `5` | `db3e0a7b40c36c3f69fce27d27dae587` and the first | the content key | `as1.9170e41f.kp2MIiSVePOeeKewOkXe2usdbAjTfNbkhMZgGW8auB0=` |
| | | | the second key | `as1.ad2b5c52.HdzAOE63ldXla9R4kXnoHfnk+RP10GdPYC+ux9wNZCI=` |

`KeyCopySignatureTests` also checks a change to each part.

### Backups
With both content keys above, the salt `c0 c1 c2 … df`, the body key `e0 e1 e2 … ff`, the first locked copy above with a code made at `1798156800123`, and one from a newer Atrium, `hqr2.anything`, made at `5` to replace both of the copies above:

- **The header** is these lines, 390 bytes with their line feeds. The last one is empty:

  ```
  ab1.wMHCw8TFxsfIycrLzM3Oz9DR0tPU1dbX2Nna29zd3t8=
  9170e41f ML3YmWbvAH+cQWSi5T0WQGX7X8+O3GWcOFojauUwAS03d8c2TMKUP359awJchEe4
  ad2b5c52 LudwC56xu2pR2/TQn+K9WXgUxG0hNgD3xReIQ0hfmaxnuGQehLc+ukrzUrON8Hse

  1798156800123 hqr1.9170e41f.oKGio6Slpqeoqaqr5Cz4CiFvYeNG7muwx1zdcgirPXMoqxqaE4c3UdRia+n17b/vMMHYKlnhlTCtO53H
  5 hqr2.anything fa2b48590f88839d8f9f6d52b5ac02d6 1b834902ed024ae375148f29fe852ec2

  ```

- **With the first content key alone, and no recovery code yet,** it's the first two of these lines, then two empty ones.
- **Sealing chunks.** The bytes `00 01 02 … ff`, repeated 4,096 times, fill one chunk exactly.

  | Plaintext | Body |
  |---|---|
  | the text `Hello, Atrium` | `5hZrpmLCNoCajnnwBRouQLSt+rtoCIgT7lRQuGI=` in base64 |
  | those 1,048,576 bytes | 1,048,592 bytes, with the SHA-256 `2471c1cd125ed451a7740eb669f4ce9600c30dca3ddb61efbbd3b078613fcddf` |
  | those and a zero byte | 1,048,609 bytes, with the SHA-256 `e0af3fb81e6e1feaf2abd41c187669a9619e23dab1d8d3c2abe8c95ef488d8fe` |

`SealingTests` also checks headers that must be rejected and a body with any part changed. `BackupTests` restores a whole backup that the script made, and `make restore-drill` makes one that the script can open:

```
python -I scripts/sealing-reference.py open-backup build/restore-drill/Atrium.backup
```

DEFLATE allows many streams for the same text, so two writers' files can differ and both be right.
