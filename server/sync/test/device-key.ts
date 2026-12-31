import { isoBase64URL, isoUint8Array } from '@simplewebauthn/server/helpers'

// A device's side of the login, as the contract in README.md puts it. It runs on Node and on Cloudflare's runtime.

const P256 = { name: 'ECDSA', namedCurve: 'P-256', hash: 'SHA-256' }
const sha256 = async (bytes: BufferSource) => isoUint8Array.toHex(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
const utf8 = (text: string) => new TextEncoder().encode(text)

/** A made-up host, which the passkey and each request's signature name. */
export const HOST = 'sync.example.com'

/** The key a device makes for itself. A real one's private half never leaves its Secure Enclave. */
export class DeviceKey {
  static async make(): Promise<DeviceKey> {
    const { publicKey, privateKey } = (await crypto.subtle.generateKey(P256, false, ['sign', 'verify'])) as CryptoKeyPair
    const bytes = new Uint8Array((await crypto.subtle.exportKey('raw', publicKey)) as ArrayBuffer)
    return new DeviceKey(isoBase64URL.fromBuffer(bytes), await sha256(bytes), privateKey)
  }

  /** The public half, as the service gets it. */
  readonly key: string
  /** What the service calls this device. */
  readonly id: string
  readonly #private: CryptoKey

  private constructor(key: string, id: string, privateKey: CryptoKey) {
    this.key = key
    this.id = id
    this.#private = privateKey
  }

  /** The header that signs a request. */
  async authorization(path: string, body: string | ArrayBuffer, now: number, host = HOST): Promise<string> {
    const hash = await sha256(typeof body === 'string' ? utf8(body) : body)
    const time = String(now).padStart(13, '0')
    const signature = await crypto.subtle.sign(P256, this.#private, utf8(['atrium-request-v1', host, path, time, hash].join('\n')))
    return `Atrium ${this.id}.${time}.${isoBase64URL.fromBuffer(new Uint8Array(signature))}`
  }

  /** Signs the device in without a passkey, straight in the database, for tests that aren't about signing in. */
  async add(login: D1Database, signedInAt: number, seenAt = signedInAt): Promise<void> {
    await login.prepare('INSERT INTO devices VALUES (?, ?, ?, ?, ?, NULL, NULL)').bind(this.id, 'mac', this.key, signedInAt, seenAt).run()
  }
}
