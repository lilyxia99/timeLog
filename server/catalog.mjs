import {randomUUID} from 'node:crypto'
import {uuid} from '../web/model.mjs'
import {patterns} from '../web/routines.mjs'
const rich=value=>value?[{text:{content:value}}]:[]
const text=field=>(field?.rich_text??field?.title??[]).map(t=>t.plain_text).join('').trim()
const rel=ids=>({relation:ids.map(id=>({id}))})

// Use the existing durable job table. Local edits take precedence while queued.
export function catalog(db,map,read,write,getConfig,client,enabled){
  const scope='catalog:'+read().store
  const get=db.prepare('SELECT * FROM notion_jobs WHERE scope=? AND key=?')
  const rows=db.prepare('SELECT key,payload FROM notion_jobs WHERE scope=?')
  const put=db.prepare('INSERT OR REPLACE INTO notion_jobs VALUES(?,?,?,?,?,0,0,NULL)')
  const page=id=>JSON.parse(get.get(scope,id)?.payload??'{}').page
  function save(id,page,status){
    put.run(scope,id,randomUUID(),JSON.stringify({page}),status)
  }
  function capture(patch){
    for(const row of [...patch.tags??[],...patch.routines??[]])save(row.id,page(row.id),'pending')
  }
  function resolve(ids){
    const pages=ids.map(page)
    if(!pages.every(uuid))throw Error('catalog pending')
    return rel(pages)
  }
  function properties(row,source,schema){
    if(!map.sources.includes(source))return {}
    const out={}
    if(row.tagIds && schema['时间tag']?.relation?.data_source_id===map.tags)out['时间tag']=resolve(row.tagIds)
    if(row.routine!==undefined && schema['重复任务']?.relation?.data_source_id===map.routines)
      out['重复任务']=resolve(row.routine?[row.routine]:[])
    return out
  }
  function links(props){
    if(!props['时间tag'] && !props['重复任务'])return {}
    const local=new Map(rows.all(scope).map(x=>[JSON.parse(x.payload).page,x.key]))
    const ids=k=>(props[k]?.relation??[]).map(x=>local.get(x.id)).filter(Boolean)
    const tagIds=ids('时间tag'),routine=ids('重复任务')[0]
    const complete=(k,n)=>props[k]?.relation?.length===n && !props[k].has_more
    return {...(complete('时间tag',tagIds.length)?{tagIds}:{}),
      ...(complete('重复任务',routine?1:0)?{routine:routine??null}:{})}
  }
  let busy=false,closed=false,error,timer
  async function sync(){
    if(busy || closed || !enabled())return
    const config=getConfig(),call=client()
    const active=()=>!closed && enabled() && config===getConfig()
    const cats=config.routes.find(r=>r.kind==='entries' && map.sources.includes(r.dataSourceId))?.categoryPages
    if(!cats)return
    busy=true
    try{
      error=null
      for(const kind of ['tags','routines']){
        const source=map[kind],isRule=kind==='routines'
        const remote=new Map()
        const bound=new Map(rows.all(scope).map(x=>[JSON.parse(x.payload).page,x.key]))
        let cursor
        do{
          const data=await call('data_sources/'+source+'/query',{start_cursor:cursor})
          if(!active())return
          for(const p of data.results){
            const id=text(p.properties['TimeLog ID'])||bound.get(p.id)||p.id
            if(!uuid(id) || remote.has(id))throw Error('catalog ID')
            remote.set(id,p)
          }
          cursor=data.next_cursor
        }while(cursor)
        for(const [id,p] of remote){
          const fields=p.properties
          if(!active())return
          if(!text(fields['TimeLog ID']) && Array.isArray(fields['TimeLog ID']?.rich_text)){
            const properties={'TimeLog ID':{rich_text:rich(id)}}
            await call('pages/'+p.id,{properties},'PATCH',active)
            if(!active())return
          }
          if(get.get(scope,id)?.status==='pending')continue
          if(page(id) && page(id)!==p.id)continue
          const category=Object.keys(cats).find(k=>cats[k]===fields['时间类别']?.relation?.[0]?.id)
          const name=text(fields.Name)
          if(!category || !name)continue
          const row={id,name,category}
          const old=read()[kind].find(t=>t.id===id)
          if(isRule){
            const pattern=Object.keys(patterns).find(k=>patterns[k]===fields['重复方式']?.select?.name)
            const since=fields['生效日期']?.date?.start?.slice(0,10)
            if(!pattern || !since)continue
            Object.assign(row,{pattern,param:text(fields['周期参数']),since,enabled:fields['启用'].checkbox,
              times:text(fields['每日时段']).split(/[,，\s]+/),tagIds:links(fields).tagIds??[],zone:old?.zone??config.timeZone,notes:old?.notes??''})
          }
          if(!old || Object.keys(row).some(k=>JSON.stringify(row[k])!==JSON.stringify(old[k]))){
            try{
              write({...row,type:isRule?'routine':'tag',deviceId:source,operationId:randomUUID(),
                store:read().store,version:read().version},{catalog:true})
            }catch{error='请检查重复规则、名称和时段';continue}
          }
          if(!page(id))save(id,p.id,'done')
        }
        for(const row of read()[kind]){
          const job=get.get(scope,row.id)
          if(job?.status!=='pending')continue
          const valid=()=>active() && get.get(scope,row.id)?.revision===job.revision
          const known=remote.get(row.id)
          if(page(row.id) && page(row.id)!==known?.id)throw Error('catalog page changed')
          if(!uuid(cats[row.category]))throw Error('category not mapped')
          const properties={Name:{title:rich(row.name)},'TimeLog ID':{rich_text:rich(row.id)},'时间类别':rel([cats[row.category]])}
          if(isRule)Object.assign(properties,{'时间tag':resolve(row.tagIds),'启用':{checkbox:row.enabled},
            '重复方式':{select:{name:patterns[row.pattern]}},'周期参数':{rich_text:rich(row.param)},
            '每日时段':{rich_text:rich(row.times.join(','))},'生效日期':{date:{start:row.since}}})
          if(!valid())continue
          const result=known?await call('pages/'+known.id,{properties},'PATCH',valid):
            await call('pages',{parent:{type:'data_source_id',data_source_id:source},properties},'POST',valid)
          if(valid() && uuid(result?.id))save(row.id,result.id,'done')
        }
      }
    }catch{error='标签或重复规则同步失败，请检查 Notion 关联与时间类别'}
    finally{busy=false}
  }
  function wake(){
    clearTimeout(timer)
    timer=setTimeout(()=>sync(),1000).unref()
  }
  const interval=setInterval(sync,120000)
  interval.unref()
  wake()
  return {links,properties,capture,wake,sync,status:()=>({error,busy}),close(){closed=true;clearTimeout(timer);clearInterval(interval)}}
}
