import { execFile } from 'node:child_process'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { promisify } from 'node:util'
import { settings } from '../src/service.ts'

// What the commands for the service that's online share: whose it is, and Cloudflare's developer tool.

export const FOLDER = join(import.meta.dirname, '..')
const REPO = join(FOLDER, '../..')
const run = promisify(execFile)

/** Something that the owner can fix. The commands print it without where in the code it came from. */
export class Stop extends Error {}

/** The host that devices reach, and the app that may use its passkeys. Both are private until the service is online. */
export type Settings = { host: string; app: string }

/** Runs Wrangler, Cloudflare's developer tool, and gives what it printed. */
export type Wrangler = (...args: string[]) => Promise<string>

/** The settings of the app itself, so that the service is always for the app that this Mac builds. `make gen` comes first. */
export async function appSettings(): Promise<Settings> {
  const project = ['-project', join(REPO, 'Atrium.xcodeproj'), '-scheme', 'Atrium', '-showBuildSettings', '-json']
  const { stdout } = await run('xcodebuild', project, { maxBuffer: 50_000_000 })
  const targets = JSON.parse(stdout) as { target: string; buildSettings: Record<string, string> }[]
  return settingsIn(targets.find(({ target }) => target === 'Atrium')?.buildSettings ?? {})
}

export function settingsIn(build: Record<string, string>): Settings {
  const { ATRIUM_SYNC_HOST: host = '', DEVELOPMENT_TEAM: team = '', PRODUCT_BUNDLE_IDENTIFIER: bundle = '' } = build
  const where = 'in Config/Private.xcconfig (see Private.xcconfig.example)'
  if (!host) throw new Stop(`Set ATRIUM_SYNC_HOST ${where}.`)
  if (!build['CODE_SIGN_ENTITLEMENTS']?.endsWith('/AtriumSync.entitlements')) {
    throw new Stop(`Atrium wouldn't claim the host's passkeys. Set ATRIUM_DEVELOPMENT_TEAM and ATRIUM_ENTITLEMENTS ${where}.`)
  }
  try {
    return settings({ ATRIUM_SYNC_HOST: host, ATRIUM_APP_ID: `${team}.${bundle}` })
  } catch {
    throw new Stop(`The service wouldn't take these settings. The host has no https:// and no capitals, and the team is 10 characters. Fix them ${where}.`)
  }
}

export const wrangler: Wrangler = async (...args) => {
  try {
    return (await run(process.execPath, [WRANGLER, ...args], { cwd: FOLDER, maxBuffer: 50_000_000 })).stdout
  } catch (error) {
    const { stdout = '', stderr = '' } = error as { stdout?: string; stderr?: string }
    const said = `${stdout}${stderr}`
    // That's what it asks for if nobody is logged in.
    if (said.includes('CLOUDFLARE_API_TOKEN')) throw new Stop('Log this Mac in to your Cloudflare account first: make cloudflare-login')
    // Wrangler suggests putting the account's ID in `wrangler.toml`, which is public.
    if (said.includes('CLOUDFLARE_ACCOUNT_ID')) {
      throw new Stop(`Your login has more than one account. Put the ID of the right one before the command: CLOUDFLARE_ACCOUNT_ID=... make ...\n${said.slice(said.indexOf('Available accounts'))}`)
    }
    throw new Stop(`Wrangler couldn't do this: ${args.slice(0, 2).join(' ')}\n${said}`)
  }
}

export const WRANGLER = join(FOLDER, 'node_modules/wrangler/bin/wrangler.js')

/** A database in `wrangler.toml`, whose ID there is only good on this Mac. */
const DATABASE = /^database_name = "(.+)"\ndatabase_id = ".+"$/gm

export const TOML = readFileSync(join(FOLDER, 'wrangler.toml'), 'utf8')
export const DATABASES = [...TOML.matchAll(DATABASE)].map(([, name]) => name!)

/** The ID of each of the service's databases that the account has, by its name. */
export async function databasesIn(wrangler: Wrangler): Promise<Map<string, string>> {
  const all = JSON.parse(await wrangler('d1', 'list', '--json')) as { name: string; uuid: string }[]
  return new Map(all.filter(({ name }) => DATABASES.includes(name)).map(({ name, uuid }) => [name, uuid]))
}

/** `wrangler.toml` as the service runs online: its host, the app, and the real databases. */
export function onlineConfig({ host, app }: Settings, databases: Map<string, string>): string {
  const missing = DATABASES.filter((name) => !databases.has(name))
  if (missing.length > 0) throw new Stop(`Your Cloudflare account has no database called ${missing.join(' or ')}.`)
  return [
    `routes = [{ pattern = ${JSON.stringify(host)}, custom_domain = true }]`,
    TOML.replace('main = "src/index.ts"', `main = ${JSON.stringify(join(FOLDER, 'src/index.ts'))}`)
      .replaceAll(DATABASE, (_, name: string) => `database_name = "${name}"\ndatabase_id = "${databases.get(name)}"`),
    `[vars]\nATRIUM_SYNC_HOST = ${JSON.stringify(host)}\nATRIUM_APP_ID = ${JSON.stringify(app)}\n`,
  ].join('\n')
}

/** Saves it where git never looks, and gives the path. */
export function save(config: string): string {
  const folder = join(REPO, 'build/sync-service')
  mkdirSync(folder, { recursive: true })
  const path = join(folder, 'wrangler.toml')
  writeFileSync(path, config)
  return path
}

/** Runs a command, and says what stopped it. */
export async function main(work: () => Promise<void>): Promise<void> {
  try {
    await work()
  } catch (error) {
    console.error(error instanceof Stop ? `\n${error.message}` : error)
    process.exitCode = 1
  }
}
