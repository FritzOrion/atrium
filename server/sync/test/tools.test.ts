import assert from 'node:assert/strict'
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, describe, test } from 'node:test'
import { unstable_readConfig } from 'wrangler'
import { answer, ROUTES, type Env } from '../src/service.ts'
import { onlineConfig, settingsIn, Stop, wrangler as realWrangler, type Wrangler } from '../tools/cloudflare.ts'
import { prepare } from '../tools/deploy.ts'
import { newSetupCode } from '../tools/setup-code.ts'
import { problems } from '../tools/stranger.ts'
import { deployInTerminal, type Account } from './cloudflare.ts'
import { DeviceKey } from './device-key.ts'
import { Service } from './service.ts'
import { answerAnyone, SETTINGS } from './stand-in.ts'

// The commands for the service that's online, without an account. Every value here is made up.

const service = await Service.start()
after(service.close)

const HERE = { host: SETTINGS.ATRIUM_SYNC_HOST, app: SETTINGS.ATRIUM_APP_ID }
const databases = { DB: service.db, LOGIN: service.login }
const online = (env: Partial<Env> = {}) => (request: Request) => answer(request, { ...databases, ...SETTINGS, ...env }, Date.now)
const saved = (config: string) => {
  const path = join(mkdtempSync(join(tmpdir(), 'atrium-sync-config-')), 'wrangler.toml')
  writeFileSync(path, config)
  return path
}

describe('the check from outside', () => {
  test('finds nothing wrong with the service as it is, and changes nothing there', async () => {
    const tables = ['login', 'setupCodes', 'passkey', 'devices', 'keyCopies']
    const everything = async () => [
      await service.copy(),
      await Promise.all(tables.map(async (table) => (await service.login.prepare(`SELECT * FROM ${table}`).all()).results)),
    ]
    const before = await everything()
    assert.deepEqual(await problems(HERE, online()), [])
    assert.deepEqual(await everything(), before)
  })

  test('asks every route', async () => {
    const asked = new Set<string>()
    await problems(HERE, (request) => {
      asked.add(new URL(request.url).pathname)
      return online()(request)
    })
    assert.deepEqual([...asked].sort(), ['/', ...Object.keys(ROUTES)].sort())
  })

  test('notices a service that answers someone who never signed in, on every route', async () => {
    const found = await problems(HERE, (request) => answerAnyone(request, databases, Date.now))
    for (const path of ['/v1/sync', '/v1/kept', '/v1/devices', '/v1/key-copy']) {
      assert.equal(found.filter((problem) => problem.startsWith(`${path},`)).length, 2, path)
    }
  })

  const app = 'ZZZZZ99999.com.example.other'
  const letsIn = (path: string) => async (request: Request) =>
    request.url.endsWith(path) ? Response.json({ device: '0'.repeat(64) }) : online()(request)
  const wrong: [what: string, send: (request: Request) => Promise<Response>, path: RegExp][] = [
    ['another app', online({ ATRIUM_APP_ID: app }), /^\/\.well-known.*ZZZZZ99999/],
    ['another host', online({ ATRIUM_SYNC_HOST: 'other.example.com' }), /^\/,.*got 404 .*other\.example\.com/],
    ['no settings', online({ ATRIUM_SYNC_HOST: '' }), /503 .*notReady/],
    ['a sign-in that lets anyone in', letsIn('/v1/sign-in'), /^\/v1\/sign-in,.*got 200/],
    ['a set-up that lets anyone in', letsIn('/v1/set-up'), /^\/v1\/set-up,.*got 200/],
    ['a login without its tables', online({ LOGIN: service.db }), /^\/v1\/challenge.*500/],
    ['a page that is not the service', async () => new Response('<h1>Soon</h1>', { headers: { 'content-type': 'text/html' } }), /200 and no JSON/],
    // Apple doesn't follow one, though a browser would find the right file behind it.
    ['a redirect', async (request) => request.redirect === 'manual' ? Response.redirect(`${request.url}/`) : online()(request), /^\/\.well-known.*302/],
    ['nothing there', async () => { throw new TypeError('fetch failed', { cause: new Error('getaddrinfo ENOTFOUND') }) }, /^sync\.example\.com didn't answer: getaddrinfo ENOTFOUND$/],
  ]
  for (const [what, send, problem] of wrong) {
    test(`notices ${what}`, async () => {
      const found = await problems(HERE, send)
      assert(found.some((text) => problem.test(text)), found.join('\n'))
    })
  }
})

describe('a setup code from the command', () => {
  const add = async () => {
    const { code, sql } = newSetupCode()
    assert(!sql.includes(code))
    await service.login.batch(sql.split('; ').map((statement) => service.login.prepare(statement)))
    return code
  }
  const isGood = async (code: string, now = Date.now()) => {
    const { id } = await DeviceKey.make()
    const body = JSON.stringify({ device: id, code })
    const request = new Request('https://sync.example.com/v1/challenge', { method: 'POST', headers: { 'content-type': 'application/json' }, body })
    return (await answer(request, { ...databases, ...SETTINGS }, () => now)).status === 200
  }

  test('works for an hour, and ends the earlier one that nobody used', async () => {
    const first = await add()
    assert.match(first, /^[0-9A-HJKMNP-TV-Z]{16}$/)
    assert(await isGood(first))
    const second = await add()
    assert.notEqual(second, first)
    assert(!(await isGood(first)))
    assert(await isGood(second, Date.now() + 59 * 60_000))
    assert(!(await isGood(second, Date.now() + 61 * 60_000)))
  })

  test('leaves the code that made the passkey, for the device that never heard that it worked', async () => {
    await service.login.prepare(`INSERT INTO setupCodes VALUES ('used', 0, 'a device')`).run()
    await add()
    assert(await service.login.prepare(`SELECT 1 FROM setupCodes WHERE hash = 'used'`).first())
  })
})

describe('the deploy', () => {
  /** Stands in for Wrangler and the account, which holds these databases. */
  function account(...names: string[]) {
    const [there, done] = [new Map(names.map((name) => [name, `id-of-${name}`])), [] as string[]]
    // Another project's database is none of our business.
    there.set('other', 'id-of-other')
    const wrangler: Wrangler = async (...args) => {
      const [, verb, name = ''] = args
      if (verb === 'list') return JSON.stringify([...there].map(([name, uuid]) => ({ uuid, name, version: 'production' })))
      if (verb === 'create') there.set(name, `id-of-${name}`)
      done.push([verb, name, args.at(-1)!.split('/').at(-1)].join(' '))
      return ''
    }
    return { wrangler, done }
  }
  const TABLES = ['execute atrium-sync schema.sql', 'execute atrium-sync-login schema-login.sql']

  test('makes both databases the first time, and then their tables', async () => {
    const { wrangler, done } = account()
    await prepare(HERE, true, wrangler, saved)
    assert.deepEqual(done, ['create atrium-sync atrium-sync', 'create atrium-sync-login atrium-sync-login', ...TABLES])
  })

  test('goes on where a first time stopped', async () => {
    const { wrangler, done } = account('atrium-sync')
    await prepare(HERE, true, wrangler, saved)
    assert.deepEqual(done, ['create atrium-sync-login atrium-sync-login', ...TABLES])
  })

  test('makes none later, and touches nothing if one is missing', async () => {
    const both = account('atrium-sync', 'atrium-sync-login')
    await prepare(HERE, false, both.wrangler, saved)
    assert.deepEqual(both.done, TABLES)
    const one = account('atrium-sync')
    await assert.rejects(prepare(HERE, false, one.wrangler, saved), (error) => error instanceof Stop && /no database called atrium-sync-login\./.test(error.message))
    assert.deepEqual(one.done, [])
  })

  test('puts the service at its host alone, with the right databases, and keeps no addresses in the log', async () => {
    const config = saved(onlineConfig(HERE, new Map([['atrium-sync', 'id-1'], ['atrium-sync-login', 'id-2']])))
    const { routes, workers_dev, preview_urls, d1_databases, vars, observability, triggers } = unstable_readConfig({ config })
    assert.equal(JSON.stringify(routes), '[{"pattern":"sync.example.com","custom_domain":true}]')
    assert.deepEqual([workers_dev, preview_urls], [false, false])
    assert.deepEqual(d1_databases.map(({ binding, database_name, database_id }) => [binding, database_name, database_id]), [
      ['DB', 'atrium-sync', 'id-1'], ['LOGIN', 'atrium-sync-login', 'id-2'],
    ])
    assert.deepEqual({ ...vars }, SETTINGS)
    assert.equal(observability?.logs?.invocation_logs, false)
    assert.deepEqual(triggers.crons, ['17 3 * * *'])
    // Wrangler builds it as it would for a deploy, and sends nothing.
    assert.match(await realWrangler('deploy', '--dry-run', '--config', config), /--dry-run: exiting now/)
  })
})

// The real Wrangler, in a terminal of its own, with a stand-in for Cloudflare.
describe('putting it online from a terminal', { concurrency: true }, () => {
  const deploy = async (answer: 'yes' | 'no', account: Account = {}, CI?: string) => {
    const config = saved(onlineConfig(HERE, new Map([['atrium-sync', 'id-1'], ['atrium-sync-login', 'id-2']])))
    const { said, requests } = await deployInTerminal(config, answer, account, CI)
    const sent = (what: string) => requests.find((request) => request.what === `${what.split(' ')[0]} scripts/atrium-sync/${what.split(' ')[1]}`)?.body
    return { said, version: sent('POST deployments'), address: sent('PUT domains/records') }
  }

  test('works, and takes over nothing', async () => {
    const { said, version, address } = await deploy('no')
    assert.match(said, /It went online\./)
    assert.match(version!, /a test/)
    assert.match(address!, /"override_existing_dns_record":false,"origins":\[\{"hostname":"sync\.example\.com"\}\]/)
  })

  // Some editors set `CI` in their terminals, and Wrangler then says yes by itself.
  for (const CI of [undefined, '1']) {
    test(`leaves an address that's in use alone if the owner says no${CI ? ', also with CI set' : ''}`, async () => {
      const { said, version, address } = await deploy('no', { address: 'in use' }, CI)
      assert.match(said, /The new version may be online all the same/)
      assert(!said.includes('It went online.'))
      assert(version)
      assert.equal(address, undefined)
    })
  }

  test("takes over an address that's in use if the owner says yes", async () => {
    const { said, address } = await deploy('yes', { address: 'in use' })
    assert.match(said, /It went online\./)
    assert.match(address!, /"override_existing_dns_record":true/)
  })

  test("says that nothing went online if the owner says no to the whole deploy", async () => {
    const { said, version } = await deploy('no', { wasEditedElsewhere: true })
    assert.match(said, /Nothing went online\./)
    assert.equal(version, undefined)
  })
})

describe('the settings, which are those of the app', () => {
  const build = {
    ATRIUM_SYNC_HOST: 'sync.example.com', DEVELOPMENT_TEAM: 'ABCDE12345', PRODUCT_BUNDLE_IDENTIFIER: 'com.example.atrium',
    CODE_SIGN_ENTITLEMENTS: 'App/Atrium/Support/AtriumSync.entitlements',
  }
  test('name the host and the app', () => assert.deepEqual(settingsIn(build), HERE))

  const wrong: [what: string, change: Partial<typeof build>, why: RegExp][] = [
    ['no host', { ATRIUM_SYNC_HOST: '' }, /Set ATRIUM_SYNC_HOST/],
    ['a host with https', { ATRIUM_SYNC_HOST: 'https://sync.example.com' }, /no https/],
    ['a host in capitals', { ATRIUM_SYNC_HOST: 'Sync.example.com' }, /no capitals/],
    ['no team', { DEVELOPMENT_TEAM: '' }, /10 characters/],
    ["an app that doesn't claim the passkeys", { CODE_SIGN_ENTITLEMENTS: 'App/Atrium/Support/Atrium.entitlements' }, /wouldn't claim/],
  ]
  for (const [what, change, why] of wrong) {
    test(`stop at ${what}`, () => assert.throws(() => settingsIn({ ...build, ...change }), (error) => error instanceof Stop && why.test(error.message)))
  }
})
