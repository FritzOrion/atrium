import { spawn } from 'node:child_process'
import { join } from 'node:path'
import { createTestHarness } from 'wrangler'
import { createTables } from './service.ts'
import type { TestEnv } from './worker.ts'

// Runs a command with the service beside it, on a free port, for as long as the command runs:
//
//   pnpm with-service swift test
//
// The command finds the service at $ATRIUM_SYNC_TEST_SERVER, with $ATRIUM_SYNC_TEST_DATABASES databases (`worker.ts`), with
// or without a sign-in. It has $ATRIUM_SYNC_TEST_MINUTES minutes, or an hour.

const DATABASES = 8
const MINUTES = Number(process.env['ATRIUM_SYNC_TEST_MINUTES'] ?? 60)

const [command, ...args] = process.argv.slice(2)
if (!command) throw new Error('What should run beside the service?')

const numbers = Array.from({ length: DATABASES }, (_, index) => index)
const databases = numbers.map((number) => `DB${number}` as const)
const logins = ['LOGIN' as const, ...numbers.map((number) => `LOGIN${number}` as const)]
const harness = createTestHarness({
  workers: [
    {
      config: {
        name: 'atrium-sync-test',
        main: join(import.meta.dirname, 'worker.ts'),
        compatibility_date: '2026-12-01',
        send_metrics: false,
        vars: { ATRIUM_LOCAL_ONLY: 'yes' },
        d1_databases: [...logins, ...databases].map((name) => ({ binding: name, database_name: name, database_id: name })),
      },
    },
  ],
})

// However this ends, the command and the service end with it.
let child: ReturnType<typeof spawn> | undefined
let hasEnded = false
async function end(code: number): Promise<void> {
  if (hasEnded) return
  hasEnded = true
  child?.kill()
  await harness.close()
  process.exit(code)
}
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP'] as const) process.on(signal, () => void end(1))

try {
  const { url } = await harness.listen()
  const env = await harness.getWorker<TestEnv>().getEnv()
  for (const name of logins) await createTables(env[name]!, 'schema-login.sql')
  for (const name of databases) await createTables(env[name]!, 'schema.sql')
  if (!hasEnded) {
    child = spawn(command, args, {
      stdio: 'inherit',
      timeout: MINUTES * 60_000,
      env: { ...process.env, ATRIUM_SYNC_TEST_SERVER: url.origin, ATRIUM_SYNC_TEST_DATABASES: `${DATABASES}` },
    })
    child.on('error', (error) => {
      console.error(error.message)
      void end(1)
    })
    child.on('exit', (code) => void end(code ?? 1))
  }
} catch (error) {
  console.error(error)
  await end(1)
}
