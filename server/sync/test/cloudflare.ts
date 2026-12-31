import { spawn } from 'node:child_process'
import { createServer } from 'node:http'
import type { AddressInfo } from 'node:net'
import { dirname, join } from 'node:path'

// Stands in for Cloudflare's API, so that the real Wrangler can deploy from a real terminal without an account.

/** What the account has already. */
export type Account = { address?: 'free' | 'in use'; wasEditedElsewhere?: boolean }

/** Runs `publish` in a terminal, where someone answers each of Wrangler's questions the same way. */
export async function deployInTerminal(config: string, answer: 'yes' | 'no', { address = 'free', wasEditedElsewhere = false }: Account, CI?: string) {
  const requests: { what: string; body: string }[] = []
  const script = { tag: 'a tag', tags: [], ...(wasEditedElsewhere && { last_deployed_from: 'api' }) }
  const results: Record<string, object> = {
    'GET services/atrium-sync': { default_environment: { script } },
    'GET scripts/atrium-sync/secrets': [],
    'GET scripts/atrium-sync/deployments': { deployments: [] },
    'POST scripts/atrium-sync/versions': { id: '00000000-0000-4000-8000-000000000001', startup_time_ms: 1, resources: { script: { etag: 'a tag' } } },
    'GET workers/atrium-sync': { subdomain: { enabled: false, previews_enabled: false } },
    'POST scripts/atrium-sync/domains/changeset': {
      added: [], removed: [], updated: [], conflicting: address === 'in use' ? [{ id: 'a record', hostname: 'sync.example.com' }] : [],
    },
  }
  const server = createServer(async (request, response) => {
    const what = `${request.method} ${new URL(request.url!, 'http://localhost').pathname.replace(/^.*?\/workers\//, '')}`
    requests.push({ what, body: Buffer.concat(await request.toArray()).toString() })
    response.setHeader('content-type', 'application/json')
    response.end(JSON.stringify({ success: true, errors: [], messages: [], result: results[what] ?? {} }))
  })
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve))
  const url = `http://127.0.0.1:${(server.address() as AddressInfo).port}/client/v4`
  // `expect` comes with macOS. It gives a program a terminal of its own and types into it.
  const conversation = `
    set timeout 20
    spawn -noecho {${process.execPath}} {${join(import.meta.dirname, 'publish.ts')}} {${config}}
    expect {
      "(Y/n)" { send "${answer === 'yes' ? 'y' : 'n'}"; exp_continue }
      eof
    }`
  const { CI: _, ...env } = process.env
  const terminal = spawn('/usr/bin/expect', ['-c', conversation], {
    env: { ...env, ...(CI && { CI }), CLOUDFLARE_API_BASE_URL: url, CLOUDFLARE_API_TOKEN: 'made-up', CLOUDFLARE_ACCOUNT_ID: 'an-account', WRANGLER_LOG_PATH: dirname(config) },
  })
  const said = Buffer.concat(await terminal.stdout.toArray()).toString()
  server.close()
  return { said, requests }
}
