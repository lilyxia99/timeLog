import { DatabaseSync, backup } from 'node:sqlite'
import { randomUUID, createHash } from 'node:crypto'
import { createReadStream, existsSync, mkdirSync, readFileSync, writeFileSync, renameSync, readdirSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { schemaVersion } from './store.mjs'

const pattern = /^timelog-\d{4}-\d\d-\d\dT\d\d-\d\d-\d\d-\d{3}Z-[0-9a-f]{8}$/
const dbFile = dir => join(dir,'timelog.sqlite')
async function digest(path) {
  const hash=createHash('sha256')
  for await (const chunk of createReadStream(path)) hash.update(chunk)
  return hash.digest('hex')
}
function inspect(file) {
  const db = new DatabaseSync(file,{readOnly:true})
  try {
    if (db.prepare('PRAGMA integrity_check').get().integrity_check !== 'ok') throw Error('Integrity check failed')
    const schema = db.prepare('PRAGMA user_version').get().user_version
    if (schema !== schemaVersion || db.prepare('SELECT COUNT(*) AS n FROM metadata').get().n !== 1)
      throw Error('Unsupported or missing schema')
    const {version}=db.prepare('SELECT COALESCE(MAX(version),0) AS version FROM operations').get()
    const {count}=db.prepare('SELECT COUNT(*) AS count FROM records').get()
    const {running}=db.prepare("SELECT COUNT(*) AS running FROM records WHERE kind='entries' AND json_extract(value,'$.endTs') IS NULL").get()
    if (running>1) throw Error('Multiple timers')
    return {schema,version,count,running}
  } finally { db.close() }
}
function checkedPath(dir,name) {
  if (!pattern.test(name)) throw Error('Specify a backup directory name')
  return join(dir,name)
}
export async function verify(dir,name) {
  const folder=checkedPath(dir,name)
  const metadata=JSON.parse(readFileSync(join(folder,'metadata.json'),'utf8'))
  const file=dbFile(folder)
  if (await digest(file)!==metadata.sha256) throw Error('Checksum mismatch')
  const info=inspect(file)
  for (const key of Object.keys(info)) if (info[key]!==metadata[key]) throw Error('Metadata mismatch')
  return info
}
export async function snapshot(data,dir,release='local') {
  const created=new Date().toISOString()
  const name='timelog-'+created.replace(/[:.]/g,'-')+'-'+randomUUID().slice(0,8)
  const tmp=join(dir,'.'+name)
  mkdirSync(tmp,{mode:0o700})
  const db=new DatabaseSync(dbFile(data),{readOnly:true})
  try {
    db.exec('PRAGMA busy_timeout=5000')
    await backup(db,dbFile(tmp))
  } finally { db.close() }
  // Make a standalone database, with no dependency on the live WAL.
  const copy=new DatabaseSync(dbFile(tmp))
  try { copy.exec('PRAGMA journal_mode=DELETE') } finally { copy.close() }
  const info=inspect(dbFile(tmp))
  const metadata={...info,created,release,sha256:await digest(dbFile(tmp))}
  writeFileSync(join(tmp,'metadata.json'),JSON.stringify(metadata,null,2)+'\n',{mode:0o600})
  renameSync(tmp,checkedPath(dir,name))
  await verify(dir,name)
  return name
}
export async function restore(dir,name,destination) {
  await verify(dir,name)
  // A fresh directory is mandatory. The active database is never overwritten.
  if (existsSync(destination)) throw Error('Restore target already exists')
  mkdirSync(destination,{mode:0o700})
  const source=new DatabaseSync(dbFile(checkedPath(dir,name)),{readOnly:true})
  try { await backup(source,dbFile(destination)) } finally { source.close() }
  const copy=new DatabaseSync(dbFile(destination))
  // Invalidate offline cursors from the pre-restore timeline.
  try { copy.prepare('UPDATE metadata SET id=?').run(randomUUID()) } finally { copy.close() }
  return inspect(dbFile(destination))
}
export async function prune(dir,keep) {
  if (!Number.isInteger(keep) || keep<2) throw Error('Keep at least two backups')
  const names=readdirSync(dir,{withFileTypes:true}).filter(e=>e.isDirectory() && pattern.test(e.name))
    .map(e=>e.name).sort().reverse()
  for (const name of names.slice(0,keep)) await verify(dir,name)
  for (const name of names.slice(keep)) {
    const path=checkedPath(dir,name)
    if (readdirSync(path).sort().join(',')!=='metadata.json,timelog.sqlite') throw Error('Unexpected backup contents')
    await verify(dir,name)
    rmSync(path,{recursive:true})
  }
}
if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  process.umask(0o077)
  const {DATA_DIR='/data', BACKUP_DIR='/backups', RELEASE_ID='local'}=process.env
  const [command,name]=process.argv.slice(2)
  if(command==='create') console.log(await snapshot(DATA_DIR,BACKUP_DIR,RELEASE_ID))
  else if(command==='verify') console.log(await verify(BACKUP_DIR,name))
  else if(command==='restore') {
    const target=join(BACKUP_DIR,'restored-'+randomUUID())
    console.log(target,await restore(BACKUP_DIR,name,target))
  } else if(command==='prune') await prune(BACKUP_DIR,Number(name))
  else throw Error('Expected create | verify NAME | restore NAME | prune KEEP')
}
