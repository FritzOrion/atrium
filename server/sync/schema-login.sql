-- Who may use the sync service. It's a database of its own, so that rewinding the owner's data never brings back a device
-- that was removed, or a recovery code that was replaced. So never rewind this one. Nothing in it can open a sealed value.
-- Running this file again changes nothing.

-- One row. The secret signs the challenges that the service hands out, so it knows them again without storing any.
CREATE TABLE IF NOT EXISTS login (
  one INTEGER PRIMARY KEY CHECK (one = 1),
  secret TEXT NOT NULL
) STRICT;
INSERT INTO login VALUES (1, lower(hex(randomblob(32)))) ON CONFLICT DO NOTHING;

-- Each code makes a passkey on one device, until it ends. Only its SHA-256 is here, so reading this table gives nobody a code.
-- `usedBy` is the device that used it, so that the same device can ask again when the answer was lost. Only the code that made
-- the passkey in the next table stays once it's used.
CREATE TABLE IF NOT EXISTS setupCodes (
  hash TEXT PRIMARY KEY,
  until INTEGER NOT NULL,
  usedBy TEXT
) STRICT, WITHOUT ROWID;

-- At most one row, the passkey that counts. The next one that's made takes its place. iCloud Keychain keeps the earlier ones
-- beside it, so each device hears which one to use.
CREATE TABLE IF NOT EXISTS passkey (
  one INTEGER PRIMARY KEY CHECK (one = 1),
  id TEXT NOT NULL,
  publicKey TEXT NOT NULL
) STRICT;

-- One row for each device that ever signed in. Its ID is the SHA-256 of its public key. A removed one stays, so that its key
-- never works again. `removedBy` is the device that removed it. That's itself when the owner signed out there.
CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  publicKey TEXT NOT NULL,
  signedInAt INTEGER NOT NULL,
  seenAt INTEGER NOT NULL,
  removedAt INTEGER,
  removedBy TEXT
) STRICT, WITHOUT ROWID;

-- The copies of the owner's keys that only a recovery code opens. A device needs them before it has the key that opens and
-- checks the synced rows, so they aren't among those. `replaces` names the copies that this one's code was made to replace.
--
-- Each of the owner's keys signs a row of its own, so a copy is here once for each key. Devices check the signatures. Nothing
-- here can.
CREATE TABLE IF NOT EXISTS keyCopies (
  text TEXT NOT NULL,
  madeAt INTEGER NOT NULL,
  replaces TEXT NOT NULL,
  signature TEXT NOT NULL,
  PRIMARY KEY (text, madeAt, replaces, signature)
) STRICT;
