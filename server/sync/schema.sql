-- The sync service's database. Every value in it is sealed on a device, and the service can't open one.
-- Running this file again changes nothing.

-- One row. The epoch names this history of the database. A new one tells every device to start again.
CREATE TABLE IF NOT EXISTS meta (
  one INTEGER PRIMARY KEY CHECK (one = 1),
  epoch TEXT NOT NULL
) STRICT;
INSERT INTO meta VALUES (1, lower(hex(randomblob(16)))) ON CONFLICT DO NOTHING;

-- One row for each item. Its position rises above every other whenever the item changes, so a device reads what's new by
-- asking for the positions after the last one it read.
CREATE TABLE IF NOT EXISTS rows (
  tableName TEXT NOT NULL,
  id TEXT NOT NULL,
  position INTEGER NOT NULL,
  PRIMARY KEY (tableName, id)
) STRICT, WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS rowsByPosition ON rows (position);

-- The newest value of each field. `time` is its edit time, which sorts as text.
-- An erased item has one row, whose columnName is ''. Its value is the text its eraser signed: a JSON object with the edit
-- time of each field the eraser had seen. An erase is a field so that it's stored, sent and signed like one. If the item
-- comes back, that row stays beside its fields and means nothing until the item is erased again.
CREATE TABLE IF NOT EXISTS fields (
  tableName TEXT NOT NULL,
  id TEXT NOT NULL,
  columnName TEXT NOT NULL,
  time TEXT NOT NULL,
  value TEXT,
  signature TEXT NOT NULL,
  PRIMARY KEY (tableName, id, columnName)
) STRICT, WITHOUT ROWID;

-- Values that lost to an edit or an erase whose author hadn't seen them. The owner can copy them back.
CREATE TABLE IF NOT EXISTS kept (
  tableName TEXT NOT NULL,
  id TEXT NOT NULL,
  columnName TEXT NOT NULL,
  time TEXT NOT NULL,
  value TEXT,
  signature TEXT NOT NULL,
  PRIMARY KEY (tableName, id, columnName, time)
) STRICT, WITHOUT ROWID;

-- A random mark for each push that changed something, at the last position it used. A device whose mark is gone knows the
-- database went back in time. `takenAt` is the service's own clock. The times of the edits in a push can be months older.
CREATE TABLE IF NOT EXISTS pushes (
  position INTEGER PRIMARY KEY,
  mark TEXT NOT NULL,
  takenAt INTEGER NOT NULL
) STRICT;
