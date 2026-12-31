import { execFileSync, spawn } from 'node:child_process'
import { readFileSync, rmSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { appSettings, DATABASES, databasesIn, FOLDER, main, onlineConfig, save, Stop, wrangler, WRANGLER, type Settings, type Wrangler } from './cloudflare.ts'
import { problemsAfter } from './stranger.ts'

// Puts the service online, and then checks it the way a stranger finds it. `make sync-deploy` runs the service's tests first.

const SCHEMAS: Record<string, string> = { 'atrium-sync': 'schema.sql', 'atrium-sync-login': 'schema-login.sql' }

/**
 * Makes the tables online and gives the path of the config to deploy with.
 *
 * Only the first deploy makes databases. Later, one that's missing means the wrong account, or that someone deleted it. A new,
 * empty one would hide that, and sign out every device.
 */
export async function prepare(settings: Settings, isFirst: boolean, wrangler: Wrangler, saved = save): Promise<string> {
  const there = await databasesIn(wrangler)
  const missing = DATABASES.filter((name) => !there.has(name))
  if (missing.length > 0 && !isFirst) {
    throw new Stop(`Your Cloudflare account has no database called ${missing.join(' or ')}. If the service was never online, run: make sync-deploy FIRST=yes`)
  }
  for (const name of missing) await wrangler('d1', 'create', name)
  const config = saved(onlineConfig(settings, missing.length > 0 ? await databasesIn(wrangler) : there))
  for (const name of DATABASES) {
    await wrangler('d1', 'execute', name, '--remote', '--yes', '--config', config, '--file', join(FOLDER, SCHEMAS[name]!))
  }
  return config
}

/** Puts the service online from this terminal, where Wrangler can ask the owner before it takes over an address that's in use. */
export async function publish(config: string, message: string): Promise<void> {
  const report = join(dirname(config), 'report.ndjson')
  rmSync(report, { force: true })
  // Some editors set `CI` in their terminals. Wrangler then answers its own questions with yes, unless it's `false`.
  const env = { ...process.env, CI: 'false', WRANGLER_OUTPUT_FILE_PATH: report }
  const child = spawn(process.execPath, [WRANGLER, 'deploy', '--config', config, '--message', message], { cwd: FOLDER, stdio: 'inherit', env })
  if ((await new Promise((resolve) => child.on('exit', resolve))) !== 0) {
    // Wrangler sends the code and its settings first, and sees to the address after that.
    throw new Stop([
      'Wrangler stopped before the end, and says why above. The new version may be online all the same, so run this again.',
      "If you changed the host, your devices can't sync until this has worked, or until you go back to the version before.",
    ].join('\n'))
  }
  // It also ends well if the owner answers no.
  const lines = readFileSync(report, 'utf8').trim().split('\n').map((line) => JSON.parse(line) as { type: string; version_id?: string | null })
  if (!lines.some(({ type, version_id }) => type === 'deploy' && version_id)) throw new Stop('Nothing went online.')
}

if (import.meta.main) {
  await main(async () => {
    // Anywhere else, Wrangler answers its own questions with yes, also whether to take over an address that's in use.
    if (!process.stdin.isTTY || !process.stdout.isTTY) throw new Stop('Run this in a terminal, because Wrangler may have to ask you something.')
    const git = (...args: string[]) => execFileSync('git', ['-C', import.meta.dirname, ...args], { encoding: 'utf8' }).trim()
    if (git('status', '--porcelain', '--', '..')) throw new Stop('Commit server/sync first, so that git has what is online.')

    const settings = await appSettings()
    const config = await prepare(settings, process.argv.includes('--first'), wrangler)
    await publish(config, `commit ${git('rev-parse', '--short', 'HEAD')}`)

    console.log('\nChecking it from outside. A new address can take a few minutes.')
    const found = await problemsAfter(5, settings)
    if (found.length > 0) {
      throw new Stop([
        'The service is online, but not as it should be:', ...found.map((problem) => `- ${problem}`),
        'If the address is new, wait a few minutes and run: make sync-check',
        'If it was right before, server/sync/README.md says how to go back to that version.',
      ].join('\n'))
    }
    console.log(`The sync service is online at ${settings.host}. Strangers are refused, and Apple finds the app.`)
  })
}
