import {test} from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {mkdtempSync,rmSync} from 'node:fs'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {openStore} from '../server/store.mjs'
import {service} from '../server/http.mjs'
import {Invalid,apply,shiftDay} from '../web/model.mjs'
import {distribution,goalSeries} from '../web/stats.mjs'

process.env.TZ='America/New_York'
const hour=3600000, day=new Date(2026,1,1).getTime()
const category='a'
test('day, plan and monthly averages clip midnight and include empty dates',()=>{
  const state={categories:[{id:category}],entries:[{category,startTs:day-hour,endTs:day+hour},
      {category,startTs:day+10*hour,endTs:null}],
    todos:[{category,date:day},{category,startTs:day+hour,endTs:day+3*hour}]}
  const view=scope=>distribution(state,day,day+12*hour,scope)
  assert.equal(view('actual').total,3*hour)
  assert.equal(view('planned').total,2*hour)
  assert.equal(view('month').divisor,28)
  assert.equal(view('month').total,3*hour/28)
  assert.equal(distribution(state,new Date(2026,2,8).getTime(),day+12*hour,'actual').capacity,23*hour)
})
test('scheduled tasks, targets and summaries replay and survive a database restart',t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-stats-'))
  let db=openStore(join(dir,'db'))
  t.after(()=>{db.close();rmSync(dir,{recursive:true})})
  const initial=db.read().snapshot,deviceId=randomUUID(),id=randomUUID()
  const send=fields=>db.write({deviceId,operationId:randomUUID(),version:db.version,store:initial.store,
    id:randomUUID(),category:initial.categories[0].id,...fields})
  send({id,type:'todo',text:'读书',date:day})
  send({id,type:'check',done:true})
  send({id,type:'replan',text:'读书',startTs:day,endTs:day+hour})
  assert.ok(db.read().snapshot.todos[0].done)
  send({id,type:'retodo',text:'读书',date:day})
  assert.equal(db.read().snapshot.todos[0].startTs,undefined)
  send({type:'goal',text:'周计划',kind:'monthlyCompletionCount',amount:1,period:'week'})
  send({type:'allocate',startMin:0,endMin:60})
  assert.throws(()=>send({type:'allocate',startMin:59,endMin:120}),Invalid)
  assert.throws(()=>send({type:'goal',text:'目标',kind:'weeklyDayMinimum',mask:0,amount:30}),Invalid)
  send({type:'summary',kind:'morning',date:day,notes:'晨间总结'})
  const replay=db.read(0,initial.store).patches.reduce(apply,initial)
  db.close()
  db=openStore(join(dir,'db'))
  const state=db.read().snapshot
  assert.deepEqual(state,replay)
  assert.equal(distribution(state,day,day,'target').total,hour)
  assert.equal(goalSeries(state,day,day)[0].points.at(-1).met,true)
  const monday=shiftDay(day,1)
  assert.equal(goalSeries(state,monday,monday)[0].points.at(-1).value,0)
  const trend=goalSeries(state,monday,monday,'trend')[0].points
  assert.equal(trend.at(-2).date,day)
  assert.equal(trend.at(-2).value,1)
})
test('private-network requires an explicit HTTPS origin and rejects ambiguous access',()=>{
  const access='private-network'
  for(const opts of [{access},{access,origin:'http://test.invalid'},{access,origin:'https://test.invalid',token:'bad'},
    {access:'typo',origin:'https://test.invalid'}]) assert.throws(()=>service(null,opts))
})
