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
