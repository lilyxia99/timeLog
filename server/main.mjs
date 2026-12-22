import { mkdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { openStore } from './store.mjs'
import {generate} from './routines.mjs'
import { service } from './http.mjs'

const {APP_ORIGIN:origin,TIMELOG_TOKEN_FILE,TIMELOG_ACCESS:access,DATA_DIR,PORT='4317',BASE_PATH:basePath='/'} = process.env
const token = TIMELOG_TOKEN_FILE ? readFileSync(TIMELOG_TOKEN_FILE,'utf8').trim() : process.env.TIMELOG_TOKEN
process.umask(0o077)
if (process.env.NODE_ENV === 'production' && !origin) throw Error('Missing APP_ORIGIN')
const dir = DATA_DIR || fileURLToPath(new URL('data/',import.meta.url))
mkdirSync(dir,{recursive:true,mode:0o700})
let notion
if(process.env.NOTION_CONFIG_FILE){
  try {
    notion=JSON.parse(readFileSync(process.env.NOTION_CONFIG_FILE,'utf8'))
    notion.token=readFileSync(process.env.NOTION_TOKEN_FILE,'utf8').trim()
  } catch {throw Error('Check the Notion configuration and token files')}
}
const store = openStore(join(dir,'timelog.sqlite'),notion,{settingsPath:join(dir,'notion.private.json')})
const api = service(store,{origin,token,basePath,access})
function schedule(){
  try{generate(store)}catch{console.error('Recurring schedule generation failed')}
}
schedule()
const tick=setInterval(schedule,60000)
tick.unref()
api.listen(Number(PORT))
api.server.on('listening',() => console.log((origin || 'http://127.0.0.1:'+api.server.address().port)+basePath))
for (const signal of ['SIGINT','SIGTERM']) process.once(signal,() => {
  clearInterval(tick)
  for (const client of api.events.clients) client.terminate()
  api.server.close(() => store.close())
})
