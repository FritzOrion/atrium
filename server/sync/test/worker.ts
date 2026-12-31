import { daily } from '../src/service.ts'
import { answerAnyone, isOnThisMac } from './stand-in.ts'

// The service as the tests of the sync engine reach it (`run-with-service.ts`), without signing in. It's in no `wrangler.toml`,
// so deploying the service never deploys this. Online it would answer nobody.
//
// The first part of each path picks one of several databases, so that tests can run side by side. What follows is one of
// - `/<time>/v1/…`, the service itself, as if it were that moment
// - `/broken/<how>/v1/…`, an answer that isn't the service's
// - `/test/<step>`, which does something to the database that the service can't notice

export type TestEnv = { ATRIUM_LOCAL_ONLY?: string; LOGIN: D1Database; [database: `DB${number}`]: D1Database }
type StoredRow = { table: string; id: string; column: string; time: string; value: string | null; signature: string }

const TABLES = ['meta', 'rows', 'fields', 'kept', 'pushes']
const RANDOM_ID = 'lower(hex(randomblob(16)))'

const STEPS: Record<string, (db: D1Database, request: Request) => Promise<unknown>> = {
  /** As new, with an epoch that no device has met. */
  empty: (db) => run(db, ...TABLES.map((table) => `DELETE FROM ${table}`), `INSERT INTO meta VALUES (1, ${RANDOM_ID})`),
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
    const db = env[`DB${Number(database)}`]
    if (!isOnThisMac(request, env) || !db) return new Response('Not found', { status: 404 })
    if (kind === 'broken') return BROKEN[what]!(request, database)
    if (kind === 'test' && what === 'daily') return Response.json((await daily({ DB: db, LOGIN: env.LOGIN }, Number(rest[0]))) ?? {})
    if (kind === 'test') return Response.json((await STEPS[what]!(db, request)) ?? {})
    return answerAnyone(new Request(`${origin}/${[what, ...rest].join('/')}`, request), { DB: db, LOGIN: env.LOGIN }, Number(kind))
  },
} satisfies ExportedHandler<TestEnv>

async function run(db: D1Database, ...statements: string[]): Promise<unknown[][]> {
  return (await db.batch(statements.map((sql) => db.prepare(sql)))).map(({ results }) => results)
}
