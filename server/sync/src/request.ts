// What a device may ask. Everything it sends is checked here, once, and the rest of the service trusts these types.

type EditedField = { column: string; time: string; value: string | null; signature: string; base: string }
export type Edit = { table: string; id: string; fields: EditedField[] }
export type Erase = { table: string; id: string; time: string; seen: string; signature: string }
export type KeptKey = { table: string; id: string; column: string; time: string }

export type Push = { kind: 'edits'; items: Edit[] } | { kind: 'erases'; items: Erase[] }
export type SyncRequest = { epoch: string; mark: string; ask: Push | { kind: 'page'; since: number; limit: number } }
/** A page of kept values starts after the one `since` names, or at the first. */
export type KeptRequest = { kind: 'page'; since: KeptKey | null; limit: number } | { kind: 'remove'; keys: KeptKey[] }

/** A device that wants to sign in: its public key, and `mac`, `iphone` or `ipad`. */
export type NewDevice = { key: string; kind: string }
/** What Apple's sheet gave the device: a new passkey, or one that signed. */
export type MadePasskey = { id: string; clientData: string; attestation: string }
export type UsedPasskey = { id: string; clientData: string; authenticatorData: string; signature: string }
/** Before a set-up it has the code. Then `device` asks whether that device used it already. */
export type ChallengeRequest = { code: string | null; device: string }
export type SetUp = { challenge: string; code: string; device: NewDevice; passkey: MadePasskey }
export type SignIn = { challenge: string; device: NewDevice; passkey: UsedPasskey }
/** Who a request says it's from, from its header. It's only true once the signature is checked. */
export type Claim = { device: string; time: string; signature: string }
export type DevicesRequest = { kind: 'list' } | { kind: 'remove'; device: string }
/** The owner's keys, locked with a recovery code, and the signature of one of them. */
export type KeyCopy = { text: string; madeAt: number; replaces: string; signature: string }
/** Copies to add, and those to remove, exactly as they are here. */
export type KeyCopyRequest = { put: KeyCopy[]; remove: KeyCopy[] }

/** The service's clock for a request signed at the wrong time, who signed the device out, or the service's host for a wrong path. */
type RefusalDetails = { now?: number; removedBy?: 'itself' | 'another'; host?: string }

/**
 * A request the service turns down. The code goes to the device and the log, so it never holds anything the device sent.
 * `more` goes to the device beside it.
 */
export class Refusal extends Error {
  readonly status: number
  readonly code: string
  readonly more: RefusalDetails

  constructor(status: number, code: string, more: RefusalDetails = {}) {
    super(code)
    this.status = status
    this.code = code
    this.more = more
  }
}

/** The largest request of a device. A push goes to D1 as one value, and D1 takes at most 2,000,000 bytes in one. */
export const MAX_BODY = 1_900_000
/** The largest request of anyone else. A sign-in is under 2,000 bytes. */
export const MAX_OPEN_BODY = 10_000
/**
 * How many locked copies of the keys stay, one for each key that signed each code's. The owner rarely has more than one of
 * either. More than this would be someone else's, because the owner's devices take back what's out of date.
 */
export const MOST_COPIES = 64

const NAME = /^[A-Za-z_][A-Za-z0-9_]{0,63}$/
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/
/** Milliseconds, a counter, then random digits. */
const TIME = /^\d{13}-\d{6}-[0-9a-f]{16}$/
/** The name of a sealed format, such as `hq1`, then text without spaces (docs/privacy/encryption-format.md). */
const SEALED = /^hqr?[1-9][0-9]*\.[!-~]+$/

const RULES = {
  epoch: { pattern: /^([0-9a-f]{32})?$/, refusal: 'badEpoch' },
  mark: { pattern: /^(\d{1,15}:[0-9a-f]{32})?$/, refusal: 'badMark' },
  table: { pattern: NAME, refusal: 'badTable' },
  id: { pattern: UUID, refusal: 'badID' },
  column: { pattern: NAME, refusal: 'badColumn' },
  time: { pattern: TIME, refusal: 'badTime' },
  signature: { pattern: /^[!-~]{1,200}$/, refusal: 'badSignature' },
  /** When it ends, random digits, and the service's own signature of both (`login.ts`). */
  challenge: { pattern: /^\d{13}\.[0-9a-f]{32}\.[0-9a-f]{64}$/, refusal: 'badChallenge' },
  /** The letters and digits of a recovery code. At 5 random bits each, nobody guesses 16 of them in the hour they're good for. */
  code: { pattern: /^[0-9A-HJKMNP-TV-Z]{16}$/, refusal: 'badCode' },
  /** 65 bytes: 4, for a point that isn't compressed, then x and y. The last letter has 2 spare bits, so only one spelling is taken. */
  key: { pattern: /^B[A-P][\w-]{84}[AEIMQUYcgkosw048]$/, refusal: 'badKey' },
  kind: { pattern: /^(mac|iphone|ipad)$/, refusal: 'badKind' },
  device: { pattern: /^[0-9a-f]{64}$/, refusal: 'badDevice' },
  passkey: { pattern: /^[\w-]+$/, refusal: 'badPasskey' },
  /** The locked copy's format (docs/privacy/encryption-format.md). Nothing readable is spelled this way. 16 keys take 868 letters. */
  keyCopy: { pattern: /^hqr[1-9][0-9]*\.[!-~]{1,5000}$/, refusal: 'badCopy' },
  /** The copies that a code was made to replace, each by the start of its SHA-256. Only devices compare them. */
  replaces: { pattern: /^([0-9a-f]{32}( [0-9a-f]{32}){0,99})?$/, refusal: 'badCopy' },
}

type Input = Record<string, unknown>

export function parseSync(body: unknown): SyncRequest {
  const input = object(body, 'badRequest')
  const known = { epoch: text(input, 'epoch'), mark: text(input, 'mark') }
  switch (theOneOf(input, ['edits', 'erases', 'since'])) {
    case 'edits':
      return { ...known, ask: { kind: 'edits', items: unique(list(input.edits, edit, 'badEdits'), itemKey, 'repeatedItem') } }
    case 'erases':
      return { ...known, ask: { kind: 'erases', items: unique(list(input.erases, erase, 'badErases'), itemKey, 'repeatedItem') } }
    case 'since':
      return { ...known, ask: { kind: 'page', since: whole(input.since, 0, Number.MAX_SAFE_INTEGER, 'badSince'), limit: limit(input) } }
  }
}

export function parseKept(body: unknown): KeptRequest {
  const input = object(body, 'badRequest')
  switch (theOneOf(input, ['since', 'remove'])) {
    case 'since':
      return { kind: 'page', since: input.since === null ? null : keptKey(object(input.since, 'badSince')), limit: limit(input) }
    case 'remove':
      return { kind: 'remove', keys: list(input.remove, keptKey, 'badRemove') }
  }
}

export function parseChallenge(body: unknown): ChallengeRequest {
  const input = object(body, 'badRequest')
  return { code: 'code' in input ? text(input, 'code') : null, device: text(input, 'device') }
}

export function parseSetUp(body: unknown): SetUp {
  const input = object(body, 'badRequest')
  const passkey = object(input.passkey, 'badPasskey')
  return {
    challenge: text(input, 'challenge'),
    code: text(input, 'code'),
    device: newDevice(input),
    passkey: { id: text(passkey, 'id', 'passkey'), clientData: text(passkey, 'clientData', 'passkey'), attestation: text(passkey, 'attestation', 'passkey') },
  }
}

export function parseSignIn(body: unknown): SignIn {
  const input = object(body, 'badRequest')
  const passkey = object(input.passkey, 'badPasskey')
  return {
    challenge: text(input, 'challenge'),
    device: newDevice(input),
    passkey: {
      id: text(passkey, 'id', 'passkey'),
      clientData: text(passkey, 'clientData', 'passkey'),
      authenticatorData: text(passkey, 'authenticatorData', 'passkey'),
      signature: text(passkey, 'signature', 'passkey'),
    },
  }
}

function newDevice(input: Input): NewDevice {
  const device = object(input.device, 'badDevice')
  return { key: text(device, 'key'), kind: text(device, 'kind') }
}

/** `Atrium <device ID>.<time in ms>.<signature>`, or nothing if the header is anything else. */
export function parseClaim(header: string | null): Claim | undefined {
  const [, device, time, signature] = /^Atrium ([0-9a-f]{64})\.(\d{13})\.([\w-]{86})$/.exec(header ?? '') ?? []
  return device && time && signature ? { device, time, signature } : undefined
}

export function parseDevices(body: unknown): DevicesRequest {
  const input = object(body, 'badRequest')
  return 'remove' in input ? { kind: 'remove', device: text(input, 'remove', 'device') } : { kind: 'list' }
}

export function parseKeyCopy(body: unknown): KeyCopyRequest {
  const input = object(body, 'badRequest')
  const [put, remove] = [input.put ?? [], input.remove ?? []].map((copies) => {
    if (!Array.isArray(copies) || copies.length > MOST_COPIES) throw new Refusal(400, 'badCopy')
    return copies
  }) as [unknown[], unknown[]]
  if (!remove.every(isCopy)) throw new Refusal(400, 'badCopy')
  return { put: put.map((copy) => newKeyCopy(object(copy, 'badCopy'))), remove }
}

/** What to remove is only compared with what's here. That can break any rule, once someone else has written it. */
function isCopy(input: unknown): input is KeyCopy {
  const { text, madeAt, replaces, signature } = object(input, 'badCopy')
  return [text, replaces, signature].every((part) => typeof part === 'string') && Number.isSafeInteger(madeAt)
}

function newKeyCopy(input: Input): KeyCopy {
  const madeAt = whole(input.madeAt, 0, 9_999_999_999_999, 'badCopy')
  return { text: text(input, 'text', 'keyCopy'), madeAt, replaces: text(input, 'replaces'), signature: text(input, 'signature') }
}

function edit(input: Input): Edit {
  const fields = unique(list(input.fields, field, 'badFields'), ({ column }) => column, 'repeatedField')
  return { table: text(input, 'table'), id: text(input, 'id'), fields }
}

function field(input: Input): EditedField {
  const { value, base } = input
  // An item's ID syncs as it is. Anything else must be sealed, so a bug in the app can't put readable text here.
  if (value !== null && !matches(value, SEALED) && !matches(value, UUID)) throw new Refusal(400, 'badValue')
  if (!isTimeOrNone(base)) throw new Refusal(400, 'badBase')
  return { column: text(input, 'column'), time: text(input, 'time'), value, signature: text(input, 'signature'), base }
}

function erase(input: Input): Erase {
  return {
    table: text(input, 'table'),
    id: text(input, 'id'),
    time: text(input, 'time'),
    seen: seen(input.seen),
    signature: text(input, 'signature'),
  }
}

/** The exact text the device signed. Only its shortest spelling is taken, so everyone who reads it finds the same times. */
function seen(input: unknown): string {
  if (typeof input !== 'string') throw new Refusal(400, 'badSeen')
  const times = object(json(input, 'badSeen'), 'badSeen')
  const valid = Object.entries(times).every(([column, time]) => matches(column, NAME) && isTimeOrNone(time))
  if (!valid || JSON.stringify(times) !== input) throw new Refusal(400, 'badSeen')
  return input
}

function keptKey(input: Input): KeptKey {
  return { table: text(input, 'table'), id: text(input, 'id'), column: text(input, 'column'), time: text(input, 'time') }
}

const itemKey = ({ table, id }: { table: string; id: string }) => `${table}/${id}`
const limit = (input: Input) => whole(input.limit ?? 200, 1, 1000, 'badLimit')

/** Which of these the request holds. There must be one, so it's never unclear what was asked. */
function theOneOf<Kind extends string>(input: Input, kinds: Kind[]): Kind {
  const [kind, another] = kinds.filter((kind) => kind in input)
  if (kind === undefined || another !== undefined) throw new Refusal(400, 'badRequest')
  return kind
}

function text(input: Input, name: keyof typeof RULES): string
function text(input: Input, name: string, rule: keyof typeof RULES): string
function text(input: Input, name: string, rule = name as keyof typeof RULES): string {
  const value = input[name]
  const { pattern, refusal } = RULES[rule]
  if (!matches(value, pattern)) throw new Refusal(400, refusal)
  return value
}

const matches = (input: unknown, pattern: RegExp): input is string => typeof input === 'string' && pattern.test(input)
const isTimeOrNone = (input: unknown): input is string => input === '' || matches(input, TIME)

function whole(input: unknown, least: number, most: number, refusal: string): number {
  if (typeof input !== 'number' || !Number.isSafeInteger(input) || input < least || input > most) throw new Refusal(400, refusal)
  return input
}

function list<One>(input: unknown, parse: (one: Input) => One, refusal: string): One[] {
  if (!Array.isArray(input)) throw new Refusal(400, refusal)
  return input.map((one) => parse(object(one, refusal)))
}

function unique<One>(all: One[], key: (one: One) => string, refusal: string): One[] {
  if (new Set(all.map(key)).size < all.length) throw new Refusal(400, refusal)
  return all
}

export function object(input: unknown, refusal: string): Input {
  if (typeof input !== 'object' || input === null || Array.isArray(input)) throw new Refusal(400, refusal)
  return input as Input
}

/** Reads no more than `most` bytes, whatever length the request claims to have. */
export async function readBody(request: Request, most: number): Promise<ArrayBuffer> {
  const chunks: Uint8Array[] = []
  let bytes = 0
  for await (const chunk of request.body ?? []) {
    bytes += chunk.byteLength
    if (bytes > most) throw new Refusal(413, 'tooLarge')
    chunks.push(chunk)
  }
  return new Blob(chunks).arrayBuffer()
}

/** JSON.parse quotes its input when it fails, so its own error goes no further. */
export function json(input: string, refusal: string): unknown {
  try {
    return JSON.parse(input)
  } catch {
    throw new Refusal(400, refusal)
  }
}
