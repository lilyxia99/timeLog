import {randomUUID,createHash} from 'node:crypto'
import {setTimeout as delay} from 'node:timers/promises'
import {Invalid,uuid} from '../web/model.mjs'

const iso=t=>new Date(t).toISOString()
const types={id:['rich_text'],title:['title'],start:['date'],end:['date'],category:['rich_text','select'],minutes:['number'],notes:['rich_text']}
const fieldError='请检查 Notion 数据源和字段映射'
function problem(message,retry=0){
  return Object.assign(new Error(message),{safe:message,retry})
}
function rich(value){
  return (value.match(/[\s\S]{1,1000}/gu)??[]).map(content=>({type:'text',text:{content}}))
}
function validateRow(row){
  if(!uuid(row?.id) || !Number.isSafeInteger(row.startTs) || !Number.isSafeInteger(row.endTs) ||
    row.startTs<=0 || row.endTs<=row.startTs || row.endTs>Date.now()+60000 ||
    typeof row.category!=='string' || !row.category.trim() || row.category.length>200 ||
    typeof row.notes!=='string' || row.notes.length>10000) throw new Invalid('旧版时间记录格式有误')
  return {id:row.id.toLowerCase(),startTs:row.startTs,endTs:row.endTs,category:row.category,notes:row.notes}
}

// All destinations and property names come from a server-only configuration.
// The browser cannot choose a URL, a page to update or a new target database.
function destination({dataSourceId:source,token,fields:f},http,spacing){
  let schema,last=0
  async function call(path,body,method=body?'POST':'GET',valid){
    const wait=last+spacing-Date.now()
    if(wait>0) await delay(wait)
    if(valid && !valid()) return
    last=Date.now()
    const response=await http('https://api.notion.com/v1/'+path,{
      method,redirect:'error',signal:AbortSignal.timeout(12000),
      headers:{Authorization:'Bearer '+token,'Notion-Version':'2026-03-11','Content-Type':'application/json'},
      body:body?JSON.stringify(body):undefined
    })
    if(!response.ok){
      const retry=Number(response.headers.get('Retry-After'))*1000
      const code=response.status
      throw problem([401,403,404].includes(code)?'请检查 Notion 授权和共享范围':
        code===400?fieldError:'Notion 请求失败（'+code+'）',Number.isFinite(retry)?Math.max(0,retry):0)
    }
    return response.json()
  }
  async function verify(){
    schema=null
    const {properties}=await call('data_sources/'+source)
    for(const [key,name] of Object.entries(f)){
      if(!Object.hasOwn(types,key) || !types[key].includes(properties?.[name]?.type)) throw problem(fieldError)
    }
    schema=properties
  }
  async function send(key,row,valid){
    if(!schema) await verify()
    if(!valid()) return
    // An unlinked record at this start time may predate TimeLog IDs.
    // Never adopt it by title, category, or time alone.
    const start=iso(row.startTs)
    const result=await call('data_sources/'+source+'/query',{page_size:10,filter:{or:[
      {property:f.id,rich_text:{equals:key}},{property:f.start,date:{equals:start}}
    ]}})
    const matches=result.results.filter(p=>p.properties?.[f.id]?.rich_text?.map(x=>x.plain_text).join('')===key)
    if(result.has_more || matches.length>1 || (!matches.length && result.results.length))
      throw problem('已有同时间或重复 ID 的页面，已跳过以避免覆盖',-1)
    const dates={start}
    if(!f.end) dates.end=iso(row.endTs)
    const properties={
      [f.id]:{rich_text:rich(key)},[f.title]:{title:rich(row.category)},[f.start]:{date:dates}
    }
    if(f.end) properties[f.end]={date:{start:iso(row.endTs)}}
    if(f.minutes) properties[f.minutes]={number:(row.endTs-row.startTs)/60000}
    if(f.notes) properties[f.notes]={rich_text:rich(row.notes)}
    if(f.category) properties[f.category]=schema[f.category].type==='select'?
      {select:{name:row.category}}:{rich_text:rich(row.category)}
    if(!valid()) return
    const page=matches[0]
    if(page){
      if(!uuid(page.id)) throw problem(fieldError)
      await call('pages/'+page.id,{properties},'PATCH',valid)
    }else await call('pages',{parent:{type:'data_source_id',data_source_id:source},properties},'POST',valid)
  }
  return {verify,send}
}

export function notionSync(db,config,read,transaction,{http=fetch,spacing=400,auto=true}={}){
  const {dataSourceId:source,token,fields:f}=config
  if(!(uuid(source) || typeof source==='string' && /^[a-f0-9]{32}$/i.test(source)) || typeof token!=='string' || !token.trim() || !f?.id || !f.title || !f.start ||
    Object.values(f).some(v=>typeof v!=='string'||!v.trim()) || new Set(Object.values(f)).size!==Object.keys(f).length)
    throw new Invalid(fieldError)
  const remote=destination(config,http,spacing)
  const scope=createHash('sha256').update(JSON.stringify([source,read().store,f])).digest('hex')
  db.exec(`CREATE TABLE IF NOT EXISTS notion_settings(scope TEXT PRIMARY KEY,enabled INTEGER DEFAULT 0,lastSuccess INTEGER);
    CREATE TABLE IF NOT EXISTS notion_jobs(scope TEXT,key TEXT,revision TEXT,payload TEXT,status TEXT,attempts INTEGER,due INTEGER,error TEXT,PRIMARY KEY(scope,key));
    CREATE INDEX IF NOT EXISTS notion_due ON notion_jobs(scope,status,due)`)
  db.prepare('INSERT OR IGNORE INTO notion_settings(scope) VALUES(?)').run(scope)
  const settings=db.prepare('SELECT * FROM notion_settings WHERE scope=?')
  const enabled=()=>!!settings.get(scope).enabled
  const put=db.prepare(`INSERT INTO notion_jobs VALUES(?,?,?,?,'pending',0,0,NULL)
    ON CONFLICT(scope,key) DO UPDATE SET revision=excluded.revision,payload=excluded.payload,status='pending',attempts=0,due=0,error=NULL`)
  const exists=db.prepare('SELECT 1 FROM notion_jobs WHERE scope=? AND key=?')
  const drop=db.prepare('DELETE FROM notion_jobs WHERE scope=? AND key=?')
  const next=db.prepare("SELECT * FROM notion_jobs WHERE scope=? AND status='pending' ORDER BY due,rowid LIMIT 1")
  const current=db.prepare('SELECT 1 FROM notion_jobs WHERE scope=? AND key=? AND revision=?')
  const finish=db.prepare("UPDATE notion_jobs SET status='done',payload=NULL,error=NULL WHERE scope=? AND key=? AND revision=?")
  const fail=db.prepare('UPDATE notion_jobs SET status=?,attempts=attempts+1,due=?,error=? WHERE scope=? AND key=? AND revision=?')
  let busy=false,stopped=false,timer,blockedUntil=0,verified=false
  function capture(patch){
    const on=enabled()
    for(const id of patch.deleted??[]) drop.run(scope,'web:'+id)
    for(const row of patch.entries??[]){
      const key='web:'+row.id
      if(!row.endTs || row.endTs<=row.startTs) drop.run(scope,key)
      else if(on || exists.get(scope,key)) put.run(scope,key,randomUUID(),null)
    }
    for(const cat of patch.categories??[]){
      for(const row of read().entries) if(row.category===cat.id && row.endTs && exists.get(scope,'web:'+row.id))
        put.run(scope,'web:'+row.id,randomUUID(),null)
    }
  }
  function status(){
    const counts={pending:0,done:0,failed:0}
    for(const r of db.prepare('SELECT status,count(*) AS n FROM notion_jobs WHERE scope=? GROUP BY status').all(scope))
      counts[r.status]=r.n
    const error=db.prepare('SELECT error FROM notion_jobs WHERE scope=? AND error IS NOT NULL ORDER BY due DESC LIMIT 1').get(scope)?.error
    return {configured:true,enabled:enabled(),verified,busy,...counts,error,lastSuccess:settings.get(scope).lastSuccess,
      fields:Object.keys(f),available:read().entries.filter(r=>r.endTs>r.startTs).length}
  }
  function wake(){
    if(!auto || stopped || busy || !enabled()) return
    clearTimeout(timer)
    const job=next.get(scope)
    if(!job) return
    timer=setTimeout(()=>run().catch(()=>{}),Math.min(2147483647,Math.max(10,Math.max(job.due,blockedUntil)-Date.now())))
    timer.unref()
  }
  async function run(){
    if(stopped || busy || !enabled() || Date.now()<blockedUntil) return
    const job=next.get(scope)
    if(!job || job.due>Date.now()) return
    const args=[scope,job.key,job.revision]
    const valid=()=>!stopped && enabled() && !!current.get(...args)
    busy=true
    try{
      let row
      if(job.payload) row=JSON.parse(job.payload)
      else {
        const state=read(),entry=state.entries.find(r=>'web:'+r.id===job.key)
        if(!entry?.endTs){drop.run(scope,job.key);return}
        row={...entry,category:state.categories.find(c=>c.id===entry.category).name}
      }
      await remote.send(job.key,row,valid)
      if(valid()) transaction(()=>{
        finish.run(...args)
        db.prepare('UPDATE notion_settings SET lastSuccess=? WHERE scope=?').run(Date.now(),scope)
      })
    }catch(e){
      if(e.retry>0) blockedUntil=Date.now()+e.retry
      if(!valid()) return
      const permanent=e.retry===-1 || job.attempts>=6
      const wait=Math.max(e.retry||0,Math.min(900000,5000*2**job.attempts))
      fail.run(permanent?'failed':'pending',Date.now()+wait,e.safe??'连接 Notion 失败',...args)
    }finally{busy=false;wake()}
  }
  async function control(body){
    const action=body?.action
    if(action==='check'){
      if(busy || Date.now()<blockedUntil) throw new Invalid('正在同步或等待重试，请稍后检查')
      busy=true
      verified=false
      try{await remote.verify();verified=true}
      catch(e){if(e.retry>0) blockedUntil=Date.now()+e.retry;throw new Invalid(e.safe??'无法连接 Notion')}
      finally{busy=false;wake()}
    }else if(action==='enable'||action==='disable'){
      if(action==='enable'&&!verified) throw new Invalid('请先检查连接与字段')
      db.prepare('UPDATE notion_settings SET enabled=? WHERE scope=?').run(Number(action==='enable'),scope)
    }else{
      if(!enabled()) throw new Invalid('请先开启 Notion 同步')
      transaction(()=>{
        if(action==='backfill'){
          for(const r of read().entries) if(r.endTs>r.startTs && !exists.get(scope,'web:'+r.id))
            put.run(scope,'web:'+r.id,randomUUID(),null)
        }else if(action==='legacy' && Array.isArray(body.rows)){
          for(const item of body.rows){
            const row=validateRow(item),key='ios:'+row.id
            if(!exists.get(scope,key)) put.run(scope,key,randomUUID(),JSON.stringify(row))
          }
        }else if(action==='retry'){
          db.prepare("UPDATE notion_jobs SET status='pending',attempts=0,due=0,error=NULL WHERE scope=? AND status='failed'").run(scope)
        }else throw new Invalid('未知的同步操作')
      })
    }
    wake()
    return status()
  }
  wake()
  return {capture,status,control,wake,run,close(){stopped=true;clearTimeout(timer)}}
}
