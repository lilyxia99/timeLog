import {execFile} from 'node:child_process'
import {promisify} from 'node:util'
import {once} from 'node:events'
import {openStore} from '../server/store.mjs'
import {service} from '../server/http.mjs'
const store=openStore(':memory:')
const api=service(store)
api.listen(0)
await once(api.server,'listening')
try {
  const {stdout}=await promisify(execFile)(process.argv[2],[String(api.server.address().port)],{timeout:15000})
  console.log(stdout)
} finally {
  for (const client of api.events.clients) client.terminate()
  api.server.close()
  store.close()
}
