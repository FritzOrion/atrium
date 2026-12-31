import { Database } from './database.ts'
import { kept, tidy } from './kept.ts'
import { keyCopy } from './keyCopy.ts'
import { devices, newChallenge, setUp, signedRequest, signIn, tidyCodes, type DeviceID } from './login.ts'
import { json, MAX_OPEN_BODY, parseChallenge, parseDevices, parseKept, parseKeyCopy, parseSetUp, parseSignIn, parseSync, readBody, Refusal } from './request.ts'
import { sync } from './sync.ts'

export type Env = {
  DB: D1Database
  LOGIN: D1Database
  /** The host that devices reach, such as `sync.example.com`. The owner's passkey belongs to it. */
  ATRIUM_SYNC_HOST?: string
  /** The app that may use the passkey: a team ID and a bundle ID, such as `ABCDE12345.com.example.atrium`. */
  ATRIUM_APP_ID?: string
}

/** What a request came to. The code and the count of items, sent or found, are for the log. */
type Outcome = { reply: object; code: string; items: number }
type Databases = { db: Database; login: Database }
/** What every route may use. `now` is when all of the request had arrived. */
type Context = Databases & { host: string; app: string; now: number }

/** Each route says who may ask. One for a device can't be answered without the device that `signedRequest` checked. */
type Route =
  | { for: 'anyone'; method: 'GET' | 'POST'; answer: (context: Context, body: unknown) => Promise<Outcome> }
  | { for: 'device'; answer: (context: Context, body: unknown, device: DeviceID) => Promise<Outcome> }

const ok = (reply: object, items = 0): Outcome => ({ reply, code: 'ok', items })

export const ROUTES: Record<string, Route> = {
  /** Apple reads this to learn which app may use the host's passkeys. */
  '/.well-known/apple-app-site-association': {
    for: 'anyone',
    method: 'GET',
    answer: async ({ app }) => ok({ webcredentials: { apps: [app] } }),
  },
  '/v1/challenge': {
    for: 'anyone',
    method: 'POST',
    answer: async ({ login, now }, body) => ok(await newChallenge(login, parseChallenge(body), now)),
  },
  '/v1/set-up': {
    for: 'anyone',
    method: 'POST',
    answer: async ({ login, host, now }, body) => ok({ device: await setUp(login, parseSetUp(body), host, now) }),
  },
  '/v1/sign-in': {
    for: 'anyone',
    method: 'POST',
    answer: async ({ login, host, now }, body) => ok({ device: await signIn(login, parseSignIn(body), host, now) }),
  },
  '/v1/sync': {
    for: 'device',
    answer: async ({ db, now }, body) => {
      const request = parseSync(body)
      const reply = await sync(db, request, now)
      const items = request.ask.kind !== 'page' ? request.ask.items : reply.status === 'ok' ? reply.items : []
      return { reply, code: reply.status, items: items.length }
    },
  },
  '/v1/kept': {
    for: 'device',
    answer: async ({ db }, body) => {
      const request = parseKept(body)
      const reply = await kept(db, request)
      const values = request.kind === 'remove' ? request.keys : (reply.kept ?? [])
      return ok(reply, values.length)
    },
  },
  '/v1/devices': {
    for: 'device',
    answer: async ({ login, now }, body, device) => {
      const listed = await devices(login, parseDevices(body), device, now)
      return ok({ devices: listed }, listed.length)
    },
  },
  '/v1/key-copy': {
    for: 'device',
    answer: async ({ db, login }, body, device) => ok(await keyCopy(login, db, parseKeyCopy(body), device)),
  },
}

/** The clock is passed in so that tests can make up the time. */
export async function answer(request: Request, env: Env, clock: () => number): Promise<Response> {
  const { pathname } = new URL(request.url)
  const route = ROUTES[pathname]
  const { status, reply } = await logged(route ? pathname : 'unknown', env, async (databases) => {
    const shared = { ...databases, ...settings(env) }
    // Whoever got here knows the host. `tools/stranger.ts` checks that it's the one that the service was set for.
    if (!route) throw new Refusal(404, 'notFound', { host: shared.host })
    const isRead = route.for === 'anyone' && route.method === 'GET'
    if (request.method !== (isRead ? 'GET' : 'POST')) throw new Refusal(405, isRead ? 'getOnly' : 'postOnly')
    if (isRead) return route.answer({ ...shared, now: clock() }, undefined)
    if (!/^application\/json(;|$)/i.test(request.headers.get('content-type') ?? '')) throw new Refusal(415, 'jsonOnly')
    // Whoever asks decides how long the body takes. So the clock is only read once it's here, or a code or a challenge could be
    // used long after it ended.
    if (route.for === 'anyone') {
      const body = await readBody(request, MAX_OPEN_BODY)
      return route.answer({ ...shared, now: clock() }, parsed(body))
    }
    const { device, body, now } = await signedRequest(shared.login, request, shared.host, pathname, clock)
    return route.answer({ ...shared, now }, parsed(body), device)
  })
  return Response.json(reply, { status })
}

export async function daily(env: Env, now: number): Promise<void> {
  await logged('daily', env, async ({ db, login }) => {
    await tidy(db, now)
    await tidyCodes(login, now)
    return ok({})
  })
}

const parsed = (body: ArrayBuffer) => json(new TextDecoder().decode(body), 'badJSON')

/** Which host and app the login is for. Without both, the service answers nobody. */
export function settings({ ATRIUM_SYNC_HOST: host = '', ATRIUM_APP_ID: app = '' }: Partial<Env>): { host: string; app: string } {
  if (!/^([a-z0-9-]+\.)+[a-z0-9-]+$/.test(host) || !/^[A-Z0-9]{10}(\.[A-Za-z0-9-]+)+$/.test(app)) throw new Refusal(503, 'notReady')
  return { host, app }
}

/** Does the work and logs one line about it. An error can quote what a device sent, which must not reach the log, so errors stop here. */
async function logged(route: string, env: Env, work: (databases: Databases) => Promise<Outcome>): Promise<{ status: number; reply: object }> {
  const [db, login] = [new Database(env.DB), new Database(env.LOGIN)]
  const started = Date.now()
  const log = (status: number, code: string, items: number) => {
    const rows = { read: db.read + login.read, written: db.written + login.written }
    console.log(JSON.stringify({ route, status, code, items, ...rows, ms: Date.now() - started }))
  }
  try {
    const { reply, code, items } = await work({ db, login })
    log(200, code, items)
    return { status: 200, reply }
  } catch (error) {
    const { status, code, more } = error instanceof Refusal ? error : new Refusal(500, 'failed')
    // Of a database's error, only SQLite's own name for it is safe to log.
    log(status, status === 500 ? (/\bSQLITE_[A-Z]+/.exec(String(error))?.[0] ?? code) : code, 0)
    return { status, reply: { error: code, ...more } }
  }
}
