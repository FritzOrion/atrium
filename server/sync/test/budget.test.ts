import assert from 'node:assert/strict'
import { after, before, test } from 'node:test'
import { at, edit, erase, newID, Service, type Device } from './service.ts'

// D1 charges for each row read and written, and its free plan allows 5 million and 100,000 a day. SQLite's own plan for one of
// these statements once read 6.5 million rows for 100 notes, so the counts are checked with 5,000 notes there.

const COLUMNS = ['title', 'body', 'listID', 'deletedAt', 'color', 'extra', 'isPinned', 'score', 'thumbnail']
const NOTES = 5000
const PUSH = 200
const TEXTS = Object.fromEntries(COLUMNS.map((column) => [column, column === 'body' ? 'x'.repeat(1000) : 'short']))
const note = (id: string, time: string) => edit(id, time, TEXTS)
const seen = (time: string) => Object.fromEntries(COLUMNS.map((column) => [column, time]))

const service = await Service.start()
const ids = Array.from({ length: NOTES }, newID)
let mac: Device
before(async () => { mac = await service.device() })
after(service.close)

type Rows = { read: number; written: number }

/** Checks that no request that `work` makes reads or writes more rows than `most`. */
async function assertRows(t: { diagnostic(text: string): void }, most: Rows, work: () => Promise<unknown>) {
  const lines = await service.logged(work)
  assert.ok(lines.length > 0 && lines.every(({ code }) => code === 'ok'))
  const [read, written] = [Math.max(...lines.map((line) => line.read)), Math.max(...lines.map((line) => line.written))]
  t.diagnostic(`at most ${read} rows read and ${written} written in a request`)
  assert.ok(read <= most.read && written <= most.written, `${read} rows read and ${written} written`)
}

test('5,000 new notes of 9 fields write at most 15 rows each', (t) =>
  assertRows(t, { read: 100 * PUSH, written: 15 * PUSH }, async () => {
    for (let n = 0; n < NOTES; n += PUSH) await mac.edit(...ids.slice(n, n + PUSH).map((id) => note(id, at(1))))
  }))

test('one edit reads at most 50 rows', (t) =>
  assertRows(t, { read: 50, written: 5 }, () => mac.edit(edit(ids[2500]!, at(2), { title: 'edited' }, at(1)))))

test('a check with nothing new reads at most 15 rows', async (t) => {
  await mac.read(1000)
  await assertRows(t, { read: 15, written: 0 }, () => mac.page())
})

// A device sends what it had when it brings items back, 100 notes of 9 fields at once.
test('items that are changed, erased, edited too late and brought back read at most 300 rows each', async (t) => {
  const some = ids.slice(0, 100)
  const back = (id: string) => ({ ...note(id, at(5)), fields: note(id, at(5)).fields.map((field) => ({ ...field, base: at(4) })) })
  for (const work of [
    () => mac.edit(...some.map((id) => note(id, at(3)))),
    () => mac.erase(...some.map((id) => erase(id, at(4), seen(at(3))))),
    () => mac.edit(...some.map((id) => note(id, at(2)))),
    () => mac.edit(...some.map(back)),
  ]) {
    await assertRows(t, { read: 30_000, written: 2500 }, work)
  }
})

// A device comes back after a long time offline, and all that was edited there is gone.
test('1,000 edits to erased items read at most 100 rows each', async (t) => {
  const gone = ids.slice(1000, 2000)
  await mac.erase(...gone.map((id) => erase(id, at(4), seen(at(3)))))
  for (const time of [at(2), at(5)]) {
    await assertRows(t, { read: 100_000, written: 5000 }, () => mac.edit(...gone.map((id) => edit(id, time, { title: 'late' }, at(1)))))
  }
})

test('a page reads at most 50 rows for each of its items', (t) =>
  assertRows(t, { read: 5000, written: 0 }, () => mac.sync({ since: 0, limit: 100 })))
