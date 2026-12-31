-- Who may use the sync service. It's a database of its own, so that rewinding the owner's data never brings back a device
-- that was removed, or a recovery code that was replaced. So never rewind this one. Nothing in it can open a sealed value.
-- Running this file again changes nothing.

-- One row. The secret signs the challenges that the service hands out, so it knows them again without storing any.
CREATE TABLE IF NOT EXISTS login (
  one INTEGER PRIMARY KEY CHECK (one = 1),
  secret TEXT NOT NULL
) STRICT;
INSERT INTO login VALUES (1, lower(hex(randomblob(32)))) ON CONFLICT DO NOTHING;

-- Each code makes one passkey, once, until it ends. Only its SHA-256 is here, so reading this table gives nobody a code.
-- `usedBy` is the device that used it, so that the same device can ask again when the answer was lost.
CREATE TABLE IF NOT EXISTS setupCodes (
  hash TEXT PRIMARY KEY,
  until INTEGER NOT NULL,
  usedBy TEXT
) STRICT, WITHOUT ROWID;

-- At most one row, because the owner has one passkey at a time. A new one takes its place.
CREATE TABLE IF NOT EXISTS passkey (
  one INTEGER PRIMARY KEY CHECK (one = 1),
  id TEXT NOT NULL,
  publicKey TEXT NOT NULL,
  madeAt INTEGER NOT NULL
) STRICT;

-- One row for each device that ever signed in. Its ID is the SHA-256 of its public key. A removed one stays, so that its key
-- never works again.
CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  publicKey TEXT NOT NULL,
  signedInAt INTEGER NOT NULL,
  seenAt INTEGER NOT NULL,
  removedAt INTEGER
) STRICT, WITHOUT ROWID;

-- At most one row: the copy of the owner's keys that only the recovery code opens. A device needs it before it has the key
-- that opens and checks the synced rows, so it isn't one of them.
CREATE TABLE IF NOT EXISTS keyCopy (
  one INTEGER PRIMARY KEY CHECK (one = 1),
  text TEXT NOT NULL,
  madeAt INTEGER NOT NULL
) STRICT;
