import assert from 'node:assert/strict'
import { after, beforeEach, test } from 'node:test'
import { at, DAY, edit, erase, newID, Service, type Device, type Reply } from './service.ts'

// The database goes back in time, and the daily job.

const service = await Service.start()
let mac: Device, pad: Device, phone: Device
beforeEach(async () => {
  await service.empty()
  mac = await service.device()
  pad = await service.device()
  phone = await service.device()
})
after(service.close)

test('a device the service has not met starts again, whatever it sends, and nothing is written for it', async () => {
  for (const [epoch, time] of [['', at(1)], ['0'.repeat(32), at(1)], ['', at(3 * DAY)]] as const) {
    const { status, reply } = await service.post<Reply>('/v1/sync', { epoch, mark: '', edits: [edit(newID(), time, { title: 'Mac' })] })
    assert.deepEqual([status, reply.status, reply.epoch, Object.keys(reply)], [200, 'startAgain', mac.epoch, ['status', 'epoch', 'now']])
    assert.ok(Math.abs(reply.now - Date.now()) < 5000)
  }
  assert.deepEqual(await service.shown(), {})
})

test('a rewound database is noticed by the first device whose mark is gone, and the epoch changes once', async () => {
  await mac.edit(edit(newID(), at(1), { title: 'before' }))
  for (const device of [mac, pad, phone]) await device.read()
  const copy = await service.copy()
  const lost = newID()
  await mac.edit(edit(lost, at(2), { title: 'lost' }))
  await pad.read()
  const epoch = mac.epoch
  await service.rewind(copy)

  // The iPhone's mark survived, so nothing disturbs it, even after another change takes the lost one's position.
  assert.equal((await phone.edit(edit(newID(), at(3, 'c'), { title: 'iPhone' }))).status, 'ok')
  assert.equal(phone.epoch, epoch)

  // The Mac and the iPad both read the lost change. They notice at the same moment.
  const replies = await Promise.all([mac.page(), pad.page(), mac.sync({ since: 0 }), pad.sync({ since: 0 })])
  assert.ok(replies.every((reply) => reply.status === 'startAgain'))
  assert.equal(new Set(replies.map((reply) => reply.epoch)).size, 1)
  assert.notEqual(mac.epoch, epoch)

  // Now the iPhone starts again too, and once everyone has, nobody does.
  assert.equal((await phone.page()).epoch, mac.epoch)
  await mac.edit(edit(lost, at(2), { title: 'lost' }))
  for (const device of [mac, pad, phone]) assert.equal((await device.read()).length, 3)
  assert.equal(new Set([mac.epoch, pad.epoch, phone.epoch]).size, 1)
})

test('a push by a device whose mark is gone writes nothing', async () => {
  const id = newID()
  await mac.edit(edit(id, at(1), { title: 'before' }))
  const copy = await service.copy()
  await mac.edit(edit(id, at(2), { title: 'lost' }, at(1)))
  await service.rewind(copy)
  assert.equal((await mac.edit(edit(id, at(3), { title: 'after' }, at(2)))).status, 'startAgain')
  assert.deepEqual(await service.shown(), { [id]: { title: 'before' } })
})

test('every page has the mark of its own last change, so a rewind that spares it goes unnoticed', async () => {
  for (let n = 0; n < 4; n++) await mac.edit(edit(newID(), at(n), { title: `${n}` }), edit(newID(), at(n), { title: `${n}` }))
  const marks: string[] = []
  for (let n = 0; n < 4; n++) marks.push((await pad.page(2)).mark)
  assert.equal(new Set(marks).size, 4)
  assert.equal(marks.at(-1), mac.mark)
  // A page that ends inside a push has that push's mark.
  assert.equal((await phone.page(1)).mark, marks[0])
  assert.equal((await phone.page(2)).mark, marks[1])
})

test('two devices that notice a rewind at the same moment get the same epoch', async (t) => {
  t.mock.method(console, 'log', () => {})
  await mac.edit(edit(newID(), at(1), { title: 'lost' }))
  await pad.read()
  await service.empty()
  const reply = await service.interrupted(mac, { since: 0 }, 2, () => pad.page())
  assert.deepEqual([reply.status, reply.epoch], ['startAgain', pad.epoch])
  assert.equal((await pad.page()).status, 'ok')
})

test('a request that comes just after the epoch changed writes nothing, and its device starts again', async () => {
  const [stays, goes, isNew] = [newID(), newID(), newID()]
  await mac.edit(edit(stays, at(1), { title: 'start' }), edit(goes, at(1), { title: 'start' }))
  for (const ask of [
    { edits: [edit(stays, at(3), { title: 'late' }), edit(isNew, at(3), { title: 'late' })] },
    { edits: [edit(stays, at(0), { title: 'older' })] },
    { erases: [erase(goes, at(3), { title: at(1) })] },
    { since: 0 },
  ]) {
    await service.db.prepare('UPDATE meta SET epoch = lower(hex(randomblob(16)))').run()
    const reply = await mac.sync(ask)
    assert.equal(reply.status, 'startAgain')
    assert.equal(reply.items, undefined)
    assert.deepEqual(await service.shown(), { [stays]: { title: 'start' }, [goes]: { title: 'start' } })
    assert.deepEqual(await service.kept(), [])
    assert.equal((await mac.page()).status, 'ok')
  }
})

for (const nth of [1, 2]) {
  test(`a rewind while the service answers a push is noticed, before its turn ${nth} at the database`, async (t) => {
    t.mock.method(console, 'log', () => {})
    const [note, x, y] = [newID(), newID(), newID()]
    await mac.edit(edit(note, at(1), { title: 'start' }))
    const copy = await service.copy()
    // The Mac hears that this was taken, so it won't offer it again on its own.
    await mac.edit(edit(note, at(2), { title: 'typed for an hour' }, at(1)))
    let hasRewound = false
    const rewind = async () => {
      hasRewound = true
      await service.rewind(copy)
    }
    const reply = await service.interrupted(mac, { edits: [edit(x, at(3), { title: 'x' }), edit(y, at(3), { title: 'y' })] }, nth, rewind)
    // It answered in fewer turns, so the rewind comes after the push.
    if (!hasRewound) await rewind()
    if (reply.status === 'ok') mac.mark = reply.mark
    assert.ok(reply.status === 'startAgain' || (await mac.page()).status === 'startAgain')
  })
}

test('kept text goes 30 days after the service took the erase of its item, however old the erase is', async () => {
  const [live, erased, back] = [newID(), newID(), newID()]
  const old = (ms: number, device?: string) => at(ms - 40 * DAY, device)
  for (const [id, text] of [[live, 'live'], [erased, 'erased'], [back, 'back']] as const) {
    await mac.edit(edit(id, old(2), { title: 'Mac' }))
    await pad.edit(edit(id, old(1, 'b'), { title: text }))
  }
  // They've been kept for 40 days, which is no reason to clear them while their items are there.
  await service.db.prepare('UPDATE pushes SET takenAt = takenAt - ?').bind(40 * DAY).run()
  await service.tidy(Date.now())
  assert.deepEqual(await service.kept(), ['back', 'erased', 'live'])

  // The Mac erased two of the items back then, and has been offline since.
  const before = Date.now()
  await mac.erase(erase(erased, old(3), { title: old(2) }), erase(back, old(3), { title: old(2) }))
  const after = Date.now()
  await pad.edit(edit(back, old(4, 'b'), { title: 'iPad' }, old(3)))
  await service.tidy(before + 30 * DAY)
  assert.deepEqual(await service.kept(), ['back', 'erased', 'live'])
  await service.tidy(after + 30 * DAY + 1)
  assert.deepEqual(await service.kept(), ['back', 'live'])
  // Nothing else went.
  assert.deepEqual(await service.shown(), { [live]: { title: 'Mac' }, [erased]: 'erased', [back]: { title: 'iPad' } })
})

test('a text that an old erase destroyed unseen is kept for 30 days too', async () => {
  const id = newID()
  const old = (ms: number, device?: string) => at(ms - 40 * DAY, device)
  await mac.edit(edit(id, old(1), { title: 'start' }))
  await pad.edit(edit(id, old(2, 'b'), { title: 'iPad' }, old(1)))
  // The Mac had typed a later text over the first one, then erased the item. It never saw the iPad's.
  await mac.erase(erase(id, old(4), { title: old(3) }))
  assert.deepEqual(await service.kept(), ['iPad'])
  await service.tidy(Date.now() + 29 * DAY)
  assert.deepEqual(await service.kept(), ['iPad'])
})
