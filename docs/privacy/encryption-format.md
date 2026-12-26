# Atrium's encryption format

How Atrium seals each synced value on the device before it goes to the sync service ([ADR 0017](../decisions/0017-encrypting-synced-data.md)), and how the recovery code locks a copy of its keys ([ADR 0018](../decisions/0018-encryption-keys-and-recovery-code.md)).

The format is public on purpose. Its security rests on the key alone, so anyone with the key and this page could read their data without Atrium.

- **Versions:** `hq1` for sealed values, and `hqr1` for the locked copy of the keys
- **Code:** `Packages/AtriumKit/Sources/Sealing`
- **Checked by:** `SealingTests`, against the [test vectors](#test-vectors). An independent implementation written from this page produced them: [`scripts/sealing-reference.py`](../../scripts/sealing-reference.py), in Python with pyca/cryptography.
- **Frozen:** data already sealed and codes on paper depend on this page. A change needs a new version, such as `hq2`.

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
Atrium keeps one locked copy of the content keys, which syncs as this text:

```
hqr1.<key IDs>.<base64 of the nonce, the ciphertext and the tag>
```

- **The key IDs** belong to the keys inside, in order, joined by `+`. The first is the key that seals new values. The others only open older ones.
- **The plaintext** is each key's 32 bytes, in the same order. A copy holds 1 to 16 keys.
- **The cipher** is AES-256-GCM with the recovery key, a random 12-byte nonce and a 16-byte tag.
- **The additional authenticated data** is the text before the last `.`, in ASCII: `hqr1.` and the key IDs.
- **Base64** is written as for sealed values, and a reader accepts only the exact text a writer makes.
- **A reader rejects** a copy that doesn't open, and a copy whose keys don't have the IDs it lists, in order.
- **One code locks one copy.** A new code locks a new copy, which replaces the old one on the sync service and on every device, so the old code no longer opens it.

## What this protects, and what it doesn't
- **Protected:** what every sealed value contains.
  - Nobody without the key can read it or change it unnoticed.
  - A value copied into another field, item or table doesn't open.
- **Protected:** the locked copy of the keys. The recovery code holds 130 random bits, so nobody can guess it, even with the locked copy in hand.
- **Visible:** metadata ([ADR 0024, "What the service can and can't do"](../decisions/0024-sync-through-cloudflare-d1.md#decision)). That includes each value's rough size, and so whether a number field is empty. The locked copy shows the IDs of the keys inside, which reveal nothing about the keys.
- **Not prevented:**
  - Someone who can write to the sync service's database could put back an older value of the same field, which still opens. They can't make new values or move values between fields.
  - They could also delete or replace the locked copy, so the owner's code no longer opens it. They still can't read the keys, and Atrium shows it when the owner next checks the code.
  - Whoever has a recovery code and a saved copy of what it locked can read the keys inside. A new code doesn't change the keys, so it doesn't undo that. Only a new content key would ([ADR 0018](../decisions/0018-encryption-keys-and-recovery-code.md)).
- **Nonces:** random 12-byte nonces stay safe for about 4 billion (2³²) values per key ([NIST SP 800-38D](https://csrc.nist.gov/pubs/sp/800/38/d/final), section 8.3). Atrium seals a value each time a field is saved, so it would need over 100,000 saves a day for a century to get there. A new key starts the count again.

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
