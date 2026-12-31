import { IS_LIVE, PAGE_BYTES, SAME_ITEM, SIZE, STORED_FIELD, type Database, type StoredField } from './database.ts'
import type { KeptKey, KeptRequest } from './request.ts'

// Values that lost a conflict. Each stays until the owner removes it, or for 30 days once its item is erased.

export type KeptReply = { kept: StoredField[]; cursor: KeptKey | null; more: boolean } | Record<string, never>

const KEY = 'tableName, id, columnName, time'
const AFTER = `(${KEY}) > (?1, ?2, ?3, ?4)`
const PAGE = `WITH sized AS (
    SELECT ${KEY}, sum(${SIZE('kept')}) OVER (ORDER BY ${KEY}) - ${SIZE('kept')} AS before FROM kept WHERE ${AFTER} ORDER BY ${KEY} LIMIT ?5)
  SELECT ${STORED_FIELD('k')} FROM sized s CROSS JOIN kept k ON ${SAME_ITEM('k', 's')} AND k.columnName = s.columnName AND k.time = s.time
  WHERE s.before < ${PAGE_BYTES} ORDER BY s.before`
const COUNT = `SELECT count(*) AS count FROM kept WHERE ${AFTER}`
const REMOVE = `DELETE FROM kept WHERE (${KEY}) IN
  (SELECT value->>'table', value->>'id', value->>'column', value->>'time' FROM json_each(?1))`
/** When the service last changed a kept value's item. For one that's erased, that's when the erase came. */
const CHANGED_AT = `(SELECT takenAt FROM pushes WHERE position >=
  (SELECT position FROM rows WHERE ${SAME_ITEM('rows', 'kept')}) ORDER BY position LIMIT 1)`
const TIDY = `DELETE FROM kept WHERE NOT ${IS_LIVE('kept')} AND ${CHANGED_AT} < ?1`

const DAY = 86_400_000

export async function kept(db: Database, request: KeptRequest): Promise<KeptReply> {
  if (request.kind === 'remove') {
    await db.run([REMOVE, JSON.stringify(request.keys)])
    return {}
  }
  const { table, id, column, time } = request.since ?? { table: '', id: '', column: '', time: '' }
  const after = [table, id, column, time] as const
  const [page, [left]] = (await db.run([PAGE, ...after, request.limit], [COUNT, ...after])) as [StoredField[], [{ count: number }]]
  const last = page.at(-1)
  const cursor = last ? { table: last.table, id: last.id, column: last.column, time: last.time } : request.since
  return { kept: page, cursor, more: page.length < left.count }
}

/** Removes what was kept for erased items, once the owner has had 30 days to find it. */
export async function tidy(db: Database, now: number): Promise<void> {
  await db.run([TIDY, now - 30 * DAY])
}
