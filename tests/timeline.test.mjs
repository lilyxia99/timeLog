import {test} from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {openStore} from '../server/store.mjs'
import {Invalid,shiftDay,slices} from '../web/model.mjs'
import {weekDays,hourSlots,fragments,sum,ink} from '../web/timeline.mjs'

process.env.TZ='America/New_York'
const hour=3600000
test('week begins Monday, midnight and hour splits conserve elapsed time',()=>{
  const monday=new Date(2026,11,28).getTime()
  const week=weekDays(new Date(2027,0,3,15))
  assert.equal(week[0],monday)
  const entries=[{startTs:monday-hour,endTs:monday+1.5*hour}]
  const rows=week.flatMap(day=>slices(entries,day,Date.now()))
  assert.equal(sum(rows),1.5*hour)
  assert.deepEqual(fragments(rows[0],hourSlots(monday)),[{key:0,a:0,b:1},{key:1,a:0,b:0.5}])
  const yesterday=shiftDay(monday,-1)
  assert.equal(sum(slices(entries,yesterday,Date.now())),hour)
})
test('DST day slots keep repeated hours separate and omit missing hours',()=>{
  for(const [day,length] of [[new Date(2026,2,8),23],[new Date(2026,10,1),25]]){
    const from=day.getTime(), to=shiftDay(from,1)
    const parts=fragments({from,to},hourSlots(from))
    assert.equal(new Set(parts.map(x=>x.key)).size,length)
    assert.equal(parts.reduce((s,p)=>s+p.b-p.a,0)*hour,to-from)
  }
})
test('future plans stay separate from actuals and retain completion after rescheduling',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot
  const deviceId=randomUUID(),id=randomUUID()
  const send=op=>db.write({operationId:randomUUID(),version:db.version,deviceId,store,id,...op})
  const startTs=Date.now()+2*hour
  const plan={type:'plan',startTs,endTs:startTs+hour,category:categories[0].id,text:'会议'}
  assert.throws(()=>send({...plan,type:'add',notes:''}),Invalid)
  send(plan)
  assert.throws(()=>send({...plan,id:randomUUID()}),Invalid)
  send({type:'check',done:true})
  send({...plan,type:'replan',startTs:startTs+30000})
  const {entries,todos}=db.read().snapshot
  assert.equal(entries.length,0)
  assert.equal(todos[0].date,startTs+30000)
  assert.equal(todos[0].done,true)
  send({type:'delete'})
  assert.equal(db.read().snapshot.todos.length,0)
})
test('text contrasts with light and dark category backgrounds',()=>{
  assert.equal(ink('#f5afc0'),'#000000')
  assert.equal(ink('#202b67'),'#ffffff')
})

test('painting splits a live interval, preserves its notes, and undo restores it exactly',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot,deviceId=randomUUID()
  const write=fields=>db.write({operationId:randomUUID(),store,deviceId,version:db.version,...fields})
  const id=randomUUID()
  write({type:'start',id,target:null,at:1000,category:categories[0].id,notes:'原备注'})
  const original=db.read().snapshot.entries
  const operationId=randomUUID()
  write({type:'paint',startTs:2000,endTs:4000,category:categories[1].id,operationId,id:randomUUID(),splitId:randomUUID()})
  const sorted=[...db.read().snapshot.entries].sort((a,b)=>a.startTs-b.startTs)
  assert.deepEqual(sorted.map(e=>[e.startTs,e.endTs,e.notes]),[[1000,2000,'原备注'],[2000,4000,''],[4000,null,'原备注']])
  assert.equal(sorted[2].id,id)
  assert.throws(()=>write({type:'undoPaint',target:randomUUID()}))
  write({type:'undoPaint',target:operationId})
  assert.deepEqual(db.read().snapshot.entries,original)
  assert.throws(()=>write({type:'undoPaint',target:operationId}))
})
test('future plan paint trims both edges and removes covered blocks only on the plan side',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot,deviceId=randomUUID()
  const write=fields=>db.write({operationId:randomUUID(),store,deviceId,version:db.version,id:randomUUID(),category:categories[0].id,...fields})
  const start=Date.now()+3600000
  for(const i of [0,1,2]) write({type:'plan',text:'保留',startTs:start+100*i,endTs:start+100*(i+1)})
  const original=db.read().snapshot.todos
  const range={startTs:start+50,endTs:start+250,splitId:randomUUID()}
  assert.throws(()=>write({...range,type:'paint'}),Invalid)
  const operationId=randomUUID()
  write({...range,type:'paintPlan',operationId})
  const sorted=[...db.read().snapshot.todos].sort((a,b)=>a.startTs-b.startTs)
  assert.deepEqual(sorted.map(r=>[r.date-start,r.endTs-start]),[[0,50],[50,250],[250,300]])
  assert.equal(db.read().snapshot.entries.length,0)
  write({type:'undoPaint',target:operationId})
  assert.deepEqual(db.read().snapshot.todos.sort((a,b)=>a.startTs-b.startTs),original)
})
