import { createServer } from 'node:http'
import { readFileSync } from 'node:fs'
import { randomUUID, randomBytes, timingSafeEqual } from 'node:crypto'
import { WebSocketServer } from 'ws'
import { Invalid, Conflict } from '../web/model.mjs'

const assets = new Map(Object.entries({
  'index.html':'text/html', 'style.css':'text/css', 'app.mjs':'text/javascript',
  'routines.mjs':'text/javascript','calendar.mjs':'text/javascript','timeline.mjs':'text/javascript','gestures.mjs':'text/javascript','stats.mjs':'text/javascript','views.css':'text/css',
  'notion-ui.mjs':'text/javascript', 'sync.mjs':'text/javascript', 'model.mjs':'text/javascript','icon.svg':'image/svg+xml',
  'manifest.webmanifest':'application/manifest+json', 'sw.js':'text/javascript'
}).map(([file,type]) => ['/'+file,[type,readFileSync(new URL('../web/'+file,import.meta.url))]]))

export function service(store, {origin,token,basePath='/',access} = {}) {
  if (!/^\/(?:[a-zA-Z0-9_-]+\/)*$/.test(basePath)) throw Error('Invalid BASE_PATH')
  if (origin || token || access) {
    if (!origin?.startsWith('https://') || new URL(origin).origin !== origin)
      throw Error('Set HTTPS APP_ORIGIN without a path')
    if (access==='private-network') {
      if (token!=null) throw Error('Choose only one access mode')
    } else if (access || !token || !/^[a-f0-9]{64}$/.test(token) || new Set(token).size < 8) {
      throw Error('Set a valid TIMELOG_TOKEN or explicitly enable private-network access')
    }
  }
  const events = new WebSocketServer({noServer:true, maxPayload:1024})
  const unsubscribe=store.subscribe(version=>{
    for(const client of events.clients) if(client.readyState===1 && client.authorized()) client.send(JSON.stringify({version}))
  })
  const sessions = new Map()
  const equal = value => typeof value === 'string' && Buffer.byteLength(value) === Buffer.byteLength(token)
    && timingSafeEqual(Buffer.from(value), Buffer.from(token))
  const localOrigin = () => 'http://127.0.0.1:'+server.address().port
  const expected = () => origin || localOrigin()
  const cookieName = '__Secure-timelog-next'
  const cookie = (id,age) => cookieName+'='+id+'; Secure; HttpOnly; SameSite=Strict; Path='+basePath+'; Max-Age='+age
  const session = req => req.headers.cookie?.split(/; */).find(s=>s.startsWith(cookieName+'='))?.slice(cookieName.length+1)
  const eventPath = basePath+'api/v1/events'
  const allowed = req => req.headers.host === new URL(expected()).host &&
    (!req.headers.origin || req.headers.origin === expected()) &&
    (!req.headers['sec-fetch-site'] || ['none','same-origin'].includes(req.headers['sec-fetch-site']))
  const native = req => !req.headers.origin && (token
    ? req.headers.authorization?.startsWith('Bearer ') && equal(req.headers.authorization.slice(7))
    : !origin && req.headers['x-timelog-client'] === 'native')
  const auth = req => !token || native(req) || sessions.get(session(req)) > Date.now()
  const shortcutDevice=randomUUID()
  function shortcut(body){
    const {store:id,version,entries,categories}=store.read().snapshot
    const current=entries.find(e=>e.endTs===null)
    if(!body) return {version,categories,running:current?{...current,name:categories.find(c=>c.id===current.category)?.name}:null}
    const op={store:id,version,deviceId:shortcutDevice,operationId:randomUUID(),type:body.action,
      target:current?.id??null,at:Date.now()}
    if(Object.hasOwn(body,'target') && body.target!==op.target) throw new Conflict('计时已经改变')
    if(body.action==='start'){
      const found=categories.filter(c=>c.id===body.category||c.name===body.category)
      if(found.length!==1) throw new Invalid('请提供分类名称或唯一编号')
      if(current?.category===found[0].id) return {repeated:true}
      Object.assign(op,{id:randomUUID(),category:found[0].id,notes:body.notes??''})
    }else if(body.action==='stop'){
      if(!current) return {repeated:true}
    }else if(body.action==='note'){
      if(!current) throw new Invalid('当前没有计时')
      Object.assign(op,{id:current.id,notes:body.notes})
    }else throw new Invalid('支持 start、stop 和 note')
    return store.write(op)
  }
  function widget(params){
    const [day,until,week,month]=['day','until','week','month'].map(k=>Number(params.get(k)))
    const now=Date.now()
    if(![day,until,week,month].every(Number.isSafeInteger)||!(day<=now && now<until &&
      until-day<=27*3600000 && week<=day && month<=day && day-week<8*86400000 && day-month<32*86400000))
      throw new Invalid('请检查日期范围')
    const {entries,todos,goals}=store.read().snapshot
    const blocks=[]
    for(const [rows,planned] of [[todos,true],[entries,false]]) for(const r of rows){
      const end=Math.min(until,r.endTs??now)
      if(r.startTs && r.startTs<end && r.startTs<until && end>day)
        blocks.push({planned,category:r.category,start:Math.max(day,r.startTs),end,done:!!r.done})
    }
    const progress=goals.map(g=>{
      const count=g.kind==='monthlyCompletionCount'
      const period=count?g.period:g.kind==='weeklyTotal'?'week':g.kind==='monthlyTotal'?'month':'day'
      const from=period==='week'?week:period==='month'?month:day
      const value=count?todos.filter(t=>t.category===g.category && t.done && t.date>=from && t.date<until).length:
        entries.reduce((n,r)=>n+(r.category===g.category?Math.max(0,Math.min(r.endTs??now,now)-Math.max(r.startTs,from)):0),0)/60000
      return {category:g.category,name:g.text,amount:g.amount,value,count,mask:g.mask,maximum:g.kind==='dailyMaximum'}
    })
    const {running,categories,version}=shortcut()
    return {running:running?{id:running.id,category:running.category,name:running.name,startTs:running.startTs}:null,
      categories,version,blocks,progress,day,until}
  }
  const server = createServer(async (req,res) => {
    const wsOrigin = expected().replace(/^http/,'ws')
    res.setHeader('Cache-Control','no-store')
    res.setHeader('X-Content-Type-Options','nosniff')
    res.setHeader('Content-Security-Policy', `default-src 'self'; connect-src 'self' ${wsOrigin}; style-src 'self' 'unsafe-inline'; frame-ancestors 'self'; base-uri 'none'; form-action 'self'`)
    function send(code, data) {
      res.writeHead(code,{'Content-Type':'application/json'})
      res.end(JSON.stringify(data))
    }
    try {
      const url = new URL(req.url,expected())
      if (url.origin !== expected()) return send(403,{error:'来源不符'})
      if (req.method==='GET' && url.pathname===basePath+'health') {
        const ok=store.ready()
        return send(ok?200:503,{ok})
      }
      if (basePath !== '/' && url.pathname===basePath.slice(0,-1)) {
        res.writeHead(308,{Location:basePath})
        return res.end()
      }
      if (!url.pathname.startsWith(basePath)) return send(404,{error:'未知路径'})
      const path = url.pathname.slice(basePath.length-1)
      // Opening the public shell via a portal link is safe. Private requests
      // still require matching origin, session and Fetch Metadata.
      const publicPage = req.method==='GET' && (path==='/' || path==='/mini')
      if (!allowed(req) && !(publicPage && req.headers.host===url.host))
        return send(403,{error:'来源不符'})
      if (req.method === 'GET') {
        const asset = assets.get(path === '/' || path === '/mini' ? '/index.html' : path)
        if (asset) {
          res.writeHead(200,{'Content-Type':asset[0]+'; charset=utf-8'})
          return res.end(asset[1])
        }
        if (!auth(req)) return send(401,{error:'请登录'})
        if (path === '/api/v1/widget') return send(200,widget(url.searchParams))
        if (path === '/api/v1/shortcut') return send(200,shortcut())
        if (path === '/api/v1/notion' && url.searchParams.has('entry'))
          return send(200,{links:store.notion?.links?.(url.searchParams.get('entry'))??[]})
        if (path === '/api/v1/notion') return send(200,store.notion?.status()??{configured:false})
        if (path === '/api/v1/state') {
          const since = Number(url.searchParams.get('since') ?? -1)
          return send(200,{...store.read(since,url.searchParams.get('store')),calendarZone:store.notion?.calendarZone?.(),private:!!token})
        }
      }
      if (req.method !== 'POST') return send(404,{error:'未知路径'})
      const isShortcut=path==='/api/v1/shortcut'
      const shortcutClient=isShortcut && !token && !req.headers.origin && req.headers['x-timelog-client']==='shortcut'
      if ((!shortcutClient && !native(req) && req.headers.origin !== expected()) || req.headers['content-type']?.split(';')[0] !== 'application/json')
        return send(403,{error:'请求来源或格式有误'})
      const chunks = []
      let size = 0
      for await (const buf of req) {
        size += buf.length
        if (size > 65536) return send(413,{error:'请求过大'})
        chunks.push(buf)
      }
      const body = JSON.parse(Buffer.concat(chunks).toString())
      if (path === '/api/v1/login' && token) {
        if (!equal(body?.token)) return send(401,{error:'访问密钥不正确'})
        const sid = randomBytes(32).toString('hex')
        sessions.set(sid,Date.now()+86400000)
        res.setHeader('Set-Cookie',cookie(sid,86400))
        return send(200,{ok:true})
      }
      if (!auth(req)) return send(401,{error:'请登录'})
      if (path === '/api/v1/logout' && token) {
        sessions.delete(session(req))
        res.setHeader('Set-Cookie',cookie('',0))
        for (const client of events.clients) if (!client.authorized()) client.close()
        return send(200,{ok:true})
      }
      if (path === '/api/v1/notion'){
        if(!store.notion) throw new Invalid('服务器尚未配置 Notion')
        return send(200,await store.notion.control(body))
      }
      if (isShortcut && !body?.action) throw new Invalid('请提供 action')
      if (!isShortcut && path !== '/api/v1/commands') return send(404,{error:'未知路径'})
      const result = isShortcut?shortcut(body):store.write(body)
      send(200,isShortcut?shortcut():result)

    } catch(e) {
      if (e instanceof Conflict) return send(409,{error:e.message})
      if (e instanceof SyntaxError) return send(400,{error:'JSON 格式有误'})
      if (e instanceof Invalid) return send(400,{error:e.message})
      console.error('Request failed:',e.code || e.name)
      send(500,{error:'保存失败'})
    }
  })
  server.on('upgrade',(req,socket,head) => {
    const companion=!token && !req.headers.origin && req.headers['x-timelog-client']==='widget'
    if (!allowed(req) || !auth(req) || req.url !== eventPath ||
       (req.headers.origin !== expected() && !native(req) && !companion && origin)) {
      socket.end('HTTP/1.1 403 Forbidden\r\n\r\n')
      return
    }
    events.handleUpgrade(req,socket,head,client => {
      client.on('error',() => client.terminate())
      client.authorized = () => auth(req)
      client.alive = true
      client.on('pong',() => {client.alive=true})
      client.send(JSON.stringify({version:store.version}))
    })
  })
  const interval = setInterval(() => {
    for (const [id,expires] of sessions) if (expires <= Date.now()) sessions.delete(id)
    for (const c of events.clients) {
      if (!c.authorized() || !c.alive) c.terminate()
      else { c.alive=false; c.ping() }
    }
  },30000).unref()
  server.on('close',() => {clearInterval(interval);unsubscribe()})
  return {server,events,listen:port => server.listen(port,origin?'0.0.0.0':'127.0.0.1')}
}
