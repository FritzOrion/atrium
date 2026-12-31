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
  await service.login.batch(['setupCodes', 'passkey', 'devices', 'keyCopies'].map((table) => service.login.prepare(`DELETE FROM ${table}`)))
  mac = await DeviceKey.make()
  phone = await DeviceKey.make()
  passkey = new MadeUpPasskey()
})
after(service.close)

type Answer = [status: number, reply: { error?: string; device?: string; challenge?: string; passkey?: string; now?: number; removedBy?: string }]

/** Asks without signing, as a device does before it's signed in, and as a stranger would. */
async function ask(path: string, body: unknown): Promise<Answer> {
  const response = await service.fetch(path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) })
  return [response.status, (await response.json()) as Answer[1]]
}

const sha256 = (text: string) => createHash('sha256').update(text).digest('hex')

/** A new setup code, as the owner's command will make it. */
async function newCode(until = Date.now() + HOUR): Promise<string> {
  const code = Array.from({ length: 16 }, () => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[randomInt(32)]).join('')
  await service.login.prepare('INSERT INTO setupCodes VALUES (?, ?, NULL)').bind(sha256(code), until).run()
  return code
}

/** Something to sign. Any good code gets one, also before there's a passkey. */
async function newChallenge(): Promise<string> {
  const code = await newCode()
  const [status, { challenge }] = await ask('/v1/challenge', { code, device: sha256(newID()) })
  assert.equal(status, 200)
  await service.login.prepare('DELETE FROM setupCodes WHERE hash = ?').bind(sha256(code)).run()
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
const REMOVED = [401, { error: 'signedOut', removedBy: 'another' }]

/**
 * The answer to a request that its sender holds open: the last letter comes `later`, in ms, and `meanwhile` something happens.
 * The service reads a body only once it has looked up the device that sends it.
 */
async function askSlowly(path: string, body: object, later: number, meanwhile: () => Promise<unknown>, device?: DeviceKey): Promise<Answer> {
  const [text, sent] = [JSON.stringify(body), Date.now()]
  const headers = { 'content-type': 'application/json', ...(device && { authorization: await device.authorization(path, text, sent) }) }
  const parts = [text.slice(0, -1), text.slice(-1)]
  let now = sent
  const pull = async (controller: ReadableStreamDefaultController) => {
    if (parts.length === 1) {
      await meanwhile()
      now += later
    }
    controller.enqueue(new TextEncoder().encode(parts.shift()))
    if (parts.length === 0) controller.close()
  }
  const init = { method: 'POST', headers, body: new ReadableStream({ pull }, { highWaterMark: 0 }), duplex: 'half' }
  const response = await answer(new Request(new URL(path, service.url), init), { DB: service.db, LOGIN: service.login, ...SETTINGS }, () => now)
  return [response.status, (await response.json()) as Answer[1]]
}

/** The service with something in between: another moment, or something that happens at the same time. It runs on Node, with the real databases. */
async function askWith(path: string, body: unknown, { now = Date.now(), login = service.login }): Promise<Answer> {
  const init = { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) }
  const response = await answer(new Request(new URL(path, service.url), init), { DB: service.db, LOGIN: login, ...SETTINGS }, () => now)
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

  test('is checked before the owner makes a passkey for it, and that uses nothing up', async () => {
    const [code, used] = [await newCode(), await newCode()]
    assert.equal((await ask('/v1/set-up', await setUp(used)))[0], 200)
    const device = phone.id
    for (const _ of [1, 2]) assert.equal((await ask('/v1/challenge', { code, device }))[0], 200)
    for (const wrong of ['W3RT6YBNC8JV4TAE', used, await newCode(Date.now() - 1)]) {
      assert.deepEqual(await ask('/v1/challenge', { code: wrong, device }), [403, { error: 'wrongCode' }])
    }
    for (const wrong of ['', 'w3rt', null, 5]) assert.deepEqual(await ask('/v1/challenge', { code: wrong, device }), [400, { error: 'badCode' }])
    assert.equal((await ask('/v1/set-up', await setUp(code, { device: phone })))[0], 200)
  })

  test('needs no second passkey on the device that used it, which hears so as long as it is in', async () => {
    const [used, unused, ended] = [await newCode(), await newCode(), await newCode(Date.now() - 1)]
    assert.equal((await ask('/v1/set-up', await setUp(used)))[0], 200)
    await ask('/v1/sign-in', await signIn())
    assert.deepEqual(await ask('/v1/challenge', { code: used, device: mac.id }), [200, { done: true }])
    assert.deepEqual(await ask('/v1/challenge', { code: used, device: phone.id }), [403, { error: 'wrongCode' }])
    assert.deepEqual(await ask('/v1/challenge', { code: ended, device: mac.id }), [403, { error: 'wrongCode' }])
    const [status, reply] = await ask('/v1/challenge', { code: unused, device: mac.id })
    assert.ok(status === 200 && reply.challenge)
    await listed(phone, { remove: mac.id })
    for (const code of [used, unused]) assert.deepEqual(await ask('/v1/challenge', { code, device: mac.id }), REMOVED)
  })

  test('is done only while the passkey it made is the one that counts', async () => {
    const first = await newCode()
    const asks = (code: string) => ask('/v1/challenge', { code, device: mac.id })
    assert.equal((await ask('/v1/set-up', await setUp(first)))[0], 200)
    await service.tidy(Date.now() + 365 * 24 * HOUR)
    assert.deepEqual(await asks(first), [200, { done: true }], 'The owner may type it again much later')
    const second = await newCode()
    passkey = new MadeUpPasskey()
    assert.equal((await ask('/v1/set-up', await setUp(second)))[0], 200)
    assert.deepEqual(await asks(first), [403, { error: 'wrongCode' }])
    assert.deepEqual(await asks(second), [200, { done: true }])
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
    // Also once the code has ended. But then it makes no other passkey, and nobody hears that it did.
    await service.login.prepare('UPDATE setupCodes SET until = 1').run()
    assert.deepEqual(await ask('/v1/set-up', request), [200, { device: mac.id }])
    const other = await setUp(request.code, { passkey: new MadeUpPasskey() })
    assert.deepEqual(await ask('/v1/set-up', other), [403, { error: 'wrongCode' }])
  })

  test('makes the passkey that counts, whichever arrives last, and a new device hears which one that is', async () => {
    // One device that gave up on its first request, then two devices with a sheet and a code each.
    for (const [first, second] of [[mac, mac], [mac, phone], [phone, mac]] as const) {
      for (const isTurned of [false, true]) {
        const code = await newCode()
        const requests = [
          await setUp(code, { device: first, passkey: new MadeUpPasskey() }),
          await setUp(first === second ? code : await newCode(), { device: second, passkey: new MadeUpPasskey() }),
        ]
        if (isTurned) requests.reverse()
        for (const request of requests) assert.equal((await ask('/v1/set-up', request))[0], 200)
        const [, { challenge, passkey }] = await ask('/v1/challenge', { device: (await DeviceKey.make()).id })
        assert.ok(challenge && passkey === requests[1]!.passkey.id)
      }
    }
  })

  test("stays known when somebody else tries one that isn't good", async () => {
    const used = await newCode()
    assert.equal((await ask('/v1/set-up', await setUp(used)))[0], 200)
    const stranger = { device: await DeviceKey.make(), passkey: new MadeUpPasskey() }
    for (const code of ['W3RT6YBNC8JV4TAE', used]) assert.deepEqual(await ask('/v1/set-up', await setUp(code, stranger)), [403, { error: 'wrongCode' }])
    // The same passkey with a wrong code, as a device that mistyped it would.
    assert.deepEqual(await ask('/v1/set-up', await setUp('W3RT6YBNC8JV4TAE')), [403, { error: 'wrongCode' }])
    assert.deepEqual(await ask('/v1/challenge', { code: used, device: mac.id }), [200, { done: true }])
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
    assert.equal((await ask('/v1/challenge', { device: ipad.id }))[1].passkey, passkey.id)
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
  test('needs a passkey first, and the device hears which one before it asks the owner for it', async () => {
    assert.deepEqual(await ask('/v1/challenge', { device: phone.id }), [409, { error: 'notSetUp' }])
    assert.deepEqual(await ask('/v1/sign-in', await signIn()), [403, { error: 'wrongPasskey' }])
    assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
    const [status, { challenge, ...rest }] = await ask('/v1/challenge', { device: phone.id })
    assert.deepEqual([status, rest], [200, { passkey: passkey.id }])
    assert.ok(challenge)
    // Before a set-up there's none to use.
    assert.deepEqual(Object.keys((await ask('/v1/challenge', { code: await newCode(), device: phone.id }))[1]), ['challenge'])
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

  test('needs no passkey on a device that is in and never heard so, and says so to one that was removed', async () => {
    const asks = (device: unknown) => ask('/v1/challenge', { device })
    await bothSignIn()
    assert.deepEqual([await asks(mac.id), await asks(phone.id)], [[200, { done: true }], [200, { done: true }]])
    await listed(mac, { remove: phone.id })
    assert.deepEqual(await asks(phone.id), REMOVED)
    await listed(mac, { remove: mac.id })
    assert.deepEqual(await asks(mac.id), [401, { error: 'signedOut', removedBy: 'itself' }])
    for (const wrong of [undefined, null, '', 'mac', mac.key]) assert.deepEqual(await asks(wrong), [400, { error: 'badDevice' }])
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

  test('counts the time until all of it is there, so nobody can hold a set-up open until its code or challenge has ended', async (t) => {
    t.mock.method(console, 'log', () => {})
    assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
    const stranger = { device: await DeviceKey.make(), passkey: new MadeUpPasskey() }
    const nothing = async () => {}
    assert.deepEqual(await askSlowly('/v1/set-up', await setUp(await newCode(Date.now() + MINUTE), stranger), 2 * MINUTE, nothing), [403, { error: 'wrongCode' }])
    assert.deepEqual(await askSlowly('/v1/set-up', await setUp(await newCode(), stranger), 6 * MINUTE, nothing), [410, { error: 'tooLate' }])
    assert.deepEqual(await askSlowly('/v1/sign-in', await signIn(), 6 * MINUTE, nothing), [410, { error: 'tooLate' }])
    assert.deepEqual([await check(stranger.device), await check(phone)], [OUT, OUT])
    assert.deepEqual(await askSlowly('/v1/sign-in', await signIn(), 4 * MINUTE, nothing), [200, { device: phone.id }])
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
    const codes = [await newCode(), 'W3RT6YBNC8JV4TAE', await newCode(Date.now() - 1)]
    const lines = await service.logged(async () => {
      await ask('/v1/challenge', { device: mac.id })
      for (const code of codes) await ask('/v1/challenge', { code, device: mac.id })
    })
    assert.deepEqual(lines.map(({ code, written }) => [code, written]), [['notSetUp', 0], ['ok', 0], ['wrongCode', 0], ['wrongCode', 0]])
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
        assert.deepEqual([status, error, rest], [401, code, what === 'a removed device' ? { removedBy: 'another' } : {}], what)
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
      const response = await answer(request, { DB: service.db, LOGIN: service.login, ...SETTINGS }, Date.now)
      assert.deepEqual([((await response.json()) as Answer[1]).error, request.bodyUsed], [code, isKnown])
    }
    // Only the device itself hears that its clock is off.
    assert.equal((await send('/v1/sync', '{ }', await mac.authorization('/v1/sync', '{}', old)))[1].error, 'wrongSignature')
  })

  test('is good for ten minutes until all of it is there, however early it began', async (t) => {
    t.mock.method(console, 'log', () => {})
    await bothSignIn()
    const nothing = async () => {}
    const [status, { error }] = await askSlowly('/v1/devices', {}, 11 * MINUTE, nothing, phone)
    assert.deepEqual([status, error], [401, 'badClock'])
    assert.equal((await askSlowly('/v1/devices', {}, 9 * MINUTE, nothing, phone))[0], 200)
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

  test("can't finish a request that it held open meanwhile", async (t) => {
    t.mock.method(console, 'log', () => {})
    await bothSignIn()
    const removed = () => listed(mac, { remove: phone.id })
    for (const [path, body] of [['/v1/devices', { remove: mac.id }], ['/v1/sync', { epoch: '', mark: '', since: 0 }], ['/v1/kept', { since: null }], ['/v1/key-copy', {}]] as const) {
      await service.login.prepare('UPDATE devices SET removedAt = NULL').run()
      assert.deepEqual(await askSlowly(path, body, 200, removed, phone), REMOVED, path)
    }
    assert.deepEqual([await check(mac), await check(phone)], [IN, OUT])
  })

  test('can never sign in with that key again, and can with a new one', async () => {
    assert.equal((await ask('/v1/set-up', await setUp(await newCode())))[0], 200)
    const earlier = await signIn()
    assert.equal((await ask('/v1/sign-in', earlier))[0], 200)
    await listed(mac, { remove: phone.id })
    const code = await newCode()
    assert.deepEqual(await ask('/v1/sign-in', earlier), REMOVED)
    assert.deepEqual(await ask('/v1/sign-in', await signIn()), REMOVED)
    assert.deepEqual(await ask('/v1/set-up', await setUp(code, { device: phone, kind: 'iphone' })), REMOVED)
    assert.deepEqual(await check(phone), OUT)
    const newKey = await DeviceKey.make()
    assert.deepEqual(await ask('/v1/sign-in', await signIn({ device: newKey })), [200, { device: newKey.id }])
    // Its try didn't use up the code, nor change the passkey.
    assert.deepEqual(await ask('/v1/set-up', await setUp(code, { device: await DeviceKey.make() })).then(([status]) => status), 200)
  })

  test('can be the one that asks, to sign out, and hears that it was', async () => {
    await bothSignIn()
    assert.deepEqual((await listed(phone, { remove: phone.id })).map(({ id }) => id), [mac.id])
    assert.deepEqual([await check(phone), await check(mac)], [OUT, IN])
    // Its answer may have been lost, and the owner may remove it on another device as well.
    await listed(mac, { remove: phone.id })
    const hears = (path: string, body: object) => service.post<Answer[1]>(path, body, phone)
    for (const [path, body] of [['/v1/devices', { remove: phone.id }], ['/v1/sync', { epoch: '', mark: '', since: 0 }]] as const) {
      assert.deepEqual(await hears(path, body), { status: 401, reply: { error: 'signedOut', removedBy: 'itself' } })
    }
    assert.deepEqual(await ask('/v1/sign-in', await signIn()), [401, { error: 'signedOut', removedBy: 'itself' }])
  })

  test('hears that another one removed it, also if it asked to sign out a moment later', async () => {
    await bothSignIn()
    await listed(mac, { remove: phone.id })
    assert.deepEqual(await service.post('/v1/devices', { remove: phone.id }, phone), { status: REMOVED[0], reply: REMOVED[1] })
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

describe('the locked copies of the key', () => {
  const COPY = { text: 'hqr1.0a1b2c3d.QUJD', madeAt: 1_798_000_000_000, replaces: '', signature: 'as1.0a1b2c3d.QUJD' }
  const LATER = { text: 'hqr1.0a1b2c3d+4e5f6a7b.REVG', madeAt: 1_798_000_000_001, replaces: `${'0a'.repeat(16)} ${'1b'.repeat(16)}`, signature: 'as1.0a1b2c3d.REVG' }
  const keyCopy = async (body: object = {}, device = mac) =>
    (await service.post<{ copies: { text: string }[] }>('/v1/key-copy', body, device)).reply
  const held = async (body?: object, device?: DeviceKey) => (await keyCopy(body, device)).copies
  /** As someone who took over the database could. */
  const write = (text: string, madeAt: number | bigint, signature: string, replaces = '') =>
    service.login.prepare(`INSERT INTO keyCopies VALUES (?, ${madeAt}, ?, ?)`).bind(text, replaces, signature).run()
  beforeEach(bothSignIn)

  test('stay until a device removes one, and the newest comes first', async () => {
    assert.deepEqual(await held(), [])
    assert.deepEqual(await held({ put: [COPY] }), [COPY])
    assert.deepEqual(await held({ put: [LATER] }, phone), [LATER, COPY])
    // Sent again because the answer was lost.
    assert.deepEqual(await held({ put: [LATER] }, phone), [LATER, COPY])
    for (const device of [phone, mac]) assert.deepEqual(await held({ remove: [COPY] }, device), [LATER])
    assert.deepEqual(await held({ put: [COPY], remove: [LATER] }), [COPY])
    assert.deepEqual(await held({ put: [LATER, COPY], remove: [COPY] }), [COPY, LATER])
  })

  test('are here once for each signature, date and list, and each goes by itself', async () => {
    const others = [{ signature: 'as1.4e5f6a7b.QUJD' }, { madeAt: 5 }, { replaces: '0a'.repeat(16) }].map((change) => ({ ...COPY, ...change }))
    const all = [COPY, ...others]
    assert.deepEqual(await held({ put: all }), all.toReversed())
    for (const [index, one] of all.entries()) {
      assert.deepEqual(await held({ remove: [one] }, phone), all.slice(index + 1).toReversed())
    }
  })

  test('both stay when two devices put one at the same moment', async () => {
    await Promise.all([held({ put: [COPY] }), held({ put: [LATER] }, phone)])
    assert.deepEqual(new Set((await held()).map(({ text }) => text)), new Set([COPY.text, LATER.text]))
  })

  test('have to be locked and signed, and say when they were made and what they replace', async () => {
    const wrongs = [
      { text: undefined }, { text: 'my key' }, { text: 'hq1.x.QUJD' }, { text: `hqr1.${'x'.repeat(5001)}` },
      { madeAt: undefined }, { madeAt: -1 }, { madeAt: '1' }, { madeAt: 1e13 },
      { replaces: undefined }, { replaces: 'hqr1.x' }, { replaces: `${LATER.replaces} ` }, { replaces: Array(101).fill('0a'.repeat(16)).join(' ') },
    ]
    for (const wrong of wrongs) assert.deepEqual(await keyCopy({ put: [{ ...COPY, ...wrong }] }), { error: 'badCopy' }, JSON.stringify(wrong))
    for (const signature of [undefined, '', ' as1.x', 'as1.x as1.y', 'as1.x\nas1.y', 'x'.repeat(201)]) assert.deepEqual(await keyCopy({ put: [{ ...COPY, signature }] }), { error: 'badSignature' })
    for (const put of [COPY, 'hqr1.x', [null], Array(65).fill(COPY)]) assert.deepEqual(await keyCopy({ put }), { error: 'badCopy' })
    for (const remove of [COPY, Array(65).fill(COPY), [COPY.text], [null], [{ ...COPY, madeAt: '1' }], [{ text: COPY.text }], { 0: COPY }]) assert.deepEqual(await keyCopy({ put: [COPY], remove }), { error: 'badCopy' })
    assert.deepEqual(await held(), [])
  })

  test('are never something that no device could have put there, and the next put clears that away', async () => {
    const { text, madeAt, signature } = COPY
    for (const wrong of ['', 'my key', 'hqr1.', `${text}\n`, `${text}\u0000x`, 'hqr1.ключ', `hqr1.${'x'.repeat(1_900_000)}`]) await write(wrong, madeAt, signature)
    for (const wrong of [-1, 1e13, 9_223_372_036_854_775_807n]) await write(`hqr1.${wrong}`, wrong, signature)
    for (const wrong of ['', 'as1.x as1.y', 'x'.repeat(201)]) await write(`hqr1.signed${wrong.length}`, madeAt, wrong)
    for (const wrong of ['hqr1.x', 'a'.repeat(4001), 'a\nb', '\u0000']) await write(`hqr1.replaces${wrong.length}`, madeAt, signature, wrong)
    // Text that isn't UTF-8.
    await service.login.prepare("INSERT INTO keyCopies VALUES (CAST(X'687172312e78ff78' AS TEXT), 1, '', 'x')").run()
    assert.deepEqual(await held(), [])
    assert.deepEqual(await held({ put: [COPY] }), [COPY])
    assert.deepEqual(await service.login.prepare('SELECT count(*) AS rows FROM keyCopies').first(), { rows: 1 })
  })

  test('can all be removed, also one that a device would not be allowed to put', async () => {
    await write('hqr1x.y', 1, 'x')
    await write(`hqr1.${'x'.repeat(5500)}`, 0, '"', 'a')
    const odd = await held()
    assert.equal(odd.length, 2)
    assert.deepEqual(await held({ put: [COPY], remove: odd }), [COPY])
  })

  test('are 64 at most, and a flood of others never hides those that were just put', async () => {
    const texts = async (put: object[], device = mac) => (await held({ put }, device)).map(({ text }) => text)
    for (const batch of [0, 1]) await held({ put: Array.from({ length: 40 }, (_, count) => ({ ...LATER, text: `hqr1.${batch}x${count}` })) }, phone)
    assert.equal((await texts([], phone)).length, 64)
    // Whoever writes into the database can make theirs look newer than any that comes later: SQLite has no rowid after these.
    const flood = (from: number) => service.login.prepare(`WITH RECURSIVE numbers (number) AS (SELECT ${from} UNION ALL SELECT number + 1 FROM numbers WHERE number < ${from + 999})
      INSERT INTO keyCopies (rowid, text, madeAt, replaces, signature) SELECT 9223372036854775807 - number, 'hqr1.last' || number, 1, '', 'x' FROM numbers`).run()
    await flood(0)
    const after = await texts([COPY, LATER])
    assert.ok(after.length === 64 && after.includes(COPY.text) && after.includes(LATER.text))
    // Two devices that each miss their own copy there end up with both, instead of pushing each other's out for ever.
    await flood(1000)
    let puts = 0
    for (let hour = 0; hour < 50; hour++) {
      for (const [device, copy] of [[mac, COPY], [phone, LATER]] as const) {
        if ((await texts([], device)).includes(copy.text)) continue
        await texts([copy], device)
        puts++
      }
    }
    const end = await texts([])
    assert.ok(end.length === 64 && end.includes(COPY.text) && end.includes(LATER.text) && puts < 25, `${puts} puts`)
  })
})

describe('whether a device is the first', () => {
  const COPY = { text: 'hqr1.0a1b2c3d.QUJD', madeAt: 1, replaces: '', signature: 'as1.0a1b2c3d.QUJD' }
  const isFirst = async (device = mac, body = {}) => (await service.post<{ isFirst: boolean }>('/v1/key-copy', body, device)).reply.isFirst
  const push = async (ask: object) => {
    const { reply } = await service.post<Reply>('/v1/sync', { epoch: '', mark: '', since: 0 }, mac)
    assert.equal((await service.post<Reply>('/v1/sync', { epoch: reply.epoch, mark: '', ...ask }, mac)).reply.status, 'ok')
  }
  beforeEach(async () => {
    assert.deepEqual(await ask('/v1/set-up', await setUp(await newCode())), [200, { device: mac.id }])
  })

  test('it is until another one signs in, and not again once that one is removed', async () => {
    assert.equal(await isFirst(), true)
    // Asking changes nothing.
    assert.equal(await isFirst(), true)
    await ask('/v1/sign-in', await signIn())
    assert.deepEqual([await isFirst(), await isFirst(phone)], [false, false])
    await listed(mac, { remove: phone.id })
    assert.equal(await isFirst(), false)
  })

  test("it isn't once there is a locked copy, its own too", async () => {
    assert.equal(await isFirst(mac, { put: [COPY] }), false)
    assert.equal(await isFirst(), false)
  })

  test("it isn't once anything was ever synced, also if that was erased", async () => {
    const id = newID()
    await push({ edits: [edit(id, at(1), { title: 'Trip' })] })
    assert.equal(await isFirst(), false)
    await push({ erases: [erase(id, at(2), { title: at(1) })] })
    assert.equal(await isFirst(), false)
  })

  test('putting the data back in time forgets the items, and neither the devices nor the copy', async () => {
    const before = await service.copy()
    await push({ edits: [edit(newID(), at(1), { title: 'Trip' })] })
    await service.rewind(before)
    // As far as the service can tell, nobody used Atrium with it before the Mac.
    assert.equal(await isFirst(), true)
    await ask('/v1/sign-in', await signIn())
    await service.rewind(before)
    assert.deepEqual([await isFirst(), await isFirst(phone)], [false, false])
  })
})

test('putting the data back in time changes nothing about who is signed in, nor the locked copies', async () => {
  const COPY = { text: 'hqr1.0a1b2c3d.QUJD', madeAt: 1, replaces: '', signature: 'as1.0a1b2c3d.QUJD' }
  const before = await service.copy()
  await bothSignIn()
  await listed(mac, { remove: phone.id })
  await service.post('/v1/key-copy', { put: [COPY] }, mac)
  const devices = await listed(mac)
  await service.rewind(before)
  assert.deepEqual(await listed(mac), devices)
  assert.deepEqual([await check(mac), await check(phone)], [IN, OUT])
  assert.deepEqual((await service.post('/v1/key-copy', {}, mac)).reply, { copies: [COPY], isFirst: false })
})

test('the daily job clears the setup codes that ended unused, and leaves the rest of the login alone', async () => {
  await bothSignIn()
  const now = Date.now()
  const [ended, good] = [await newCode(now + MINUTE), await newCode(now + HOUR)]
  const codes = async () => (await service.login.prepare('SELECT hash FROM setupCodes').all<{ hash: string }>()).results.map(({ hash }) => hash)
  await service.tidy(now + MINUTE)
  assert.ok((await codes()).includes(sha256(ended)))
  await service.tidy(now + MINUTE + 1)
  assert.ok(!(await codes()).includes(sha256(ended)) && (await codes()).includes(sha256(good)))
  assert.equal((await codes()).length, 2, 'The one that made the passkey stays too')
  assert.deepEqual([await check(mac), await check(phone)], [IN, IN])
  assert.equal((await ask('/v1/set-up', await setUp(good)))[0], 200)
})

test('the log says what happened, with no ID, key, code or challenge', async () => {
  const code = await newCode()
  const COPY = { text: 'hqr1.0a1b2c3d.QUJD', madeAt: 1, replaces: '', signature: 'as1.0a1b2c3d.REVG' }
  const settingUp = await setUp(code)
  const signingIn = await signIn()
  const authorization = await mac.authorization('/v1/devices', '{ }', Date.now())
  const lines = await service.logged(async () => {
    await ask('/v1/set-up', settingUp)
    await ask('/v1/sign-in', signingIn)
    await ask('/v1/sign-in', { ...signingIn, passkey: { ...signingIn.passkey, signature: 'noise' } })
    await service.post('/v1/key-copy', { put: [COPY] }, mac)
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
  const secrets = [mac.id, mac.key, phone.id, phone.key, passkey.id, code, sha256(code), COPY.text, COPY.signature]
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
