import { answer, daily, type Env } from './service.ts'

export default {
  fetch: (request, env) => answer(request, env, Date.now()),
  scheduled: (controller, env) => daily(env, controller.scheduledTime),
} satisfies ExportedHandler<Env>
