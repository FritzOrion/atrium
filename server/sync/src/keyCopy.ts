import type { Database, Statement } from './database.ts'
import type { KeyCopy, KeyCopyRequest } from './request.ts'

// The copy of the owner's keys that only the recovery code opens (ADR 0018). It's for a device that has no key yet.

export type KeyCopyReply = { copy: KeyCopy | null; isEmpty: boolean }

/** It says which copy it replaces, so a device can't put back an old one over a copy it hadn't seen. */
const PUT = `INSERT INTO keyCopy SELECT 1, ?1, ?2 WHERE (SELECT text FROM keyCopy) IS ?3
  ON CONFLICT DO UPDATE SET text = excluded.text, madeAt = excluded.madeAt`
const COPY = 'SELECT text, madeAt FROM keyCopy'
const IS_EMPTY = 'SELECT NOT EXISTS (SELECT 1 FROM rows) AS isEmpty'

/** The copy as it stands, after replacing it if that's what was asked, and whether no item was ever synced. */
export async function keyCopy(login: Database, db: Database, request: KeyCopyRequest): Promise<KeyCopyReply> {
  const [[{ isEmpty }]] = (await db.run([IS_EMPTY])) as [[{ isEmpty: number }]]
  const put: Statement[] = request.kind === 'put' ? [[PUT, request.copy.text, request.copy.madeAt, request.replaces]] : []
  const [copy = null] = (await login.run(...put, [COPY])).at(-1) as [KeyCopy?]
  return { copy, isEmpty: isEmpty === 1 }
}
