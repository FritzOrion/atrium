import assert from 'node:assert/strict'
import { createHash, randomInt } from 'node:crypto'
import { after, beforeEach, describe, test } from 'node:test'
import { MAX_BODY, MAX_OPEN_BODY } from '../src/request.ts'
import { answer, ROUTES } from '../src/service.ts'
import type { ListedDevice } from '../src/login.ts'
import { DeviceKey } from './device-key.ts'
import local from './local.ts'
import { MadeUpPasskey, toSign, type Mistakes } from './passkey.ts'
import { at, edit, erase, MINUTE, newID, Service, whenever, type Reply } from './service.ts'
import { SETTINGS } from './stand-in.ts'
import engine from './worker.ts'

// Who gets in, told by what a device or a stranger sees.

const service = await Service.start()
const HOUR = 60 * MINUTE
let mac: DeviceKey, phone: DeviceKey, passkey: MadeUpPasskey

beforeEach(async () => {
  await service.empty()
  await service.login.batch(['setupCodes', 'passkey', 'devices', 'keyCopy'].map((table) => service.login.prepare(`DELETE FROM ${table}`)))
  mac = await DeviceKey.make()
  phone = await DeviceKey.make()
  passkey = new MadeUpPasskey()
})
after(service.close)

type Answer = [status: number, reply: { error?: string; device?: string; challenge?: string; now?: number }]

/** Asks without signing, as a device does before it's signed in, and as a stranger would. */
async function ask(path: string, body: unknown): Promise<Answer> {
  const response = await service.fetch(path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) })
  return [response.status, (await response.json()) as Answer[1]]
}

/** A new setup code, as the owner's command will make it. */
async function newCode(until = Date.now() + HOUR): Promise<string> {
  const code = Array.from({ length: 16 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[randomInt(32)]).join('')
  await service.login.prepare('INSERT INTO setupCodes VALUES (?, ?, NULL)').bind(createHash('sha256').update(code).digest('hex'), until).run()
  return code
}

async function newChallenge(): Promise<string> {
  const [status, { challenge }] = await ask('/v1/challenge', {})
  assert.equal(status, 200)
  return challenge!
}

type Who = { device?: DeviceKey; kind?: string; passkey?: MadeUpPasskey }

/** What a device sends to set up the service. */
async function setUp(code: string, who: Who = {}, mistakes: Mistakes = {}) {
  const { device = mac, kind = 'mac', passkey: made = passkey } = who
  const challenge = await newChallenge()
  return { challenge, code, device: { key: device.key, kind }, passkey: made.made(toSign(challenge, device, kind), mistakes) }
}

/** What a device sends to sign in. */
async function signIn(who: Who = {}, mistakes: Mistakes = {}) {
  const { device = phone, kind = 'iphone', passkey: used = passkey } = who
  const challenge = await newChallenge()
  return { challenge, device: { key: device.key, kind }, passkey: used.used(toSign(challenge, device, kind), mistakes) }
}

/** The Mac sets up the service, and the iPhone signs in with the passkey it made. */
async function bothSignIn() {
  assert.deepEqual(await ask('/v1/set-up', await setUp(await newCode())), [200, { device: mac.id }])
  assert.deepEqual(await ask('/v1/sign-in', await signIn()), [200, { device: phone.id }])
}

async function listed(asking: DeviceKey, body: object = {}): Promise<ListedDevice[]> {
  const { status, reply } = await service.post<{ devices: ListedDevice[] }>('/v1/devices', body, asking)
  assert.equal(status, 200)
  return reply.devices
}
const ids = async (asking: DeviceKey) => (await listed(asking)).map(({ id }) => id)
/** What a device gets when it checks for changes. */
const check = async (device: DeviceKey) => {
  const { status, reply } = await service.post<Reply & { error?: string }>('/v1/sync', { epoch: '', mark: '', since: 0 }, device)
  return [status, reply.error ?? reply.status]
}
const IN = [200, 'startAgain']
const OUT = [401, 'signedOut']

/** The service with something in between: another moment, or something that happens at the same time. It runs on Node, with the real databases. */
async function askWith(path: string, body: unknown, { now = Date.now(), login = service.login }): Promise<Answer> {
  const init = { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) }
  const response = await answer(new Request(new URL(path, service.url), init), { DB: service.db, LOGIN: login, ...SETTINGS }, now)
  return [response.status, (await response.json()) as Answer[1]]
}

describe('the setup code', () => {
  test('makes the passkey and signs in the first device, and the passkey signs in the next', async () => {
    const before = Date.now()
    await bothSignIn()
    assert.deepEqual([await check(mac), await check(phone)], [IN, IN])
    const devices = await listed(phone)
    assert.deepEqual(devices.map(({ signedInAt, seenAt, ...rest }) => rest), [
      { id: mac.id, kind: 'mac', isThis: false },
      { id: phone.id, kind: 'iphone', isThis: true },
    ])
    for (const { signedInAt, seenAt } of devices) assert.ok(signedInAt >= before && signedInAt <= Date.now() && seenAt === signedInAt)
  })

  test('gets the same answer whether it is made up, used or over an hour old, and nobody gets in', async () => {
    const used = await newCode()
    assert.equal((await ask('/v1/set-up', await setUp(used)))[0], 200)
    const other = { device: phone, kind: 'iphone', passkey: new MadeUpPasskey() }
    for (const code of ['W3RT6YBNC8JV4TAE', used, await newCode(Date.now() - 1)]) {
      assert.deepEqual(await ask('/v1/set-up', await setUp(code, other)), [403, { error: 'wrongCode' }])
    }
    assert.deepEqual(await check(phone), OUT)
    assert.deepEqual(await ids(mac), [mac.id])
    // The owner's passkey is still the one that counts.
    assert.deepEqual(await ask('/v1/sign-in', await signIn(other)), [403, { error: 'wrongPasskey' }])
    assert.equal((await ask('/v1/sign-in', await signIn()))[0], 200)
  })

  test('lets one device in when two use it at the same moment', async () => {
    const code = await newCode()
    const tries = [{ device: mac, passkey }, { device: phone, passkey: new MadeUpPasskey() }]
    const requests = await Promise.all(tries.map((who) => setUp(code, who)))
    const answers = await Promise.all(requests.map((request) => ask('/v1/set-up', request)))
    assert.deepEqual(answers.map(([status]) => status).sort(), [200, 403])
    const winner = answers[0]![0] === 200 ? 0 : 1
    assert.deepEqual(await ids(tries[winner]!.device), [tries[winner]!.device.id])
    assert.deepEqual(await check(tries[1 - winner]!.device), OUT)
    for (const [index, status] of [[winner, 200], [1 - winner, 403]] as const) {
      const device = await DeviceKey.make()
      assert.equal((await ask('/v1/sign-in', await signIn({ device, passkey: tries[index]!.passkey })))[0], status)
    }
  })

  test('works for a request whose answer was lost, and changes nothing the second time', async () => {
    const request = await setUp(await newCode())
    assert.deepEqual(await ask('/v1/set-up', request), [200, { device: mac.id }])
    const before = await listed(mac)
    assert.deepEqual(await ask('/v1/set-up', request), [200, { device: mac.id }])
    assert.deepEqual(await listed(mac), before)
  })

  test('replaces the passkey, and every device stays signed in', async () => {
    const first = await setUp(await newCode())
    assert.equal((await ask('/v1/set-up', first))[0], 200)
    const [stolen, ipad] = [passkey, await DeviceKey.make()]
    passkey = new MadeUpPasskey()
    assert.deepEqual(await ask('/v1/set-up', await setUp(await newCode(), { device: phone, kind: 'iphone' })), [200, { device: phone.id }])
    assert.deepEqual([await check(mac), await check(phone)], [IN, IN])
    // A copy of the first request doesn't bring its passkey back.
    assert.deepEqual(await ask('/v1/set-up', first), [403, { error: 'wrongCode' }])
    assert.deepEqual(await ask('/v1/sign-in', await signIn({ device: ipad, passkey: stolen })), [403, { error: 'wrongPasskey' }])
    assert.deepEqual(await ask('/v1/sign-in', await signIn({ device: ipad })), [200, { device: ipad.id }])
  })

  test('is still good after a passkey that was not', async () => {
    const code = await newCode()
    const mistakes: Record<string, Mistakes> = {
      'made for another site': { origin: 'https://sync.example.org' },
      'made for the domain around it': { origin: 'https://example.com' },
      'of another host': { host: 'example.com' },
      'made without Face ID or Touch ID': { isRecognized: false },
      'used, not made': { type: 'webauthn.get' },
      'that says who made the device': { attests: true },
    }
    const refused = [403, { error: 'wrongPasskey' }]
    for (const [what, mistake] of Object.entries(mistakes)) assert.deepEqual(await ask('/v1/set-up', await setUp(code, {}, mistake)), refused, what)
    const request = await setUp(code)
    const forPhone = { ...request, device: { key: phone.key, kind: 'mac' } }
    const asPhone = { ...request, device: { key: mac.key, kind: 'iphone' } }
    const another = { ...request, passkey: { ...request.passkey, id: new MadeUpPasskey().id } }
    const noise = { ...request, passkey: { ...request.passkey, attestation: 'noise' } }
    for (const changed of [forPhone, asPhone, another, noise]) assert.deepEqual(await ask('/v1/set-up', changed), refused)
    assert.deepEqual(await check(mac), OUT)
    assert.deepEqual(await ask('/v1/set-up', request), [200, { device: mac.id }])
  })
})

describe('signing in', () => {
  test('needs a passkey first', async () => {
    assert.deepEqual(await ask('/v1/sign-in', await signIn()), [409, { error: 'notSetUp' }])
  })

  describe('is refused with', () => {
    const cases: Record<string, () => Promise<unknown>> = {
      'another passkey': () => signIn({ passkey: new MadeUpPasskey() }),
      "another passkey under the owner's ID": () => signIn({ passkey: new MadeUpPasskey(passkey.id) }),
      'a passkey used on another site': () => signIn({}, { origin: 'https://sync.example.org' }),
      'a passkey used on the domain around it': () => signIn({}, { origin: 'https://example.com' }),
      'a passkey of another host': () => signIn({}, { host: 'example.com' }),
      'a passkey used without Face ID or Touch ID': () => signIn({}, { isRecognized: false }),
      'a passkey that was made, not used': () => signIn({}, { type: 'webauthn.create' }),
      'what the passkey signed for another device': async () => ({ ...(await signIn({ device: mac })), device: { key: phone.key, kind: 'iphone' } }),
      'what the passkey signed for another kind of device': async () => ({ ...(await signIn()), device: { key: phone.key, kind: 'ipad' } }),
      'what the passkey signed for another challenge': async () => ({ ...(await signIn()), challenge: await newChallenge() }),
      'a signature that is noise': async () => {
        const request = await signIn()
        return { ...request, passkey: { ...request.passkey, signature: 'noise' } }
      },
    }
    for (const [what, request] of Object.entries(cases)) {
      test(what, async () => {
        assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
        assert.deepEqual(await ask('/v1/sign-in', await request()), [403, { error: 'wrongPasskey' }])
        assert.deepEqual(await check(phone), OUT)
        assert.deepEqual(await ids(mac), [mac.id])
      })
    }
  })

  test('works for a request whose answer was lost, and a copy of it lets nobody else in', async () => {
    assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
    const request = await signIn()
    assert.deepEqual(await ask('/v1/sign-in', request), [200, { device: phone.id }])
    const before = await listed(mac)
    assert.deepEqual(await ask('/v1/sign-in', request), [200, { device: phone.id }])
    assert.deepEqual(await listed(mac), before)
  })

  test('takes at most five minutes', async (t) => {
    t.mock.method(console, 'log', () => {})
    assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
    const asked = Date.now()
    const request = await signIn()
    const inTime = Number(request.challenge.slice(0, 13))
    assert.ok(inTime - asked >= 5 * MINUTE && inTime - asked < 5 * MINUTE + 5000)
    assert.deepEqual(await askWith('/v1/sign-in', request, { now: inTime + 1 }), [410, { error: 'tooLate' }])
    assert.deepEqual(await check(phone), OUT)
    assert.deepEqual(await askWith('/v1/sign-in', request, { now: inTime }), [200, { device: phone.id }])
    const code = await newCode()
    const late = await setUp(code)
    assert.deepEqual(await askWith('/v1/set-up', late, { now: Number(late.challenge.slice(0, 13)) + 1 }), [410, { error: 'tooLate' }])
  })

  test('refuses a challenge that the service never made, and one that was given more time', async () => {
    assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
    const [until, random, signature] = (await newChallenge()).split('.')
    const madeUp = `${until}.${random}.${'0'.repeat(64)}`
    const longer = `${Number(until) + HOUR}.${random}.${signature}`
    for (const challenge of [madeUp, longer]) {
      const request = { challenge, device: { key: phone.key, kind: 'iphone' }, passkey: passkey.used(toSign(challenge, phone, 'iphone')) }
      assert.deepEqual(await ask('/v1/sign-in', request), [410, { error: 'tooLate' }])
    }
    assert.deepEqual(await check(phone), OUT)
  })

  test('is refused if a new passkey replaced this one at the same moment', async (t) => {
    t.mock.method(console, 'log', () => {})
    assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
    const [request, replacing] = [await signIn(), await setUp(await newCode(), { passkey: new MadeUpPasskey() })]
    let batches = 0
    const login = whenever(service.login, () => ++batches === 2, () => ask('/v1/set-up', replacing))
    assert.deepEqual(await askWith('/v1/sign-in', request, { login }), [403, { error: 'wrongPasskey' }])
    assert.deepEqual(await check(phone), OUT)
  })
})

describe('what a stranger can send', () => {
  test('has rules for each part, and a mistake in one refuses the request', async () => {
    const good = await setUp(await newCode())
    const offCurve = Buffer.from(mac.key, 'base64url')
    offCurve[64]! ^= 1
    // The last letter holds 2 bits that mean nothing, so this is the same key spelled another way.
    const spelledAgain = mac.key.slice(0, -1) + String.fromCharCode(mac.key.charCodeAt(86) + 1)
    const device = (change: object) => ({ device: { ...good.device, ...change } })
    const cases: [code: string, changes: object[]][] = [
      ['badChallenge', [undefined, '', 5, `${good.challenge}0`, good.challenge.toUpperCase()].map((challenge) => ({ challenge }))],
      ['badCode', [undefined, '', 'W3RT', 'W3RT 6YBN C8JV 4TAE', 'w3rt6ybnc8jv4tae', 'U'.repeat(16)].map((code) => ({ code }))],
      ['badDevice', [undefined, null, 'mac', []].map((device) => ({ device }))],
      ['badKey', [undefined, '', mac.id, offCurve.toString('base64url'), spelledAgain, `${mac.key}A`].map((key) => device({ key }))],
      ['badKind', [undefined, '', 'watch', "The owner's Mac"].map((kind) => device({ kind }))],
      ['badPasskey', [undefined, {}, { ...good.passkey, id: '' }, { ...good.passkey, clientData: '{}' }, { ...good.passkey, attestation: 5 }].map((passkey) => ({ passkey }))],
    ]
    for (const [code, changes] of cases) {
      for (const change of changes) assert.deepEqual(await ask('/v1/set-up', { ...good, ...change }), [400, { error: code }], JSON.stringify(change))
    }
    assert.equal((await ask('/v1/set-up', good))[0], 200)
    const signingIn = await signIn()
    for (const [code, change] of [
      ['badChallenge', { challenge: 'x' }],
      ['badKey', { device: { key: 'x', kind: 'mac' } }],
      ['badPasskey', { passkey: { ...signingIn.passkey, authenticatorData: 'a b' } }],
      ['badPasskey', { passkey: { ...signingIn.passkey, signature: undefined } }],
    ] as const) {
      assert.deepEqual(await ask('/v1/sign-in', { ...signingIn, ...change }), [400, { error: code }])
    }
  })

  test('is small, and a challenge writes nothing', async () => {
    for (const [path, route] of Object.entries(ROUTES)) {
      if (route.for !== 'anyone' || route.method === 'GET') continue
      assert.deepEqual(await ask(path, { padding: 'x'.repeat(MAX_OPEN_BODY) }), [413, { error: 'tooLarge' }], path)
    }
    // A real request is far from that limit.
    assert.ok(JSON.stringify(await setUp(await newCode())).length < 2000)
    assert.ok(JSON.stringify(await signIn()).length < 2000)
    const lines = await service.logged(newChallenge)
    assert.deepEqual(lines.map(({ code, written }) => [code, written]), [['ok', 0]])
  })
})

test('Apple finds the app that may use the passkeys', async () => {
  const response = await service.fetch('/.well-known/apple-app-site-association')
  assert.deepEqual([response.status, response.headers.get('content-type')], [200, 'application/json'])
  assert.deepEqual(await response.json(), { webcredentials: { apps: ['ABCDE12345.com.example.atrium'] } })
})

/** The only routes that answer someone who isn't signed in. Every other one in the table must refuse them, whatever it says of itself. */
const OPEN = ['/.well-known/apple-app-site-association', '/v1/challenge', '/v1/set-up', '/v1/sign-in']

test('only four routes answer a stranger', () => {
  const open = Object.entries(ROUTES).filter(([, route]) => route.for !== 'device')
  assert.deepEqual(open.map(([path]) => path), OPEN)
  // @ts-expect-error A route that doesn't say who may ask doesn't compile.
  void ({ answer: async () => ({ reply: {}, code: 'ok', items: 0 }) } satisfies (typeof ROUTES)[string])
})

describe('a request that a device must sign', () => {
  const signed = Object.keys(ROUTES).filter((path) => !OPEN.includes(path))
  const send = async (path: string, body: string, authorization?: string): Promise<Answer> => {
    const headers = { 'content-type': 'application/json', ...(authorization !== undefined && { authorization }) }
    const response = await service.fetch(path, { method: 'POST', headers, body })
    return [response.status, (await response.json()) as Answer[1]]
  }

  for (const path of signed) {
    test(`${path} refuses everyone but a device that signed this request, just now`, async () => {
      await bothSignIn()
      await listed(mac, { remove: phone.id })
      const [now, body, stranger] = [Date.now(), '{}', await DeviceKey.make()]
      const good = await mac.authorization(path, body, now)
      const signature = good.split('.')[2]!
      const badTime = (minutes: number) => mac.authorization(path, body, now + minutes * MINUTE)
      const refused: [what: string, code: string, body: string, authorization?: string][] = [
        ['no sign-in', 'signedOut', body],
        ['an empty one', 'signedOut', body, ''],
        ['one spelled wrong', 'signedOut', body, good.replace('Atrium', 'Bearer')],
        ['only an ID', 'signedOut', body, `Atrium ${mac.id}`],
        ['a stranger', 'signedOut', body, await stranger.authorization(path, body, now)],
        ['a removed device', 'signedOut', body, await phone.authorization(path, body, now)],
        ["a stranger under a device's ID", 'wrongSignature', body, (await stranger.authorization(path, body, now)).replace(stranger.id, mac.id)],
        ['noise for a signature', 'wrongSignature', body, good.replace(signature, 'A'.repeat(86))],
        ['a changed body', 'wrongSignature', '{ }', good],
        ['a changed path', 'wrongSignature', body, await mac.authorization(signed.find((other) => other !== path)!, body, now)],
        ['a request to another host', 'wrongSignature', body, await mac.authorization(path, body, now, 'sync.example.org')],
        ['a changed time', 'wrongSignature', body, good.replace(`${now}`, `${now + 1}`)],
        ['a request from 11 minutes ago', 'badClock', body, await badTime(-11)],
        ['a request from 11 minutes ahead', 'badClock', body, await badTime(11)],
      ]
      for (const [what, code, body, authorization] of refused) {
        const [status, { error, now: serviceTime, ...rest }] = await send(path, body, authorization)
        assert.deepEqual([status, error, rest], [401, code, {}], what)
        // The device needs the service's time to tell the owner what's wrong.
        assert.ok(code === 'badClock' ? Math.abs(serviceTime! - Date.now()) < 5000 : serviceTime === undefined, what)
      }
      for (const authorization of [good, await badTime(-9), await badTime(9)]) assert.notEqual((await send(path, body, authorization))[0], 401)
    })
  }

  test("is judged in an order that tells a stranger nothing and never reads a stranger's body", async (t) => {
    t.mock.method(console, 'log', () => {})
    await bothSignIn()
    const long = JSON.stringify('x'.repeat(MAX_BODY))
    const stranger = await DeviceKey.make()
    const old = Date.now() - HOUR
    for (const [device, isKnown, code] of [[stranger, false, 'signedOut'], [mac, true, 'tooLarge']] as const) {
      const authorization = await device.authorization('/v1/sync', long, old)
      const init = { method: 'POST', headers: { 'content-type': 'application/json', authorization }, body: long }
      const request = new Request(new URL('/v1/sync', service.url), init)
      const response = await answer(request, { DB: service.db, LOGIN: service.login, ...SETTINGS }, Date.now())
      assert.deepEqual([((await response.json()) as Answer[1]).error, request.bodyUsed], [code, isKnown])
    }
    // Only the device itself hears that its clock is off.
    assert.equal((await send('/v1/sync', '{ }', await mac.authorization('/v1/sync', '{}', old)))[1].error, 'wrongSignature')
  })

  test('writes when the device was seen at most every ten minutes', async () => {
    await bothSignIn()
    const written = async () => (await service.logged(() => check(phone))).map((line) => line.written)
    assert.deepEqual(await written(), [0])
    const earlier = Date.now() - 11 * MINUTE
    await service.login.prepare('UPDATE devices SET seenAt = ?').bind(earlier).run()
    assert.deepEqual([await written(), await written()], [[1], [0]])
    const seen = new Map((await listed(phone)).map((device) => [device.id, device.seenAt]))
    assert.ok(seen.get(mac.id) === earlier && Date.now() - seen.get(phone.id)! < 5000)
  })
})

describe('a device that was removed', () => {
  test('is refused from then on, and is gone from the list', async () => {
    await bothSignIn()
    for (let times = 0; times < 2; times++) assert.deepEqual((await listed(mac, { remove: phone.id })).map(({ id }) => id), [mac.id])
    assert.deepEqual([await check(phone), await check(mac)], [OUT, IN])
  })

  test('can never sign in with that key again, and can with a new one', async () => {
    assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
    const earlier = await signIn()
    assert.equal((await ask('/v1/sign-in', earlier))[0], 200)
    await listed(mac, { remove: phone.id })
    const code = await newCode()
    assert.deepEqual(await ask('/v1/sign-in', earlier), [401, { error: 'signedOut' }])
    assert.deepEqual(await ask('/v1/sign-in', await signIn()), [401, { error: 'signedOut' }])
    assert.deepEqual(await ask('/v1/set-up', await setUp(code, { device: phone, kind: 'iphone' })), [401, { error: 'signedOut' }])
    assert.deepEqual(await check(phone), OUT)
    const newKey = await DeviceKey.make()
    assert.deepEqual(await ask('/v1/sign-in', await signIn({ device: newKey })), [200, { device: newKey.id }])
    // Its try didn't use up the code, nor change the passkey.
    assert.deepEqual(await ask('/v1/set-up', await setUp(code, { device: await DeviceKey.make() })).then(([status]) => status), 200)
  })

  test('can be the one that asks, to sign out', async () => {
    await bothSignIn()
    assert.deepEqual((await listed(phone, { remove: phone.id })).map(({ id }) => id), [mac.id])
    assert.deepEqual([await check(phone), await check(mac)], [OUT, IN])
  })

  test('has to be named by its ID', async () => {
    await bothSignIn()
    for (const remove of [null, '', 'mac', phone.key, [phone.id]]) {
      assert.deepEqual(await service.post('/v1/devices', { remove }, mac), { status: 400, reply: { error: 'badDevice' } })
    }
    assert.deepEqual(await ids(mac), [mac.id, phone.id])
    assert.deepEqual((await listed(mac, { remove: '0'.repeat(64) })).length, 2)
  })
})

describe('the locked copy of the key', () => {
  const COPY = { text: 'hqr1.0a1b2c3d.QUJD', madeAt: 1_798_000_000_000 }
  const LATER = { text: 'hqr1.0a1b2c3d+4e5f6a7b.REVG', madeAt: 1_798_000_000_001 }
  const keyCopy = async (body: object = {}, device = mac) => (await service.post('/v1/key-copy', body, device)).reply
  beforeEach(bothSignIn)

  test('reaches every device, and replaces only the copy that its sender had seen', async () => {
    assert.deepEqual(await keyCopy(), { copy: null, isEmpty: true })
    assert.deepEqual(await keyCopy({ put: COPY, replaces: null }), { copy: COPY, isEmpty: true })
    // The iPhone thought there was none, so it hears of the Mac's instead.
    assert.deepEqual(await keyCopy({ put: LATER, replaces: null }, phone), { copy: COPY, isEmpty: true })
    assert.deepEqual(await keyCopy({ put: LATER, replaces: COPY.text }, phone), { copy: LATER, isEmpty: true })
    // Sent again because the answer was lost, or late.
    assert.deepEqual(await keyCopy({ put: LATER, replaces: COPY.text }, phone), { copy: LATER, isEmpty: true })
    assert.deepEqual(await keyCopy({ put: COPY, replaces: null }), { copy: LATER, isEmpty: true })
    assert.deepEqual(await keyCopy(), { copy: LATER, isEmpty: true })
  })

  test('has only one that wins when two devices make one at the same moment', async () => {
    const answers = await Promise.all([keyCopy({ put: COPY, replaces: null }), keyCopy({ put: LATER, replaces: null }, phone)])
    assert.deepEqual(answers[0], answers[1])
  })

  test('comes with whether anything was ever synced', async () => {
    const id = newID()
    const { reply } = await service.post<Reply>('/v1/sync', { epoch: '', mark: '', since: 0 }, mac)
    const push = (ask: object) => service.post<Reply>('/v1/sync', { epoch: reply.epoch, mark: '', ...ask }, mac)
    assert.equal((await push({ edits: [edit(id, at(1), { title: 'Trip' })] })).reply.status, 'ok')
    assert.deepEqual(await keyCopy({}, phone), { copy: null, isEmpty: false })
    await push({ erases: [erase(id, at(2), { title: at(1) })] })
    assert.deepEqual(await keyCopy({}, phone), { copy: null, isEmpty: false })
  })

  test('has to be locked, and say when it was made and what it replaces', async () => {
    const [text, madeAt] = [COPY.text, COPY.madeAt]
    const bad = [null, {}, { text }, { madeAt }, { text: 'my key', madeAt }, { text: 'hq1.x.QUJD', madeAt }, { text, madeAt: -1 }, { text, madeAt: '1' }]
    for (const put of bad) assert.deepEqual(await keyCopy({ put, replaces: null }), { error: 'badCopy' }, JSON.stringify(put))
    for (const replaces of [undefined, '', 5, 'my key']) assert.deepEqual(await keyCopy({ put: COPY, replaces }), { error: 'badCopy' })
    assert.deepEqual(await keyCopy(), { copy: null, isEmpty: true })
  })
})

test('putting the data back in time changes nothing about who is signed in, nor the locked copy', async () => {
  const COPY = { text: 'hqr1.0a1b2c3d.QUJD', madeAt: 1 }
  const before = await service.copy()
  await bothSignIn()
  await listed(mac, { remove: phone.id })
  await service.post('/v1/key-copy', { put: COPY, replaces: null }, mac)
  const devices = await listed(mac)
  await service.rewind(before)
  assert.deepEqual(await listed(mac), devices)
  assert.deepEqual([await check(mac), await check(phone)], [IN, OUT])
  assert.deepEqual((await service.post('/v1/key-copy', {}, mac)).reply, { copy: COPY, isEmpty: true })
})

test('the daily job clears the setup codes that ended, and leaves the rest of the login alone', async () => {
  await bothSignIn()
  const now = Date.now()
  const [ended, good] = [await newCode(now + MINUTE), await newCode(now + HOUR)]
  const codes = async () => (await service.login.prepare('SELECT hash FROM setupCodes').all<{ hash: string }>()).results.map(({ hash }) => hash)
  const hash = (code: string) => createHash('sha256').update(code).digest('hex')
  await service.tidy(now + MINUTE)
  assert.ok((await codes()).includes(hash(ended)))
  await service.tidy(now + MINUTE + 1)
  assert.ok(!(await codes()).includes(hash(ended)) && (await codes()).includes(hash(good)))
  assert.deepEqual([await check(mac), await check(phone)], [IN, IN])
  assert.equal((await ask('/v1/set-up', await setUp(good)))[0], 200)
})

test('the log says what happened, with no ID, key, code or challenge', async () => {
  const code = await newCode()
  const COPY = { text: 'hqr1.0a1b2c3d.QUJD', madeAt: 1 }
  const settingUp = await setUp(code)
  const signingIn = await signIn()
  const authorization = await mac.authorization('/v1/devices', '{ }', Date.now())
  const lines = await service.logged(async () => {
    await ask('/v1/set-up', settingUp)
    await ask('/v1/sign-in', signingIn)
    await ask('/v1/sign-in', { ...signingIn, passkey: { ...signingIn.passkey, signature: 'noise' } })
    await service.post('/v1/key-copy', { put: COPY, replaces: null }, mac)
    await service.fetch('/v1/devices', { method: 'POST', headers: { 'content-type': 'application/json', authorization }, body: '{}' })
    await listed(mac, { remove: phone.id })
    await check(phone)
  })
  assert.deepEqual(lines.map(({ route, status, code, items }) => [route, status, code, items]), [
    ['/v1/set-up', 200, 'ok', 0],
    ['/v1/sign-in', 200, 'ok', 0],
    ['/v1/sign-in', 403, 'wrongPasskey', 0],
    ['/v1/key-copy', 200, 'ok', 0],
    ['/v1/devices', 401, 'wrongSignature', 0],
    ['/v1/devices', 200, 'ok', 1],
    ['/v1/sync', 401, 'signedOut', 0],
  ])
  const log = JSON.stringify(service.harness.getLogs())
  const secrets = [mac.id, mac.key, phone.id, phone.key, passkey.id, code, createHash('sha256').update(code).digest('hex'), COPY.text]
  for (const text of [...secrets, settingUp.challenge, settingUp.passkey.attestation, signingIn.passkey.signature, authorization.split('.')[2]!]) {
    assert.ok(!log.includes(text), text)
  }
})

test('what runs without a sign-in answers only on this Mac, and only when it is told to', async () => {
  const databases = { DB: service.db, LOGIN: service.login, DB0: service.db, LOGIN0: service.login }
  const status = async (worker: object, request: Request, env: object) =>
    (await (worker as { fetch(request: Request, env: object): Promise<Response> }).fetch(request, env)).status
  for (const [host, ATRIUM_LOCAL_ONLY] of [['sync.example.com', 'yes'], ['localhost.example.com', 'yes'], ['localhost', undefined], ['localhost', 'no']] as const) {
    const request = (path: string) => new Request(`https://${host}${path}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{}' })
    const env = { ...databases, ...(ATRIUM_LOCAL_ONLY && { ATRIUM_LOCAL_ONLY }) }
    assert.equal(await status(local, request('/v1/devices'), env), 404)
    assert.equal(await status(engine, request(`/0/${Date.now()}/v1/devices`), env), 404)
    assert.equal(await status(engine, request(`/0/online/${Date.now()}/v1/challenge`), env), 404)
    assert.equal(await status(engine, request('/0/test/stored'), env), 404)
  }
})
