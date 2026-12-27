import { notionSettings } from './notion-settings.mjs'
import { notionSync } from './notion.mjs'
import { DatabaseSync } from 'node:sqlite'
import { randomUUID } from 'node:crypto'
import { changes, apply, collections, Conflict, Invalid } from '../web/model.mjs'

const defaults = [
  ['创作','#E2637A'],['工事要务','#3F7FC4'],['wellness','#3CB878'],['生活起居','#F0A7B9'],
  ['研读学习','#E6C34A'],['通勤','#8B8F97'],['玩手机','#DD579C'],['吃喝玩乐','#9A70D6'],
  ['睡觉','#202F6E'],['狗','#8A7A2E']
]
export const schemaVersion = 1
export function openStore(path,config,notionOptions) {
  const db = new DatabaseSync(path)
  const version = db.prepare('PRAGMA user_version').get().user_version
  if (version > schemaVersion) {
    db.close()
    throw Error('SQLite schema is newer than this release')
  }
  const tables = db.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name").all()
  if ((tables.length || version) && !['metadata,operations,records','metadata,notion_jobs,notion_settings,operations,records'].includes(tables.map(t=>t.name).join(','))) {
    db.close()
    throw Error('Unrecognized database. Use a separate TimeLog Next directory.')
  }
  db.exec('PRAGMA journal_mode=WAL; PRAGMA busy_timeout=3000;')
  // An unversioned database can be a pre-release TimeLog store or an empty file.
  if (version === 0) transaction(() => db.exec(`
    CREATE TABLE IF NOT EXISTS records(id TEXT PRIMARY KEY, kind TEXT NOT NULL, value TEXT NOT NULL);
    CREATE UNIQUE INDEX IF NOT EXISTS single_timer ON records(kind)
      WHERE kind='entries' AND json_extract(value,'$.endTs') IS NULL;
    CREATE TABLE IF NOT EXISTS operations(version INTEGER PRIMARY KEY, id TEXT UNIQUE, body TEXT, patch TEXT);
    CREATE TABLE IF NOT EXISTS metadata(id TEXT PRIMARY KEY);
    PRAGMA user_version=1;
  `))
  const save = db.prepare('INSERT INTO records VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET value=excluded.value')
  const remove = db.prepare('DELETE FROM records WHERE id=?')
  const record = db.prepare('INSERT INTO operations VALUES(?,?,?,?)')
  const previous = db.prepare('SELECT version,body,patch FROM operations WHERE id=?')
  const delta = db.prepare('SELECT patch FROM operations WHERE version>? ORDER BY version')
  const meta = db.prepare('SELECT id FROM metadata')
  function transaction(fn) {
    db.exec('BEGIN IMMEDIATE')
    try { const r = fn(); db.exec('COMMIT'); return r }
    catch (error) { db.exec('ROLLBACK'); throw error }
  }
  transaction(() => {
    if (meta.get()) return
    db.prepare('INSERT INTO metadata VALUES(?)').run(randomUUID())
    for (const [name,colorHex] of defaults) {
      const id = randomUUID()
      save.run(id,'categories',JSON.stringify({id,name,colorHex}))
    }
  })
  const latest = db.prepare('SELECT COALESCE(MAX(version),0) AS version FROM operations')
  let state = {store:meta.get().id, version:latest.get().version, ...Object.fromEntries(collections.map(key=>[key,[]]))}
  const last=db.prepare('SELECT patch FROM operations WHERE version=?').get(state.version)
  if(last) {
    const {undo}=JSON.parse(last.patch)
    if(undo) state.undo=undo
  }
  for (const row of db.prepare('SELECT kind,value FROM records ORDER BY rowid').all()) {
    state[row.kind].push(JSON.parse(row.value))
  }
  const listeners=new Set()
  const notion=notionOptions?.settingsPath?notionSettings(db,()=>state,transaction,notionOptions,config,
    (op,origin)=>store.write(op,origin)):config?notionSync(db,config,()=>state,transaction,notionOptions):null
  // Keep the binding and original row server-side. Offline replicas receive a removal.
  const visible=()=>({...state,todos:state.todos.filter(t=>!t.hiddenStatus)})
  function publicPatch(patch){
    const hidden=patch.todos?.filter(t=>t.hiddenStatus)
    if(!hidden?.length)return patch
    return {...patch,todos:patch.todos.filter(t=>!t.hiddenStatus),deleted:[...patch.deleted??[],...hidden.map(t=>t.id)]}
  }
  const store={
    notion,
    subscribe(fn){listeners.add(fn);return ()=>listeners.delete(fn)},
    close(){notion?.close();db.close()},
    ready() {
      try { return latest.get().version === state.version }
      catch { return false }
    },
    get version() { return state.version },
    read(since,store) {
      if (store !== state.store || !Number.isSafeInteger(since) || since < Math.max(0,state.version-100) || since > state.version)
        return {snapshot:visible()}
      return {patches:delta.all(since).map(r => publicPatch(JSON.parse(r.patch)))}
    },
    write(op,origin) {
      if (!op || typeof op.operationId !== 'string') throw new Invalid('缺少操作编号')
      if (op.store !== state.store) throw new Conflict('数据库已更换')
      const body = JSON.stringify(op, Object.keys(op).sort())
      const result = transaction(() => {
        const seen = previous.get(op.operationId)
        if (seen) {
          if (seen.body !== body) throw new Conflict('操作编号已使用')
          return {version:seen.version, repeated:true, patch:JSON.parse(seen.patch)}
        }
        if (latest.get().version !== state.version) throw new Conflict('请检查是否有多个服务写入')
        if (!['plan','replan','paintPlan','movePlan','seriesPlan'].includes(op.type) && [op.at, op.endTs].some(t => t > Date.now()+60000)) throw new Invalid('请检查设备时间，不能记录未来的时间')
        if(op.type==='generate' && !origin?.scheduler)throw new Invalid('仅服务器可生成重复任务')
        let delta
        if(origin?.visibility){
          const row={...state.todos.find(t=>t.id===op.id)}
          if(!row.id)throw new Invalid('待办已移除')
          if(op.hiddenStatus)row.hiddenStatus=op.hiddenStatus
          else delete row.hiddenStatus
          delta={todos:[row]}
        }else delta=changes(visible(),op)
        const patch = {...delta, version:state.version+1}
        if(origin?.source && !origin.visibility && patch.todos) patch.todos[0].done=origin.done
        for (const kind of collections) {
          for (const row of patch[kind] ?? []) save.run(row.id,kind,JSON.stringify(row))
        }
        for (const id of patch.deleted ?? []) remove.run(id)
        if(origin?.source) notion.bind(patch,origin)
        else if(op.type==='orderTasks'){
          const moved=patch.todos.find(t=>t.id===op.id)
          if(state.todos.find(t=>t.id===op.id).date!==moved.date)notion?.capture({todos:[moved]})
        }else if(!origin?.catalog) notion?.capture(patch,origin?.scheduler)
        record.run(patch.version, op.operationId, body, JSON.stringify(patch))
        return {version:patch.version,patch}
      })
      if (!result.repeated) {
        state=apply(state,result.patch)
        notion?.wake()
        for(const notify of listeners) notify(result.version)
      }
      return result
    }
  }
  return store
}
