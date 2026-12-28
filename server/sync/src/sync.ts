import { COPIED, IS_LIVE, PAGE_BYTES, SAME_ITEM, SIZE, STORED_FIELD, type Database, type Statement, type StoredField } from './database.ts'
import type { Push, SyncRequest } from './request.ts'

// The service alone decides which edit wins. It judges each push in one transaction, and answers with whatever it decided
// differently. One rule holds throughout: nothing destroys work it hadn't seen (ADR 0024).

/** An item as devices get it: live or erased, never both. */
export type Item = { table: string; id: string } & (
  | { fields: { column: string; time: string; value: string | null; signature: string }[] }
  | { erased: { time: string; seen: string | null; signature: string } }
)
type Judged = { status: 'ok'; epoch: string; now: number; mark: string; items: Item[] }
type Page = Judged & { cursor: number; more: boolean }
export type SyncReply = Judged | Page | { status: 'startAgain' | 'ahead'; epoch: string; now: number }

/** How far ahead of the service's clock an edit or erase may be dated. */
const AHEAD = 10 * 60_000

const SAME_FIELD = (a: string, b: string) => `${SAME_ITEM(a, b)} AND ${a}.columnName = ${b}.columnName`

// What was pushed, as rows. There are none if the epoch changed after the request was checked, so a late push writes nothing.
//
// The statements below CROSS JOIN them to the stored rows. That makes SQLite read what was pushed first and look each stored
// row up. Left to choose, it read every stored row, once for each one pushed.
const EDITS = `WITH edits AS (
  SELECT item.value->>'table' AS tableName, item.value->>'id' AS id, field.value->>'column' AS columnName, field.value->>'time' AS time,
    field.value->>'value' AS value, field.value->>'signature' AS signature, field.value->>'base' AS base
  FROM json_each(?1) item, json_each(item.value, '$.fields') field WHERE (SELECT epoch FROM meta) = ?2)`
const ERASES = `WITH erases AS (
  SELECT value->>'table' AS tableName, value->>'id' AS id, '' AS columnName, value->>'time' AS time, value->>'seen' AS value,
    value->>'signature' AS signature
  FROM json_each(?1) WHERE (SELECT epoch FROM meta) = ?2)`

/** Gives each of these items a position above every other, so all devices read it. */
const MOVE_UP = (items: string) => `INSERT INTO rows
  SELECT tableName, id, (SELECT coalesce(max(position), 0) FROM rows) + row_number() OVER (ORDER BY tableName, id) FROM (${items})
  WHERE true ON CONFLICT DO UPDATE SET position = excluded.position`

// `base` is the time of what an edit replaced on screen, or of the erase it undoes. While an item is erased, edits to it count
// only if one of them names that erase. Otherwise half an item would come back.
const ITEM_IS_OPEN = `(${IS_LIVE('e')} OR NOT EXISTS (SELECT 1 FROM fields erase WHERE ${SAME_ITEM('erase', 'e')} AND erase.columnName = ''
  AND (erase.tableName, erase.id, erase.time) NOT IN (SELECT tableName, id, base FROM edits)))`

const EDIT = [
  // Keep what an edit replaces without having seen it.
  `${EDITS} INSERT INTO kept SELECT ${COPIED('f')} FROM edits e CROSS JOIN fields f ON ${SAME_FIELD('f', 'e')}
    WHERE e.time > f.time AND e.base <> f.time ON CONFLICT DO NOTHING`,
  // Keep an edit that a later one has already beaten.
  `${EDITS} INSERT INTO kept SELECT ${COPIED('e')} FROM edits e CROSS JOIN fields f ON ${SAME_FIELD('f', 'e')}
    WHERE e.time < f.time ON CONFLICT DO NOTHING`,
  // An edit that lost moves its item up too, because that's how the other devices hear that a text was kept.
  `${EDITS} ${MOVE_UP(`SELECT DISTINCT e.tableName, e.id FROM edits e LEFT JOIN fields f ON ${SAME_FIELD('f', 'e')}
    WHERE f.time IS NOT e.time AND ${ITEM_IS_OPEN}`)}`,
  `${EDITS} INSERT INTO fields SELECT ${COPIED('e')} FROM edits e WHERE ${ITEM_IS_OPEN}
    ON CONFLICT DO UPDATE SET time = excluded.time, value = excluded.value, signature = excluded.signature WHERE excluded.time > fields.time`,
]
/** The whole of each item that has a field the service didn't take. */
const EDITS_NOT_TAKEN = `${EDITS} SELECT ${STORED_FIELD('f')} FROM
  (SELECT DISTINCT e.tableName, e.id FROM edits e LEFT JOIN fields g ON ${SAME_FIELD('g', 'e')} WHERE g.time IS NOT e.time) i
  CROSS JOIN fields f ON ${SAME_ITEM('f', 'i')}`

/** Whether the eraser had seen everything an item holds, or something later. An erase's value is the list of what it had seen. */
const ALL_SEEN = `NOT EXISTS (SELECT 1 FROM fields unseen WHERE ${SAME_ITEM('unseen', 'e')} AND unseen.columnName <> ''
  AND unseen.time > coalesce((SELECT seen.value FROM json_each(e.value) seen WHERE seen.key = unseen.columnName), ''))`
/** Whether the author of one erase had seen something that the other's hadn't. */
const HAD_SEEN_MORE = (one: string, other: string) => `EXISTS (SELECT 1 FROM json_each(${one}.value) a
  WHERE a.value > coalesce((SELECT b.value FROM json_each(${other}.value) b WHERE b.key = a.key), ''))`
/** The erases that count, once ERASE has stored them. One that's sent again is judged again, because its item may be back. */
const COUNTED = `${ERASES}, counted AS (
  SELECT e.* FROM erases e CROSS JOIN fields erase ON ${SAME_FIELD('erase', 'e')} AND erase.time = e.time WHERE ${ALL_SEEN})`

const ERASE = [
  // Of two erases, one whose author had seen everything the other's had replaces it.
  `${ERASES} INSERT INTO fields SELECT ${COPIED('e')} FROM erases e WHERE ${ALL_SEEN}
    ON CONFLICT DO UPDATE SET time = excluded.time, value = excluded.value, signature = excluded.signature
    WHERE ${IS_LIVE('excluded')} OR NOT ${HAD_SEEN_MORE('fields', 'excluded')}`,
  `${COUNTED} ${MOVE_UP('SELECT tableName, id FROM counted')}`,
  // Keep a value the eraser never had, though it had seen a later one.
  `${COUNTED} INSERT INTO kept SELECT ${COPIED('f')} FROM counted c CROSS JOIN fields f ON ${SAME_ITEM('f', 'c')} AND f.columnName <> ''
    WHERE f.time IS NOT (SELECT seen.value FROM json_each(c.value) seen WHERE seen.key = f.columnName) ON CONFLICT DO NOTHING`,
  `${COUNTED} DELETE FROM fields WHERE columnName <> '' AND (tableName, id) IN (SELECT tableName, id FROM counted)`,
]
/** The whole of each item that a refused erase would have destroyed, and the erase that stays though the other had seen more. */
const ERASES_NOT_TAKEN = `${ERASES} SELECT ${STORED_FIELD('f')} FROM erases e CROSS JOIN fields f ON ${SAME_ITEM('f', 'e')}
  WHERE ${IS_LIVE('e')} OR (f.time <> e.time AND ${HAD_SEEN_MORE('e', 'f')})`

const PUSH = {
  edits: { writes: EDIT, decidedDifferently: EDITS_NOT_TAKEN },
  erases: { writes: ERASE, decidedDifferently: ERASES_NOT_TAKEN },
}

/** Whole items in the order they last changed. The mark is that of the push that brought the last of them. */
const PAGE = `WITH next AS (
    SELECT tableName, id, position, (SELECT sum(${SIZE('f')}) FROM fields f WHERE ${SAME_ITEM('f', 'r')}) AS size
    FROM rows r WHERE position > ?1 ORDER BY position LIMIT ?2),
  sized AS (SELECT *, sum(size) OVER (ORDER BY position) - size AS before FROM next),
  page AS (SELECT * FROM sized WHERE before < ${PAGE_BYTES})
  SELECT ${STORED_FIELD('f')}, p.position,
    (SELECT mark FROM pushes WHERE position >= (SELECT max(position) FROM page) ORDER BY position LIMIT 1) AS mark
  FROM page p CROSS JOIN fields f ON ${SAME_ITEM('f', 'p')} ORDER BY p.position`

const RANDOM_ID = 'lower(hex(randomblob(16)))'
const LEAVE_MARK = `INSERT INTO pushes SELECT position, position || ':' || ${RANDOM_ID} FROM rows
  ORDER BY position DESC LIMIT 1 ON CONFLICT DO NOTHING`
const HEAD = `SELECT epoch, coalesce((SELECT max(position) FROM rows), 0) AS top,
  coalesce((SELECT mark FROM pushes ORDER BY position DESC LIMIT 1), '') AS mark FROM meta`
const CHECK = 'SELECT epoch, EXISTS (SELECT 1 FROM pushes WHERE position = CAST(?1 AS INTEGER) AND mark = ?1) AS hasMark FROM meta'
// The condition makes it change once, however many devices notice at the same moment.
const NEW_EPOCH = `UPDATE meta SET epoch = ${RANDOM_ID} WHERE epoch = ?1`

type Head = { epoch: string; top: number; mark: string }
type PageField = StoredField & { position: number; mark: string }

export async function sync(db: Database, { epoch, mark, ask }: SyncRequest, now: number): Promise<SyncReply> {
  const startAgain = (epoch: string): SyncReply => ({ status: 'startAgain', epoch, now })
  const current = await checkedEpoch(db, epoch, mark)
  if (current !== epoch) return startAgain(current)

  if (ask.kind === 'page') {
    const [fields, [head]] = (await db.run([PAGE, ask.since, ask.limit], [HEAD])) as [PageField[], [Head]]
    if (head.epoch !== epoch) return startAgain(head.epoch)
    const last = fields.at(-1) ?? { position: ask.since, mark: head.mark }
    return { status: 'ok', epoch, now, mark: last.mark, items: items(fields), cursor: last.position, more: last.position < head.top }
  }

  if (editTimes(ask).some((time) => Number(time.slice(0, 13)) > now + AHEAD)) return { status: 'ahead', epoch, now }
  const pushed = JSON.stringify(ask.items)
  const { writes, decidedDifferently } = PUSH[ask.kind]
  const statements = [...writes, decidedDifferently].map((sql): Statement => [sql, pushed, epoch])
  const results = await db.run(...statements, [LEAVE_MARK], [HEAD])
  const fields = results[writes.length] as StoredField[]
  const [head] = results.at(-1) as [Head]
  if (head.epoch !== epoch) return startAgain(head.epoch)
  return { status: 'ok', epoch, now, mark: head.mark, items: items(fields) }
}

/** The database's epoch. If the device's last mark is gone, the database went back in time, and the epoch changes here. */
async function checkedEpoch(db: Database, epoch: string, mark: string): Promise<string> {
  const [[meta]] = (await db.run([CHECK, mark])) as [[{ epoch: string; hasMark: number }]]
  if (meta.epoch !== epoch || mark === '' || meta.hasMark) return meta.epoch
  const [, [head]] = (await db.run([NEW_EPOCH, epoch], [HEAD])) as [[], [Head]]
  return head.epoch
}

function editTimes(push: Push): string[] {
  return push.kind === 'edits' ? push.items.flatMap(({ fields }) => fields.map(({ time }) => time)) : push.items.map(({ time }) => time)
}

function items(stored: StoredField[]): Item[] {
  const items = Map.groupBy(stored, ({ table, id }) => `${table}/${id}`)
  return [...items.values()].map((all) => {
    // An erase stays stored beside the fields of an item that came back, and means nothing there.
    const fields = all.filter(({ column }) => column !== '')
    const [{ table, id, time, value, signature }] = all as [StoredField]
    if (fields.length === 0) return { table, id, erased: { time, seen: value, signature } }
    return { table, id, fields: fields.map(({ column, time, value, signature }) => ({ column, time, value, signature })) }
  })
}
