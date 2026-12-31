import { createHash, randomInt } from 'node:crypto'
import { appSettings, databasesIn, main, onlineConfig, save, wrangler } from './cloudflare.ts'

// Makes a setup code, which lets one device make the owner's passkey. It takes the owner's Cloudflare login.

/** The letters and digits of a recovery code: none that look alike. */
const CHARACTERS = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'

/** A new code, and the SQL that lets it in. Cloudflare only ever gets its hash. */
export function newSetupCode(): { code: string; sql: string } {
  const code = Array.from({ length: 16 }, () => CHARACTERS[randomInt(CHARACTERS.length)]).join('')
  const hash = createHash('sha256').update(code).digest('hex')
  const sql = [
    // An earlier one on a scrap of paper stops working. The one that made the passkey stays, for the device that used it.
    'DELETE FROM setupCodes WHERE usedBy IS NULL',
    `INSERT INTO setupCodes VALUES ('${hash}', (unixepoch() + 3600) * 1000, NULL)`,
  ].join('; ')
  return { code, sql }
}

if (import.meta.main) {
  await main(async () => {
    const config = save(onlineConfig(await appSettings(), await databasesIn(wrangler)))
    const { code, sql } = newSetupCode()
    await wrangler('d1', 'execute', 'LOGIN', '--remote', '--yes', '--config', config, '--command', sql)
    console.log(`Your setup code: ${code.match(/.{4}/g)!.join(' ')}`)
    console.log('Type it in Atrium on your first device. It works on one device, for an hour. Earlier codes that nobody used have stopped working.')
  })
}
