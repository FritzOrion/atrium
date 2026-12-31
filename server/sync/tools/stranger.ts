import { setTimeout as wait } from 'node:timers/promises'
import { ROUTES } from '../src/service.ts'
import { DeviceKey } from '../test/device-key.ts'
import type { Settings } from './cloudflare.ts'

// Checks the service that's online the way a stranger finds it. Nothing it sends changes anything there.

type Send = (request: Request) => Promise<Response>
type Expected = { what: string; path: string; init: RequestInit; status: number; reply: object }

const JSON_TYPE = { 'content-type': 'application/json' }

/** What's wrong with the service, in words. Nothing, if every stranger is refused and Apple finds the app. */
export async function problems({ host, app }: Settings, send: Send = fetch): Promise<string[]> {
  const key = await DeviceKey.make()
  const post = (body: object, headers = {}): RequestInit =>
    ({ method: 'POST', headers: { ...JSON_TYPE, ...headers }, body: JSON.stringify(body) })
  const refused = { status: 401, reply: { error: 'signedOut' } }
  const code = '0'.repeat(16)
  const signIn = { challenge: `${Date.now()}.${'0'.repeat(32)}.${'0'.repeat(64)}`, device: { key: key.key, kind: 'mac' } }
  const passkey = { id: 'AAAA', clientData: 'AAAA' }
  const tooLate = { status: 410, reply: { error: 'tooLate' } }
  const signed = Object.keys(ROUTES).filter((path) => ROUTES[path]!.for === 'device')
  const expected: Expected[] = [
    {
      what: 'Apple, looking for the app that may use the passkeys', path: '/.well-known/apple-app-site-association', init: {},
      status: 200, reply: { webcredentials: { apps: [app] } },
    },
    // Each device signs the host, so a service that's set for another one refuses them all.
    { what: 'someone looking around', path: '/', init: {}, status: 404, reply: { error: 'notFound', host } },
    {
      // The login's database has to be there for this answer.
      what: 'someone who guesses a setup code', path: '/v1/challenge', init: post({ device: key.id, code }),
      status: 403, reply: { error: 'wrongCode' },
    },
    {
      what: 'someone who makes up a passkey', path: '/v1/set-up',
      init: post({ ...signIn, code, passkey: { ...passkey, attestation: 'AAAA' } }), ...tooLate,
    },
    {
      what: 'someone who makes up a sign-in', path: '/v1/sign-in',
      init: post({ ...signIn, passkey: { ...passkey, authenticatorData: 'AAAA', signature: 'AAAA' } }), ...tooLate,
    },
    ...signed.map((path) => ({ what: 'a request without a signature', path, init: post({}), ...refused })),
    ...(await Promise.all(
      signed.map(async (path) => {
        const authorization = await key.authorization(path, '{}', Date.now(), host)
        return { what: 'a device that never signed in', path, init: post({}, { authorization }), ...refused }
      }),
    )),
  ]
  try {
    const found = await Promise.all(expected.map((one) => problem(host, one, send)))
    return found.filter((problem) => problem !== undefined)
  } catch (error) {
    const { message, cause } = error as Error
    return [`${host} didn't answer: ${cause instanceof Error ? cause.message : message}`]
  }
}

async function problem(host: string, { what, path, init, status, reply }: Expected, send: Send): Promise<string | undefined> {
  // Apple doesn't follow a redirect either.
  const request = new Request(`https://${host}${path}`, { ...init, redirect: 'manual', signal: AbortSignal.timeout(15_000) })
  const response = await send(request)
  const isJSON = response.headers.get('content-type')?.startsWith('application/json') === true
  const [wanted, got] = [`${status} ${JSON.stringify(reply)}`, `${response.status} ${isJSON ? await response.text() : 'and no JSON'}`]
  return got === wanted ? undefined : `${path}, for ${what}: expected ${wanted}, got ${got.slice(0, 300)}`
}

/** The same, trying again for as long as `minutes`, because a new address and its certificate take a while. */
export async function problemsAfter(minutes: number, settings: Settings): Promise<string[]> {
  const end = Date.now() + minutes * 60_000
  // A Mac that asks for an address too early remembers for a while that it isn't there.
  await wait(10_000)
  while (true) {
    const found = await problems(settings)
    if (found.length === 0 || Date.now() > end) return found
    await wait(5_000)
  }
}
