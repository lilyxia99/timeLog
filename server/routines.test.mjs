import test from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {openStore} from './store.mjs'
import {generate} from './routines.mjs'
import {matches,slot,horizon} from '../web/routines.mjs'
import {breakdown} from '../web/stats.mjs'
import {wall} from '../web/calendar.mjs'
const zone='America/New_York'
const rule={pattern:'daily',param:'',times:['08:30-08:40','18:30-18:40'],enabled:true,since:'2025-03-05',zone}
test('weekly horizon, custom schedules and DST',()=>{
  assert.equal(matches({...rule,pattern:'monthly',param:'31'},'2025-03-31'),true)
  assert.equal(matches({...rule,pattern:'nth',param:'2,5'},'2025-03-14'),true)
  assert.equal(matches({...rule,pattern:'interval',param:'3'},'2025-03-11'),true)
  assert.equal(matches({...rule,pattern:'weekly',param:'3,5'},'2025-03-06'),false)
  assert.equal(horizon(Date.parse('2025-03-07T04:59Z'),zone)[1],'2025-03-09')
  assert.equal(horizon(Date.parse('2025-03-07T05:00Z'),zone)[1],'2025-03-16')
  assert.equal(wall(slot('2025-03-09',rule.times[0],zone).startTs,zone).getUTCHours(),8)
})
test('repeat batch is idempotent, preserves exceptions and applies slot edits to subsequent weeks',()=>{
 const db=openStore(':memory:')
 try{
  const read=()=>db.read().snapshot
  const category=read().categories[0].id,id=randomUUID(),tag=randomUUID()
  const send=op=>db.write({deviceId:randomUUID(),operationId:randomUUID(),version:db.version,store:read().store,category,...op})
  send({type:'tag',id:tag,name:'喂狗'})
  send({...rule,type:'routine',id,name:'喂狗',tagIds:[tag]})
  const now=Date.parse('2025-03-05T12:00Z')
  generate(db,now);generate(db,now)
  assert.equal(read().todos.length,10)
  const [a,b,c]=read().todos
  const edit=(r,following)=>send({type:'movePlan',id:r.id,startTs:r.startTs+60000,endTs:r.endTs+60000,following})
  edit(c,false);edit(a,true)
  assert.equal(read().todos.find(x=>x.id===c.id).startTs,c.startTs+60000)
  assert.equal(read().todos.find(x=>x.id===b.id).startTs,b.startTs)
  assert.equal(read().routines[0].times[0],'08:31-08:41')
  generate(db,now+2*86400000)
  assert.equal(read().todos.length,24)
  assert.equal(read().todos.at(-2).tagIds[0],tag)
  send({type:'add',id:randomUUID(),startTs:a.startTs,endTs:a.endTs,routine:id,notes:''})
  assert.equal(breakdown(read(),now,now+86400000,{dimension:'tags',scope:'history',period:'all'})[0].ms,600000)
 }finally{db.close()}
})

import {DatabaseSync} from 'node:sqlite'
import {catalog} from './catalog.mjs'
test('catalog resolves both Notion relations and writes back edited times without duplicating',async()=>{
 const sql=new DatabaseSync(':memory:')
 sql.exec('CREATE TABLE notion_jobs(scope TEXT,key TEXT,revision TEXT,payload TEXT,status TEXT,attempts INTEGER,due INTEGER,error TEXT,PRIMARY KEY(scope,key))')
 const db=openStore(':memory:'),read=()=>db.read().snapshot
 const source=randomUUID(),categoryPage=randomUUID(),category=read().categories[0].id
 const map={tags:randomUUID(),routines:randomUUID(),sources:[source]}
 const config={routes:[{kind:'entries',dataSourceId:source,categoryPages:{[category]:categoryPage}}],timeZone:zone}
 const common={'时间类别':{relation:[{id:categoryPage}]},Name:{title:[{plain_text:'Yoga'}]}}
 const tag={id:randomUUID(),properties:{...common,'TimeLog ID':{rich_text:[{plain_text:randomUUID()}]}}}
 const routine={id:randomUUID(),properties:{...common,'TimeLog ID':{rich_text:[]},'时间tag':{relation:[{id:tag.id}]},'重复方式':{select:{name:'每天'}},
   '每日时段':{rich_text:[{plain_text:'08:00-08:30'}]},'生效日期':{date:{start:'2025-03-05'}},'启用':{checkbox:true}}}
 const writes=[]
 const call=async(path,body,method)=>{
   if(method==='PATCH'){writes.push({path,body});return routine}
   return {results:[path.includes(map.tags)?tag:routine]}
 }
 const lib=catalog(sql,map,read,db.write,()=>config,()=>call,()=>true)
 try{
   await lib.sync()
   assert.equal(lib.status().error,null)
   assert.equal(writes.length,1)
   assert.deepEqual(writes.pop(),{path:'pages/'+routine.id,body:{properties:{'TimeLog ID':{rich_text:[{text:{content:routine.id}}]}}}})
   routine.properties['TimeLog ID'].rich_text=[{plain_text:routine.id}]
   const original=read().tags[0].id
   tag.properties['TimeLog ID'].rich_text=[]
   await lib.sync()
   assert.equal(writes.pop().body.properties['TimeLog ID'].rich_text[0].text.content,original)
   tag.properties['TimeLog ID'].rich_text=[{plain_text:original}]
   const r=read().routines[0]
   assert.equal(r.tagIds[0],read().tags[0].id)
   const fields=lib.properties({tagIds:r.tagIds,routine:r.id},source,{'时间tag':{relation:{data_source_id:map.tags}},'重复任务':{relation:{data_source_id:map.routines}}})
   assert.equal(fields['重复任务'].relation[0].id,routine.id)
   assert.equal(fields['时间tag'].relation[0].id,tag.id)
   const {patch}=db.write({...r,type:'routine',times:['08:30-09:00'],store:read().store,version:db.version,operationId:randomUUID(),deviceId:randomUUID()})
   lib.capture(patch)
   await lib.sync()
   assert.equal(writes.length,1)
   assert.equal(writes[0].body.properties['每日时段'].rich_text[0].text.content,'08:30-09:00')
 }finally{lib.close();sql.close();db.close()}
})

import {defaultDeadline} from './notion.mjs'
test('repair only the automatic 15 minute deadline on creation',()=>{
 const start='2026-12-22T17:36:00-05:00'
 const date={start,end:'2026-12-22T17:51:00-05:00'}
 const p={created_by:{id:randomUUID()},last_edited_by:{id:randomUUID()},created_time:start,last_edited_time:start,properties:{deadline:{date}}}
 const row=slot('2026-12-23','08:00-08:30',zone)
 assert.equal(defaultDeadline(p,row,'deadline'),true)
 assert.equal(defaultDeadline({...p,created_time:'2026-12-22T17:35:00-05:00'},row,'deadline'),true)
 assert.equal(defaultDeadline({...p,created_by:p.last_edited_by},row,'deadline'),false)
 assert.equal(defaultDeadline({...p,last_edited_time:date.end},row,'deadline'),false)
 date.end='2026-12-22T18:51:00-05:00'
 assert.equal(defaultDeadline(p,row,'deadline'),false)
})

test('following edit restores a removed evening slot and leaves morning appointments alone',()=>{
  const db=openStore(':memory:')
  try{
    const read=()=>db.read().snapshot
    const category=read().categories[0].id,id=randomUUID()
    const send=op=>db.write({deviceId:randomUUID(),operationId:randomUUID(),version:db.version,store:read().store,category,...op})
    const schedule={...rule,type:'routine',id,name:'喂狗',tagIds:[]}
    send(schedule)
    generate(db,Date.parse('2025-03-05T12:00Z'))
    const [,evening,morning,next]=read().todos
    send({...schedule,times:[rule.times[0]]})
    send({type:'movePlan',id:evening.id,startTs:evening.startTs-600000,endTs:evening.endTs-600000,following:true})
    assert.deepEqual(read().routines[0].times,['08:30-08:40','18:20-18:30'])
    assert.equal(read().todos.find(t=>t.id===morning.id).startTs,morning.startTs)
    assert.equal(read().todos.find(t=>t.id===next.id).startTs,next.startTs-600000)
  }finally{db.close()}
})
