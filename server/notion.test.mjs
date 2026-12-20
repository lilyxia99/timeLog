import {test} from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {mkdtempSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {openStore} from './store.mjs'
import {legacyRows} from '../web/notion-ui.mjs'

const config={dataSourceId:randomUUID(),token:'test-only',fields:{id:'ID',title:'标题',start:'时间',category:'分类',notes:'备注',minutes:'分钟'}}
const properties=Object.fromEntries(Object.entries({ID:'rich_text',标题:'title',时间:'date',分类:'select',备注:'rich_text',分钟:'number'}).map(([name,type])=>[name,{type}]))
function mock(){
  const calls=[],pages=[]
  const http=async(url,options)=>{
    const {method}=options
    const body=options.body&&JSON.parse(options.body)
    calls.push({url,method,body})
    if(method==='GET') return Response.json({properties})
    if(url.endsWith('/query')) return Response.json({results:pages.filter(p=>
      p.properties.ID.rich_text[0]?.plain_text===body.filter.or[0].rich_text.equals ||
      p.properties.时间.date.start===body.filter.or[1].date.equals)})
    const page=method==='PATCH'?pages.find(p=>url.endsWith(p.id)):{id:randomUUID()}
    page.properties=body.properties
    page.properties.ID.rich_text=[{plain_text:body.properties.ID.rich_text[0].text.content}]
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
