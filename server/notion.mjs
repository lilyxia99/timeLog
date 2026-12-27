import {randomUUID,createHash} from 'node:crypto'
import {setTimeout as delay} from 'node:timers/promises'
import {defaultNoteTitle,noteTitle} from '../web/calendar.mjs'
import {Invalid,uuid} from '../web/model.mjs'

const iso=t=>new Date(t).toISOString()
export const types={id:['rich_text'],title:['title'],start:['date'],end:['date'],category:['rich_text','select','relation'],minutes:['number'],notes:['rich_text'],done:['checkbox']}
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

// Notion transfers compatible ordinary properties on move. Relations need
// special handling when one side is bidirectional. Persist them before POST.
function carryPlan(page,from,to,category){
  const carry=Object.create(null)
  const blocked=name=>{throw problem('未移动计划，目标库无法保留字段：'+name,-1)}
  for(const [name,prop] of Object.entries(page.properties)){
    const type=prop.type,value=prop[type]
    if(name===category || ['formula','rollup','created_time','created_by','last_edited_time',
      'last_edited_by','unique_id','button','verification'].includes(type)) continue
    if(prop.has_more) blocked(name)
    if(value==null || (value===false && !to[name]) || value==='' || (Array.isArray(value)&&!value.length)) continue
    const target=to[name]
    if(target?.type!==type) blocked(name)
    if(type==='relation'){
      const id=from[name]?.relation?.data_source_id
      if(!id || id!==target.relation?.data_source_id) blocked(name)
      carry[name]={relation:value.map(({id})=>({id}))}
    }
    if(['status','select','multi_select'].includes(type)){
      const names=(type==='multi_select'?value:[value]).map(({name})=>({name}))
      if(names.some(v=>!target[type]?.options?.some(o=>o.name===v.name))) blocked(name)
      carry[name]={[type]:type==='multi_select'?names:names[0]}
    }
    if(['date','number','checkbox'].includes(type)) carry[name]={[type]:value}
  }
  return carry
}

// Only validated source IDs and page IDs can be used as path components.
export function destination({dataSourceId:source,token,fields:f,dateMode,categoryPages={},projectGroups,titleTemplate,noteTime,timeZone,rule,catalogProperties,actualPage},http,spacing){
  // Reuse the import mapping without changing the persistent queue identity.
  const categoryField=projectGroups?rule?.category:f?.category || rule?.category
  let schema,last=0
  async function call(path,body,method=body?'POST':'GET',valid){
    const wait=last+spacing-Date.now()
    if(wait>0) await delay(wait)
    if(valid && !valid()) return
    last=Date.now()
    const response=await http('https://api.notion.com/v1/'+path,{
      method,redirect:'error',signal:AbortSignal.timeout(12000),
      headers:{Authorization:'Bearer '+token,'Notion-Version':path.endsWith('/move')?'2026-12-01':'2026-03-11','Content-Type':'application/json'},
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
    const data=await call('data_sources/'+source)
    const {properties}=data
    for(const [key,name] of Object.entries(f)){
      if(!Object.hasOwn(types,key) || !types[key].includes(properties?.[name]?.type)) throw problem(fieldError)
    }
    if(categoryField && !types.category.includes(properties[categoryField]?.type)) throw problem(fieldError)
    if(rule?.status && (properties[rule.status]?.type!=='status' ||
       ![rule.complete,rule.reopen].every(name=>properties[rule.status].status.options.some(o=>o.name===name)) ||
       (rule.done && properties[rule.done]?.type!=='checkbox'))) throw problem(fieldError)
    schema=properties
    return data
  }
  async function send(key,row,valid,checkpoint,onCreate){
    if(!schema) await verify()
    if(!valid()) return
    // An unlinked record at this start time may predate TimeLog IDs.
    // Never adopt it by title, category, or time alone.
    const running=key.startsWith('web:') && row.endTs===null
    const start=row.day??iso(row.startTs),end=running?null:row.day??iso(row.endTs)
    const lookup=dateMode==='end'?end:start
    // Jobs keep their old namespace. Both databases use the actual block's ID.
    const note=key.startsWith('note:')
    const external=note?'web:'+key.slice(5):key
    const relation=note && schema['实际时间']?.relation?.data_source_id
    const actual=relation && actualPage?.(row.id,relation)
    const idFilter={property:f.id,rich_text:{equals:external}}
    // Multiple tasks can share a day or start alongside a tracked block.
    const filter=note?{or:[idFilter,{property:f.id,rich_text:{equals:key}},
      ...(actual?[{property:'实际时间',relation:{contains:actual}}]:[])]}:key.startsWith('todo:')?idFilter:{or:[idFilter,{property:f.start,date:{equals:lookup}}]}
    let linked
    const move=row.move
    if(note && row.boundPage){
      linked=await call('pages/'+row.boundPage)
      if(linked.id!==row.boundPage || linked.parent?.data_source_id!==source || linked.archived || linked.in_trash)
        throw problem('情绪页面已移动或删除，未重复创建',-1)
    }else if(move){
      if(!uuid(row.boundPage) || !uuid(move.from)) throw problem(fieldError,-1)
      linked=await call('pages/'+row.boundPage)
      const owner=linked.parent?.data_source_id
      const remoteKey=linked.properties?.[f.id]?.rich_text?.map(x=>x.plain_text).join('')
      if(linked.id!==row.boundPage || linked.archived || linked.in_trash ||
         ![move.from,source].includes(owner) || (remoteKey!==key && !(row.imported && !remoteKey)))
        throw problem('计划原页面或编号已改变，未移动',-1)
      if(owner!==source){
        const duplicate=await call('data_sources/'+source+'/query',{page_size:1,filter:idFilter})
        if(duplicate.results.length) throw problem('目标库已有相同编号的任务，未移动',-1)
        const from=await call('data_sources/'+owner)
        await verify()
        move.carry=carryPlan(linked,from.properties,schema,move.category)
        if(!valid()) return
        checkpoint(move)
      }
    }else if(row.imported || (key.startsWith('web:') && row.boundPage)){
      linked=await call('pages/'+(row.boundPage||row.id))
      const owner=linked.parent?.data_source_id
      const remoteKey=linked.properties?.[f.id]?.rich_text?.map(x=>x.plain_text).join('')
      if(linked.archived || linked.in_trash || owner!==source || (remoteKey!==key && (remoteKey || !row.imported)))
        throw problem('原页面已移除或关联改变，未覆盖',-1)
    }
    const result=linked?{results:[linked]}:await call('data_sources/'+source+'/query',{page_size:10,filter})
    if(note && result.results.length){
      const p=result.results[0],props=p.properties
      const value=props?.[f.id]?.rich_text?.map(t=>t.plain_text).join('')
      const refs=props?.['实际时间']?.relation??[]
      const same=actual && refs.some(t=>t.id===actual)
      if(result.has_more || result.results.length!==1 || (value && value!==external && value!==key) ||
        (!value && !same && p.id!==row.boundPage) || (actual && refs.length && !same))
        throw problem('情绪页编号或实际时间关联冲突，未覆盖',-1)
    }
    const matches=note?result.results:linked?[linked]:result.results.filter(p=>p.properties?.[f.id]?.rich_text?.map(x=>x.plain_text).join('')===key)
    if(result.has_more || matches.length>1 || (!matches.length && result.results.some(p=>{
      const id=p.properties?.[f.id]?.rich_text?.map(x=>x.plain_text).join('')??''
      return !id.startsWith('todo:') || !uuid(id.slice(5))
    })))
      throw problem('已有同时间或重复 ID 的页面，已跳过以避免覆盖',-1)
    if(row.boundPage && matches[0]?.id!==row.boundPage)
      throw problem('原计划页面编号已改变，未重复创建或覆盖',-1)
    const existing=matches[0]?.properties?.[f.start]?.date
    const dates={start}
    if(note && noteTime){
      dates.start=noteTime==='end'?end:start
      dates.end=noteTime==='range' && row.endTs!=null?end:null
    }else if(row.day || running){
      dates.end=null
    }else if(dateMode==='start'){
      if(existing?.end) dates.end=existing.end
    }else if(dateMode==='end'){
      // Notion requires a start even for a single timestamp.
      dates.start=existing?.start??end
      if(existing?.start && (existing.end || Date.parse(existing.start)!==row.endTs)) dates.end=end
    }else if(!f.end) dates.end=end
    if(dates.end && Date.parse(dates.start)>Date.parse(dates.end))
      throw problem('保留另一端后时间倒置，请检查 Notion 日期范围',-1)
    const properties={
      [f.id]:{rich_text:rich(external)},[f.title]:{title:rich(row.text??row.category)},[f.start]:{date:dates}
    }
    if((note || titleTemplate) && matches.length) delete properties[f.title]
    else if(titleTemplate) properties[f.title]={title:rich(noteTitle(titleTemplate,row.startTs??row.date,timeZone,row.category))}
    if(note && noteTime && row.noteTemplate){
      const render=ts=>noteTitle(row.noteTemplate,ts,timeZone,row.category)
      const normalized=text=>text.trim().replace(/\s+/g,' ')
      const page=matches[0]
      const title=normalized((page?.properties?.[f.title]?.title??[]).map(x=>x.plain_text??x.text?.content??'').join(''))
      const generated=[Date.parse(page?.created_time),Date.parse(existing?.start),row.previousTime]
        .some(ts=>Number.isFinite(ts) && normalized(render(ts))===title)
      const expected=render(noteTime==='end'?row.endTs:row.startTs)
      if(!page || (generated && title!==normalized(expected)))properties[f.title]={title:rich(expected)}
    }
    if(actual && !matches[0]?.properties?.['实际时间']?.relation?.length)
      properties['实际时间']={relation:[{id:actual}]}
    if((linked && !note) || (row.onlyStatus && matches.length)){
      // A completion change must not rewrite a Notion-authored title or deadline.
      delete properties[f.id]
      if(row.onlyStatus || !row.text) delete properties[f.title]
      if(row.onlyStatus) delete properties[f.start]
    }
    if(rule?.status){
      const previous=matches[0]?.properties?.[rule.status]?.status?.name
      if(row.done || previous===rule.complete)
        properties[rule.status]={status:{name:row.done?rule.complete:rule.reopen}}
      if(rule.done) properties[rule.done]={checkbox:row.done}
    }
    if(f.done) properties[f.done]={checkbox:row.done}
    if(key.startsWith('web:') && schema['正在进行']?.type==='checkbox')
      properties['正在进行']={checkbox:running}
    if(f.end) properties[f.end]={date:row.day || running?null:{start:end}}
    if(f.minutes) properties[f.minutes]={number:row.day || running?null:(row.endTs-row.startTs)/60000}
    if(f.notes) properties[f.notes]={rich_text:rich(row.notes)}
    if(categoryField && !row.onlyStatus && (f.category || row.categoryId) && (!row.skipCategory || !matches.length)){
      const field=schema[categoryField]
      const aliases=Object.keys(rule?.labels??{}).filter(key=>rule.labels[key]===row.categoryId)
      if(field.type==='relation'){
        const id=categoryPages[row.categoryId]??aliases.find(uuid)
        if(!uuid(id)) throw problem('请在同步设置中关联分类页面：'+row.category,-1)
        properties[categoryField]={relation:[{id}]}
      }else if(field.type==='select'){
        const choices=field.select?.options??[]
        const name=choices.find(o=>o.name===row.category)?.name??
          choices.find(o=>aliases.includes(o.name))?.name??row.category
        properties[categoryField]={select:{name}}
      }else properties[categoryField]={rich_text:rich(row.category)}
      if(row.onlyCategory && matches.length){
        for(const name of Object.keys(properties)) if(name!==categoryField) delete properties[name]
      }
    }
    if(row.projectId && projectGroups?.[row.categoryId]?.includes(row.projectId)){
      if(schema[f.category]?.type!=='relation')throw problem(fieldError)
      properties[f.category]={relation:[{id:row.projectId}]}
    }
    if(key.startsWith('todo:') && row.occurrence && schema['仅这一次']?.type==='checkbox')
      properties['仅这一次']={checkbox:!!row.exception}
    if(note && row.verifyTime){
      // Only reconcile the two time-derived fields and any missing actual link.
      // Notion can round a date to whole minutes or display a different offset.
      const sameMinute=(a,b)=>a && b?Math.floor(Date.parse(a)/60000)===Math.floor(Date.parse(b)/60000):!a && !b
      if(sameMinute(existing?.start,dates.start) && sameMinute(existing?.end,dates.end))delete properties[f.start]
      for(const name of Object.keys(properties))if(![f.start,f.title,'实际时间'].includes(name))delete properties[name]
      // A date write can trigger a delayed title rewrite in the destination.
      // Re-read once after a repair, without resending content or looping.
      row.recheckTitle=!!properties[f.start] && !!row.noteTemplate && row.verifyTime===true
      if(!Object.keys(properties).length)return row.boundPage
    }else if(note && row.linkOnly){
      if(!matches.length || !actual)return row.boundPage
      for(const field of Object.keys(properties))if(field!==f.id && field!=='实际时间')delete properties[field]
    }
    if(!valid()) return
    if(!row.onlyStatus && !key.startsWith('note:'))Object.assign(properties,catalogProperties?.(row,source,schema))
    const page=matches[0]
    if(page){
      if(!uuid(page.id)) throw problem(fieldError)
      if(move){
        if(!properties[categoryField]) throw problem('目标库未设置分类，未移动',-1)
        if(page.parent.data_source_id!==source){
          const moved=await call('pages/'+page.id+'/move',{
            parent:{type:'data_source_id',data_source_id:source},missing_properties:'omit'
          },'POST',valid)
          if(!valid()) return
          if(moved?.id!==page.id || moved.parent?.data_source_id!==source)
            throw problem('正在确认计划移动结果')
        }
        for(const [name,value] of Object.entries(move.carry??{})){
          if(!Object.hasOwn(properties,name) && name!==categoryField) properties[name]=value
        }
      }
      const saved=await call('pages/'+page.id,{properties},'PATCH',valid)
      if(note && !row.linkOnly && !row.verifyTime && valid()){
        const content=saved?.properties?.[f.notes]?.rich_text
        if(saved?.id!==page.id || !Array.isArray(content) ||
          content.map(t=>t.plain_text??t.text?.content).join('').replaceAll('\r\n','\n')!==row.notes.replaceAll('\r\n','\n'))
          throw problem('情绪备注写入后内容不一致，将重试')
      }
      return page.id
    }
    const created=await call('pages',{parent:{type:'data_source_id',data_source_id:source},properties},'POST',valid)
    if(!uuid(created?.id)) throw problem('未获取到 Notion 页面编号')
    onCreate?.()
    return created.id
  }
  return {verify,send,call}
}

export function notionSync(db,config,read,transaction,{http=fetch,spacing=400,auto=true}={}){
  const {dataSourceId:source,token,fields:f}=config
  if(!(uuid(source) || typeof source==='string' && /^[a-f0-9]{32}$/i.test(source)) || typeof token!=='string' || !token.trim() || !f?.id || !f.title || !f.start ||
    Object.values(f).some(v=>typeof v!=='string'||!v.trim()) || new Set(Object.values(f)).size!==Object.keys(f).length)
    throw new Invalid(fieldError)
  const remote=destination(config,http,spacing)
  const identity=[source,read().store,config.syncIdentity?.fields??f]
  const notes=config.kind==='notes'
  if(notes) identity.push('notes')
  const plans=config.kind==='plans'
  const tasks=plans || config.kind==='todos'
  const collection=tasks?'todos':'entries'
  const prefix=notes?'note:':tasks?'todo:':'web:'
  const calendar=tasks?new Intl.DateTimeFormat('sv-SE',{timeZone:config.timeZone}):null
  if(tasks) identity.push(config.kind,config.timeZone)
  if(config.exclude) identity.push('exclude')
  const filter=config.categories
  const scopedFilter=config.syncIdentity?config.syncIdentity.categories:filter
  if(scopedFilter) identity.push(scopedFilter)
  if(['start','end'].includes(config.dateMode)) identity.push(config.dateMode)
  // Single-endpoint mappings retain their existing closed-only behavior.
  const live=config.kind==='entries' && ['range','split'].includes(config.dateMode)
  function enqueueRunning(){
    if(!live || !enabled())return
    const row=read().entries.find(r=>r.endTs===null)
    if(row && accepts(row) && !binding(row.id))queue(row)
  }
  const accepts=row=>{
    if(row?.hiddenStatus)return false
    if(notes) return !!row?.notes?.trim() && (config.noteTime!=='end' || row.endTs>row.startTs) && row.startTs>0 && (!filter || filter.includes(row.category))
    const original=row && config.origin?.(row.id)
    if(original) return original.source===source && (tasks || row.endTs>row.startTs)
    if(plans && row){
      const owner=config.planOwner?.(row.id)
      if(owner) return owner===source
    }
    return !!row && ((tasks && !plans) || (row.startTs>0 && (row.endTs>row.startTs || (live && row.endTs===null)))) &&
    (!filter || filter.includes(row.category??'uncategorized')!==!!config.exclude)
  }
  const scope=createHash('sha256').update(JSON.stringify(identity)).digest('hex')
  db.exec(`CREATE TABLE IF NOT EXISTS notion_settings(scope TEXT PRIMARY KEY,enabled INTEGER DEFAULT 0,lastSuccess INTEGER);
    CREATE TABLE IF NOT EXISTS notion_jobs(scope TEXT,key TEXT,revision TEXT,payload TEXT,status TEXT,attempts INTEGER,due INTEGER,error TEXT,PRIMARY KEY(scope,key));
    CREATE INDEX IF NOT EXISTS notion_due ON notion_jobs(scope,status,due);
    CREATE INDEX IF NOT EXISTS notion_recent ON notion_jobs(scope,coalesce(json_extract(payload,'$.endTs'),0) DESC)
      WHERE status='pending'`)
  db.prepare('INSERT OR IGNORE INTO notion_settings(scope) VALUES(?)').run(scope)
  const settings=db.prepare('SELECT * FROM notion_settings WHERE scope=?')
  const enabled=()=>!!settings.get(scope).enabled
  const put=db.prepare(`INSERT INTO notion_jobs VALUES(?,?,?,?,'pending',0,0,NULL)
    ON CONFLICT(scope,key) DO UPDATE SET revision=excluded.revision,payload=excluded.payload,status='pending',attempts=0,due=0,error=NULL`)
  const exists=db.prepare('SELECT 1 FROM notion_jobs WHERE scope=? AND key=?')
  const drop=db.prepare('DELETE FROM notion_jobs WHERE scope=? AND key=?')
  // Reuse the JSON payload column so older releases can still open this database.
  // Keep the existing indexed newest-first query for actual blocks.
  const next=db.prepare(`SELECT *,coalesce(json_extract(payload,'$.endTs'),0) AS ended FROM notion_jobs
    WHERE scope=? AND status='pending' AND due<=? ORDER BY
    ${tasks?"CASE WHEN json_extract(payload,'$.startTs')>=? THEN -1 WHEN ended>=? THEN 1 ELSE 0 END DESC,":''}
    ended DESC,rowid LIMIT 1`)
  const nextJob=(now,today,tomorrow)=>tasks?next.get(scope,now,tomorrow,today):next.get(scope,now)
  const earliest=db.prepare("SELECT min(due) AS due FROM notion_jobs WHERE scope=? AND status='pending'")
  const page=db.prepare("SELECT json_extract(payload,'$.pageId') AS id FROM notion_jobs WHERE scope=? AND key=?")
  const binding=id=>db.prepare("SELECT status,json_extract(payload,'$.pageId') AS pageId FROM notion_jobs WHERE scope=? AND key=?").get(scope,prefix+id)
  const queued=db.prepare('SELECT payload FROM notion_jobs WHERE scope=? AND key=?')
  const payload=id=>JSON.parse(queued.get(scope,prefix+id)?.payload??'{}')
  // The ID job shares retries and rate limiting, but never replaces a pending user edit.
  function assignId(id){
    put.run(scope,'id:'+id,randomUUID(),'{}')
  }
  async function fillId(id,valid){
    const linked=()=>valid() && config.origin?.(id)?.source===source && read()[collection].some(r=>r.id===id)
    if(!uuid(id) || !linked())return
    const path='pages/'+id
    const page=await remote.call(path)
    if(page.id!==id || page.parent?.data_source_id!==source || page.archived || page.in_trash)return
    const field=page.properties?.[f.id]
    if(!Array.isArray(field?.rich_text)) throw problem(fieldError,-1)
    if(field.rich_text.length)return
    const properties={[f.id]:{rich_text:rich(prefix+id)}}
    await remote.call(path,{properties},'PATCH',linked)
  }
  // Some Notion automations replace a new page's deadline after POST succeeds.
  // Limit repair to the observed 15-minute default, never a custom reschedule.
  async function verifyDeadline(row,valid){
    const path='pages/'+row.boundPage
    const p=await remote.call(path)
    if(!valid() || p.id!==row.boundPage || p.archived || p.in_trash ||
       p.parent?.data_source_id!==source || p.properties?.[f.id]?.rich_text?.map(t=>t.plain_text).join('')!==prefix+row.id)return
    if(defaultDeadline(p,row,f.start)){
      await remote.call(path,{properties:{[f.start]:{date:{start:iso(row.startTs),end:iso(row.endTs)}}}},'PATCH',valid)
    }
  }
  function transfer(id,pageId,from,category,prior){
    const move={from,category,fresh:!prior}
    if(prior?.carry) move.carry=prior.carry
    put.run(scope,prefix+id,randomUUID(),JSON.stringify({move,pageId}))
  }
  function queue(row){
    const key=prefix+row.id
    const old=tasks && read()[collection].find(r=>r.id===row.id)
    const bound=tasks && binding(row.id)
    const move=plans?payload(row.id).move:undefined
    const clean=plans && (config.origin?.(row.id) || bound?.pageId) && (!bound || bound.status==='done' || move?.fresh)
    if(move) delete move.fresh
    const skipCategory=!!(!move && clean && old && old.category===row.category)
    const onlyCategory=!!(clean && old && old.category!==row.category && old.done===row.done &&
      old.text===row.text && old.notes===row.notes && old.startTs===row.startTs && old.endTs===row.endTs && old.date===row.date)
    const onlyStatus=tasks && old && old.done!==row.done && old.text===row.text && old.startTs===row.startTs &&
      old.endTs===row.endTs && old.date===row.date && skipCategory
    const projectId=plans && row.projectId && (row.projectId!==old?.projectId || payload(row.id).projectId===row.projectId)?row.projectId:undefined
    const previousTime=notes?(payload(row.id).previousTime??old?.[config.noteTime==='end'?'endTs':'startTs']):undefined
    put.run(scope,key,randomUUID(),JSON.stringify({previousTime,projectId,move,onlyStatus,onlyCategory,skipCategory,startTs:row.startTs??row.date,endTs:row.endTs??row.date??row.startTs,pageId:page.get(scope,key)?.id}))
  }
  const current=db.prepare('SELECT 1 FROM notion_jobs WHERE scope=? AND key=? AND revision=?')
  const finish=db.prepare("UPDATE notion_jobs SET status='done',payload=?,error=NULL WHERE scope=? AND key=? AND revision=?")
  const fail=db.prepare('UPDATE notion_jobs SET status=?,attempts=attempts+1,due=?,error=? WHERE scope=? AND key=? AND revision=?')
  let busy=false,stopped=false,timer,blockedUntil=0,verified=false
  function linkNote(id){
    if(!notes || !enabled())return
    const job=binding(id)
    if(!job?.pageId || job.status!=='done' || payload(id).linked)return
    put.run(scope,prefix+id,randomUUID(),JSON.stringify({...payload(id),linkOnly:true}))
  }
  function capture(patch){
    const on=enabled()
    for(const id of patch.deleted??[]) drop.run(scope,prefix+id)
    for(const row of patch[collection]??[]){
      const key=prefix+row.id
      if(!accepts(row)) drop.run(scope,key)
      else if(notes){
        const old=read().entries.find(e=>e.id===row.id)
        const known=exists.get(scope,key)
        const endpointChanged=['range','end'].includes(config.noteTime) && row.endTs!==old?.endTs
        if((on && (row.notes!==old?.notes || (endpointChanged && config.noteTime==='end' && old?.endTs===null))) || (known && (endpointChanged || row.notes!==old?.notes ||
           row.startTs!==old?.startTs || (f.category && row.category!==old?.category)))) queue(row)
      }else if(on || exists.get(scope,key)) queue(row)
    }
    if(notes && !f.category) return
    for(const cat of patch.categories??[]){
      for(const row of read()[collection]) if(row.category===cat.id && accepts(row) && exists.get(scope,prefix+row.id))
        queue(row)
    }
  }
  function status(today=0,tomorrow=8640000000000000){
    const daily={pending:0,done:0,failed:0}
    for(const r of db.prepare(`SELECT status,count(*) AS n FROM notion_jobs WHERE scope=?
        AND json_extract(payload,'$.endTs')>=? AND json_extract(payload,'$.startTs')<? GROUP BY status`).all(scope,tasks?today:today+1,tomorrow)) daily[r.status]=r.n
    const counts={pending:0,done:0,failed:0}
    for(const r of db.prepare('SELECT status,count(*) AS n FROM notion_jobs WHERE scope=? GROUP BY status').all(scope))
      counts[r.status]=r.n
    const error=db.prepare('SELECT error FROM notion_jobs WHERE scope=? AND error IS NOT NULL ORDER BY due DESC LIMIT 1').get(scope)?.error
    return {configured:true,enabled:enabled(),verified,busy,daily,...counts,error,lastSuccess:settings.get(scope).lastSuccess,
      fields:Object.keys(f),available:read()[collection].filter(accepts).length}
  }
  function peek(today=0,tomorrow=8640000000000000){
    if(stopped || busy || !enabled()) return
    const now=Date.now()
    const job=nextJob(now,today,tomorrow)
    const due=job?.due??earliest.get(scope).due
    if(due!=null) return {due:Math.max(due,blockedUntil),ended:job?.ended>=tomorrow?-1:job?.ended??0}
  }
  function wake(){
    if(!auto || stopped || busy || !enabled()) return
    clearTimeout(timer)
    const job=peek()
    if(!job) return
    timer=setTimeout(()=>run().catch(()=>{}),Math.min(2147483647,Math.max(10,Math.max(job.due,blockedUntil)-Date.now())))
    timer.unref()
  }
  async function run(today=0,tomorrow=8640000000000000){
    if(stopped || busy || !enabled() || Date.now()<blockedUntil) return
    const job=nextJob(Date.now(),today,tomorrow)
    if(!job || job.due>Date.now()) return
    const args=[scope,job.key,job.revision]
    const valid=()=>!stopped && enabled() && !!current.get(...args)
    busy=true
    try{
      if(job.key.startsWith('id:')){
        await fillId(job.key.slice(3),valid)
        if(valid())drop.run(scope,job.key)
        return
      }
      let row
      if(job.key.startsWith('ios:')){
        row=JSON.parse(job.payload)
        row.categoryId=read().categories.find(c=>c.name===row.category)?.id
      }
      else {
        const state=read(),entry=state[collection].find(r=>prefix+r.id===job.key)
        if(entry?.hiddenStatus){finish.run(job.payload,...args);return}
        if(!accepts(entry)){drop.run(scope,job.key);return}
        const {projectId,move,onlyStatus,onlyCategory,skipCategory,linkOnly,pageId:boundPage}=JSON.parse(job.payload)
        row={...entry,projectId,move,boundPage:(plans || notes || live) && boundPage,linkOnly:notes && linkOnly,imported:!!config.origin?.(entry.id),onlyStatus,onlyCategory,skipCategory,categoryId:entry.category,category:state.categories.find(c=>c.id===entry.category)?.name??'未分类'}
        if(notes){
          row.noteTemplate=config.titleTemplate===undefined?config.getNoteTitle?.()??defaultNoteTitle:config.titleTemplate
          row.verifyTime=JSON.parse(job.payload).verifyTime
          row.previousTime=JSON.parse(job.payload).previousTime
          if(!config.noteTime)row.endTs=row.startTs
          if(config.titleTemplate===undefined) row.text=noteTitle(config.getNoteTitle?.()??defaultNoteTitle,row.startTs,config.timeZone,row.category)
        }
        if(tasks && !entry.startTs) row.day=calendar.format(entry.date)
      }
      let created=false
      const verify=plans && row.occurrence && uuid(row.boundPage) && JSON.parse(job.payload).verifyDeadline
      if(verify)await verifyDeadline(row,valid)
      const pageId=verify?row.boundPage:await remote.send(job.key,row,valid,move=>{
        db.prepare('UPDATE notion_jobs SET payload=? WHERE scope=? AND key=? AND revision=?')
          .run(JSON.stringify({...JSON.parse(job.payload),move}),...args)
      },()=>{created=true})
      // An edit can supersede an in-flight create before Notion indexes the page.
      // Keep the new revision pending but pin it to the page we just created.
      if(created && (notes || live) && !stopped && !valid() && uuid(pageId)){
        db.prepare(`UPDATE notion_jobs SET payload=json_set(payload,'$.pageId',?)
          WHERE scope=? AND key=? AND status='pending' AND json_extract(payload,'$.pageId') IS NULL`)
          .run(pageId,scope,job.key)
      }
      if(valid()) transaction(()=>{
        const payload={pageId,startTs:row.startTs??row.date,endTs:row.endTs??row.date??row.startTs}
        if(notes && config.noteTime && (!row.verifyTime || row.recheckTitle) && !row.linkOnly){
          db.prepare("UPDATE notion_jobs SET payload=?,due=?,attempts=0,error=NULL WHERE scope=? AND key=? AND revision=?")
            .run(JSON.stringify({...payload,verifyTime:row.recheckTitle?'afterDate':true,previousTime:row.previousTime}),Date.now()+30000,...args)
          return
        }
        if(created && plans && row.occurrence && !f.end && config.dateMode==='range'){
          db.prepare("UPDATE notion_jobs SET payload=?,due=?,attempts=0,error=NULL WHERE scope=? AND key=? AND revision=?")
            .run(JSON.stringify({...payload,verifyDeadline:true}),Date.now()+30000,...args)
          return
        }
        if(notes && row.linkOnly)payload.linked=true
        finish.run(JSON.stringify(payload),...args)
        if(config.kind==='entries' && job.key.startsWith('web:'))config.actualSaved?.(row.id)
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
      if(action==='enable')enqueueRunning()
    }else{
      if(!enabled()) throw new Invalid('请先开启 Notion 同步')
      transaction(()=>{
        if(action==='backfill'){
          if(notes) return
          for(const r of read()[collection]) if(!config.origin?.(r.id) && accepts(r) && !exists.get(scope,prefix+r.id))
            queue(r)
        }else if(action==='legacy' && Array.isArray(body.rows)){
          if(tasks || notes) return
          for(const item of body.rows){
            const row=validateRow(item),key='ios:'+row.id
            if(filter && !read().categories.some(c=>filter.includes(c.id)&&c.name===row.category)) continue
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
  enqueueRunning()
  wake()
  return {capture,linkNote,status,control,wake,run,peek,assignId,accepts,collection,binding,transfer,payload,isEnabled:enabled,
    pause:()=>db.prepare('UPDATE notion_settings SET enabled=0 WHERE scope=?').run(scope),
    verifiedMapping(){verified=true},
    pageId:id=>page.get(scope,prefix+id)?.id,
    close(){stopped=true;clearTimeout(timer)}}
}

export function defaultDeadline(page,row,field){
  const date=page.properties?.[field]?.date
  const created=Date.parse(page.created_time)
  const edited=Date.parse(page.last_edited_time)
  return page.created_by?.id!==page.last_edited_by?.id &&
    (edited===created || edited===created+60000) &&
    Date.parse(date?.start)===edited && Date.parse(date?.end)===edited+900000 &&
    (edited!==row.startTs || edited+900000!==row.endTs)
}
