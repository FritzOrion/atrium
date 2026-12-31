import assert from 'node:assert/strict'
import { after, before, beforeEach, describe, test } from 'node:test'
import { MAX_BODY } from '../src/request.ts'
import { answer, ROUTES } from '../src/service.ts'
import { at, edit, erase, MINUTE, newID, Service, type Device, type Reply } from './service.ts'
import { SETTINGS } from './stand-in.ts'

const service = await Service.start()
let mac: Device
beforeEach(async () => {
  await service.empty()
  mac = await service.device()
})
after(service.close)

const ask = (body: object) => service.post<Reply & { error?: string }>('/v1/sync', { epoch: mac.epoch, mark: mac.mark, ...body })
const ID = newID()
const good = edit(ID, at(1), { title: 'Trip' })
const [field] = good.fields

describe('what the service refuses, and why', () => {
  const editWith = (change: object) => ({ edits: [{ ...good, ...change }] })
  const fieldWith = (change: object) => editWith({ fields: [{ ...field, ...change }] })
  const eraseWith = (change: object) => ({ erases: [{ ...erase(ID, at(1), {}), ...change }] })
  const time = at(1)
  const badNames = ['', '1note', 'my notes', 'nöte', 'notes;', 'n'.repeat(65), null]
  const badIDs = [ID.toUpperCase(), ID.replaceAll('-', ''), `${ID}\n`, `{${ID}}`, '', 7]
  const badTimes = ['', time.slice(1), `0${time}`, time.replace('aa', 'AA'), time.slice(0, -1), `${time}\n`, 5]
  const readable = ['', 'call the bank', 'hq1', 'hq1.', 'hq.x', 'hq0.x', 'hqx1.x', ' hq1.x', 'hq1.call the bank', 'hq1.é', 'hq1.x\n']
  const badValues = [undefined, 5, true, {}, ID.toUpperCase(), ...readable]
  const wrongTimes = ['{"title":5}', '{"title":"now"}', '{"my title":""}', `{"title":"${time}"`]
  const otherSpellings = ['{ "title":""}', '{"title":"","title":""}', '{"titl\\u0065":""}']
  const badSeen = [undefined, {}, '', 'null', '[]', '"title"', ...wrongTimes, ...otherSpellings]

  const cases: [code: string, bodies: object[]][] = [
    ['badRequest', [{}, { edits: [good], since: 0 }, { edits: [], erases: [] }, { limit: 5 }]],
    ['badEpoch', [{ epoch: null, since: 0 }, { epoch: 'x', since: 0 }, { epoch: 'A'.repeat(32), since: 0 }]],
    ['badMark', [{ mark: null, since: 0 }, { mark: '1', since: 0 }, { mark: `x:${'0'.repeat(32)}`, since: 0 }]],
    ['badSince', [{ since: -1 }, { since: 1.5 }, { since: '0' }, { since: null }, { since: 2 ** 53 }]],
    ['badLimit', [0, 1001, 1.5, '5'].map((limit) => ({ since: 0, limit }))],
    ['badEdits', [{ edits: null }, { edits: {} }, { edits: [null] }, { edits: [[good]] }]],
    ['badErases', [{ erases: 'all' }, { erases: [1] }]],
    ['badFields', [editWith({ fields: undefined }), editWith({ fields: {} }), editWith({ fields: ['title'] })]],
    ['badTable', [...badNames, 5].flatMap((table) => [editWith({ table }), eraseWith({ table })])],
    ['badColumn', badNames.map((column) => fieldWith({ column }))],
    ['badID', badIDs.flatMap((id) => [editWith({ id }), eraseWith({ id })])],
    ['badTime', badTimes.flatMap((time) => [fieldWith({ time }), eraseWith({ time })])],
    ['badBase', [undefined, null, 'x', `${time} `, 0].map((base) => fieldWith({ base }))],
    ['badValue', badValues.map((value) => fieldWith({ value }))],
    ['badSignature', [undefined, '', 'two words', 'é', 's'.repeat(201)].flatMap((signature) => [fieldWith({ signature }), eraseWith({ signature })])],
    ['badSeen', badSeen.map((seen) => eraseWith({ seen }))],
    ['repeatedField', [editWith({ fields: [field, { ...field, time: at(2) }] })]],
    ['repeatedItem', [{ edits: [good, edit(ID, at(2), { body: 'text' })] }, { erases: [erase(ID, at(1), {}), erase(ID, at(2), {})] }]],
  ]
  for (const [code, bodies] of cases) {
    test(code, async () => {
      for (const body of bodies) assert.deepEqual(await ask(body), { status: 400, reply: { error: code } }, JSON.stringify(body))
      assert.deepEqual(await service.shown(), {})
    })
  }

  test('one bad item refuses the whole push', async () => {
    assert.equal((await ask({ edits: [edit(newID(), at(1), { title: 'fine' }), { ...good, id: 'x' }] })).status, 400)
    assert.deepEqual(await service.shown(), {})
  })

  test('the same rules hold for kept text', async () => {
    const key = { table: 'sealedNotes', id: ID, column: 'title', time }
    for (const [code, body] of [
      ['badRequest', {}],
      ['badRequest', { since: null, remove: [] }],
      ['badSince', { since: 0 }],
      ['badLimit', { since: null, limit: 0 }],
      ['badRemove', { remove: key }],
      ['badTable', { since: { ...key, table: 'x y' } }],
      ['badID', { remove: [{ ...key, id: 'x' }] }],
      ['badColumn', { remove: [{ ...key, column: '' }] }],
      ['badTime', { remove: [{ ...key, time: 'x' }] }],
    ] as const) {
      assert.deepEqual(await service.post('/v1/kept', body), { status: 400, reply: { error: code } })
    }
  })
})

test('what the rules allow is stored as it was sent', async () => {
  const values = [null, newID(), 'hq1.0a1b2c3d.QUJD+/8=', 'hq12.x', 'hqr1.0a1b2c3d+4e5f6a7b.QUJD', `hq1.${'x'.repeat(1_400_000)}`]
  const names = ['_', 'a', 'A9_', 'n'.repeat(64), '__proto__', 'constructor']
  const fields = values.map((value, n) => ({ ...field!, column: names[n]!, value }))
  assert.equal((await ask({ edits: [{ table: 'T'.repeat(64), id: ID, fields }] })).reply.status, 'ok')
  const [item] = await mac.read()
  assert.ok(item && 'fields' in item)
  assert.deepEqual(new Map(item.fields.map(({ column, value }) => [column, value])), new Map(fields.map(({ column, value }) => [column, value])))

  // A device names no time for a field it couldn't show the owner.
  const erased = { ...erase(newID(), at(1), { title: at(1), body: '' }) }
  assert.equal((await mac.erase(erased)).status, 'ok')
  const [marker] = await mac.read()
  assert.deepEqual(marker, { table: erased.table, id: erased.id, erased: { time: erased.time, seen: erased.seen, signature: erased.signature } })
})

test('a date more than 10 minutes ahead is refused, and nothing of its push is written', async () => {
  const ahead = (minutes: number) => at(1).replace(/^\d+/, String(Date.now() + minutes * MINUTE))
  const other = newID()
  const refused = await mac.edit(edit(other, at(1), { title: 'fine' }), edit(ID, ahead(11), { title: 'tomorrow' }))
  assert.deepEqual(Object.keys(refused), ['status', 'epoch', 'now'])
  assert.equal(refused.status, 'ahead')
  assert.equal((await mac.erase(erase(ID, ahead(11), {}))).status, 'ahead')
  assert.deepEqual(await service.shown(), {})
  assert.equal((await mac.edit(edit(ID, ahead(9), { title: 'soon' }))).status, 'ok')
  assert.equal((await mac.erase(erase(other, ahead(9), {}))).status, 'ok')
  assert.deepEqual(await service.shown(), { [ID]: { title: 'soon' }, [other]: 'erased' })
})

test('a request over the limit is refused, and one just under it is stored', async () => {
  const body = (bytes: number) => {
    const push = { epoch: mac.epoch, mark: '', edits: [{ ...good, fields: [{ ...field, value: 'hq1.' }] }] }
    push.edits[0]!.fields[0]!.value = 'hq1.'.padEnd(4 + bytes - JSON.stringify(push).length, 'x')
    return JSON.stringify(push)
  }
  const send = async (text: string, body: BodyInit = text) =>
    service.fetch('/v1/sync', { method: 'POST', headers: await service.headers('/v1/sync', text), body, duplex: 'half' } as RequestInit)
  const whole = await send(body(MAX_BODY + 1))
  assert.deepEqual([whole.status, await whole.json()], [413, { error: 'tooLarge' }])
  // Sent in pieces, a request doesn't say how long it is.
  const tooLong = body(MAX_BODY + 1)
  const inPieces = await send(tooLong, new Blob([tooLong]).stream() as BodyInit)
  assert.deepEqual([inPieces.status, await inPieces.json()], [413, { error: 'tooLarge' }])
  assert.deepEqual(await service.shown(), {})

  assert.equal((await send(body(MAX_BODY))).status, 200)
  const [item] = await mac.read()
  assert.ok(item && 'fields' in item && item.fields[0]!.value!.length > MAX_BODY - 500)
})

test('only the routes in the table answer, each to its own method, and to a POST only with JSON', async () => {
  const send = async (path: string, init: RequestInit) => {
    const response = await service.fetch(path, init)
    assert.equal([...response.headers.keys()].some((name) => name.startsWith('access-control')), false)
    return [response.status, ((await response.json()) as { error?: string }).error]
  }
  const post = async (path: string, body: string, type = 'application/json') =>
    send(path, { method: 'POST', headers: { ...(await service.headers(path, body)), 'content-type': type }, body })
  const body = JSON.stringify({ epoch: '', mark: '', since: 0 })
  for (const path of ['/', '/v1', '/v1/sync/', '/v1/%73ync', '/v1/usage', '/constructor']) assert.deepEqual(await post(path, body), [404, 'notFound'])
  for (const [path, route] of Object.entries(ROUTES)) {
    const isRead = route.for === 'anyone' && route.method === 'GET'
    for (const method of [isRead ? 'POST' : 'GET', 'PUT', 'DELETE', 'OPTIONS']) {
      assert.deepEqual(await send(path, { method }), [405, isRead ? 'getOnly' : 'postOnly'], `${method} ${path}`)
    }
    if (isRead) continue
    for (const type of ['text/plain', 'application/x-www-form-urlencoded', 'application/jsonx']) {
      assert.deepEqual(await post(path, body, type), [415, 'jsonOnly'], path)
    }
    for (const bad of ['', '{', '[]', 'null', '"x"']) {
      assert.deepEqual(await post(path, bad), [400, bad.length < 2 ? 'badJSON' : 'badRequest'], `${path} ${bad}`)
    }
  }
  assert.deepEqual(await post('/v1/sync', body, 'application/json; charset=utf-8'), [200, undefined])
})

describe('the log', () => {
  /** Nothing in the log may come from a request: no value, no ID, no signature, no path. */
  const assertSaysNothing = () => {
    const log = JSON.stringify(service.harness.getLogs())
    const sent = [ID, field!.value!, field!.signature, field!.time, 'hq1', 'sealedNotes', 'title', 'my-path']
    for (const text of sent) assert.ok(!log.includes(text), text)
  }

  test('has one line for each request, with counts and no content', async () => {
    const lines = await service.logged(async () => {
      await mac.edit(good, edit(newID(), at(1), { title: 'second' }))
      await mac.page()
      await ask({ edits: [{ ...good, table: `${ID} hq1.x` }] })
      const cutOff = `{"edits": ${field!.value}`
      await service.fetch('/v1/sync', { method: 'POST', headers: await service.headers('/v1/sync', cutOff), body: cutOff })
      await service.fetch(`/my-path/${ID}?title=${ID}`)
    })
    assert.deepEqual(lines.map(({ route, status, code, items }) => [route, status, code, items]), [
      ['/v1/sync', 200, 'ok', 2],
      ['/v1/sync', 200, 'ok', 2],
      ['/v1/sync', 400, 'badTable', 0],
      ['/v1/sync', 400, 'badJSON', 0],
      ['unknown', 404, 'notFound', 0],
    ])
    assert.ok(lines[0]!.written >= 7 && lines[0]!.read > 0 && lines[1]!.written === 0)
    assertSaysNothing()
  })

  test('says only which SQLite error it was when the database fails, though the error quotes what was sent', async () => {
    const trigger = "CREATE TRIGGER fails BEFORE INSERT ON fields BEGIN SELECT RAISE(ABORT, NEW.id || NEW.value || NEW.signature); END"
    await service.db.prepare(trigger).run()
    try {
      const insert = service.db.prepare("INSERT INTO fields VALUES ('t', ?, 'c', '1', ?, 's')").bind(ID, field!.value)
      const thrown = await insert.run().catch(String)
      assert.ok(String(thrown).includes(ID) && String(thrown).includes(field!.value!), 'the error does quote it')
      const lines = await service.logged(async () => {
        assert.deepEqual(await ask({ edits: [good] }), { status: 500, reply: { error: 'failed' } })
      })
      assert.deepEqual(lines.map(({ route, status, code }) => [route, status, code]), [['/v1/sync', 500, 'SQLITE_CONSTRAINT']])
      assertSaysNothing()
    } finally {
      await service.db.prepare('DROP TRIGGER fails').run()
    }
    assert.deepEqual(await service.shown(), {})
  })
})

describe('without its host and its app', () => {
  let online: Service
  before(async () => { online = await Service.start({}) })
  after(() => online.close())

  test('every request gets 503, and no database is read', async () => {
    const lines = await online.logged(async () => {
      for (const path of [...Object.keys(ROUTES), '/']) {
        for (const init of [{}, { method: 'POST', headers: await online.headers(path, '{}'), body: '{}' }]) {
          const response = await online.fetch(path, init)
          assert.deepEqual([response.status, await response.json()], [503, { error: 'notReady' }])
        }
      }
    })
    assert.ok(lines.length > 10 && lines.every(({ code, read }) => code === 'notReady' && read === 0))
  })

  test('one of the two is not enough, and neither is one that is spelled wrong', async (t) => {
    t.mock.method(console, 'log', () => {})
    const file = '/.well-known/apple-app-site-association'
    const status = async (settings: object) =>
      (await answer(new Request(new URL(file, service.url)), { DB: service.db, LOGIN: service.login, ...settings }, Date.now())).status
    const { ATRIUM_SYNC_HOST, ATRIUM_APP_ID } = SETTINGS
    assert.equal(await status(SETTINGS), 200)
    for (const host of [undefined, '', 'https://sync.example.com', 'sync.example.com/', 'localhost', 'SYNC.example.com']) {
      assert.equal(await status({ ATRIUM_SYNC_HOST: host, ATRIUM_APP_ID }), 503, host)
    }
    for (const app of [undefined, '', 'com.example.atrium', 'ABCDE12345', 'ABCDE12345.*']) {
      assert.equal(await status({ ATRIUM_SYNC_HOST, ATRIUM_APP_ID: app }), 503, app)
    }
  })
})
