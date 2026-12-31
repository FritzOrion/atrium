import assert from 'node:assert/strict'
import { after, beforeEach, test } from 'node:test'
import { at, edit, erase, newID, Service, type Device } from './service.ts'

// Two or three devices change the same items. Each test is told by what a device can see.

const service = await Service.start()
let mac: Device, pad: Device, id: string
beforeEach(async () => {
  await service.empty()
  mac = await service.device()
  pad = await service.device()
  id = newID()
})
after(service.close)

test('what one device sends, the other gets, exactly as it was sent', async () => {
  const sent = edit(id, at(1), { title: 'Trip', body: null })
  const reply = await mac.edit(sent)
  assert.equal(reply.status, 'ok')
  assert.deepEqual(reply.items, [])
  const fields = sent.fields.map(({ base, ...field }) => field)
  assert.deepEqual(await pad.read(), [{ table: 'sealedNotes', id, fields: [fields[1], fields[0]] }])
})

test('the same push twice changes nothing', async () => {
  const push = edit(id, at(1), { title: 'Mac' })
  await mac.edit(push)
  await pad.read()
  assert.deepEqual((await mac.edit(push)).items, [])
  assert.deepEqual(await pad.read(), [])
  assert.deepEqual(await service.kept(), [])
})

test('a push that arrives again after a later edit does not undo it, and is answered with the item', async () => {
  const push = edit(id, at(1), { title: 'Mac', body: 'text' })
  await mac.edit(push)
  await pad.edit(edit(id, at(2, 'b'), { title: 'iPad' }, at(1)))
  const [item] = (await mac.edit(push)).items
  assert.deepEqual(item && 'fields' in item && item.fields.map(({ column, time }) => [column, time]), [['body', at(1)], ['title', at(2, 'b')]])
  assert.deepEqual(await service.shown(), { [id]: { title: 'iPad', body: 'text' } })
})

for (const macFirst of [true, false]) {
  test(`the later of two edits wins, and the other is kept, when the ${macFirst ? 'earlier' : 'later'} one arrives first`, async () => {
    await mac.edit(edit(id, at(1), { title: 'start' }))
    const pushes = [() => mac.edit(edit(id, at(2), { title: 'Mac' }, at(1))), () => pad.edit(edit(id, at(3, 'b'), { title: 'iPad' }, at(1)))]
    if (!macFirst) pushes.reverse()
    for (const push of [...pushes, ...pushes]) assert.equal((await push()).status, 'ok')
    assert.deepEqual(await service.shown(), { [id]: { title: 'iPad' } })
    assert.deepEqual(await service.kept(), ['Mac'])
  })
}

test('a device that has read everything hears of a text that was kept since', async () => {
  await mac.edit(edit(id, at(1), { title: 'start' }))
  await pad.edit(edit(id, at(3, 'b'), { title: 'iPad' }, at(1)))
  await pad.read()
  // It was typed first, but it arrives last. Nothing that shows changes, so only the item's new place tells the iPad.
  await mac.edit(edit(id, at(2), { title: 'Mac' }, at(1)))
  assert.deepEqual(await service.kept(), ['Mac'])
  assert.deepEqual((await pad.read()).map((item) => item.id), [id])
  await mac.read()
  for (const device of [mac, pad]) assert.deepEqual(await device.read(), [], 'each hears of it once')
})

test('nothing is kept of a text whose replacement had seen it', async () => {
  await mac.edit(edit(id, at(1), { title: 'start' }))
  await pad.edit(edit(id, at(2, 'b'), { title: 'iPad' }, at(1)))
  await mac.edit(edit(id, at(3), { title: 'Mac' }, at(2, 'b')))
  assert.deepEqual(await service.shown(), { [id]: { title: 'Mac' } })
  assert.deepEqual(await service.kept(), [])
})

test('edits to different fields of an item both count', async () => {
  await mac.edit(edit(id, at(1), { title: 'start', body: 'start' }))
  await mac.edit(edit(id, at(3), { title: 'Mac' }, at(1)))
  assert.deepEqual((await pad.edit(edit(id, at(2, 'b'), { body: 'iPad' }, at(1)))).items, [])
  assert.deepEqual(await service.shown(), { [id]: { title: 'Mac', body: 'iPad' } })
  assert.deepEqual(await service.kept(), [])
})

test('two pushes at the same moment to one field end with the later edit, and keep the other', async () => {
  for (let round = 0; round < 10; round++) {
    const id = newID()
    await Promise.all([
      mac.edit(edit(id, at(1), { title: `Mac ${round}` })),
      pad.edit(edit(id, at(2, 'b'), { title: `iPad ${round}` })),
    ])
    assert.deepEqual((await service.shown())[id], { title: `iPad ${round}` })
    assert.equal((await service.kept()).filter((text) => text?.endsWith(` ${round}`)).join(), `Mac ${round}`)
  }
})

test('two pushes at the same moment to different items both reach a device that reads meanwhile', async () => {
  const phone = await service.device()
  const sent: string[] = []
  const got: string[] = []
  for (let round = 0; round < 10; round++) {
    const ids = [newID(), newID()] as const
    const push = [mac.edit(edit(ids[0], at(1), { title: 'Mac' })), pad.edit(edit(ids[1], at(1, 'b'), { title: 'iPad' }))]
    got.push(...(await phone.page()).items.map((item) => item.id))
    await Promise.all(push)
    sent.push(...ids)
  }
  got.push(...(await phone.read()).map((item) => item.id))
  assert.deepEqual(got.sort(), sent.sort())
})

test('an erase reaches the other device as one signed marker', async () => {
  await mac.edit(edit(id, at(1), { title: 'start' }))
  const erased = erase(id, at(2), { title: at(1) })
  assert.deepEqual((await mac.erase(erased)).items, [])
  assert.deepEqual(await pad.read(), [{ table: 'sealedNotes', id, erased: { time: at(2), seen: erased.seen, signature: erased.signature } }])
  assert.deepEqual(await service.kept(), [])
})

test('an erase that missed an edit is refused, and answered with the item', async () => {
  await mac.edit(edit(id, at(1), { title: 'start', body: 'start' }))
  await pad.edit(edit(id, at(2, 'b'), { body: 'written meanwhile' }, at(1)))
  const refused = erase(id, at(3), { title: at(1), body: at(1) })
  const { items } = await mac.erase(refused)
  assert.deepEqual(items, await (await service.device()).read())
  const [line] = await service.logged(() => mac.erase(refused))
  assert.equal(line?.written, 0)
  assert.deepEqual(await service.shown(), { [id]: { title: 'start', body: 'written meanwhile' } })
})

test('an erase that missed a new field is refused', async () => {
  await mac.edit(edit(id, at(1), { title: 'start' }))
  await pad.edit(edit(id, at(1, 'b'), { mood: 'from a newer Atrium' }))
  assert.equal((await mac.erase(erase(id, at(3), { title: at(1) }))).items.length, 1)
  assert.deepEqual(await service.shown(), { [id]: { title: 'start', mood: 'from a newer Atrium' } })
})

test('only the refused erases of a push are answered', async () => {
  const other = newID()
  await mac.edit(edit(id, at(1), { title: 'start' }), edit(other, at(1), { title: 'start' }))
  await pad.edit(edit(id, at(2, 'b'), { title: 'iPad' }, at(1)))
  const { items } = await mac.erase(erase(id, at(3), { title: at(1) }), erase(other, at(3), { title: at(1) }))
  assert.deepEqual(items.map((item) => item.id), [id])
  assert.deepEqual(await service.shown(), { [id]: { title: 'iPad' }, [other]: 'erased' })
})

test('an erase keeps a value its author replaced without ever having seen it', async () => {
  await mac.edit(edit(id, at(1), { title: 'start' }))
  await pad.edit(edit(id, at(2, 'b'), { title: 'iPad' }, at(1)))
  // The Mac typed a title at 3, never sent it, and erased the note.
  await mac.erase(erase(id, at(4), { title: at(3) }))
  assert.deepEqual(await service.shown(), { [id]: 'erased' })
  assert.deepEqual(await service.kept(), ['iPad'])
})

test('an edit that missed an erase brings nothing back, and is answered with the erase', async () => {
  await mac.edit(edit(id, at(1), { title: 'start', body: 'start' }))
  await mac.erase(erase(id, at(2), { title: at(1), body: at(1) }))
  await mac.read()
  const { items } = await pad.edit(edit(id, at(3, 'b'), { body: 'iPad' }, at(1)))
  assert.equal(items.length, 1)
  assert.ok('erased' in items[0]! && items[0].erased.time === at(2))
  assert.deepEqual(await service.shown(), { [id]: 'erased' })
  assert.deepEqual(await mac.read(), [])
})

for (const eraseFirst of [false, true]) {
  test(`an edit that lost to one the eraser had seen is kept, and its item stays erased, when the ${eraseFirst ? 'erase' : 'edit'} arrives first`, async () => {
    await mac.edit(edit(id, at(1), { title: 'start', body: 'start' }))
    await pad.edit(edit(id, at(3, 'b'), { title: 'iPad' }, at(1)))
    await mac.read()
    const late = edit(id, at(2), { title: 'Mac' }, at(1))
    const steps = [() => mac.edit(late), () => pad.erase(erase(id, at(4, 'b'), { title: at(3, 'b'), body: at(1) }))]
    for (const step of eraseFirst ? steps.reverse() : steps) {
      await pad.read()
      await step()
    }
    // Every device hears that a text was kept, though it knew of the erase.
    assert.equal((await pad.read()).length, 1)
    assert.deepEqual(await service.shown(), { [id]: 'erased' })
    assert.deepEqual(await service.kept(), ['Mac'])
    // Sending it again changes nothing.
    assert.ok('erased' in (await mac.edit(late)).items[0]!)
    assert.deepEqual(await service.kept(), ['Mac'])
  })
}

test('an edit that lost is not kept for an item that comes back with it', async () => {
  await mac.edit(edit(id, at(1), { title: 'start', body: 'start' }))
  await pad.edit(edit(id, at(3, 'b'), { title: 'iPad' }, at(1)))
  await pad.erase(erase(id, at(4, 'b'), { title: at(3, 'b'), body: at(1) }))
  const both = edit(id, at(2), { title: 'Mac' }, at(1))
  both.fields.push(...edit(id, at(5), { body: 'Mac' }, at(1)).fields)
  assert.ok('erased' in (await mac.edit(both)).items[0]!)
  assert.deepEqual(await service.kept(), [])
  assert.deepEqual((await mac.edit({ ...both, fields: both.fields.map((field) => ({ ...field, base: at(4, 'b') })) })).items, [])
  assert.deepEqual(await service.shown(), { [id]: { title: 'Mac', body: 'Mac' } })
  assert.deepEqual(await service.kept(), [])
})

test('an edit that names the erase brings the whole item back, on every device', async () => {
  await mac.edit(edit(id, at(1), { title: 'start', body: 'start' }))
  await mac.erase(erase(id, at(2), { title: at(1), body: at(1) }))
  await mac.read()
  // The iPad had typed a body. It sends the title too, which nobody changed, and only one of the two names the erase.
  const back = edit(id, at(3, 'b'), { body: 'iPad' }, at(2))
  back.fields.push(...edit(id, at(1), { title: 'start' }).fields)
  assert.deepEqual((await pad.edit(back)).items, [])
  assert.deepEqual(await service.shown(), { [id]: { title: 'start', body: 'iPad' } })
  const [item] = await mac.read()
  assert.ok(item && 'fields' in item && !('erased' in item))
  assert.equal(item.fields.length, 2)
  // From now on it takes edits like any other.
  assert.deepEqual((await mac.edit(edit(id, at(4), { title: 'Mac' }, at(1)))).items, [])
})

test('an erase that arrives again after the item came back does not erase it', async () => {
  await mac.edit(edit(id, at(1), { title: 'start' }))
  const erased = erase(id, at(2), { title: at(1) })
  await mac.erase(erased)
  await pad.edit(edit(id, at(3, 'b'), { title: 'iPad' }, at(2)))
  // The Mac never got the first answer, so it sends the erase again.
  assert.deepEqual((await mac.erase(erased)).items.map((item) => item.id), [id])
  assert.deepEqual(await service.shown(), { [id]: { title: 'iPad' } })
  assert.deepEqual(await service.kept(), [])
})

test('an item that came back can be erased again', async () => {
  await mac.edit(edit(id, at(1), { title: 'start' }))
  await mac.erase(erase(id, at(2), { title: at(1), color: at(1) }))
  await pad.edit(edit(id, at(3, 'b'), { title: 'iPad' }, at(2)))
  // This author hadn't heard of the color that the first one had seen.
  assert.deepEqual((await pad.erase(erase(id, at(4, 'b'), { title: at(3, 'b') }))).items, [])
  assert.deepEqual(await service.shown(), { [id]: 'erased' })
})

test('of two erases, the one that had seen more stays, whichever arrives first', async () => {
  for (const seenLess of [{ title: at(1), body: at(1) }, { title: at(2) }]) {
    for (const fullerFirst of [true, false]) {
      const id = newID()
      // Its time is earlier, so only what it had seen can decide.
      const fuller = erase(id, at(5), { title: at(2), body: at(1) })
      const emptier = erase(id, at(6, 'b'), seenLess)
      for (const one of fullerFirst ? [fuller, emptier] : [emptier, fuller]) assert.deepEqual((await mac.erase(one)).items, [])
      const [item] = await pad.read()
      assert.ok(item && 'erased' in item)
      assert.equal(item.erased.time, fuller.time)
    }
  }
})

test('of two erases that had each seen something else, the second is answered with the first, until one lists both', async () => {
  const [first, second] = [erase(id, at(4), { title: at(2), body: at(1) }), erase(id, at(5, 'b'), { title: at(1), body: at(3) })]
  assert.deepEqual((await mac.erase(first)).items, [])
  const { items } = await pad.erase(second)
  assert.deepEqual(items, [{ table: 'sealedNotes', id, erased: { time: first.time, seen: first.seen, signature: first.signature } }])
  const both = erase(id, at(6, 'b'), { title: at(2), body: at(3) })
  assert.deepEqual((await pad.erase(both)).items, [])
  const [item] = await mac.read()
  assert.ok(item && 'erased' in item)
  assert.equal(item.erased.time, both.time)
})

test('text that is kept already can lose again', async () => {
  const text = edit(id, at(1, 'b'), { title: 'iPad' })
  await pad.edit(text)
  await mac.edit(edit(id, at(2), { title: 'Mac' }))
  await mac.erase(erase(id, at(3), { title: at(2) }))
  // The iPad brings its text back, and each time somebody who hasn't seen it replaces or erases it.
  const back = (erased: string) => pad.edit({ ...text, fields: text.fields.map((field) => ({ ...field, base: erased })) })
  await back(at(3))
  assert.equal((await mac.edit(edit(id, at(4), { title: 'Mac again' }))).status, 'ok')
  await mac.erase(erase(id, at(5), { title: at(4) }))
  await back(at(5))
  assert.equal((await mac.erase(erase(id, at(6), { title: at(4) }))).status, 'ok')
  assert.deepEqual(await service.shown(), { [id]: 'erased' })
  assert.deepEqual(await service.kept(), ['iPad'])
})

test('edits and erases of many items in one push are judged one item at a time', async () => {
  const ids = Array.from({ length: 50 }, newID)
  await mac.edit(...ids.map((id) => edit(id, at(1), { title: 'start' })))
  await pad.erase(...ids.slice(0, 10).map((id) => erase(id, at(2, 'b'), { title: at(1) })))
  // The first one names its erase, which no other item gains from.
  const { items } = await mac.edit(...ids.map((id, n) => edit(id, at(3), { title: 'Mac' }, n === 0 ? at(2, 'b') : at(1))))
  assert.deepEqual(new Set(items.map((item) => item.id)), new Set(ids.slice(1, 10)))
  const shown = Object.values(await service.shown())
  assert.equal(shown.filter((item) => item === 'erased').length, 9)
  assert.equal(shown.filter((item) => item !== 'erased' && item.title === 'Mac').length, 41)
})
