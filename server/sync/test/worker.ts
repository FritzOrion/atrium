import { answer, daily } from '../src/service.ts'
import { answerAnyone, isOnThisMac, SETTINGS } from './stand-in.ts'

// The service as the tests of the sync engine reach it (`run-with-service.ts`). It's in no `wrangler.toml`, so deploying the
// service never deploys this. Online it would answer nobody.
//
// The first part of each path picks one of several databases, so that tests can run side by side. What follows is one of
// - `/<time>/v1/…`, the service itself, as if it were that moment, for anyone: the stand-in signs
// - `/online/<time>/v1/…`, the same as it is online: only for a device that signed in and signs for itself
// - `/broken/<how>/v1/…`, an answer that isn't the service's
// - `/test/<step>`, which does something to the database that the service can't notice

/** The stand-in signs in to `LOGIN`. Devices that sign in for themselves use the login beside their database. */
export type TestEnv = { ATRIUM_LOCAL_ONLY?: string; LOGIN: D1Database; [database: `${'DB' | 'LOGIN'}${number}`]: D1Database }
type StoredRow = { table: string; id: string; column: string; time: string; value: string | null; signature: string }

const TABLES = ['meta', 'rows', 'fields', 'kept', 'pushes']
const LOGIN_TABLES = ['setupCodes', 'passkey', 'devices', 'keyCopies']
const RANDOM_ID = 'lower(hex(randomblob(16)))'

const STEPS: Record<string, (db: D1Database, request: Request, login: D1Database) => Promise<unknown>> = {
  /** As new, with an epoch that no device has met, and nobody signed in. */
  empty: async (db, _, login) => {
    await run(db, ...TABLES.map((table) => `DELETE FROM ${table}`), `INSERT INTO meta VALUES (1, ${RANDOM_ID})`)
    await run(login, ...LOGIN_TABLES.map((table) => `DELETE FROM ${table}`))
  },
  /** Adds a setup code, as the owner's command will: its SHA-256, and when it ends. */
  code: async (_, request, login) => {
    const { hash, until } = await request.json<{ hash: string; until: number }>()
    await login.prepare('INSERT INTO setupCodes VALUES (?, ?, NULL)').bind(hash, until).run()
  },
  /** Writes these locked copies in place of what's there, as someone who took over the login's database could. */
  keyCopies: async (_, request, login) => {
    const copies = await request.json<{ text: string; madeAt: number; replaces: string; signature: string }[]>()
    await run(login, 'DELETE FROM keyCopies')
    for (const { text, madeAt, replaces, signature } of copies) {
      await login.prepare('INSERT INTO keyCopies VALUES (?, ?, ?, ?)').bind(text, madeAt, replaces, signature).run()
    }
  },
  copy: (db) => run(db, ...TABLES.flatMap((table) => [`DROP TABLE IF EXISTS copied_${table}`, `CREATE TABLE copied_${table} AS SELECT * FROM ${table}`])),
  /** Goes back in time to the copy, as Cloudflare's own rewind does. Nothing tells the service. */
  rewind: (db) => run(db, ...TABLES.flatMap((table) => [`DELETE FROM ${table}`, `INSERT INTO ${table} SELECT * FROM copied_${table}`])),
  /** Everything stored, to check with the owner's key. */
  stored: async (db) => {
    const [fields, kept] = await run(db, ...['fields', 'kept'].map((table) =>
      `SELECT tableName AS "table", id, columnName AS "column", time, value, signature FROM ${table} ORDER BY tableName, id, columnName, time`))
    return { fields, kept }
  },
  /** Stores rows as someone who took over the service could. */
  forge: async (db, request) => {
    for (const { table, id, column, time, value, signature } of await request.json<StoredRow[]>()) {
      const store = 'INSERT INTO fields VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT DO UPDATE SET time = excluded.time, value = excluded.value, signature = excluded.signature'
      const next = '(SELECT max(position) + 1 FROM rows)'
      await db.batch([
        db.prepare(store).bind(table, id, column, time, value, signature),
        db.prepare(`INSERT INTO rows VALUES (?, ?, ${next}) ON CONFLICT DO UPDATE SET position = excluded.position`).bind(table, id),
        db.prepare(`INSERT INTO pushes SELECT max(position), max(position) || ':' || ${RANDOM_ID}, 0 FROM rows`),
      ])
    }
  },
  /** The lines the service logged since the last time, whichever database they're about. */
  log: async () => log.splice(0),
}

const BROKEN: Record<string, (request: Request, database: string) => Response> = {
  page: () => new Response('<!doctype html><title>Sign in</title>', { headers: { 'content-type': 'text/html' } }),
  error: () => Response.json({ error: 'failed' }, { status: 500 }),
  refusal: () => Response.json({ error: 'badTime' }, { status: 400 }),
  /** Whoever follows it reaches the real service. */
  redirect: (request, database) => Response.redirect(new URL(`/${database}/${Date.now()}/v1/sync`, request.url).href, 307),
  /** It ends in the middle. */
  cutOff: () => new Response('{"status":"ok","epoch":', { headers: { 'content-type': 'application/json' } }),
}

const log: unknown[] = []
console.log = (line: string) => void log.push(JSON.parse(line))

export default {
  async fetch(request, env) {
    const { pathname, origin } = new URL(request.url)
    const [, database = '', kind = '', what = '', ...rest] = pathname.split('/')
    const [db, login] = [env[`DB${Number(database)}`], env[`LOGIN${Number(database)}`]]
    if (!isOnThisMac(request, env) || !db || !login) return new Response('Not found', { status: 404 })
    if (kind === 'broken') return BROKEN[what]!(request, database)
    if (kind === 'test' && what === 'daily') return Response.json((await daily({ DB: db, LOGIN: login }, Number(rest[0]))) ?? {})
    if (kind === 'test') return Response.json((await STEPS[what]!(db, request, login)) ?? {})
    if (kind === 'online') return answer(new Request(`${origin}/${rest.join('/')}`, request), { DB: db, LOGIN: login, ...SETTINGS }, () => Number(what))
    return answerAnyone(new Request(`${origin}/${[what, ...rest].join('/')}`, request), { DB: db, LOGIN: env.LOGIN }, () => Number(kind))
  },
} satisfies ExportedHandler<TestEnv>

async function run(db: D1Database, ...statements: string[]): Promise<unknown[][]> {
  return (await db.batch(statements.map((sql) => db.prepare(sql)))).map(({ results }) => results)
}
