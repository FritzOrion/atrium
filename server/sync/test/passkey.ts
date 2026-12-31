import { createHash, generateKeyPairSync, randomBytes, sign, type KeyObject } from 'node:crypto'
import { isoCBOR } from '@simplewebauthn/server/helpers'
import type { DeviceKey } from './device-key.ts'

// Stands in for Apple's sheet: it makes a passkey and signs with it, in the same bytes.

const PRESENT = 0x01, RECOGNIZED = 0x04, SYNCS = 0x18, HOLDS_KEY = 0x40
const ES256 = -7
const base64url = (bytes: Uint8Array) => Buffer.from(bytes).toString('base64url')
const sha256 = (bytes: Uint8Array | string) => createHash('sha256').update(bytes).digest()

/** What a test can get wrong. */
export type Mistakes = {
  /** What the sheet says it was for. */
  type?: string
  /** The page or app that asked. */
  origin?: string
  /** The host the passkey belongs to. */
  host?: string
  /** Whether Face ID or Touch ID recognized the owner. */
  isRecognized?: boolean
  /** Says who made the device. Atrium never asks for this. */
  attests?: boolean
}

/** What the sheet signs for a device that wants to sign in. */
export const toSign = (challenge: string, device: DeviceKey, kind: string) =>
  base64url(sha256(`atrium-sign-in-v1\n${challenge}\n${device.key}\n${kind}`))

export class MadeUpPasskey {
  readonly id: string
  readonly #private: KeyObject
  readonly #cose: Uint8Array

  constructor(id = base64url(randomBytes(20))) {
    const { publicKey, privateKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' })
    const { x, y } = publicKey.export({ format: 'jwk' }) as { x: string; y: string }
    const coordinate = (text: string) => new Uint8Array(Buffer.from(text, 'base64url'))
    this.id = id
    this.#private = privateKey
    this.#cose = isoCBOR.encode(new Map<number, number | Uint8Array>([[1, 2], [3, ES256], [-1, 1], [-2, coordinate(x)], [-3, coordinate(y)]]))
  }

  made(signed: string, mistakes: Mistakes = {}) {
    const id = Buffer.from(this.id, 'base64url')
    const clientData = this.#clientData('webauthn.create', signed, mistakes)
    const credential = [Buffer.alloc(16), Buffer.from([0, id.length]), id, this.#cose]
    const data = Buffer.concat([this.#data(HOLDS_KEY, mistakes), ...credential])
    const signature = sign('sha256', Buffer.concat([data, sha256(clientData)]), this.#private)
    const statement = mistakes.attests ? new Map<string, number | Uint8Array>([['alg', ES256], ['sig', new Uint8Array(signature)]]) : new Map()
    const attestation = isoCBOR.encode(new Map<string, string | Map<string, number | Uint8Array> | Uint8Array>([
      ['fmt', mistakes.attests ? 'packed' : 'none'], ['attStmt', statement], ['authData', new Uint8Array(data)],
    ]))
    return { id: this.id, clientData: base64url(clientData), attestation: base64url(attestation) }
  }

  used(signed: string, mistakes: Mistakes = {}) {
    const clientData = this.#clientData('webauthn.get', signed, mistakes)
    const data = this.#data(0, mistakes)
    const signature = sign('sha256', Buffer.concat([data, sha256(clientData)]), this.#private)
    return { id: this.id, clientData: base64url(clientData), authenticatorData: base64url(data), signature: base64url(signature) }
  }

  #clientData(type: string, challenge: string, mistakes: Mistakes): Buffer {
    return Buffer.from(JSON.stringify({ type: mistakes.type ?? type, challenge, origin: mistakes.origin ?? 'https://sync.example.com' }))
  }

  /** The host, how the owner was recognized, and a count of uses that stays 0. */
  #data(flags: number, { host = 'sync.example.com', isRecognized = true }: Mistakes): Buffer {
    return Buffer.concat([sha256(host), Buffer.from([PRESENT | SYNCS | flags | (isRecognized ? RECOGNIZED : 0)]), Buffer.alloc(4)])
  }
}
