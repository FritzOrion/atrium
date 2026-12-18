# HQ's encryption format

How HQ seals each synced value on the device before it goes to iCloud ([ADR 0017](../decisions/0017-encrypting-synced-data.md)).

The format is public on purpose. Its security rests on the key alone, so anyone with the key and this page could read their data without HQ.

- **Version:** `hq1`
- **Code:** `Packages/HQKit/Sources/Sealing`
- **Checked by:** `SealingTests`, against the [test vectors](#test-vectors). An independent implementation written from this page produced them: [`scripts/sealing-reference.py`](../../scripts/sealing-reference.py), in Python with pyca/cryptography.

## Keys
- **The content key** is 32 random bytes from the system's secure random generator.
- **The key ID** is the first 4 bytes of HKDF-SHA256 of the content key, with the info `HQ key ID v1`, written as 8 lowercase hex digits.
  - Every sealed value records it, so a device can tell which key opens the value.
  - It reveals nothing useful about the key.
- **The value key** is 32 bytes of HKDF-SHA256 of the content key, with the info `HQ sealed values v1`.
  - Values are sealed with this key, never with the content key itself.
  - That way, other uses of the content key added later get keys of their own.
- Both use no salt (zero length). [RFC 5869](https://www.rfc-editor.org/rfc/rfc5869) treats that as 32 zero bytes, and the content key is already random.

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
- **The longest plaintext** is 524,288 bytes (512 KiB), padding included. A CloudKit record holds at most 1 MB, so larger values will be stored as CloudKit assets.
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
  3. the table: the synced table's name, which CloudKit sees as the record type (for example `sealedNotes`)
  4. the column: the column's name, which CloudKit sees as the field name
  5. the row ID: the row's UUID, in lowercase with hyphens
- **Table and column names** contain only ASCII letters, digits and underscores, and don't start with a digit. So they can't contain the zero byte, and no two fields share additional data.

## The sealed value
The sealed table stores, and iCloud receives, this text:

```
hq1.<key ID>.<base64 of the nonce, the ciphertext and the tag>
```

- Base64 is the standard alphabet ([RFC 4648, section 4](https://www.rfc-editor.org/rfc/rfc4648#section-4)), with `=` padding and no line breaks.
- A reader accepts only the exact text a writer makes. Another spelling of the same bytes is rejected.

## Opening a value
1. **Read the text.** If its first part names another version, such as `hq2`, a newer HQ sealed it.
2. **Find the key.** If no key on the device has the value's key ID, the value waits until the key arrives.
3. **Open the box** with the field's additional data.
   - If more than one key has that ID, try each. It happens only by chance, about once in 4 billion pairs of keys.
   - If none opens it, the value was changed, damaged or copied from another field, and it's set aside.
4. **Read the plaintext.**

## What this protects, and what it doesn't
- **Protected:** what every sealed value contains.
  - Nobody without the key can read it or change it unnoticed.
  - A value copied into another field, item or table doesn't open.
- **Visible:** metadata ([ADR 0017, "What Apple can still see"](../decisions/0017-encrypting-synced-data.md#what-apple-can-still-see)). That includes each value's rough size, and so whether a number field is empty.
- **Not prevented:** someone who can write to the owner's iCloud database could put back an older value of the same field, which still opens. They can't make new values or move values between fields.
- **Nonces:** random 12-byte nonces stay safe for about 4 billion (2³²) values per key ([NIST SP 800-38D](https://csrc.nist.gov/pubs/sp/800/38/d/final), section 8.3). HQ seals a value each time a field is saved, so it would need over 100,000 saves a day for a century to get there. A new key starts the count again.

## Test vectors
All of them use:
- **Content key:** the 32 bytes `00 01 02 … 1f`
- **Nonce:** the 12 bytes `a0 a1 a2 … ab`
- **Field:** table `sealedNotes`, column `title`, row `6f9619ff-8b86-d011-b42d-00c04fc964ff`

The vectors reuse one nonce only so they can be repeated. HQ never reuses a nonce.

This gives key ID `9170e41f`, and these sealed values:

| Value | Sealed value |
|---|---|
| The text `Hello, HQ` | `hq1.9170e41f.oKGio6SlpqeoqaqrHr7tqHW5BIzdsdSuEifo7XzB2gSO7/UnDttz7ba8Du7CSaEUIwxv9iyPtINScLrQWHFeYzMEjmGMXOPFHsNHDxflUov7NN5sswn1SXVuDmk=` |
| The integer 42 | `hq1.9170e41f.oKGio6SlpqeoqaqrHPaIxBnWKKy/GBMnXRoqbrApOE6AOk4P4g==` |
| NULL | `hq1.9170e41f.oKGio6SlpqeoqaqrHXaIxBnWKKyV4FSuEifo7XzB2gSO7/UnDttz7ba8Du7CSaEUIwxv9iyPtINScLrQWHFeYzMEjmGMXOPFHsNHD/mnLua7HtmI9J5VdatWV8A=` |

`SealingTests` also checks longer and padded values, and every kind of value that must be rejected.
