import { answer, type Env } from '../src/service.ts'
import { DeviceKey, HOST } from './device-key.ts'

// Lets a program on this Mac use the service without signing in. It signs each request as a made-up device does, and the
// service then answers as it would online. So the service needs no way around its login, which a mistake could deploy.

/** The made-up host, and a made-up app. */
export const SETTINGS = { ATRIUM_SYNC_HOST: HOST, ATRIUM_APP_ID: 'ABCDE12345.com.example.atrium' }

/** Whether this runs on the owner's Mac. Online, a request's host is never this one, and nothing sets the variable there. */
export function isOnThisMac(request: Request, env: { ATRIUM_LOCAL_ONLY?: string }): boolean {
  return env.ATRIUM_LOCAL_ONLY === 'yes' && ['localhost', '127.0.0.1'].includes(new URL(request.url).hostname)
}

/** Made at the first request, and again whenever the runtime starts anew. */
let device: DeviceKey | undefined

export async function answerAnyone(request: Request, databases: Pick<Env, 'DB' | 'LOGIN'>, clock: () => number): Promise<Response> {
  if (!device) {
    const made = await DeviceKey.make()
    // Seen in the far future, so that no request writes when it was seen, whatever time a test makes up.
    await made.add(databases.LOGIN, clock(), 9_999_999_999_999)
    device = made
  }
  const headers = new Headers(request.headers)
  const body = await request.arrayBuffer()
  headers.set('authorization', await device.authorization(new URL(request.url).pathname, body, clock()))
  const { method } = request
  const signed = new Request(request.url, { method, headers, ...(method !== 'GET' && method !== 'HEAD' && { body }) })
  return answer(signed, { ...databases, ...SETTINGS }, clock)
}
