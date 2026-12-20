import {test} from 'node:test'
import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {mkdtempSync, rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {openStore} from './store.mjs'
import {service} from './http.mjs'
import {apply,Conflict,Invalid,slices,shiftDay} from '../web/model.mjs'
const deviceId=randomUUID()
function cmd(state,fields){
  return {deviceId,operationId:randomUUID(),version:state.version,store:state.store,...fields}
}
function start(state,target=null,at=1000){
  return cmd(state,{type:'start',id:randomUUID(),target,at,category:state.categories[0].id})
}
test('transactional switch, retries, concurrent starts and stale stops',()=>{
  const db=openStore(':memory:')
  const s=db.read().snapshot
  const first=start(s)
  const one=apply(s,db.write(first).patch)
  assert.equal(db.write(first).repeated,true)
  assert.throws(()=>db.write({...first,at:1500}),Conflict)
  assert.throws(()=>db.write(start(s)),Conflict)
  const second=start(one,first.id,2000)
  const two=apply(one,db.write(second).patch)
  assert.equal(two.entries[0].endTs,2000)
  assert.equal(db.write(first).patch.version,1)
  assert.equal(db.version,2)
  assert.equal(db.read().snapshot.entries[1].id,second.id)
  assert.throws(()=>db.write(cmd(two,{type:'stop',target:first.id,at:3000})),Conflict)
  assert.throws(()=>db.write(cmd(two,{type:'stop',target:second.id,at:1000})),Invalid)
  assert.equal(db.version,2)
  db.write(cmd(two,{type:'stop',target:second.id,at:3000}))
  assert.deepEqual(db.read(0,s.store).patches.reduce(apply,s),db.read().snapshot)
  assert.equal(db.read().snapshot.entries.filter(e=>!e.endTs).length,0)
  assert.equal(db.read(1,randomUUID()).snapshot.version,3)
  db.close()
})
test('restart retains cursor, idempotence, edits and deletions',t=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-test-'))
  t.after(()=>rmSync(dir,{recursive:true,force:true}))
  const file=join(dir,'db')
  let db=openStore(file)
  const initial=db.read().snapshot
  const add=cmd(initial,{type:'add',id:randomUUID(),category:initial.categories[1].id,startTs:100,endTs:200,notes:'abc'})
  db.write(add)
  db.close()
  db=openStore(file)
  assert.equal(db.write(add).repeated,true)
  const one=db.read().snapshot
  assert.equal(one.entries[0].notes,'abc')
  assert.throws(()=>db.write(cmd(one,{...add,operationId:randomUUID(),version:1,id:randomUUID()})),Invalid)
  db.write(cmd(one,{type:'note',id:add.id,notes:'update'}))
  assert.equal(db.read().snapshot.entries[0].notes,'update')
  db.write(cmd(db.read().snapshot,{type:'delete',id:add.id}))
  assert.equal(db.read(0,initial.store).patches.reduce(apply,initial).entries.length,0)
  db.close()
})
test('split at local midnight including daylight saving days',()=>{
  const midnight=new Date(2026,2,8).getTime()
  const after=shiftDay(midnight,1)
  const rows=[{startTs:midnight-3000,endTs:after+60000}]
  const [slice]=slices(rows,midnight,after+100000)
  assert.equal(slice.to-slice.from,after-midnight)
  assert.equal(slices(rows,after,after+100000)[0].to,after+60000)
})
test('refuse insecure deployment settings',()=>{
  for(const options of [{origin:'http://example.org',token:'a'.repeat(32)},{origin:'https://example.org'},{token:'password'},
    {origin:'https://example.org',token:'a'.repeat(64)},{basePath:'/timelog-next'},{basePath:'/../'}])
    assert.throws(()=>service(null,options))
})
