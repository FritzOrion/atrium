import { isoBase64URL, isoUint8Array } from '@simplewebauthn/server/helpers'
import type { Database, Statement } from './database.ts'
import { isSignedBy, newPasskey } from './passkey.ts'
import { MAX_BODY, parseClaim, readBody, Refusal, type DevicesRequest, type NewDevice, type SetUp, type SignIn } from './request.ts'

// Who may use the service: the owner's devices, and nobody else.
//
// A setup code makes the owner's passkey. The passkey signs in a device by signing the device's own key. From then on, the
// device signs every request with that key, until another one removes it.

declare const checked: unique symbol
/** The device that signed the request being answered. Only `signedRequest` gives one, so what needs one can't skip its checks. */
export type DeviceID = string & { readonly [checked]: true }
export type ListedDevice = { id: string; kind: string; signedInAt: number; seenAt: number; isThis: boolean }

const MINUTE = 60_000
const CHALLENGE_LASTS = 5 * MINUTE
/** How far a device's clock may be from the service's, and so how long a request is good for. */
const CLOCK_ALLOWANCE = 10 * MINUTE
/** `seenAt` is only written once it's this old, so that a check writes nothing. */
const SEEN_LASTS = 10 * MINUTE

const SECRET = 'SELECT secret FROM login'
const PASSKEY = 'SELECT id, publicKey FROM passkey'

// Each sign-in is judged where it's written, in one transaction, because another one may have come first. A device that asks
// again gets the same answer as before, and changes nothing.

/** The code, if this device may still use it. A removed device's key is refused, and leaves the code for its next key. */
const GOOD_CODE = `FROM setupCodes WHERE hash = ?1 AND usedBy IS NULL AND until >= ?2
  AND NOT EXISTS (SELECT 1 FROM devices WHERE id = ?3 AND removedAt IS NOT NULL)`
const REPLACE_PASSKEY = `INSERT INTO passkey SELECT 1, ?4, ?5, ?2 ${GOOD_CODE}
  ON CONFLICT DO UPDATE SET id = excluded.id, publicKey = excluded.publicKey, madeAt = excluded.madeAt`
const ADD_DEVICE_BY_CODE = `INSERT INTO devices SELECT ?3, ?4, ?5, ?2, ?2, NULL ${GOOD_CODE} ON CONFLICT DO NOTHING`
const USE_CODE = `UPDATE setupCodes SET usedBy = ?3 WHERE hash IN (SELECT hash ${GOOD_CODE})`
/** The device, if it was removed or if this code signed it in. Once a later code replaced the passkey, this one no longer counts. */
const SET_UP_DEVICE = `SELECT removedAt FROM devices WHERE id = ?1 AND (removedAt IS NOT NULL
  OR EXISTS (SELECT 1 FROM setupCodes WHERE hash = ?2 AND usedBy = ?1) AND EXISTS (SELECT 1 FROM passkey WHERE id = ?3 AND publicKey = ?4))`

/** Nothing happens if the passkey was replaced since it was checked. */
const ADD_DEVICE_BY_PASSKEY = `INSERT INTO devices SELECT ?1, ?2, ?3, ?4, ?4, NULL FROM passkey WHERE id = ?5 AND publicKey = ?6 ON CONFLICT DO NOTHING`
const SIGNED_IN_DEVICE = 'SELECT removedAt FROM devices WHERE id = ?1'

const ACTIVE_DEVICE = 'SELECT publicKey, seenAt FROM devices WHERE id = ?1 AND removedAt IS NULL'
const SEEN = 'UPDATE devices SET seenAt = ?2 WHERE id = ?1'
const REMOVE = 'UPDATE devices SET removedAt = ?2 WHERE id = ?1 AND removedAt IS NULL'
const LIST = 'SELECT id, kind, signedInAt, seenAt, id = ?1 AS isThis FROM devices WHERE removedAt IS NULL ORDER BY signedInAt, id'

const TIDY_CODES = 'DELETE FROM setupCodes WHERE until < ?1'

/** Something for a passkey to sign. The service signs it instead of storing it, so strangers can't fill the database. */
export async function newChallenge(login: Database, now: number): Promise<string> {
  const [[{ secret }]] = (await login.run([SECRET])) as [[{ secret: string }]]
  const challenge = `${now + CHALLENGE_LASTS}.${isoUint8Array.toHex(crypto.getRandomValues(new Uint8Array(16)))}`
  const signature = await crypto.subtle.sign('HMAC', await challengeKey(secret), utf8(challenge))
  return `${challenge}.${isoUint8Array.toHex(new Uint8Array(signature))}`
}

/** Makes this the owner's passkey and signs the device in, if the code is good. Gives the device's ID. */
export async function setUp(login: Database, { challenge, code, device, passkey }: SetUp, host: string, now: number): Promise<string> {
  const id = await deviceID(device.key)
  const [[{ secret }]] = (await login.run([SECRET])) as [[{ secret: string }]]
  await checkChallenge(challenge, secret, now)
  const made = await newPasskey(passkey, await toSign(challenge, device), host)
  if (!made) throw new Refusal(403, 'wrongPasskey')
  const hash = await sha256(utf8(code))
  const [, , , found] = await login.run(
    [REPLACE_PASSKEY, hash, now, id, made.id, made.publicKey],
    [ADD_DEVICE_BY_CODE, hash, now, id, device.kind, device.key],
    [USE_CODE, hash, now, id],
    [SET_UP_DEVICE, id, hash, made.id, made.publicKey],
  )
  return signedInOr('wrongCode', id, found as RemovedAt[])
}

/** Signs the device in, if the owner's passkey signed its key. Gives the device's ID. */
export async function signIn(login: Database, { challenge, device, passkey: used }: SignIn, host: string, now: number): Promise<string> {
  const id = await deviceID(device.key)
  const [[{ secret }], [passkey]] = (await login.run([SECRET], [PASSKEY])) as [[{ secret: string }], [{ id: string; publicKey: string }?]]
  await checkChallenge(challenge, secret, now)
  if (!passkey) throw new Refusal(409, 'notSetUp')
  if (!(await isSignedBy(passkey, used, await toSign(challenge, device), host))) throw new Refusal(403, 'wrongPasskey')
  const [, found] = await login.run(
    [ADD_DEVICE_BY_PASSKEY, id, device.kind, device.key, now, passkey.id, passkey.publicKey],
    [SIGNED_IN_DEVICE, id],
  )
  return signedInOr('wrongPasskey', id, found as RemovedAt[])
}

/** Checks that one of the owner's devices signed this request, and gives what it sent. A stranger's body is never read. */
export async function signedRequest(login: Database, request: Request, host: string, path: string, now: number): Promise<{ device: DeviceID; body: ArrayBuffer }> {
  const claim = parseClaim(request.headers.get('authorization'))
  if (!claim) throw new Refusal(401, 'signedOut')
  const [[device]] = (await login.run([ACTIVE_DEVICE, claim.device])) as [[{ publicKey: string; seenAt: number }?]]
  if (!device) throw new Refusal(401, 'signedOut')
  const body = await readBody(request, MAX_BODY)
  const signed = utf8(['atrium-request-v1', host, path, claim.time, await sha256(body)].join('\n'))
  const signature = isoBase64URL.toBuffer(claim.signature)
  if (!(await crypto.subtle.verify(ECDSA, await publicKey(device.publicKey), signature, signed))) throw new Refusal(401, 'wrongSignature')
  if (Math.abs(now - Number(claim.time)) > CLOCK_ALLOWANCE) throw new Refusal(401, 'badClock', { now })
  if (device.seenAt < now - SEEN_LASTS) await login.run([SEEN, claim.device, now])
  return { device: claim.device as DeviceID, body }
}

/** The devices that are signed in, after removing one if that's what was asked. */
export async function devices(login: Database, request: DevicesRequest, asking: DeviceID, now: number): Promise<ListedDevice[]> {
  const remove: Statement[] = request.kind === 'remove' ? [[REMOVE, request.device, now]] : []
  const listed = (await login.run(...remove, [LIST, asking])).at(-1) as (Omit<ListedDevice, 'isThis'> & { isThis: number })[]
  return listed.map((device) => ({ ...device, isThis: device.isThis === 1 }))
}

export async function tidyCodes(login: Database, now: number): Promise<void> {
  await login.run([TIDY_CODES, now])
}

type RemovedAt = { removedAt: number | null }

function signedInOr(refusal: string, id: string, [found]: RemovedAt[]): string {
  if (!found) throw new Refusal(403, refusal)
  if (found.removedAt !== null) throw new Refusal(401, 'signedOut')
  return id
}

/** A challenge that isn't this service's counts as ended too: the device then asks for a new one. */
async function checkChallenge(challenge: string, secret: string, now: number): Promise<void> {
  const [until = '', random = '', signature = ''] = challenge.split('.')
  const isOurs = await crypto.subtle.verify('HMAC', await challengeKey(secret), isoUint8Array.fromHex(signature), utf8(`${until}.${random}`))
  if (!isOurs || now > Number(until)) throw new Refusal(410, 'tooLate')
}

const challengeKey = (secret: string) => crypto.subtle.importKey('raw', utf8(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign', 'verify'])

/** What the passkey signs. It names the device, so nobody can use the answer to sign in another. */
async function toSign(challenge: string, { key, kind }: NewDevice): Promise<string> {
  const text = utf8(['atrium-sign-in-v1', challenge, key, kind].join('\n'))
  return isoBase64URL.fromBuffer(new Uint8Array(await crypto.subtle.digest('SHA-256', text)))
}

/** The SHA-256 of the key's bytes. A key that could never check a signature is refused here, before it's stored. */
async function deviceID(key: string): Promise<string> {
  await publicKey(key).catch(() => { throw new Refusal(400, 'badKey') })
  return sha256(isoBase64URL.toBuffer(key))
}

const ECDSA = { name: 'ECDSA', namedCurve: 'P-256', hash: 'SHA-256' }
const publicKey = (key: string) => crypto.subtle.importKey('raw', isoBase64URL.toBuffer(key), ECDSA, false, ['verify'])

const sha256 = async (bytes: BufferSource) => isoUint8Array.toHex(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
const utf8 = (text: string) => new TextEncoder().encode(text)
