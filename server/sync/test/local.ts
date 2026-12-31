import service from '../src/index.ts'
import type { Env } from '../src/service.ts'
import { answerAnyone, isOnThisMac } from './stand-in.ts'

// The service as `pnpm dev` and the sync test app (`scripts/sync-app.py`) run it: on this Mac, for anyone there. It's in no
// `wrangler.toml`, so deploying the service never deploys this. Online it would answer nobody.
export default {
  ...service,
  async fetch(request, env) {
    if (!isOnThisMac(request, env)) return new Response('Not found', { status: 404 })
    return answerAnyone(request, env, Date.now())
  },
} satisfies ExportedHandler<Env & { ATRIUM_LOCAL_ONLY?: string }>
