import {randomUUID} from 'node:crypto'
import {Invalid,uuid} from '../web/model.mjs'

// A date-only deadline belongs to the configured calendar, even on a UTC host.
function midnight(day,zone){
  const fmt=new Intl.DateTimeFormat('sv-SE',{timeZone:zone})
  let lo=Date.parse(day)-86400000,hi=lo+172800000
  while(hi-lo>1){
    const t=Math.floor((lo+hi)/2)
    if(fmt.format(t)<day) lo=t
    else hi=t
  }
  return hi
}
function category(props,rule){
  const field=props[rule.category]
  if(field?.type==='relation') return field.relation.find(v=>rule.labels[v.id])?.id
  if(field?.type==='select') return field.select?.name
}
const text=items=>items?.map(x=>x.plain_text).join('').trim()??''
export function incoming(db,read,write,getConfig,client,enabled,auto,binding,links){
  const scope='import:'+read().store
  const link=db.prepare("SELECT payload FROM notion_jobs WHERE scope=? AND key=?")
  const remember=db.prepare("INSERT OR REPLACE INTO notion_jobs VALUES(?,?,?,?,'done',0,0,NULL)")
  const find=id=>JSON.parse(link.get(scope,id)?.payload??'null')
  const count=db.prepare("SELECT count(*) AS n FROM notion_jobs WHERE scope=?")
  function bind(row,source){
    remember.run(scope,row.id,randomUUID(),JSON.stringify({source,original:row}))
  }
  let future,timer,busy=false,closed=false,lastCheck,error,skipped=0
  const cursor=new Map()
  let checkedConfig
  const active=()=>!closed && !!getConfig().inbound && enabled()
  function status(){
    if(!getConfig().inbound) return
    return {future,since:getConfig().inbound.since,lastCheck,error,busy,skipped,count:count.get(scope).n}
  }
  function visibility(row,source,hiddenStatus){
    write({type:'visibility',id:row.id,hiddenStatus,version:read().version,store:read().store,
      operationId:randomUUID(),deviceId:source},{source,statusOnly:true,visibility:true})
  }
  function ingest(page,r,rule,zone){
    const id=page.id,f=r.fields,p=page.properties
    if(!uuid(id)||page.archived||page.in_trash||!p) return
    const key=text(p[f.id]?.rich_text)
    const plan=r.kind==='plans'
    const prior=find(id)
    if(prior && prior.source!==r.dataSourceId) return
    const localId=prior?id:key.startsWith('todo:')?key.slice(5):null
    let current=plan && localId && read().todos.find(x=>x.id===localId)
    const status=p[rule.status]?.status?.name
    if(plan && status && r.excludedStatuses?.includes(status)){
      if(current && (prior || binding(rule.source,localId)?.pageId===id) &&
         current.hiddenStatus?.name!==status)
        visibility(current,rule.source,{source:rule.source,name:status})
      return
    }
    if(current?.hiddenStatus){
      if(!status || current.hiddenStatus.source!==rule.source ||
         (!prior && binding(rule.source,localId)?.pageId!==id))return
      visibility(current,rule.source,null)
      current=read().todos.find(t=>t.id===localId)
    }
    const done=status?status===rule.complete:!!p[rule.done]?.checkbox
    const projects=p[f.category]?.relation??[]
    const mapped=Object.entries(r.projectGroups??{}).find(([,ids])=>projects.some(x=>ids.includes(x.id)))?.[0]
    if(current && mapped && mapped!==current.category && prior && prior.original.category===current.category && (current.startTs || p[f.start]?.date?.start===new Intl.DateTimeFormat('sv-SE',{timeZone:zone}).format(current.date))){
      const job=binding(rule.source,localId)
      if(!job || job.status==='done') write({type:'reclassify',planned:true,category:mapped,id:localId,
        store:read().store,version:read().version,operationId:randomUUID(),deviceId:r.dataSourceId},
        {source:r.dataSourceId,done:current.done,statusOnly:true})
    }
    if(current && rule.status && status && current.done!==done){
      const job=binding(rule.source,localId)
      if((prior || job?.pageId===id) && (!job || job.status==='done')){
        write({type:'check',done,id:localId,store:read().store,version:read().version,
          operationId:randomUUID(),deviceId:r.dataSourceId},{source:r.dataSourceId,done,statusOnly:true})
      }
    }
    const remote=links?.(p)
    const linkedId=prior?id:key.startsWith(plan?'todo:':'web:')?key.slice(plan?5:4):null
    if(remote && linkedId){
      const job=binding(rule.source,linkedId)
      const row=(plan?read().todos:read().entries).find(r=>r.id===linkedId)
      if(row && (prior || job?.pageId===id) && (!job || job.status==='done') &&
        ((remote.tagIds && JSON.stringify(row.tagIds??[])!==JSON.stringify(remote.tagIds)) ||
         (remote.routine!==undefined && (row.routine??null)!==remote.routine))){
        write({type:'links',...remote,id:linkedId,store:read().store,version:read().version,
          operationId:randomUUID(),deviceId:r.dataSourceId},{source:r.dataSourceId,done:row.done,statusOnly:true})
      }
    }
    if(key && !prior) return
    // A task can be seen between typing its title and assigning its deadline.
    // Follow the later date only while the local task is still untouched.
    if(prior && (!plan || prior.source!==r.dataSourceId || !current || prior.original.startTs ||
       JSON.stringify({...current,done:false})!==JSON.stringify({...prior.original,done:false}))) return
    const dates=p[f.start]?.date
    if(plan && !dates?.start)return
    const title=text(p[f.title]?.title)
    const label=category(p,rule)
    const categoryId=mapped??(Object.hasOwn(rule.labels,label)?rule.labels[label]:rule.fallback)
    const cat=read().categories.find(c=>c.id===categoryId)
    if(!dates?.start || !cat || (plan && !title)) return 'skip'
    const range=dates.start.includes('T') && dates.end?.includes('T')
    const startTs=Date.parse(dates.start),endTs=Date.parse(dates.end)
    const fields={...remote,id,category:cat.id,notes:'',deviceId:r.dataSourceId,operationId:randomUUID(),
      store:read().store,version:read().version}
    if(plan) fields.text=title
    else if(title!==cat.name) fields.notes=title
    if(range){
      if(!(startTs<endTs) || (!plan && endTs>Date.now())) return 'skip'
      Object.assign(fields,{type:plan?(prior?'replan':'plan'):'add',startTs,endTs,stack:plan})
    }else if(plan){
      const day=dates.start.includes('T')?new Intl.DateTimeFormat('sv-SE',{timeZone:zone}).format(startTs):dates.start
      const date=midnight(day,zone)
      if(prior && date===current.date)return
      Object.assign(fields,{type:prior?'retodo':'todo',date})
    }else return 'skip'
    try{write(fields,{source:r.dataSourceId,done,assignId:!prior && !key});return prior?'known':'added'}
    catch(e){if(e instanceof Invalid) return 'skip';throw e}
  }
  // Manual requests join the active poll rather than racing the same cursor.
  let flight
  function run(){
    if(!active()) return
    if(!busy) flight=poll()
    return flight
  }
  // Explicit deadline scan is independent of the incremental edit cursor.
  async function futureTasks(){
    if(busy) await flight
    if(!active()) throw new Invalid('请先开启 Notion 同步')
    const config=getConfig()
    const fmt=new Intl.DateTimeFormat('sv-SE',{timeZone:config.timeZone})
    const day=fmt.format(Date.now())
    const result={day,added:0,known:0,skipped:0}
    const seen=new Set()
    for(const rule of config.inbound.rules.filter(r=>r.kind==='plans')){
      const route=config.routes.find(r=>r.dataSourceId===rule.source && r.kind==='plans')
      if(route?.dateMode!=='range') throw new Invalid('请检查计划的日期映射')
      const property=route.fields.start
      let next
      do{
        const batch=await client()('data_sources/'+rule.source+'/query',{
          filter:{property,date:{on_or_after:day}},page_size:100,start_cursor:next})
        if(!active() || config!==getConfig()) throw new Invalid('同步设置已更改')
        for(const page of batch.results){
          const start=page.properties?.[property]?.date?.start
          if(!start || seen.has(page.id) || page.archived || page.in_trash)continue
          if((start.includes('T')?fmt.format(Date.parse(start)):start)<day)continue
          seen.add(page.id)
          const status=ingest(page,route,rule,config.timeZone)
          if(status==='skip')result.skipped++
          else if(status==='added')result.added++
          else result.known++
        }
        next=batch.next_cursor
      }while(next)
    }
    future=result
  }
  async function poll(){
    busy=true
    const config=getConfig(),{inbound}=config
    const valid=()=>active() && getConfig()===config
    const now=Date.now()
    let wait=15000
    try{
      skipped=0
      if(checkedConfig!==config){
        cursor.clear()
        for(const row of read().todos){
          const hidden=row.hiddenStatus
          if(hidden && !config.routes.some(r=>r.dataSourceId===hidden.source && r.excludedStatuses?.includes(hidden.name)))
            visibility(row,hidden.source,null)
        }
        checkedConfig=config
      }
      for(const rule of inbound.rules){
        const route=config.routes.find(r=>r.dataSourceId===rule.source && r.kind===rule.kind)
        if(!route || route.dateMode!=='range') throw new Invalid('导入规则与数据库设置不一致')
        // Check older linked tasks once, without importing unrelated history.
        if(!cursor.has(rule.source) && route.excludedStatuses?.length && rule.status){
          let start_cursor
          do{
            const pages=await client()('data_sources/'+rule.source+'/query',{
              filter:{or:route.excludedStatuses.map(equals=>({property:rule.status,status:{equals}}))},
              page_size:100,start_cursor})
            if(!valid())return
            for(const page of pages.results)
              if(route.excludedStatuses.includes(page.properties?.[rule.status]?.status?.name))
                ingest(page,route,rule,config.timeZone)
            start_cursor=pages.next_cursor
          }while(start_cursor)
        }
        const since=cursor.get(rule.source)??inbound.since
        let retry=false
        const timestamp=(key,ms)=>({timestamp:key,[key]:{on_or_after:new Date(ms).toISOString()}})
        let next
        do{
          if(!valid()) return
          const before=read().version
          const result=await client()('data_sources/'+rule.source+'/query',{
            filter:{and:[...(route.kind==='plans'?[]:[timestamp('created_time',inbound.since)]),timestamp('last_edited_time',since)]},
            page_size:100,start_cursor:next})
          if(!valid()) return
          if(before!==read().version){retry=true;break}
          for(const page of result.results){
            // Assigning a deadline to a pre-existing page changes last_edited_time, not created_time.
            if(!(Date.parse(page.created_time)>=inbound.since) && !(route.kind==='plans' &&
              (find(page.id) || Date.parse(page.last_edited_time)>=inbound.since))) continue
            if(ingest(page,route,rule,config.timeZone)==='skip'){
              skipped++
              if(route.kind==='entries' && Date.parse(page.properties[route.fields.start]?.date?.end)>now) retry=true
            }
          }
          next=result.next_cursor
        }while(next)
        if(!retry) cursor.set(rule.source,Math.max(inbound.since,now-120000))
      }
      lastCheck=now
      wait=Math.max(1000,15000-(Date.now()-now))
      error=null
    }catch(e){error=e.safe??'从 Notion 读取失败，稍后重试';wait=Math.max(60000,e.retry||0)}
    finally{busy=false;schedule(wait)}
  }
  function schedule(delay=1000){
    clearTimeout(timer)
    if(auto && active()) timer=setTimeout(run,delay).unref()
  }
  return {find,bind,status,run,futureTasks,schedule,close(){closed=true;clearTimeout(timer)}}
}
