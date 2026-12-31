import { createHash, randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { setTimeout as wait } from 'node:timers/promises'
import { createTestHarness } from 'wrangler'
import { answer, type Env } from '../src/service.ts'
import { DeviceKey } from './device-key.ts'
import { SETTINGS } from './stand-in.ts'
import type { Edit, Erase, KeptKey } from '../src/request.ts'
import type { StoredField } from '../src/database.ts'
import type { Item } from '../src/sync.ts'

// The service as it's deployed, on Cloudflare's own runtime with real D1 databases, on this Mac. Every value here is made up.

const FOLDER = join(import.meta.dirname, '..')
const TABLES = ['meta', 'rows', 'fields', 'kept', 'pushes'] as const
type Copy = Record<string, unknown>[][]
type LogLine = { route: string; status: number; code: string; items: number; read: number; written: number; ms: number }
export type Reply = { status: string; epoch: string; now: number; mark: string; items: Item[]; cursor: number; more: boolean }
export type KeptPage = { kept: StoredField[]; cursor: KeptKey | null; more: boolean }

export async function createTables(db: D1Database, file: 'schema.sql' | 'schema-login.sql') {
  const schema = readFileSync(join(FOLDER, file), 'utf8').replaceAll(/^--.*$/gm, '')
  const statements = schema.split(';').filter((sql) => sql.trim() !== '')
  await db.batch(statements.map((sql) => db.prepare(sql)))
}

export class Service {
  static async start(vars: Record<string, string> = SETTINGS): Promise<Service> {
    const harness = createTestHarness({ workers: [{ configPath: join(FOLDER, 'wrangler.toml'), vars }] })
    const { url } = await harness.listen()
    const env = await harness.getWorker<Env>().getEnv()
    await createTables(env.DB, 'schema.sql')
    await createTables(env.LOGIN, 'schema-login.sql')
    const key = await DeviceKey.make()
    await key.add(env.LOGIN, Date.now())
    return new Service(harness, url, env, key)
  }

  readonly harness: ReturnType<typeof createTestHarness>
  readonly url: URL
  readonly db: D1Database
  readonly login: D1Database
  /** A device that's signed in. It signs whatever a test doesn't sign itself. */
  readonly key: DeviceKey
  readonly #empty: Promise<Copy>
  #requests = 0

  private constructor(harness: ReturnType<typeof createTestHarness>, url: URL, env: Env, key: DeviceKey) {
    this.harness = harness
    this.url = url
    this.db = env.DB
    this.login = env.LOGIN
    this.key = key
    this.#empty = this.copy()
  }

  close = () => this.harness.close()

  /** Leaves the database as it was when the service started. */
  empty = async () => this.rewind(await this.#empty)

  fetch(path: string, init: RequestInit = {}): Promise<Response> {
    this.#requests++
    return fetch(new URL(path, this.url), init)
  }

  /** Headers that sign this text for a path. */
  async headers(path: string, body: string, key = this.key): Promise<Record<string, string>> {
    return { 'content-type': 'application/json', authorization: await key.authorization(path, body, Date.now()) }
  }

  async post<Answer>(path: string, body: unknown, key = this.key): Promise<{ status: number; reply: Answer }> {
    const text = JSON.stringify(body)
    const response = await this.fetch(path, { method: 'POST', headers: await this.headers(path, text, key), body: text })
    return { status: response.status, reply: (await response.json()) as Answer }
  }

  /** Everything in the owner's database, to rewind it to later. */
  async copy(): Promise<Copy> {
    const results = await this.db.batch<Record<string, unknown>>(TABLES.map((table) => this.db.prepare(`SELECT * FROM ${table}`)))
    return results.map(({ results }) => results)
  }

  /** Puts the database back in time, as Cloudflare's own rewind does. Nothing tells the service. */
  async rewind(copy: Copy) {
    await this.db.batch(
      TABLES.flatMap((table, index) => [
        this.db.prepare(`DELETE FROM ${table}`),
        ...copy[index]!.map(Object.values).map((row) => this.db.prepare(`INSERT INTO ${table} VALUES (${row.map(() => '?')})`).bind(...row)),
      ]),
    )
  }

  /** A device that has just met the service. */
  async device(): Promise<Device> {
    const device = new Device(this)
    await device.page()
    return device
  }

  /** What a device that has never synced finds here: the text in each field of an item, or `erased`. */
  async shown(): Promise<Record<string, Record<string, string | null> | 'erased'>> {
    const items = await (await this.device()).read()
    return Object.fromEntries(items.map((item) => [item.id, 'erased' in item ? 'erased' : textIn(item.fields)]))
  }

  /** Every page of kept values. */
  async *keptPages(limit?: number): AsyncGenerator<KeptPage> {
    let since: KeptPage['cursor'] = null
    for (let pages = 0; pages < 100; pages++) {
      const { reply }: { reply: KeptPage } = await this.post('/v1/kept', { since, limit })
      yield reply
      if (!reply.more) return
      since = reply.cursor
    }
    throw new Error('the pages never end')
  }

  /** The text of everything kept. */
  async kept(): Promise<(string | null)[]> {
    const pages = await Array.fromAsync(this.keptPages())
    return pages.flatMap((page) => page.kept.map(({ value }) => opened(value))).sort()
  }

  /** Sends what the device asks, and lets something else happen just before the service turns to the database for the nth time. */
  async interrupted(device: Device, ask: object, nth: number, meanwhile: () => Promise<unknown>): Promise<Reply> {
    const { epoch, mark } = device
    let turns = 0
    const DB = whenever(this.db, () => ++turns === nth, meanwhile)
    const body = JSON.stringify({ epoch, mark, ...ask })
    const request = new Request(new URL('/v1/sync', this.url), { method: 'POST', headers: await this.headers('/v1/sync', body), body })
    return (await answer(request, { DB, LOGIN: this.login, ...SETTINGS }, Date.now())).json()
  }

  /** Runs the daily job as if it were this moment. */
  tidy(time: number) {
    this.#requests++
    return this.harness.getWorker().scheduled({ cron: '17 3 * * *', scheduledTime: new Date(time) })
  }

  /** What the service logged about the requests that `work` made. A line can arrive after its reply, so this waits for one each. */
  async logged(work: () => Promise<unknown>): Promise<LogLine[]> {
    const before = this.#requests
    await work()
    for (let tries = 0; this.harness.getLogs().length < this.#requests && tries < 100; tries++) await wait(20)
    return this.harness.getLogs().slice(before).map(({ message }) => JSON.parse(message) as LogLine)
  }
}

/** The database, with something that happens first whenever the service runs a batch like this. */
export function whenever(db: D1Database, matches: (statements: number) => boolean, meanwhile: () => Promise<unknown>): D1Database {
  const batch = async (statements: D1PreparedStatement[]) => {
    if (matches(statements.length)) await meanwhile()
    return db.batch(statements)
  }
  return { prepare: (sql: string) => db.prepare(sql), batch } as D1Database
}

/** As much of a device as the service can tell: what it remembers between requests. */
export class Device {
  epoch = ''
  mark = ''
  cursor = 0
  readonly #service: Service

  constructor(service: Service) {
    this.#service = service
  }

  async sync(ask: object): Promise<Reply> {
    const { reply } = await this.#service.post<Reply>('/v1/sync', { epoch: this.epoch, mark: this.mark, ...ask })
    if (reply.status === 'startAgain') Object.assign(this, { epoch: reply.epoch, mark: '', cursor: 0 })
    if (reply.status === 'ok' && Number.parseInt(reply.mark) > (Number.parseInt(this.mark) || 0)) this.mark = reply.mark
    return reply
  }

  edit = (...edits: Edit[]) => this.sync({ edits })
  erase = (...erases: Erase[]) => this.sync({ erases })

  async page(limit?: number): Promise<Reply> {
    const reply = await this.sync({ since: this.cursor, limit })
    if (reply.status === 'ok') this.cursor = reply.cursor
    return reply
  }

  /** Every page of what's new since the last time. */
  async *pages(limit?: number): AsyncGenerator<Reply> {
    for (let pages = 0; pages < 100; pages++) {
      const page = await this.page(limit)
      yield page
      if (!page.more) return
    }
    throw new Error('the pages never end')
  }

  async read(limit?: number): Promise<Item[]> {
    const pages = await Array.fromAsync(this.pages(limit))
    return pages.flatMap((page) => page.items)
  }
}

export const MINUTE = 60_000
export const DAY = 86_400_000
export const newID = randomUUID

/** An edit time this many milliseconds after yesterday's start of the test. */
const start = Date.now() - DAY
export const at = (ms: number, device = 'a') => `${start + ms}-000000-${device.repeat(16)}`

/** Text spelled as a sealed value is, and no shorter than one. It isn't sealed. */
const sealed = (text: string) => `hq1.0a1b2c3d.${Buffer.from(text.padEnd(92)).toString('base64')}`
const opened = (value: string | null) => value && Buffer.from(value.split('.')[2]!, 'base64').toString().trimEnd()
/** As long as a real one, and different for each field and time. */
const signature = (...parts: string[]) => `0a1b2c3d.${createHash('sha256').update(parts.join()).digest('base64')}`

const textIn = (fields: { column: string; value: string | null }[]) =>
  Object.fromEntries(fields.map(({ column, value }) => [column, opened(value)]))

/** An edit to a note: the new text of each field, all typed at one moment, and the time of what it replaced on screen. */
export const edit = (id: string, time: string, texts: Record<string, string | null>, base = ''): Edit => ({
  table: 'sealedNotes',
  id,
  fields: Object.entries(texts).map(([column, text]) => {
    return { column, time, value: text === null ? null : sealed(text), signature: signature(id, column, time), base }
  }),
})

/** An erase by a device that had seen each field at this time. */
export const erase = (id: string, time: string, seen: Record<string, string>): Erase => ({
  table: 'sealedNotes',
  id,
  time,
  seen: JSON.stringify(seen),
  signature: signature(id, time),
})
