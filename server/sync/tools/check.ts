import { appSettings, main, Stop } from './cloudflare.ts'
import { problems } from './stranger.ts'

// Checks the service that's online the way a stranger finds it, whenever the owner wants to know.

await main(async () => {
  const settings = await appSettings()
  const found = await problems(settings)
  if (found.length > 0) throw new Stop(['The service is not as it should be:', ...found.map((problem) => `- ${problem}`)].join('\n'))
  console.log(`The sync service at ${settings.host} refuses strangers, and Apple finds the app.`)
})
