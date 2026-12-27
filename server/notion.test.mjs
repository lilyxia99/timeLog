import {test} from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {writeFileSync,mkdtempSync,rmSync,statSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {destination} from './notion.mjs'
import {openStore} from './store.mjs'
import {legacyRows} from '../web/notion-ui.mjs'

const config={dataSourceId:randomUUID(),token:'test-only',fields:{id:'ID',title:'标题',start:'时间',category:'分类',notes:'备注',minutes:'分钟'}}
const properties=Object.fromEntries(Object.entries({ID:'rich_text',标题:'title',时间:'date',分类:'select',备注:'rich_text',分钟:'number',完成:'checkbox'}).map(([name,type])=>[name,{type}]))
function mock(schema=properties){
  const calls=[],pages=[]
  const http=async(url,options)=>{
    const {method}=options
    const body=options.body&&JSON.parse(options.body)
    calls.push({url,method,body})
    if(method==='GET' && url.includes('/pages/'))return Response.json(pages.find(p=>url.endsWith(p.id)))
    if(method==='GET') return Response.json({properties:schema})
    if(url.endsWith('/query')) return Response.json({results:pages.filter(p=>(!p.parent || url.includes(p.parent.data_source_id)) && (
      p.properties.ID.rich_text[0]?.plain_text===(body.filter.or?.[0]??body.filter).rich_text.equals ||
      p.properties.时间.date.start===body.filter.or?.[1]?.date?.equals))})
    const page=method==='PATCH'?pages.find(p=>url.endsWith(p.id)):{id:randomUUID(),parent:body.parent}
    page.properties={...page.properties,...body.properties}
    if(body.properties.ID)page.properties.ID.rich_text=[{plain_text:body.properties.ID.rich_text[0].text.content}]
    if(method==='POST') pages.push(page)
    return Response.json(page)
  }
  return {calls,pages,http,spacing:0,auto:false}
}
function writer(db){
  const {store,categories}=db.read().snapshot,deviceId=randomUUID()
  return fields=>db.write({store,version:db.version,operationId:randomUUID(),deviceId,id:randomUUID(),category:categories[0].id,notes:'合成',...fields})
}
async function enable(db){
  await db.notion.control({action:'check'})
  await db.notion.control({action:'enable'})
}
test('Notion is opt-in, queues closed blocks transactionally, survives restart and edits one page',async t=>{
  const temp=mkdtempSync(join(tmpdir(),'timelog-notion-'))
  const path=join(temp,'db'),remote=mock()
  let db=openStore(path,config,remote)
  t.after(()=>{db.close();rmSync(temp,{recursive:true,force:true})})
  const id=randomUUID()
  writer(db)({type:'add',startTs:1000,endTs:2000})
  assert.equal(db.notion.status().pending,0)
  assert.equal(remote.calls.length,0)
  await assert.rejects(db.notion.control({action:'enable'}))
  await enable(db)
  writer(db)({type:'start',id,at:3000,target:null})
  assert.equal(db.notion.status().pending,0)
  writer(db)({type:'stop',target:id,at:63000})
  assert.equal(remote.calls.length,1)
  db.close()
  db=openStore(path,config,remote)
  assert.equal(db.notion.status().pending,1)
  await db.notion.run()
  assert.equal(remote.pages[0].properties.分钟.number,1)
  assert.equal(remote.pages[0].properties.ID.rich_text[0].plain_text,'web:'+id)
  assert.equal(db.notion.status().done,1)
  writer(db)({type:'note',id,notes:'更新'})
  await db.notion.run()
  assert.equal(remote.calls.at(-1).method,'PATCH')
  assert.equal(remote.pages[0].properties.备注.rich_text[0].text.content,'更新')
  await db.notion.control({action:'backfill'})
  assert.equal(db.notion.status().pending,1)
  await db.notion.run()
  assert.equal(remote.pages.length,2)
  await db.notion.control({action:'disable'})
  writer(db)({type:'add',startTs:70000,endTs:90000})
  assert.equal(db.notion.status().pending,0)
  assert.ok(!JSON.stringify(db.notion.status()).includes(config.token))
  db.close()
  db=openStore(path,{...config,dataSourceId:randomUUID()},remote)
  assert.equal(db.notion.status().enabled,false)
  assert.equal(db.notion.status().done,0)
})
test('JSON preview selects only closed blocks and unlinked same-time Notion rows are never overwritten',async t=>{
  const remote=mock(),db=openStore(':memory:',config,remote)
  t.after(()=>db.close())
  await enable(db)
  const categoryId=randomUUID(),startTs='2025-11-02T10:15:00.000Z'
  const r={id:randomUUID().toUpperCase(),categoryId,startTs,endTs:'2025-11-02T11:15:00Z',notes:'测试',privateData:'not-uploaded'}
  const {rows,skipped}=legacyRows({categories:[{id:categoryId,name:'测试分类'}],entries:[r,r,{...r,id:randomUUID(),endTs:null}]})
  assert.equal(skipped,2)
  assert.equal(rows[0].category,'测试分类')
  assert.ok(!('privateData' in rows[0]))
  remote.pages.push({id:randomUUID(),properties:{ID:{rich_text:[]},时间:{date:{start:startTs}}}})
  await db.notion.control({action:'legacy',rows})
  await db.notion.run()
  assert.equal(db.notion.status().failed,1)
  assert.equal(remote.calls.length,2)
  assert.equal(db.read().snapshot.entries.length,0)
  remote.pages.length=0
  await db.notion.control({action:'retry'})
  await db.notion.run()
  await db.notion.control({action:'legacy',rows})
  assert.equal(db.notion.status().pending,0)
  assert.equal(remote.pages.length,1)
})
test('throttling defers work without breaking local changes, and failed schemas cannot be enabled',async t=>{
  const remote=mock(),http=remote.http
  let count=0
  remote.http=async(...args)=>{
    if(++count===1) return Response.json({properties:{}})
    if(count===3) return new Response('',{status:429,headers:{'Retry-After':'4'}})
    return http(...args)
  }
  const db=openStore(':memory:',config,remote)
  t.after(()=>db.close())
  await assert.rejects(db.notion.control({action:'check'}))
  await assert.rejects(db.notion.control({action:'enable'}))
  await enable(db)
  writer(db)({type:'add',startTs:1000,endTs:2000})
  await db.notion.run()
  writer(db)({type:'add',startTs:3000,endTs:4000})
  await db.notion.run()
  assert.equal(count,3)
  assert.equal(db.notion.status().pending,2)
  assert.equal(db.version,2)
})
test('a lost create response is reconciled by ID before retry and revision changes do not lose edits',async t=>{
  const remote=mock(),http=remote.http
  const db=openStore(':memory:',config,{...remote,http:async(url,opts)=>{
    const response=await http(url,opts)
    if(url.endsWith('/pages')){
      writer(db)({type:'note',id,notes:'最新备注'})
      throw Error('synthetic disconnect')
    }
    return response
  }})
  t.after(()=>db.close())
  const id=randomUUID()
  await enable(db)
  writer(db)({type:'add',id,startTs:1000,endTs:4000})
  await db.notion.run()
  assert.equal(db.notion.status().pending,1)
  await db.notion.run()
  assert.equal(remote.pages.length,1)
  assert.equal(remote.pages[0].properties.备注.rich_text[0].text.content,'最新备注')
  assert.equal(db.notion.status().done,1)
})

test('editable routes keep credentials private, send today first across databases and persist links',async t=>{
  const temp=mkdtempSync(join(tmpdir(),'timelog-routes-'))
  const settingsPath=join(temp,'notion.private.json'),path=join(temp,'db')
  const sources=[randomUUID(),randomUUID()]
  const remote=mock()
  const options={settingsPath,spacing:0,auto:false,http:async(url,opts)=>{
    assert.ok(url.startsWith('https://api.notion.com/v1/'))
    assert.equal(opts.headers.Authorization,'Bearer '+config.token)
    if(url.endsWith('/search')) return Response.json({results:[]})
    if(url.includes('/databases/')) return Response.json({data_sources:sources.map((id,i)=>({id,name:'库'+i}))})
    if(opts.method==='GET' && !url.includes('/pages/')) return Response.json({properties,id:url.split('/').at(-1),name:'记录'})
    return remote.http(url,opts)
  }}
  let db=openStore(path,null,options)
  t.after(()=>{db.close();rmSync(temp,{recursive:true,force:true})})
  const action=(action,args)=>db.notion.control({action,...args})
  const {categories}=db.read().snapshot
  const {token,fields}=config
  const routes=sources.map((dataSourceId,i)=>({dataSourceId,fields,categories:[categories[i].id]}))
  await assert.rejects(action('schema',{token,dataSourceId:'../users'}))
  const query='https://www.notion.so/db-'+randomUUID().replaceAll('-','')+'?v=test'
  assert.equal((await action('discover',{token,query})).sources.length,2)
  await assert.rejects(action('save',{token,routes:[routes[0],routes[0]]}))
  await assert.rejects(action('save',{token,routes:[{...routes[0],categories:[]}]}))
  await action('saveKey',{token,timeZone:'UTC'})
  db.close()
  db=openStore(path,null,options)
  assert.equal(db.notion.status().hasToken,true)
  const saved=await action('save',{routes,timeZone:'UTC'})
  assert.deepEqual((await action('saveKey',{token})).routes,saved.routes)
  assert.equal(saved.enabled,false)
  assert.equal(JSON.stringify(saved).includes(token),false)
  assert.equal(statSync(settingsPath).mode&0o777,0o600)
  const now=Date.now()
  writer(db)({type:'add',startTs:1000,endTs:2000})
  const id=randomUUID()
  writer(db)({type:'add',id,category:categories[1].id,startTs:now-1000,endTs:now})
  writer(db)({type:'add',category:categories[2].id,startTs:3000,endTs:4000})
  await action('enable')
  await assert.rejects(action('save',{token,routes}))
  assert.equal((await action('backfill')).pending,2)
  await db.notion.run()
  assert.equal(remote.calls.at(-1).body.parent.data_source_id,sources[1])
  assert.equal(db.notion.status().daily.done,1)
  assert.equal(db.notion.status().pending,1)
  assert.equal(db.notion.links(id)[0].url,'https://www.notion.so/'+remote.pages[0].id.replaceAll('-',''))
  db.close()
  db=openStore(path,null,options)
  assert.equal(db.notion.links(id).length,1)
  await db.notion.run()
  assert.equal(remote.calls.at(-1).body.parent.data_source_id,sources[0])
  assert.equal((await action('backfill')).pending,0)
  assert.equal(db.notion.status().done,2)
  writer(db)({type:'note',id,notes:'新备注'})
  await db.notion.run()
  assert.equal(remote.calls.at(-1).method,'PATCH')
  await action('disable')
  assert.equal((await action('save',{routes})).enabled,false)
  assert.equal(remote.pages.length,2)
  await action('disconnect')
  assert.equal(db.notion.status().hasToken,false)
  assert.throws(()=>statSync(settingsPath))
})

test('Notion date mapping preserves the other endpoint and rejects inverted ranges',async()=>{
  const row={startTs:Date.UTC(2026,1,5,10),endTs:Date.UTC(2026,1,5,11),notes:'',category:'写作'}
  const start=new Date(row.startTs).toISOString(),end=new Date(row.endTs).toISOString()
  const before=new Date(row.startTs-3600000).toISOString(),after=new Date(row.endTs+3600000).toISOString()
  for(const [dateMode,expected] of [['range',{start,end}],['start',{start,end:after}],['end',{start:before,end}]]){
    const remote=mock(),client=destination({...config,dateMode},remote.http,0)
    await client.send('fixture',row,()=>true)
    const date=()=>remote.pages[0].properties.时间.date
    assert.deepEqual(date(),dateMode==='range'?{start,end}:{start:dateMode==='start'?start:end})
    Object.assign(date(),{start:before,end:after})
    await client.send('fixture',row,()=>true)
    assert.deepEqual(date(),expected)
    if(dateMode==='end'){
      date().start=after
      await assert.rejects(client.send('fixture',row,()=>true),/时间倒置/)
    }
  }
})

test('todo and actual rules share a source without merging pages or crossing filters',async t=>{
  const temp=mkdtempSync(join(tmpdir(),'timelog-tasks-'))
  const remote=mock(),path=join(temp,'db')
  const options={...remote,settingsPath:join(temp,'notion.private.json')}
  let db=openStore(path,null,options)
  t.after(()=>{db.close();rmSync(temp,{recursive:true,force:true})})
  const action=(action,args)=>db.notion.control({action,...args})
  const [a,b]=db.read().snapshot.categories
  const {token,fields,dataSourceId}=config
  const actual={fields,dataSourceId,categories:[a.id]}
  const todo={dataSourceId,fields:{...fields,done:'完成'},kind:'todos',categories:[b.id,'uncategorized']}
  const settings={token,routes:[actual,todo],timeZone:'America/New_York'}
  await assert.rejects(action('save',{...settings,routes:[{...todo,kind:'other'}]}))
  await assert.rejects(action('save',{...settings,routes:[actual,{...todo,fields:{...fields,id:'Other'}}]}))
  await action('save',settings)
  const date=Date.parse('2025-01-02T00:00:00Z')
  const id=randomUUID(),other=randomUUID(),planned=randomUUID()
  const send=writer(db)
  send({type:'todo',id,category:null,text:'无分类',date})
  send({type:'todo',id:other,category:b.id,text:'另一条',date})
  send({type:'todo',category:a.id,text:'不发送',date})
  send({type:'add',category:b.id,startTs:date-10000,endTs:date})
  assert.equal(db.notion.status().available,2)
  await action('enable')
  await action('backfill')
  for(let i=0;i<2;i++) await db.notion.run()
  assert.equal(remote.pages.length,2)
  const task=remote.pages.find(p=>p.properties.ID.rich_text[0].plain_text==='todo:'+id)
  assert.equal(task.properties.时间.date.start,'2025-01-01')
  assert.equal(task.properties.标题.title[0].text.content,'无分类')
  assert.equal(task.properties.分类.select.name,'未分类')
  assert.equal(task.properties.完成.checkbox,false)
  assert.equal(db.notion.links(id).length,1)
  send({type:'check',id,done:true})
  await db.notion.run()
  assert.equal(task.properties.完成.checkbox,true)
  const slot={startTs:date+1000,endTs:date+61000}
  send({...slot,type:'plan',category:b.id,id:planned,text:'计划'})
  await db.notion.run()
  send({...slot,type:'add',category:a.id})
  await db.notion.run()
  assert.equal(remote.pages.length,4)
  assert.equal(remote.pages[2].properties.分钟.number,1)
  assert.equal(remote.pages[3].properties.分类.select.name,a.name)
  send({type:'retodo',id:other,category:b.id,date,text:'编辑'})
  send({type:'retodo',id:other,category:a.id,date,text:'移出'})
  assert.equal(db.notion.status().pending,0)
  db.close()
  db=openStore(path,null,options)
  assert.equal(db.notion.status().routes[1].kind,'todos')
  assert.equal(db.notion.links(id).length,1)
  writer(db)({type:'todo',date:Date.now()+86400000,text:'明天',category:b.id})
  writer(db)({type:'todo',date:Date.now(),text:'今天',category:b.id})
  assert.equal(db.notion.status().daily.pending,1)
  await db.notion.run()
  assert.equal(remote.pages.at(-1).properties.标题.title[0].text.content,'今天')
})

test('plan rules partition scheduled tasks only and actuals use related pages with a single date range',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-plans-'))
  const targets=[randomUUID(),randomUUID(),randomUUID()],tags=randomUUID(),tag=randomUUID()
  const writes=[]
  const http=async(url,{method,body})=>{
    if(method==='GET') return Response.json({id:url.split('/').at(-1),properties:{
      ...properties,Tags:{type:'relation',relation:{data_source_id:tags}}}})
    if(url.endsWith(tags+'/query')) return Response.json({results:[{id:tag,properties:{Name:{type:'title',title:[{plain_text:'tag'}]}}}]})
    if(url.endsWith('/query')) return Response.json({results:[]})
    writes.push(JSON.parse(body))
    return Response.json({id:randomUUID()})
  }
  const db=openStore(':memory:',null,{settingsPath:join(dir,'settings.json'),http,auto:false,spacing:0})
  t.after(()=>{db.close();rmSync(dir,{recursive:true,force:true})})
  const [a,b]=db.read().snapshot.categories
  const send=writer(db)
  const fields={title:'标题',id:'ID',start:'时间'}
  const routes=targets.map((dataSourceId,i)=>i===2?
    {dataSourceId,fields:{...fields,category:'Tags'},kind:'entries',categories:[b.id],categoryPages:{[b.id]:tag}}:
    {dataSourceId,fields,kind:'plans',categories:[a.id],exclude:i===1})
  const save=()=>db.notion.control({action:'save',token:config.token,routes,timeZone:'UTC'})
  routes[2].categoryPages[b.id]=randomUUID()
  await assert.rejects(save())
  routes[2].categoryPages[b.id]=tag
  await save()
  await db.notion.control({action:'enable'})
  send({type:'todo',date:1000,text:'unscheduled'})
  send({type:'plan',startTs:1000,endTs:2000,text:'A'})
  send({type:'plan',startTs:2000,endTs:3000,text:'B',category:b.id})
  send({type:'add',startTs:2000,endTs:3000,category:b.id})
  await db.notion.control({action:'backfill'})
  assert.equal(db.notion.status().pending,3)
  for(let i=0;i<3;i++) await db.notion.run()
  const rows=targets.map(id=>writes.find(w=>w.parent.data_source_id===id).properties)
  assert.equal(rows[0].标题.title[0].text.content,'A')
  assert.equal(rows[1].标题.title[0].text.content,'B')
  assert.deepEqual(rows[2].Tags.relation,[{id:tag}])
  for(const [i,row] of rows.entries()){
    assert.equal(Date.parse(row.时间.date.start),i?2000:1000)
    assert.equal(Date.parse(row.时间.date.end),i?3000:2000)
  }
})

test('Notion imports preserve overlapping plans, wait for dates and backfill only missing IDs',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-pull-'))
  const settingsPath=join(dir,'private.json'),path=join(dir,'store')
  const sid=randomUUID(),id=randomUUID(),second=randomUUID(),third=randomUUID()
  const date=new Date(Date.now()-60000).toISOString()
  const make=(id,start,end)=>({id,parent:{data_source_id:sid},created_time:date,properties:{
    ID:{rich_text:[]},标题:{title:[{plain_text:'计划'}]},时间:{date:{start,end}},状态:{status:{name:'完成'}},完成:{checkbox:true}
  }})
  const task=make(id,'2026-12-22',null)
  const plan=make(second,'2026-12-22T11:00:00-05:00','2026-12-22T11:30:00-05:00')
  const overlap={...structuredClone(plan),id:third}
  const projectId=randomUUID()
  overlap.properties.项目={relation:[{id:projectId}]}
  const old=make(randomUUID(),'2099-12-24',null)
  old.created_time='2020-01-01'
  const other=make(randomUUID(),'2099-12-25',null)
  other.created_time=old.created_time
  const undated=make(randomUUID(),null,null)
  undated.properties.时间.date=null
  const ids=[],writes=[]
  const http=async(url,{method,body})=>{
    if(url.endsWith('/query')){
      const query=JSON.parse(body)
      if(query.filter.or)return Response.json({results:[]})
      if(query.filter.property==='时间'){
        assert.ok(query.filter.date.on_or_after)
        return Response.json(query.start_cursor?{results:[other,old]}:{results:[old],next_cursor:'again'})
      }
      assert.ok(query.filter.and)
      return Response.json({results:[task,plan,overlap,old,undated]})
    }
    const page=[task,plan,overlap,old,other,undated].find(p=>url.endsWith('/pages/'+p.id))
    if(page){
      if(method==='PATCH' && JSON.parse(body).properties.ID){
        const patch=JSON.parse(body).properties
        assert.deepEqual(Object.keys(patch),['ID'])
        assert.equal(patch.ID.rich_text[0].text.content,'todo:'+page.id)
        ids.push(page.id)
        page.properties.ID.rich_text=[{plain_text:'todo:'+page.id}]
        return Response.json(page)
      }
      if(method==='PATCH'){
        writes.push(JSON.parse(body).properties)
        Object.assign(task.properties,writes.at(-1))
      }
      return Response.json(page)
    }
    return Response.json({properties:{...properties,项目:{type:'relation'},状态:{type:'status',status:{options:[{name:'完成'},{name:'待办'}]}}}})
  }
  let db=openStore(path)
  const fallback=db.read().snapshot.categories[0].id
  const artist=db.read().snapshot.categories[1].id
  db.close()
  const fields={title:'标题',start:'时间',id:'ID'}
  const rule={source:sid,kind:'plans',fallback,labels:{},status:'状态',done:'完成',complete:'完成',reopen:'待办'}
  const cfg={token:config.token,timeZone:'America/New_York',routes:[{kind:'plans',dateMode:'range',dataSourceId:sid,fields,categories:null}],
    inbound:{since:Date.now()-1000000,rules:[rule]}}
  cfg.routes[0].excludedStatuses=['放弃']
  cfg.routes[0].fields.category='项目'
  cfg.routes[0].projectGroups={[artist]:[randomUUID(),projectId]}
  writeFileSync(settingsPath,JSON.stringify(cfg))
  const options={settingsPath,http,auto:false,spacing:0}
  db=openStore(path,null,options)
  t.after(()=>{db.close();rmSync(dir,{recursive:true,force:true})})
  const act=action=>db.notion.control({action})
  await act('check')
  await act('enable')
  const versions=[]
  db.subscribe(v=>versions.push(v))
  const result=await act('pull')
  assert.equal(result.inbound.error,null)
  assert.equal(result.inbound.count,3)
  assert.equal(db.read().snapshot.todos.find(r=>r.id===third).category,artist)
  assert.equal(result.inbound.skipped,0)
  assert.equal(result.pending,3)
  assert.deepEqual(versions,[1,2,3])
  assert.equal(db.read().snapshot.todos[0].date,Date.parse('2026-12-22T05:00:00Z'))
  assert.ok(db.read().snapshot.todos.every(r=>r.done))
  assert.equal(db.notion.links(id).length,1)
  db.close()
  db=openStore(path,null,options)
  await act('pull')
  assert.equal(db.version,3)
  plan.properties.状态.status.name='放弃'
  await act('pull')
  assert.ok(!db.read().snapshot.todos.some(t=>t.id===second))
  assert.deepEqual(db.read(3,db.read().snapshot.store).patches[0].deleted,[second])
  plan.properties.状态.status.name='完成'
  await act('pull')
  assert.ok(db.read().snapshot.todos.some(t=>t.id===second))
  overlap.properties.ID.rich_text=[{plain_text:'manual'}]
  for(let i=0;i<3;i++)await db.notion.run()
  assert.deepEqual(new Set(ids),new Set([id,second]))
  assert.equal(db.notion.status().pending,0)
  writer(db)({type:'check',id,done:false})
  await act('pull')
  assert.equal(db.version,6)
  await db.notion.run()
  assert.deepEqual(writes[0],{状态:{status:{name:'待办'}},完成:{checkbox:false}})
  writer(db)({type:'check',id,done:true})
  await db.notion.run()
  assert.deepEqual(writes[1],{状态:{status:{name:'完成'}},完成:{checkbox:true}})
  task.properties.状态.status.name='放弃'
  await act('pull')
  assert.ok(!db.read().snapshot.todos.some(t=>t.id===id))
  task.properties.状态.status.name='待办'
  await act('pull')
  assert.equal(db.read().snapshot.todos.find(t=>t.id===id).done,false)
  assert.equal(db.notion.status().pending,0)
  writer(db)({type:'delete',id})
  await act('pull')
  assert.ok(!db.read().snapshot.todos.some(t=>t.id===id))
  const imported=await act('futureTasks')
  assert.equal(imported.inbound.future.added,2)
  assert.equal(imported.pending,2)
  await db.notion.run()
  await db.notion.run()
  assert.equal((await act('futureTasks')).inbound.future.known,2)
  assert.equal(db.read().snapshot.todos.find(t=>t.id===old.id).done,true)
  old.properties.状态.status.name='待办'
  await act('pull')
  assert.equal(db.read().snapshot.todos.find(t=>t.id===old.id).done,false)
  // Notion may publish the title before the user assigns a date.
  old.last_edited_time=date
  old.properties.时间.date={start:'2099-12-26'}
  await act('pull')
  assert.equal(db.read().snapshot.todos.find(t=>t.id===old.id).date,Date.parse('2099-12-26T05:00:00Z'))
  assert.equal(db.notion.status().pending,0)
  assert.ok(!db.read().snapshot.todos.some(t=>t.id===undated.id))
  undated.created_time='2021-01-01'
  undated.last_edited_time=date
  undated.properties.时间.date={start:'2099-12-30'}
  await act('pull')
  await db.notion.run()
  assert.ok(ids.includes(undated.id))
  assert.equal(db.read().snapshot.todos.filter(t=>t.id===undated.id).length,1)
})

test('plan category changes move the same page across filters, retain properties and reuse aliases',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-category-'))
  const settingsPath=join(dir,'private.json'),path=join(dir,'db')
  let db=openStore(path)
  const [a,b,c]=db.read().snapshot.categories
  db.close()
  const tags=[randomUUID(),randomUUID(),randomUUID()]
  const fields={title:'标题',id:'ID',start:'时间'}
  const routes=[false,true].map(exclude=>({dataSourceId:randomUUID(),kind:'plans',categories:[a.id,b.id],fields,exclude}))
  const rules=routes.map(({dataSourceId,exclude})=>({source:dataSourceId,kind:'plans',category:'分类',
    labels:exclude?{'别名':c.id}:{[tags[0]]:a.id,[tags[1]]:b.id,[tags[2]]:c.id}}))
  writeFileSync(settingsPath,JSON.stringify({routes,token:config.token,timeZone:'UTC',inbound:{rules,since:0}}))
  const pages=[],updates=[],moves=[],project=randomUUID(),related=randomUUID()
  const http=async(url,{method,body})=>{
    if(method==='GET' && url.includes('/pages/'))return Response.json(pages.find(p=>url.endsWith(p.id)))
    if(method==='GET') return Response.json({properties:{...properties,项目:{type:'relation',relation:{data_source_id:project}},优先级:{type:'select',select:{options:[{name:'高'}]}},分类:url.endsWith(routes[0].dataSourceId)?
      {type:'relation'}:{type:'select',select:{options:[{name:'别名'}]}}}})
    const data=JSON.parse(body)
    if(url.endsWith('/query'))return Response.json({results:pages.filter(p=>
      url.includes(p.parent.data_source_id)&&p.properties.ID.rich_text[0].plain_text===data.filter.rich_text.equals)})
    if(url.endsWith('/move')){
      assert.ok(url.endsWith('/'+pages[0].id+'/move'))
      moves.push(data.parent.data_source_id)
      pages[0].parent=data.parent
      if(moves.length===1){
        delete pages[0].properties.项目
        throw new Error('lost response after move')
      }
      return Response.json(pages[0])
    }
    if(method==='PATCH'){
      updates.push([url.split('/').at(-1),data.properties])
      return Response.json({})
    }
    const page={...data,id:randomUUID()}
    for(const [name,type] of Object.entries({标题:'title',时间:'date',ID:'rich_text'}))page.properties[name].type=type
    page.properties.项目={type:'relation',relation:[{id:related}]}
    page.properties.优先级={type:'select',select:{name:'高'}}
    page.properties.ID.rich_text=[{plain_text:page.properties.ID.rich_text[0].text.content}]
    pages.push(page)
    return Response.json(page)
  }
  db=openStore(path,null,{settingsPath,http,auto:false,spacing:0})
  t.after(()=>{db.close();rmSync(dir,{recursive:true,force:true})})
  await enable(db)
  const send=writer(db),id=randomUUID()
  const plan={id,text:'测试',startTs:1000,endTs:2000}
  send({...plan,type:'plan',category:a.id})
  await db.notion.run()
  assert.deepEqual(pages[0].properties.分类,{relation:[{id:tags[0]}]})
  send({...plan,type:'replan',category:b.id})
  await db.notion.run()
  assert.deepEqual(updates[0],[pages[0].id,{分类:{relation:[{id:tags[1]}]}}])
  pages[0].properties.父任务={type:'relation',relation:[{id:randomUUID()}]}
  send({...plan,type:'replan',category:c.id})
  await db.notion.run()
  assert.match(db.notion.status().error,/父任务/)
  assert.equal(moves.length,0)
  delete pages[0].properties.父任务
  await db.notion.control({action:'retry'})
  await db.notion.run()
  assert.equal(db.notion.status().pending,1)
  db.close()
  db=openStore(path,null,{settingsPath,http,auto:false,spacing:0})
  t.mock.timers.enable({apis:['Date'],now:Date.now()+10000})
  await db.notion.run()
  assert.equal(db.notion.status().error,undefined)
  assert.deepEqual(moves,[routes[1].dataSourceId])
  assert.equal(updates[1][0],pages[0].id)
  assert.deepEqual(updates[1][1].分类,{select:{name:'别名'}})
  assert.deepEqual(updates[1][1].优先级,{select:{name:'高'}})
  assert.deepEqual(updates[1][1].项目,{relation:[{id:related}]})
  assert.equal(db.notion.links(id).length,1)
  writer(db)({...plan,type:'replan',category:a.id})
  await db.notion.run()
  assert.deepEqual(moves,[routes[1].dataSourceId,routes[0].dataSourceId])
  assert.deepEqual(updates[2][1].分类,{relation:[{id:tags[0]}]})
  assert.equal(pages.length,1)
  writer(db)({type:'plan',text:'日常',startTs:3000,endTs:4000,category:c.id})
  await db.notion.run()
  assert.deepEqual(pages[1].properties.分类,{select:{name:'别名'}})
  // Imported plans use their Notion page ID directly, without a TimeLog ID.
  const imported=randomUUID()
  const original={id:imported,parent:{data_source_id:routes[0].dataSourceId},properties:{
    ID:{type:'rich_text',rich_text:[]},标题:{type:'title',title:[{plain_text:'原计划'}]},
    时间:{type:'date',date:{start:'2026-01-02T10:00:00Z',end:'2026-01-02T11:00:00Z'}}
  }}
  pages.unshift(original)
  db.write({type:'plan',id:imported,category:a.id,text:'原计划',startTs:5000,endTs:6000,
    deviceId:randomUUID(),operationId:randomUUID(),store:db.read().snapshot.store,version:db.version},
    {source:routes[0].dataSourceId,done:false})
  writer(db)({type:'reclassify',id:imported,planned:true,category:c.id})
  await db.notion.run()
  assert.equal(db.notion.status().error,undefined)
  assert.equal(moves.length,3)
  assert.equal(original.parent.data_source_id,routes[1].dataSourceId)
  assert.equal(updates.at(-1)[0],imported)
  assert.equal(db.notion.links(imported).length,1)
})

test('independent notes export skips history and blank notes, updates a running entry by ID',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-notes-'))
  const remote=mock()
  const db=openStore(':memory:',null,{...remote,settingsPath:join(dir,'private.json')})
  t.after(()=>{db.close();rmSync(dir,{recursive:true,force:true})})
  const write=writer(db)
  write({type:'add',startTs:1000,endTs:2000})
  const route={kind:'notes',categories:null,dataSourceId:randomUUID(),fields:{title:'标题',id:'ID',start:'时间',notes:'备注'}}
  const settings={action:'save',token:config.token,routes:[route],timeZone:'America/New_York'}
  await db.notion.control(settings)
  await enable(db)
  await db.notion.control({action:'backfill'})
  const id=randomUUID()
  write({type:'start',id,at:3000,target:null,notes:''})
  assert.equal(db.notion.status().pending,0)
  write({type:'note',id,notes:'今天\n很好'})
  await db.notion.run()
  assert.equal(remote.pages.length,1)
  assert.deepEqual(remote.pages[0].properties.时间.date,{start:new Date(3000).toISOString()})
  assert.equal(remote.pages[0].properties.备注.rich_text[0].text.content,'今天\n很好')
  assert.equal(remote.pages[0].properties.标题.title[0].text.content,'7:00 PM ---> 1969-12-31')
  await assert.rejects(db.notion.control({action:'noteTitle',template:'{unknown}'}))
  const template='{YYYY}/{MM}/{DD} {HH}:{mm} {分类}'
  const saved=await db.notion.control({action:'noteTitle',template})
  assert.equal(saved.enabled,true)
  const reopened=openStore(':memory:',null,{...remote,settingsPath:join(dir,'private.json')})
  assert.equal(reopened.notion.status().noteTitle,template)
  reopened.close()
  write({type:'note',id,notes:'补充'})
  await db.notion.run()
  assert.equal(remote.pages.length,1)
  assert.equal(remote.calls.at(-1).method,'PATCH')
  assert.equal(remote.calls.at(-1).body.properties.标题,undefined)
  write({type:'stop',target:id,at:5000})
  write({type:'note',id,notes:'  '})
  assert.equal(db.notion.status().pending,0)
  write({type:'add',startTs:6000,endTs:7000,notes:'新备注'})
  await db.notion.run()
  assert.equal(remote.pages.at(-1).properties.标题.title[0].text.content,'1969/12/31 19:00 '+db.read().snapshot.categories[0].name)
})

test('note page names use the block start in the configured time zone',async()=>{
  const {defaultNoteTitle,noteTitle}=await import('../web/calendar.mjs')
  const format=iso=>noteTitle(defaultNoteTitle,Date.parse(iso),'America/New_York')
  assert.equal(format('2026-12-22T20:47:00Z'),'3:47 PM ---> 2026-12-22')
  assert.equal(format('2026-07-01T04:05:00Z'),'12:05 AM ---> 2026-07-01')
  assert.equal(format('2026-07-01T16:05:00Z'),'12:05 PM ---> 2026-07-01')
  assert.equal(noteTitle('{HH}:{mm} · {分类}',Date.parse('2026-12-22T20:47Z'),'America/New_York','创作'),'15:47 · 创作')
})

test('running note links immediately and remains attached to the same page after stop',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-link-'))
  const source=randomUUID(),notes=randomUUID()
  const remote=mock({...properties,正在进行:{type:'checkbox'},实际时间:{type:'relation',relation:{data_source_id:source}}})
  const db=openStore(':memory:',null,{...remote,settingsPath:join(dir,'private.json')})
  t.after(()=>{db.close();rmSync(dir,{recursive:true,force:true})})
  const fields={title:'标题',id:'ID',start:'时间'}
  await db.notion.control({action:'save',token:config.token,timeZone:'America/New_York',routes:[
    {kind:'entries',dataSourceId:source,fields,categories:null,dateMode:'range'},
    {kind:'notes',dataSourceId:notes,fields:{...fields,notes:'备注'},categories:null}]})
  await enable(db)
  const id=randomUUID(),write=writer(db)
  write({type:'start',id,at:3000,target:null,notes:'初稿'})
  await db.notion.run()
  await db.notion.run()
  const [block,page]=remote.pages
  assert.equal(block.parent.data_source_id,source)
  assert.deepEqual(block.properties.时间.date,{start:new Date(3000).toISOString(),end:null})
  assert.equal(block.properties.正在进行.checkbox,true)
  assert.deepEqual(page.properties.实际时间.relation,[{id:block.id}])
  assert.equal(page.properties.ID.rich_text[0].plain_text,'web:'+id)
  page.properties.ID.rich_text[0].plain_text='note:'+id
  write({type:'note',id,notes:'新内容'})
  await db.notion.run()
  await db.notion.run()
  assert.equal(page.properties.备注.rich_text[0].text.content,'新内容')
  write({type:'stop',target:id,at:8000})
  await db.notion.run()
  await db.notion.run()
  assert.equal(remote.pages.length,2)
  assert.deepEqual(page.properties.实际时间.relation,[{id:block.id}])
  assert.deepEqual(page.properties.ID,block.properties.ID)
  assert.equal(block.properties.正在进行.checkbox,false)
  assert.equal(block.properties.时间.date.end,new Date(8000).toISOString())
  write({type:'note',id,notes:'结束后修改'})
  await db.notion.run()
  await db.notion.run()
  assert.equal(page.properties.备注.rich_text[0].text.content,'结束后修改')
  assert.equal(remote.pages.length,2)
})

test('a second device editing during a note POST updates that page even before indexing',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-fast-'))
  const remote=mock(),id=randomUUID()
  let write
  const http=async(url,options)=>{
    const response=await remote.http(url,options)
    if(url.endsWith('/pages') && options.method==='POST')
      write({type:'note',id,notes:'菜单栏修改',deviceId:randomUUID()})
    return response
  }
  const db=openStore(':memory:',null,{...remote,http,settingsPath:join(dir,'private.json')})
  t.after(()=>{db.close();rmSync(dir,{recursive:true,force:true})})
  write=writer(db)
  const route={kind:'notes',categories:null,dataSourceId:randomUUID(),fields:{title:'标题',id:'ID',start:'时间',notes:'备注'}}
  await db.notion.control({action:'save',token:config.token,routes:[route],timeZone:'America/New_York'})
  await enable(db)
  write({type:'start',id,at:4000,target:null,notes:'网页初稿'})
  await db.notion.run()
  await db.notion.run()
  assert.equal(remote.calls.filter(c=>c.url.endsWith('/query')).length,1)
  assert.equal(remote.pages.length,1)
  assert.equal(remote.pages[0].properties.备注.rich_text[0].text.content,'菜单栏修改')
  assert.equal(db.notion.status().pending,0)
})

test('enabling live sync picks up an active timer, switches close the right page, restart is idempotent',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-live-'))
  const path=join(dir,'db'),remote=mock({...properties,正在进行:{type:'checkbox'}})
  const options={...remote,settingsPath:join(dir,'settings.json')}
  let db=openStore(path,null,options)
  t.after(()=>{db.close();rmSync(dir,{recursive:true,force:true})})
  const id=randomUUID(),next=randomUUID()
  writer(db)({type:'start',id,at:3000,target:null})
  await db.notion.control({action:'save',token:config.token,timeZone:'UTC',routes:[
    {kind:'entries',dataSourceId:randomUUID(),fields:config.fields,categories:null,dateMode:'range'}]})
  await enable(db)
  await db.notion.run()
  const page=remote.pages[0]
  assert.equal(page.properties.正在进行.checkbox,true)
  assert.equal(page.properties.分钟.number,null)
  assert.equal(page.properties.时间.date.end,null)
  db.close()
  db=openStore(path,null,options)
  assert.equal(db.notion.status().pending,0)
  writer(db)({type:'start',id:next,at:63000,target:id,category:db.read().snapshot.categories[1].id})
  await db.notion.run()
  await db.notion.run()
  assert.equal(remote.pages.length,2)
  assert.equal(page.properties.正在进行.checkbox,false)
  assert.equal(page.properties.时间.date.end,new Date(63000).toISOString())
  assert.equal(page.properties.分钟.number,1)
  assert.equal(remote.pages[1].properties.正在进行.checkbox,true)
  assert.equal(remote.pages[1].properties.时间.date.end,null)
})

test('project groups only export the chosen page and formatted titles are create-only',async()=>{
  const remote=mock({...properties,项目:{type:'relation'}})
  const categoryId=randomUUID(),projectId=randomUUID(),id=randomUUID()
  const dest=destination({...config,fields:{id:'ID',title:'标题',start:'时间',category:'项目'},
    projectGroups:{[categoryId]:[randomUUID(),projectId]},titleTemplate:'{HH}:{mm} {分类}',timeZone:'UTC'},remote.http,0)
  const row={id,categoryId,category:'创作',startTs:60000,endTs:120000,text:'计划'}
  await dest.send('todo:'+id,{...row,projectId},()=>true)
  const p=remote.pages[0].properties
  assert.deepEqual(p.项目.relation,[{id:projectId}])
  assert.equal(p.标题.title[0].text.content,'00:01 创作')
  await dest.send('todo:'+id,row,()=>true)
  const patch=remote.calls.at(-1).body.properties
  assert.ok(!patch.项目 && !patch.标题)
})

for(const noteTime of ['start','range','end'])test('note timestamp reconciliation: '+noteTime,async t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-clock-'))
  const remote=mock()
  const db=openStore(':memory:',null,{...remote,settingsPath:join(dir,'private.json')})
  t.after(()=>{db.close();rmSync(dir,{recursive:true,force:true})})
  const route={kind:'notes',noteTime,categories:null,dataSourceId:randomUUID(),titleTemplate:'{HH}:{mm}',
    fields:{title:'标题',id:'ID',start:'时间',notes:'备注'}}
  await db.notion.control({action:'save',token:config.token,timeZone:'America/New_York',routes:[route]})
  await enable(db)
  const start='2026-12-22T21:45:00.000Z',end='2026-12-22T22:30:00.000Z'
  const id=randomUUID(),write=writer(db)
  write({type:'start',id,at:Date.parse(start),target:null,notes:''})
  write({type:'note',id,notes:'记录'})
  await db.notion.run()
  if(noteTime==='end')assert.equal(remote.pages.length,0)
  else assert.deepEqual(remote.pages[0].properties.时间.date,{start,end:null})
  write({type:'stop',target:id,at:Date.parse(end)})
  await db.notion.run()
  const [page]=remote.pages
  const expected={start:noteTime==='end'?end:start,end:noteTime==='range'?end:null}
  const title=noteTime==='end'?'17:30':'16:45'
  assert.deepEqual(page.properties.时间.date,expected)
  assert.equal(page.properties.标题.title[0].text.content,title)
  page.created_time='2026-12-23T00:00:00.000Z'
  page.properties.时间.date={start:page.created_time,end:null}
  page.properties.标题.title=[{plain_text:'19:00'}]
  const now=Date.now()
  let offset=31000
  t.mock.method(Date,'now',()=>now+offset)
  await db.notion.run()
  assert.deepEqual(page.properties.时间.date,expected)
  assert.equal(page.properties.标题.title[0].text.content,title)
  assert.deepEqual(Object.keys(remote.calls.at(-1).body.properties).sort(),['时间','标题'])
  page.properties.标题.title=[{plain_text:'19:00'}]
  offset+=31000
  await db.notion.run()
  assert.deepEqual(Object.keys(remote.calls.at(-1).body.properties),['标题'])
  assert.equal(page.properties.标题.title[0].text.content,title)
  assert.equal(db.notion.status().pending,0)
  page.properties.标题.title=[{plain_text:'自定义标题'}]
  write({type:'note',id,notes:'更新'})
  await db.notion.run()
  assert.equal(page.properties.标题.title[0].plain_text,'自定义标题')
  assert.equal(remote.pages.length,1)
})
