import {changes,apply} from './model.mjs'

const base = new URL('./',import.meta.url)
const namespace = base.pathname==='/' ? 'timelog' : 'timelog:'+base.pathname
const eventsURL = new URL('api/v1/events',base)
eventsURL.protocol = base.protocol==='https:' ? 'wss:' : 'ws:'

export async function request(path, body) {
  const response = await fetch(new URL('api/v1/'+path,base), {
    signal:AbortSignal.timeout(path==='notion'?180000:8000),
    ...(body && {method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)})
  })
  const result = await response.json()
  if (!response.ok) throw Object.assign(new Error(result.error),{status:response.status})
  return result
}

async function database() {
  return new Promise((resolve,reject) => {
    const open = indexedDB.open(namespace,1)
    open.onupgradeneeded = () => open.result.createObjectStore('data')
    open.onerror = () => reject(open.error)
    open.onsuccess = () => resolve(open.result)
  })
}
export async function connect(render, login, error) {
  const db = await database()
  function access(value) {
    return new Promise((resolve,reject) => {
      const tx = db.transaction('data',value ? 'readwrite':'readonly')
      const table = tx.objectStore('data')
      const result = value ? table.put(value,'shared') : table.get('shared')
      tx.oncomplete = () => resolve(result.result)
      tx.onabort = () => reject(tx.error)
    })
  }
  const locked = fn => navigator.locks.request(namespace+'-sync',async () =>
    fn(await access() ?? {queue:[],deviceId:crypto.randomUUID()}))
  const channel = new BroadcastChannel(namespace)
  let verified=false
  let socket, retry, backoff=1000, active=true, pending=false, rerun=false
  function preview(data) {
    let view = data.base
    if (!data.conflict) for (const op of data.queue) {
      view = apply(view,{...changes(view,op),version:view.version+1})
    }
    return view
  }
  const offlineAccess=data=>data.offlineAccess??!data.private
  function display(data,online) {
    if (!active || (!verified && !offlineAccess(data))) return
    if (data.base) render(preview(data),{
      connected:online && socket?.readyState===1, queued:data.queue.length,
      calendarZone:data.calendarZone, conflict:data.conflict, private:data.private,offlineAccess:offlineAccess(data),lastSync:data.lastSync
    })
  }
  const update = () => locked(data => display(data,navigator.onLine)).catch(error)
  channel.onmessage = e => e.data==='logout' ? location.reload() : update()
  let snapshotTaken=false
  async function refresh(data) {
    // First sync of each page load takes a full snapshot. A long-lived
    // IndexedDB base can predate a collection (e.g. tags): incremental
    // patches then only add rows created after that base, so older rows
    // stay invisible forever while the server still rejects duplicates.
    const query = snapshotTaken && data.base ? '?store='+data.base.store+'&since='+data.base.version : ''
    const response = await request('state'+query)
    snapshotTaken=true
    verified=true
    data.private = response.private
    data.calendarZone=response.calendarZone
    data.base = response.snapshot ?? response.patches.reduce(apply,data.base)
  }
  function schedule() {
    clearTimeout(retry)
    if (!active || document.hidden) return
    retry=setTimeout(sync,backoff)
    backoff=Math.min(backoff*2,30000)
  }
  function watch() {
    if (document.hidden || socket?.readyState===0 || socket?.readyState===1) return
    const ws = socket = new WebSocket(eventsURL)
    ws.onopen = () => {backoff=1000; update()}
    ws.onmessage = e => {
      const {version} = JSON.parse(e.data)
      locked(data => {if (version>data.base?.version) sync()}).catch(error)
    }
    ws.onclose = () => {if (socket===ws) {update(); schedule()}}
  }
  let flight
  function sync() {
    if(pending){rerun=true;return flight}
    flight=runSync()
    return flight
  }
  async function runSync() {
    if (!active) return
    pending=true
    clearTimeout(retry)
    try {
      // Serialize network work across tabs without blocking local taps on a slow request.
      return await navigator.locks.request(namespace+'-network',async () => {
        while (active) {
          const current = await access()
          if (!current?.queue.length || current.conflict) break
          const op = current.queue[0]
          let result, conflict
          try { result = await request('commands',op) }
          catch(e) {
            if (![409,400,413].includes(e.status)) throw e
            conflict = e.message
          }
          await locked(async data => {
            if (data.queue[0]?.operationId !== op.operationId) return
            if (conflict) data.conflict = conflict
            else {
              data.base = apply(data.base,result.patch)
              data.queue.shift()
            }
            await access(data)
          })
        }
        const current = await locked(data => data)
        await refresh(current)
        return locked(async data => {
          // A new command may have arrived while fetching updates. Flush it first
          // so its original expected version cannot be silently advanced.
          if (data.queue.length && !data.conflict) { rerun=true; return }
          if (data.base && data.deviceId !== current.deviceId) return
          data.base=current.base
          data.private=current.private
          data.lastSync=Date.now()
          await access(data)
          display(data,true)
          channel.postMessage('update')
          watch()
          return !data.conflict
        })
      })
    } catch(e) {
      if (e.status===401) {
        active=false
        socket?.close()
        await locked(async data=>{
          if(data.base){data.offlineAccess=false;await access(data)}
        })
        login()
        return
      }
      await locked(data => {
        display(data,false)
        if (!data.base || (!offlineAccess(data) && !verified)) error(new Error(data.base?'离线访问未开启，请联网后在设置中开启':'首次使用需要联网，正在重试'))
      }).catch(error)
      schedule()
    }
    finally {pending=false; if (rerun) {rerun=false;return sync()}}
  }
  addEventListener('online',sync)
  addEventListener('offline',()=>{socket?.close();update()})
  document.addEventListener('visibilitychange',()=>document.hidden ? socket?.close() : sync())
  // Render the last snapshot and pending commands before waiting for the server.
  await locked(data=>display(data,false))
  sync()
  return {
    sync,
    async setOfflineAccess(enabled){
      await locked(async data=>{
        if(!data.base || !active) throw Error('请先连接服务器')
        data.offlineAccess=enabled
        await access(data)
        display(data,navigator.onLine)
        channel.postMessage('update')
      })
    },
    async send(fields,version) {
      await locked(async data=>{
        if (data.conflict) throw Error('请先处理同步冲突')
        const view=preview(data)
        if (view.version!==version) throw Error('记录已更新，请重新操作')
        const op={...fields,operationId:crypto.randomUUID(),deviceId:data.deviceId,store:view.store,version}
        changes(view,op)
        data.queue.push(op)
        await access(data)
        display(data,false)
        channel.postMessage('update')
      })
      sync()
    },
    async resolve() {
      await locked(async data=>{
        if (!data.conflict) return
        const file=URL.createObjectURL(new Blob([JSON.stringify(data.queue,null,2)],{type:'application/json'}))
        const a=document.createElement('a')
        a.download='timelog-conflict.json';a.href=file;a.click()
        setTimeout(()=>URL.revokeObjectURL(file),10000)
        data.rejected=[...(data.rejected??[]),...data.queue]
        data.queue=[];delete data.conflict
        await access(data)
        display(data,false)
      })
      sync()
    },
    async logout() {
      await navigator.locks.request(namespace+'-network',()=>locked(async data=>{
        if (data.queue.length) throw Error('还有未同步的操作')
        await request('logout',{})
        active=false
        await access({queue:[],deviceId:crypto.randomUUID()})
        channel.postMessage('logout')
        location.reload()
      }))
    }
  }
}
