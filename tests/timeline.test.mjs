import {test} from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {openStore} from '../server/store.mjs'
import {Invalid,shiftDay,slices} from '../web/model.mjs'
import {weekDays,hourSlots,fragments,sum,ink} from '../web/timeline.mjs'

process.env.TZ='America/New_York'
const hour=3600000
test('editing a multi-day timer requires consent for overlap and can restore the original range',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot
  const deviceId=randomUUID(),id=randomUUID(),at=Date.now()
  const send=op=>db.write({operationId:randomUUID(),version:db.version,deviceId,store,id,...op})
  const previous=randomUUID()
  send({type:'add',id:previous,category:categories[0].id,startTs:at-56*hour,endTs:at-54*hour,notes:'之前'})
  send({type:'start',category:categories[1].id,at:at-53*hour,target:null})
  const before=db.read().snapshot.entries
  const op={type:'editRunning',startTs:at-55*hour,endTs:null,at,category:categories[2].id,notes:'跨天'}
  assert.throws(()=>send(op),Invalid)
  assert.throws(()=>send({...op,startTs:at+hour}),Invalid)
  const {patch}=send({...op,overwrite:true})
  const updated=db.read().snapshot.entries
  assert.equal(updated.find(r=>r.id===previous).endTs,op.startTs)
  assert.equal(updated.find(r=>r.id===id).endTs,null)
  send({type:'undoPaint',target:patch.undo.operationId})
  assert.deepEqual(db.read().snapshot.entries,before)
})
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

test('moves require explicit replacement, keep notes and can undo a split in one write',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot,deviceId=randomUUID(),id=randomUUID()
  const send=op=>db.write({operationId:randomUUID(),version:db.version,deviceId,store,id,...op})
  send({type:'add',category:categories[0].id,notes:'随身备注',startTs:hour,endTs:2*hour})
  send({type:'add',id:randomUUID(),category:categories[1].id,notes:'周报',startTs:4*hour,endTs:7*hour})
  const move={type:'move',startTs:5*hour,endTs:6*hour,splitId:randomUUID()}
  const before=db.read().snapshot.entries
  assert.throws(()=>send(move),Invalid)
  assert.equal(db.version,2)
  const operationId=randomUUID()
  send({...move,overwrite:true,operationId})
  const rows=db.read().snapshot.entries.slice().sort((a,b)=>a.startTs-b.startTs)
  assert.deepEqual(rows.map(r=>[r.startTs/hour,r.endTs/hour,r.notes]),[[4,5,'周报'],[5,6,'随身备注'],[6,7,'周报']])
  assert.equal(rows[1].id,id)
  send({type:'undoPaint',target:operationId})
  assert.deepEqual(db.read().snapshot.entries,before)
  send({type:'move',startTs:3*hour,endTs:4*hour})
  assert.equal(db.read().snapshot.entries[0].notes,'随身备注')
})
test('moving completed future plans and renaming categories preserve existing references',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot,deviceId=randomUUID(),id=randomUUID()
  const send=op=>db.write({operationId:randomUUID(),version:db.version,deviceId,store,id,...op})
  const start=Date.now()+hour, category=categories[0].id
  send({type:'plan',text:'练习',category,startTs:start,endTs:start+hour})
  send({type:'check',done:true})
  send({type:'movePlan',startTs:start+hour,endTs:start+3*hour})
  const rename={type:'editCategory',id:category,name:'写作',colorHex:'#abcdef'}
  assert.throws(()=>send({...rename,name:categories[1].name}),Invalid)
  assert.throws(()=>send({...rename,id:randomUUID()}),Invalid)
  assert.throws(()=>send({...rename,colorHex:'pink'}),Invalid)
  send(rename)
  const snapshot=db.read().snapshot
  assert.deepEqual(snapshot.todos,[{id,category,text:'练习',date:start+hour,startTs:start+hour,endTs:start+3*hour,done:true}])
  assert.equal(snapshot.categories.length,categories.length)
  assert.deepEqual(snapshot.categories[0],{id:category,name:'写作',colorHex:'#abcdef'})
})

test('merge validates neighbors, keeps primary and both notes, supports undo and plans',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot
  const deviceId=randomUUID()
  const send=op=>db.write({operationId:randomUUID(),version:db.version,deviceId,store,...op})
  for(const planned of [false,true]){
    const start=Date.now()+(planned?2:-10)*hour
    const key=planned?'todos':'entries',type=planned?'mergePlan':'merge'
    const ids=[randomUUID(),randomUUID(),randomUUID()]
    ids.forEach((id,i)=>send({type:planned?'plan':'add',id,text:'任务'+i,notes:String(i),category:categories[i].id,
      startTs:start+i*2*hour,endTs:start+(i*2+1)*hour}))
    const rows=()=>db.read().snapshot[key]
    assert.throws(()=>send({type,id:ids[0],other:ids[2]}),Invalid)
    send({type,id:ids[1],other:ids[0]})
    assert.equal(rows().length,2)
    const main=rows().find(r=>r.id===ids[1])
    assert.equal(main.notes,'1\n0')
    assert.equal(main.category,categories[1].id)
    assert.equal(main.startTs,start)
    assert.equal(main.endTs,start+3*hour)
    if(planned) assert.equal(main.date,start)
    send({type:'undoPaint',target:db.read().snapshot.undo.operationId})
    assert.equal(rows().length,3)
  }
})

test('local repeats handle DST, skip weekends and clamp month ends without drifting',async()=>{
  const {repeatRanges}=await import('../web/timeline.mjs')
  const friday=new Date(2026,2,6,9).getTime()
  const days=repeatRanges(friday,friday+hour,'weekday',3,1)
  assert.deepEqual(days.map(([t])=>new Date(t).getDate()),[6,9,10])
  assert.ok(days.every(([t])=>new Date(t).getHours()===9))
  const jan=new Date(2026,0,31,9).getTime()
  assert.deepEqual(repeatRanges(jan,jan+hour,'monthly',3,1).map(([t])=>new Date(t).getDate()),[31,28,31])
  assert.throws(()=>repeatRanges(jan,jan+26*hour,'daily',3,1))
})

test('repeat batch preserves split notes, validates all dates and undoes in a single revision',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot
  const deviceId=randomUUID(),base=Date.now()-120*hour
  const send=op=>db.write({store,deviceId,version:db.version,operationId:randomUUID(),...op})
  const id=randomUUID()
  send({type:'add',id,category:categories[0].id,notes:'原备注',startTs:base,endTs:base+72*hour})
  const slots=[1,25,49].map(n=>[randomUUID(),base+n*hour,base+(n+1)*hour,randomUUID()])
  const batch={type:'series',id:slots[2][0],category:categories[1].id,notes:'批量',slots,endTs:slots[2][2]}
  assert.throws(()=>send(batch),Invalid)
  assert.throws(()=>send({...batch,overwrite:true,endTs:Date.now()+2*hour}),Invalid)
  assert.equal(db.version,1)
  send({...batch,overwrite:true})
  const snapshot=db.read().snapshot
  assert.equal(snapshot.entries.filter(r=>r.notes==='原备注').length,4)
  assert.equal(snapshot.entries.filter(r=>r.notes==='批量').length,3)
  send({type:'undoPaint',target:snapshot.undo.operationId})
  assert.deepEqual(db.read().snapshot.entries.map(r=>r.id),[id])
  assert.equal(db.read().snapshot.entries[0].endTs,base+72*hour)
})

test('ledger reordering preserves each duration, notes, gaps and supports undo',t=>{
  const db=openStore(':memory:')
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot
  const send=op=>db.write({operationId:randomUUID(),deviceId:randomUUID(),store,version:db.version,...op})
  const ids=[randomUUID(),randomUUID(),randomUUID()]
  for(const [i,start,end] of [[0,1,2],[1,4,6],[2,7,10]])
    send({type:'add',id:ids[i],category:categories[i].id,startTs:start*hour,endTs:end*hour,notes:String(i)})
  const rows=()=>db.read().snapshot.entries.sort((a,b)=>a.startTs-b.startTs)
  const before=rows()
  const {patch}=send({type:'reorderEntries',id:ids[2],to:ids[0]})
  assert.deepEqual(rows().map(r=>[r.notes,r.startTs/hour,r.endTs/hour]),[['2',1,4],['0',6,7],['1',8,10]])
  send({type:'undoPaint',target:patch.undo.operationId})
  assert.deepEqual(rows(),before)
})

test('manual time zones convert clock inputs and respect DST boundaries',async t=>{
  const {setZone,parseClock}=await import('../web/calendar.mjs')
  const {stamp}=await import('../web/timeline.mjs')
  t.after(()=>setZone(''))
  setZone('Asia/Shanghai')
  const when=parseClock('2026-03-09T01:00')
  assert.equal(when,Date.parse('2026-03-08T17:00Z'))
  setZone('America/New_York')
  assert.equal(stamp(when,true),'2026-03-08T13:00:00')
  assert.equal(hourSlots(parseClock('2026-03-08T00:00')).length,23)
  assert.equal(hourSlots(parseClock('2026-11-01T00:00')).length,25)
  assert.throws(()=>parseClock('2026-03-08T02:30'))
  setZone('Asia/Kathmandu')
  assert.equal(stamp(when),'22:45')
})
