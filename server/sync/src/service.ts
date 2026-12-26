import { Database } from './database.ts'
import { kept, tidy } from './kept.ts'
import { json, parseKept, parseSync, Refusal } from './request.ts'
import { sync } from './sync.ts'

export type Env = {
  DB: D1Database
  /** `yes` on this Mac only. The service has no login yet, so without this it answers nobody. */
  ATRIUM_LOCAL_ONLY?: string
}

/** The largest request. A push goes to D1 as one value, and D1 takes at most 2,000,000 bytes in one. */
export const MAX_BODY = 1_900_000

/** What a request came to. The code and the count of items, sent or found, are for the log. */
type Outcome = { reply: object; code: string; items: number }

const ROUTES: Record<string, (db: Database, body: unknown, now: number) => Promise<Outcome>> = {
  '/v1/sync': async (db, body, now) => {
    const request = parseSync(body)
    const reply = await sync(db, request, now)
    const items = request.ask.kind !== 'page' ? request.ask.items : reply.status === 'ok' ? reply.items : []
    return { reply, code: reply.status, items: items.length }
  },
  '/v1/kept': async (db, body) => {
    const request = parseKept(body)
    const reply = await kept(db, request)
    const values = request.kind === 'remove' ? request.keys : (reply.kept ?? [])
    return { reply, code: 'ok', items: values.length }
  },
}

/** `now` is passed in so that tests of the sync engine can make up the time. */
export async function answer(request: Request, env: Env, now: number): Promise<Response> {
  const { pathname } = new URL(request.url)
  const route = ROUTES[pathname]
  const { status, reply } = await logged(route ? pathname : 'unknown', env, async (db) => {
    if (env.ATRIUM_LOCAL_ONLY !== 'yes') throw new Refusal(503, 'notReady')
    if (!route) throw new Refusal(404, 'notFound')
    if (request.method !== 'POST') throw new Refusal(405, 'postOnly')
    if (!/^application\/json(;|$)/i.test(request.headers.get('content-type') ?? '')) throw new Refusal(415, 'jsonOnly')
    return route(db, await read(request), now)
  })
  return Response.json(reply, { status })
}

export async function daily(env: Env, now: number): Promise<void> {
  await logged('daily', env, async (db) => {
    await tidy(db, now)
    return { reply: {}, code: 'ok', items: 0 }
  })
}

/** Reads no more than the limit, whatever length the request claims to have. */
async function read(request: Request): Promise<unknown> {
  const decoder = new TextDecoder()
  let text = ''
  let bytes = 0
  for await (const chunk of request.body ?? []) {
    bytes += chunk.byteLength
    if (bytes > MAX_BODY) throw new Refusal(413, 'tooLarge')
    text += decoder.decode(chunk, { stream: true })
  }
  return json(text + decoder.decode(), 'badJSON')
}

/** Does the work and logs one line about it. An error can quote what a device sent, which must not reach the log, so errors stop here. */
async function logged(route: string, env: Env, work: (db: Database) => Promise<Outcome>): Promise<{ status: number; reply: object }> {
  const db = new Database(env.DB)
  const started = Date.now()
  const log = (status: number, code: string, items: number) =>
    console.log(JSON.stringify({ route, status, code, items, read: db.read, written: db.written, ms: Date.now() - started }))
  try {
    const { reply, code, items } = await work(db)
    log(200, code, items)
    return { status: 200, reply }
  } catch (error) {
    const { status, code } = error instanceof Refusal ? error : new Refusal(500, 'failed')
    // Of a database's error, only SQLite's own name for it is safe to log.
    log(status, status === 500 ? (/\bSQLITE_[A-Z]+/.exec(String(error))?.[0] ?? code) : code, 0)
    return { status, reply: { error: code } }
  }
}
