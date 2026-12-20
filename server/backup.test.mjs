import {test} from 'node:test'
import assert from 'node:assert/strict'
import {DatabaseSync} from 'node:sqlite'
import {randomUUID} from 'node:crypto'
import {mkdtempSync,rmSync,mkdirSync,appendFileSync,existsSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {snapshot,verify,restore,prune} from './backup.mjs'
import {openStore} from './store.mjs'

function folder(t) {
  const dir=mkdtempSync(join(tmpdir(),'timelog-check-'))
  t.after(()=>rmSync(dir,{recursive:true,force:true}))
  return dir
}
test('online backup, isolated restore, replay fence and tamper detection',async t=>{
  const dir=folder(t), backups=join(dir,'backups')
  mkdirSync(backups)
  const db=openStore(join(dir,'timelog.sqlite'))
  t.after(()=>db.close())
  const {store,categories}=db.read().snapshot
  const deviceId=randomUUID(),id=randomUUID()
  db.write({store,deviceId,id,operationId:randomUUID(),version:0,type:'start',category:categories[0].id,target:null,at:1000})
  const name=await snapshot(dir,backups)
  const stop={store,deviceId,operationId:randomUUID(),version:1,type:'stop',target:id,at:3000}
  db.write(stop)
  assert.equal((await verify(backups,name)).running,1)
  const target=join(dir,'restored')
  await assert.rejects(restore(backups,name,dir),/already exists/)
  await assert.rejects(restore(backups,'..',target),/directory name/)
  const result=await restore(backups,name,target)
  assert.equal(result.running,1)
  const copy=openStore(join(target,'timelog.sqlite'))
  try {
    assert.notEqual(copy.read().snapshot.store,store)
    assert.throws(()=>copy.write(stop))
    assert.equal(copy.read().snapshot.entries[0].id,id)
    assert.equal(db.read().snapshot.entries[0].endTs,3000)
  } finally {copy.close()}
  await snapshot(dir,backups)
  await snapshot(dir,backups)
  await prune(backups,2)
  assert.equal(existsSync(join(backups,name)),false)
  const last=await snapshot(dir,backups)
  appendFileSync(join(backups,last,'timelog.sqlite'),'test')
  await assert.rejects(verify(backups,last),/Checksum/)
})
test('version zero upgrades once and future schemas fail closed',t=>{
  const file=join(folder(t),'db')
  const store=openStore(file)
  const id=store.read().snapshot.store
  store.close()
  const legacy=new DatabaseSync(file)
  legacy.exec('PRAGMA user_version=0')
  legacy.close()
  const upgraded=openStore(file)
  assert.equal(upgraded.read().snapshot.store,id)
  upgraded.close()
  const future=new DatabaseSync(file)
  future.exec('PRAGMA user_version=999')
  future.close()
  assert.throws(()=>openStore(file),/newer/)
})
test('unrelated SQLite stores are never initialized as TimeLog',t=>{
  const file=join(folder(t),'unrelated.sqlite')
  const other=new DatabaseSync(file)
  other.exec('CREATE TABLE legacy(id TEXT)')
  other.close()
  assert.throws(()=>openStore(file),/Unrecognized database/)
  const check=new DatabaseSync(file,{readOnly:true})
  assert.equal(check.prepare('PRAGMA user_version').get().user_version,0)
  assert.equal(check.prepare('SELECT COUNT(*) AS count FROM sqlite_schema').get().count,1)
  check.close()
})
