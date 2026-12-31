import { main } from '../tools/cloudflare.ts'
import { publish } from '../tools/deploy.ts'

// Puts the service online with a made-up config, for `cloudflare.ts` beside it.

await main(async () => {
  await publish(process.argv[2]!, 'a test')
  console.log('It went online.')
})
