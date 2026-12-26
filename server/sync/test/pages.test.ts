import assert from 'node:assert/strict'
import { after, beforeEach, test } from 'node:test'
import type { Item } from '../src/sync.ts'
import { at, edit, erase, newID, Service, type Device } from './service.ts'

const service = await Service.start()
let mac: Device, pad: Device
beforeEach(async () => {
  await service.empty()
  mac = await service.device()
  pad = await service.device()
})
after(service.close)

/** About this many bytes of ciphertext once sent. */
const textOf = (bytes: number) => 'x'.repeat((bytes * 3) / 4)

test('an empty service has nothing to read, and no mark', async () => {
  const page = await mac.page()
  assert.deepEqual([page.items, page.cursor, page.more, page.mark], [[], 0, false, ''])
})

test('a page holds as many items as asked for, and the next one starts after it', async () => {
  const ids = Array.from({ length: 5 }, newID)
  for (const id of ids) await mac.edit(edit(id, at(1), { title: 'start' }))
  const pages = [await pad.page(2), await pad.page(2), await pad.page(2)]
  assert.deepEqual(pages.map((page) => page.items.map((item) => item.id)), [ids.slice(0, 2), ids.slice(2, 4), ids.slice(4)])
  assert.deepEqual(pages.map((page) => page.more), [true, true, false])
})

test('no change is missed while items change between pages, and none is split', async () => {
  const ids = Array.from({ length: 30 }, newID)
  await mac.edit(...ids.map((id) => edit(id, at(1), { title: 'start', body: 'start', color: 'start' })))
  const got = new Map<string, Item>()
  let time = 2
  for await (const page of pad.pages(4)) {
    for (const item of page.items) got.set(item.id, item)
    assert.ok(page.items.every((item) => 'erased' in item || item.fields.length === 3))
    if (time > 12) continue
    // One item the iPad has read, one it hasn't, and an erase.
    const [read, unread, gone] = [ids[time]!, ids[29 - time]!, ids[14 + (time % 3)]!]
    await mac.edit(edit(read, at(time), { title: `edit ${time}` }, at(1)), edit(unread, at(time), { body: `edit ${time}` }, at(1)))
    await mac.erase(erase(gone, at(time), { title: at(time), body: at(time), color: at(time) }))
    time++
  }
  const all = await (await service.device()).read()
  assert.deepEqual(new Map([...got].sort()), new Map(all.map((item): [string, Item] => [item.id, item]).sort((a, b) => (a[0] < b[0] ? -1 : 1))))
})

test('a page stops near 2 MB, whatever number of items was asked for', async () => {
  const ids = Array.from({ length: 12 }, newID)
  for (const id of ids) await mac.edit(edit(id, at(1), { title: 'start', body: textOf(500_000) }))
  const pages = await Array.fromAsync(pad.pages(200))
  for (const page of pages) {
    const size = JSON.stringify(page).length
    assert.ok(size > (page.more ? 1_900_000 : 0) && size < 2_600_000, `a page of ${size} bytes`)
  }
  const items = pages.flatMap((page) => page.items)
  assert.deepEqual(items.map((item) => item.id), ids)
  assert.ok(items.every((item) => 'fields' in item && item.fields.length === 2))
})

test('many small items fill a page to 2 MB too', async () => {
  const texts = Object.fromEntries(Array.from({ length: 20 }, (_, n) => [`field${n}`, 'short']))
  for (let push = 0; push < 4; push++) await mac.edit(...Array.from({ length: 200 }, () => edit(newID(), at(1), texts)))
  const size = JSON.stringify(await pad.page(1000)).length
  assert.ok(size > 1_700_000 && size < 2_300_000, `a page of ${size} bytes`)
})

test('an item with only empty fields does not hide the ones before it', async () => {
  const ids = Array.from({ length: 4 }, newID)
  for (const id of ids.slice(0, 3)) await mac.edit(edit(id, at(1), { body: textOf(1_500_000) }))
  await mac.edit(edit(ids[3]!, at(1), { listID: null }))
  assert.deepEqual((await pad.read()).map((item) => item.id), ids)
})

test('an item larger than a page comes whole', async () => {
  const id = newID()
  for (const column of ['body', 'notes', 'draft']) await mac.edit(edit(id, at(1), { [column]: textOf(1_000_000) }))
  const { items, more } = await pad.page()
  assert.deepEqual([items.length, more], [1, false])
  assert.ok('fields' in items[0]! && items[0].fields.length === 3)
})

test('kept texts are listed in pages and removed by name', async () => {
  const ids = Array.from({ length: 5 }, newID)
  await mac.edit(...ids.map((id) => edit(id, at(2), { title: 'Mac' })))
  await pad.edit(...ids.map((id, n) => edit(id, at(1, 'b'), { title: `iPad ${n}` })))

  const pages = await Array.fromAsync(service.keptPages(2))
  assert.deepEqual(pages.map((page) => page.kept.length), [2, 2, 1])
  const all = pages.flatMap((page) => page.kept)
  assert.deepEqual(new Set(all.map((text) => text.id)), new Set(ids))
  const [sent] = edit(ids[0]!, at(1, 'b'), { title: 'iPad 0' }).fields
  const { base, ...field } = sent!
  assert.deepEqual(all.find((text) => text.id === ids[0]), { table: 'sealedNotes', id: ids[0], ...field })

  const remove = ids.slice(0, 2).map((id) => ({ table: 'sealedNotes', id, column: 'title', time: at(1, 'b') }))
  for (let times = 0; times < 2; times++) {
    assert.deepEqual(await service.post('/v1/kept', { remove }), { status: 200, reply: {} })
    assert.deepEqual(await service.kept(), ['iPad 2', 'iPad 3', 'iPad 4'])
  }
  // Only the exact one named goes.
  await service.post('/v1/kept', { remove: [{ ...remove[0], id: ids[2], time: at(1) }] })
  assert.equal((await service.kept()).length, 3)
})

test('a page of kept texts stops near 2 MB', async () => {
  const ids = Array.from({ length: 6 }, newID)
  for (const id of ids) {
    await mac.edit(edit(id, at(2), { body: 'Mac' }))
    await pad.edit(edit(id, at(1, 'b'), { body: textOf(700_000) }))
  }
  const pages = await Array.fromAsync(service.keptPages())
  assert.deepEqual(pages.map((page) => page.kept.length), [3, 3])
})
