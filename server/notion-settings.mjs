import {readFileSync,writeFileSync,renameSync,unlinkSync,existsSync} from 'node:fs'
import {randomUUID} from 'node:crypto'
import {setTimeout as delay} from 'node:timers/promises'
import {defaultNoteTitle,noteTitle} from '../web/calendar.mjs'
import {Invalid,uuid} from '../web/model.mjs'
import {catalog} from './catalog.mjs'
import {join,dirname} from 'node:path'
import {incoming} from './notion-import.mjs'
import {destination,notionSync,types} from './notion.mjs'

function sourceId(value){
  if(uuid(value)) return value.toLowerCase()
  if(typeof value==='string' && /^[a-f0-9]{32}$/i.test(value))
    return value.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/,'$1-$2-$3-$4-$5').toLowerCase()
  throw new Invalid('数据源编号无效')
}

function route(input,categories){
  const dataSourceId=sourceId(input?.dataSourceId)
  const kind=input.kind??'entries'
  if(!['entries','todos','plans','notes'].includes(kind)) throw new Invalid('请选择实际时间块或待办')
  const fields={}
  for(const key of Object.keys(types)){
    const name=input.fields?.[key]
    if(name!=null && typeof name==='string' && name.trim()) fields[key]=name
  }
  if(kind==='entries'||kind==='notes') delete fields.done
  if(kind==='notes'){
    if(!fields.notes) throw new Invalid('请选择备注文本列')
    delete fields.minutes
  }
  const mode=kind==='notes'?'start':input.dateMode??(fields.end && fields.end!==fields.start?'split':'range')
  if(!['range','split','start','end'].includes(mode) || (mode==='split' && !fields.end))
    throw new Invalid('请选择时间写入方式和对应日期列')
  if(mode!=='split') delete fields.end
  if(!fields.id || !fields.title || !fields.start || new Set(Object.values(fields)).size!==Object.keys(fields).length)
    throw new Invalid('请分别选择编号、标题和日期，每列只能使用一次')
  const ids=input.categories
  if(ids!==null && (!Array.isArray(ids)||!ids.length||ids.some(id=>!(kind==='todos' && id==='uncategorized') && !categories.some(c=>c.id===id))))
    throw new Invalid('请为每个库选择时间分类')
  if(input.exclude && (kind!=='plans'||!ids)) throw new Invalid('排除分类仅适用于计划时间块')
  const categoryPages={}
  for(const [id,page] of Object.entries(input.categoryPages??{})){
    if(!categories.some(c=>c.id===id) || !uuid(page)) throw new Invalid('分类页面编号无效')
    categoryPages[id]=page
  }
  const extra={}
  if(kind==='plans' && input.excludedStatuses!==undefined){
    const values=input.excludedStatuses
    if(!Array.isArray(values)||values.length>100||values.some(v=>typeof v!=='string'||!v))throw new Invalid('请重新选择排除状态')
    if(values.length)extra.excludedStatuses=[...new Set(values)]
  }
  if(kind==='notes' && input.noteTime!==undefined){
    if(!['start','range','end'].includes(input.noteTime))throw new Invalid('请选择备注日期对应的时间')
    extra.noteTime=input.noteTime
  }
  if(input.titleTemplate!==undefined){
    if(input.titleTemplate!==null){
      try{noteTitle(input.titleTemplate,Date.now(),'UTC','分类')}
      catch(e){throw new Invalid(e.message)}
    }
    extra.titleTemplate=input.titleTemplate?.trim()??null
  }
  if(input.projectGroups && kind==='plans' && fields.category){
    const seen=new Set()
    extra.projectGroups={}
    for(const [id,pages] of Object.entries(input.projectGroups)){
      if(!categories.some(c=>c.id===id) || (ids && ids.includes(id)===!!input.exclude)) continue
      if(!Array.isArray(pages))throw new Invalid('项目列表无效')
      for(const page of pages){
        if(!uuid(page)||seen.has(page))throw new Invalid('同一项目只能对应一个分类')
        seen.add(page)
      }
      extra.projectGroups[id]=pages
    }
  }
  return {dataSourceId,kind,...extra,...(Object.keys(categoryPages).length?{categoryPages}:{}),...(input.exclude?{exclude:true}:{}),fields,dateMode:mode,categories:ids===null?null:[...new Set(ids)].sort()}
}

// All workers share one request budget, even during discovery and verification.
function paced(http,spacing){
  let next=0,tail=Promise.resolve()
  return (...args)=>{
    const work=tail.then(async()=>{
      if(next>Date.now()) await delay(next-Date.now())
      next=Date.now()+spacing
      const response=await http(...args)
      const retry=Number(response.headers.get('Retry-After'))
      if(response.status===429 && Number.isFinite(retry)) next=Math.max(next,Date.now()+retry*1000)
      return response
    })
    tail=work.catch(()=>{})
    return work
  }
}
function title(source){
  return source.title?.map(t=>t.plain_text).join('') || source.name || source.id
}
async function relationPages(call,property){
  const id=sourceId(property?.relation?.data_source_id)
  const pages=[]
  let cursor
  do{
    const result=await call('data_sources/'+id+'/query',{page_size:100,start_cursor:cursor})
    for(const row of result.results){
      const name=Object.values(row.properties).find(p=>p.type==='title')?.title.map(t=>t.plain_text).join('')
      if(name && uuid(row.id)) pages.push({id:row.id,name})
    }
    cursor=result.next_cursor
  }while(cursor)
  return pages
}
function midnight(zone,now=Date.now()){
  const fmt=new Intl.DateTimeFormat('en-CA',{timeZone:zone})
  let hi=now,lo=hi-27*3600000
  const today=fmt.format(hi)
  while(hi-lo>1){
    const mid=Math.floor((hi+lo)/2)
    if(fmt.format(mid)===today) hi=mid
    else lo=mid
  }
  return hi
}

export function notionSettings(db,read,transaction,{settingsPath:path,http=fetch,spacing=400,auto=true},legacy,write){
  const request=paced(http,spacing)
  let config={routes:[]}
  if(existsSync(path)){
    try{config=JSON.parse(readFileSync(path,'utf8'))}
    catch{throw Error('Cannot read private Notion settings')}
  }else if(legacy){
    config={routes:[{name:'服务器数据源',dataSourceId:legacy.dataSourceId,fields:legacy.fields,categories:null}]}
  }
  const credential=()=>config.token||legacy?.token
  const client=(token,dataSourceId,fields)=>destination({token,dataSourceId,fields},request,0)
  let inbound,library
  let workers=[],timer,working=false,changing=false,closed=false
  let today=0,tomorrow=0
  function bounds(){
    if(Date.now()<today || Date.now()>=tomorrow){
      today=midnight(config.timeZone)
      tomorrow=midnight(config.timeZone,today+30*3600000)
    }
    return [today,tomorrow]
  }
  function actualPage(id,source){
    const i=config.routes.findIndex(r=>r.kind==='entries' && r.dataSourceId===source)
    if(i<0)return
    return workers[i].pageId(id)??(inbound?.find(id)?.source===source?id:undefined)
  }
  function actualSaved(id){
    for(const worker of workers)worker.linkNote(id)
  }
  function worker(r,token,zone){
    const rule=config.inbound?.rules.find(x=>x.source===r.dataSourceId && x.kind===r.kind)
    // A transfer changes ownership in the same SQLite transaction as the edit.
    const planOwner=id=>config.routes.find((route,i)=>route.kind==='plans' &&
      workers[i]?.binding(id)?.pageId)?.dataSourceId
    return notionSync(db,{...r,actualPage,actualSaved,getNoteTitle:()=>config.noteTitle,catalogProperties:(...args)=>library?.properties(...args),timeZone:zone,token,rule,planOwner,origin:r.kind==='notes'?undefined:id=>inbound?.find(id)},read,transaction,{auto:false,http:request,spacing:0})
  }
  function routePlan(row){
    const old=read().todos.find(x=>x.id===row.id)
    if(!old?.startTs || !row.startTs || old.category===row.category) return
    const plans=config.routes.map((route,i)=>({route,worker:workers[i],
      rule:config.inbound?.rules.find(x=>x.source===route.dataSourceId && x.kind==='plans')
    })).filter(x=>x.route.kind==='plans' && x.rule?.category)
    const matches=plans.filter(({route:r})=>!r.categories || r.categories.includes(row.category)!==!!r.exclude)
    if(matches.length!==1) return
    const target=matches[0],original=inbound?.find(row.id)
    const owner=plans.find(({route,worker})=>original?original.source===route.dataSourceId:worker.pageId(row.id))
    if(!owner || owner===target || !owner.worker.isEnabled() || !target.worker.isEnabled()) return
    const pageId=original?row.id:owner.worker.pageId(row.id)
    if(!pageId || owner.route.fields.id!==target.route.fields.id) return
    const prior=owner.worker.payload(row.id).move
    target.worker.transfer(row.id,pageId,owner.route.dataSourceId,owner.rule.category,prior)
    owner.worker.capture({deleted:[row.id]})
    if(original) inbound.bind(original.original,target.route.dataSourceId)
  }
  function initialize(){
    workers=config.routes.map(r=>worker(r,credential(),config.timeZone))
    if(config.inbound && workers.length){
      inbound=incoming(db,read,write,()=>config,()=>client(credential()).call,
        ()=>!closed && workers.length>0 && workers.every(w=>w.isEnabled()),auto,
        (source,id)=>workers.find((w,i)=>config.routes[i].dataSourceId===source)?.binding(id),props=>library?.links(props))
      inbound.schedule()
    }
  }
  function pick(){
    const now=Date.now()
    const jobs=workers.map(worker=>({worker,...worker.peek(...bounds())})).filter(j=>j.due!=null)
    const ready=jobs.filter(j=>j.due<=now)
    return ready.length?ready.sort((a,b)=>b.ended-a.ended)[0]:jobs.sort((a,b)=>a.due-b.due)[0]
  }
  function wake(){
    if(!auto||working||changing||closed) return
    clearTimeout(timer)
    const job=pick()
    if(job) timer=setTimeout(()=>run().catch(()=>{}),Math.min(2147483647,Math.max(15,job.due-Date.now()))).unref()
  }
  async function run(){
    if(working||changing||closed) return
    working=true
    try{await pick()?.worker.run(...bounds())}finally{working=false;wake()}
  }
  function status(){
    const base={noteTitle:config.noteTitle??defaultNoteTitle,catalog:library?.status(),timeZone:config.timeZone,editable:true,removable:!!config.token,hasToken:!!credential(),configured:!!workers.length,routes:config.routes}
    if(!workers.length) return base
    const all=workers.map(w=>w.status(...bounds()))
    const totals={daily:{},fields:[...new Set(all.flatMap(s=>s.fields))]}
    for(const k of ['pending','failed','done']){
      totals[k]=all.reduce((n,s)=>n+s[k],0)
      totals.daily[k]=all.reduce((n,s)=>n+s.daily[k],0)
    }
    const available=['entries','todos'].reduce((n,key)=>n+read()[key].filter(row=>
      workers.some(w=>w.collection===key && w.accepts(row))).length,0)
    return {...base,...totals,inbound:inbound?.status(),available,enabled:all.every(s=>s.enabled),verified:all.every(s=>s.verified),
      lastSuccess:Math.max(...all.map(s=>s.lastSuccess)),error:all.find(s=>s.error)?.error}
  }
  function links(id){
    if(!uuid(id)) throw new Invalid('无效记录')
    return workers.flatMap((w,i)=>{
      const page=w.pageId(id)??(inbound?.find(id)?.source===config.routes[i].dataSourceId?id:null)
      return uuid(page)?[{name:config.routes[i].name,url:'https://www.notion.so/'+page.replaceAll('-','')}]:[]
    })
  }
  async function configure(body){
    const token=body.token||credential()
    if(typeof token!=='string'||!/^\S{1,512}$/.test(token)) throw new Invalid('请输入 Notion 集成密钥')
    const {call}=client(token)
    if(body.action==='discover'){
      const query=typeof body.query==='string'?body.query.trim():''
      const match=query.split(/[?#]/)[0].match(/([a-f0-9]{32}|[a-f0-9-]{36})\/?$/i)
      let results,cursor
      if(match){
        const id=sourceId(match[1])
        try{results=(await call('databases/'+id)).data_sources}
        catch(e){
          if(e.retry) throw e
          results=[await call('data_sources/'+id)]
        }
      }else{
        const data=await call('search',{filter:{property:'object',value:'data_source'},
          query:query||undefined,start_cursor:body.cursor||undefined,page_size:50})
        results=data.results
        cursor=data.next_cursor
      }
      return {sources:results.map(s=>({dataSourceId:sourceId(s.id),name:title(s)})),cursor}
    }
    if(body.action==='relation'){
      const source=await call('data_sources/'+sourceId(body.dataSourceId))
      return {pages:await relationPages(call,source.properties[body.field])}
    }
    if(body.action==='schema'){
      const source=await call('data_sources/'+sourceId(body.dataSourceId))
      const options={}
      for(const [key,allowed] of Object.entries(types))
        options[key]=Object.keys(source.properties).filter(p=>allowed.includes(source.properties[p].type))
      const statusField=config.inbound?.rules.find(r=>r.source===sourceId(body.dataSourceId) && r.kind==='plans')?.status
      const statuses=source.properties[statusField]?.status?.options.map(o=>o.name)
      return {statusField,statuses,name:title(source),options,relations:options.category.filter(k=>source.properties[k].type==='relation')}
    }
    if(body.action==='saveKey'){
      if(!body.token) throw new Invalid('请输入新密钥')
      body={token,routes:config.routes,timeZone:config.timeZone??body.timeZone}
    }
    if(body.token && !body.routes?.length) await call('search',{page_size:1})
    if(!Array.isArray(body.routes)||body.routes.length>12) throw new Invalid('最多配置 12 个数据源')
    const routes=body.routes.map(r=>route(r,read().categories))
    for(const [i,r] of routes.entries()){
      const other=routes.slice(0,i).find(x=>x.dataSourceId===r.dataSourceId)
      if(other && [other.kind,r.kind].includes('notes')) throw new Invalid('备注请使用独立的数据库')
      if(other && (other.kind==='entries')===(r.kind==='entries')) throw new Invalid('同一数据源的同类内容请合并选择分类')
      if(other && other.fields.id!==r.fields.id) throw new Invalid('同一数据源请使用相同的唯一编号列')
    }
    try{new Intl.DateTimeFormat('en',{timeZone:body.timeZone})}catch{throw new Invalid('时区无效')}
    for(const r of routes){
      const prior=config.routes.find(x=>x.dataSourceId===r.dataSourceId && x.kind===r.kind && x.fields.id===r.fields.id)
      if(prior && r.kind==='plans' && prior.dateMode===r.dateMode && config.timeZone===body.timeZone)
        r.syncIdentity=prior.syncIdentity??{fields:prior.fields,categories:prior.categories}
      const schema=await client(token,r.dataSourceId,r.fields).verify()
      if(r.excludedStatuses){
        const field=config.inbound?.rules.find(x=>x.source===r.dataSourceId && x.kind===r.kind)?.status
        const allowed=schema.properties[field]?.status?.options
        if(r.excludedStatuses.some(v=>!allowed?.some(o=>o.name===v)))throw new Invalid('排除状态已变更，请刷新字段')
      }
      r.name=title(schema)||r.dataSourceId
      const property=schema.properties[r.fields.category]
      if(property?.type==='relation'){
        const pages=await relationPages(call,property)
        if(r.projectGroups){
          const available=new Set(pages.map(p=>p.id))
          if(Object.values(r.projectGroups).flat().some(id=>!available.has(id)))throw new Invalid('项目不存在，请刷新分类关联')
          r.projectNames=Object.fromEntries(pages.filter(p=>Object.values(r.projectGroups).some(ids=>ids.includes(p.id))).map(p=>[p.id,p.name]))
          delete r.categoryPages
          continue
        }
        for(const c of read().categories){
          if(r.categories && r.categories.includes(c.id)===!!r.exclude) continue
          if(!pages.some(p=>p.id===r.categoryPages?.[c.id])) throw new Invalid('请选择分类关联页面：'+c.name)
        }
      }else {delete r.categoryPages;delete r.projectGroups}
    }
    if(closed) throw new Invalid('服务正在关闭')
    const rules=config.inbound?.rules.filter(rule=>routes.some(r=>r.dataSourceId===rule.source && r.kind===rule.kind && r.dateMode==='range'))
    const updated={noteTitle:config.noteTitle,...(rules?.length?{inbound:{...config.inbound,rules}}:{}),token:body.token||config.token,timeZone:body.timeZone,routes}
    const tmp=path+'.'+randomUUID()
    // A newly saved mapping never starts exporting until explicitly enabled.
    const fresh=routes.map(r=>worker(r,token,body.timeZone))
    try{
      writeFileSync(tmp,JSON.stringify(updated),{mode:0o600,flag:'wx'})
      transaction(()=>{for(const w of fresh) w.pause()})
      renameSync(tmp,path)
    }finally{if(existsSync(tmp)) unlinkSync(tmp)}
    for(const w of workers) w.close()
    tomorrow=0
    config=updated
    workers=fresh
    for(const w of workers) w.verifiedMapping()
    return status()
  }
  async function control(body){
    if(changing) throw new Invalid('正在更新配置，请稍后再试')
    const action=body?.action
    if(['save','saveKey','disconnect'].includes(action) && (working||workers.some(w=>w.status().enabled))) throw new Invalid('请先关闭自动同步并等待当前请求结束')
    changing=true
    try{
      if(action==='noteTitle'){
        if(!config.routes.some(r=>r.kind==='notes'))throw new Invalid('请先设置备注数据库')
        try{noteTitle(body.template,Date.now(),config.timeZone,'分类')}
        catch(err){throw new Invalid(err.message)}
        const tmp=path+'.'+randomUUID()
        const updated={...config,noteTitle:body.template.trim()}
        try{
          writeFileSync(tmp,JSON.stringify(updated),{mode:0o600,flag:'wx'})
          renameSync(tmp,path)
        }finally{if(existsSync(tmp))unlinkSync(tmp)}
        config.noteTitle=updated.noteTitle
        return status()
      }
      if(action==='disconnect'){
        if(!config.token) throw new Invalid('服务器托管的密钥请在服务器移除')
        const empty=JSON.stringify({routes:[]})
        // Keep a tombstone when an environment mapping exists to avoid reactivation.
        if(legacy){
          const tmp=path+'.'+randomUUID()
          writeFileSync(tmp,empty,{mode:0o600,flag:'wx'})
          renameSync(tmp,path)
        }else unlinkSync(path)
        for(const w of workers) w.close()
        inbound?.close();inbound=null
        workers=[]
        config={routes:[]}
        return status()
      }
      if(['discover','schema','relation','save','saveKey'].includes(action)) return await configure(body)
      if(!workers.length) throw new Invalid('请先设置 Notion 数据源')
      if(action==='enable' && !status().verified) throw new Invalid('请先检查连接与字段')
      if(action==='futureTasks'){
        if(!inbound) throw new Invalid('请先设置任务导入规则')
        await inbound.futureTasks()
        return status()
      }
      if(action==='pull' && inbound){
        await library?.sync()
        await inbound.run()
        return status()
      }
      for(const w of workers) await w.control(body)
      if(action==='enable'||action==='disable') inbound?.schedule()
      return status()
    }catch(e){throw e instanceof Invalid?e:new Invalid(e.safe??'请求失败，请检查 Notion 连接及服务器配置')}
    finally{changing=false;wake()}
  }
  initialize()
  const file=join(dirname(path),'routines.private.json')
  if(auto && workers.length && existsSync(file)){
    library=catalog(db,JSON.parse(readFileSync(file,'utf8')),read,write,()=>config,()=>client(credential()).call,
      ()=>!closed && workers.length>0 && workers.every(w=>w.isEnabled()))
  }
  wake()
  return {control,status,links,run,wake,calendarZone:()=>config.timeZone,
    bind(patch,origin){
      if(origin.statusOnly)return
      const row=(patch.todos??patch.entries)[0]
      inbound.bind(row,origin.source)
      if(origin.assignId){
        const index=config.routes.findIndex(r=>r.dataSourceId===origin.source && r.kind===(patch.todos?'plans':'entries'))
        workers[index]?.assignId(row.id)
      }
    },
    capture(patch,scheduler){
      if(!scheduler && library && (patch.tags || patch.routines)){library.capture(patch);library.wake()}
      for(const row of patch.todos??[]) routePlan(row)
      for(const w of workers) w.capture(patch)
    },
    close(){closed=true;library?.close();inbound?.close();clearTimeout(timer);for(const w of workers) w.close()}}
}
