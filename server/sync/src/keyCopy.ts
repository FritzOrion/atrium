import type { Database, Statement } from './database.ts'
import { MOST_COPIES as MOST, type KeyCopy, type KeyCopyRequest } from './request.ts'

// The copies of the owner's keys that only a recovery code opens (ADR 0018). They're for a device that has no key yet, so that
// device can't check the signatures that come with them. The others can.
//
// Mostly there's one. But a copy only goes once a device that can check it says so, because it may be the last way to a key. So
// nothing that someone else writes here takes the place of the owner's, and two codes made at once both work.
//
// Each of the owner's keys signs a copy in a row of its own. A device looks after the rows of its own keys, so two devices with
// different keys never undo each other's work, whatever each knows about a copy.

export type KeyCopyReply = { copies: KeyCopy[]; isFirst: boolean }

const isPlain = (column: string, least: number, most: number, characters = '!-~') =>
  `length(${column}) BETWEEN ${least} AND ${most} AND octet_length(${column}) = length(${column}) AND ${column} NOT GLOB '*[^${characters}]*'`
/** What a device can have put here (`parseKeyCopy`). Anything else was written into the database, and could break every reply. */
const IS_COPY = `text GLOB 'hqr[1-9]*.?*' AND ${isPlain('text', 1, 6000)} AND madeAt BETWEEN 0 AND 9999999999999
  AND ${isPlain('replaces', 0, 4000, '0-9a-f ')} AND ${isPlain('signature', 1, 200)}`

const COPIES = `SELECT text, madeAt, replaces, signature FROM keyCopies WHERE ${IS_COPY} ORDER BY rowid DESC LIMIT ${MOST}`
const IS_NAMED = `(text, madeAt, replaces, signature) IN
  (SELECT value ->> 'text', value ->> 'madeAt', value ->> 'replaces', value ->> 'signature' FROM json_each(?1))`
const REMOVE = `DELETE FROM keyCopies WHERE ${IS_NAMED}`
const PUT = 'INSERT INTO keyCopies (text, madeAt, replaces, signature) VALUES (?1, ?2, ?3, ?4) ON CONFLICT DO NOTHING'
/**
 * Whoever floods the table can push out copies from before, and never those that a device has just put. Which of the others stay
 * is left to chance. In any order that a flood could use, it would push out the same copy each time, and its device would put it
 * back for ever.
 */
const TIDY = `DELETE FROM keyCopies WHERE NOT ${IS_NAMED}
  AND rowid NOT IN (SELECT rowid FROM keyCopies WHERE NOT ${IS_NAMED} AND ${IS_COPY} ORDER BY random() LIMIT ${MOST} - json_array_length(?1))`

const ANY_ITEM = 'SELECT EXISTS (SELECT 1 FROM rows) AS found'
/** Removed devices count, and they stay in the table for ever. */
const ANY_OTHER_DEVICE = 'SELECT EXISTS (SELECT 1 FROM devices WHERE id <> ?1) AS found'

/**
 * The copies as they stand, after removing and putting what was asked. `isFirst` says that nobody used Atrium with this service
 * before the device that asks: it's the only one that ever signed in, there's no copy, and no item was ever synced.
 */
export async function keyCopy(login: Database, db: Database, { put, remove }: KeyCopyRequest, device: string): Promise<KeyCopyReply> {
  const [[item]] = (await db.run([ANY_ITEM])) as [[{ found: number }]]
  const changes: Statement[] = []
  if (remove.length > 0) changes.push([REMOVE, JSON.stringify(remove)])
  if (put.length > 0) {
    for (const { text, madeAt, replaces, signature } of put) changes.push([PUT, text, madeAt, replaces, signature])
    changes.push([TIDY, JSON.stringify(put)])
  }
  const [[other], copies] = (await login.run(...changes, [ANY_OTHER_DEVICE, device], [COPIES])).slice(-2) as [[{ found: number }], KeyCopy[]]
  return { copies, isFirst: !item.found && !other.found && copies.length === 0 }
}
