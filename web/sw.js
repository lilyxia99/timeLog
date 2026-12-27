// Limit this worker to its own application shell on shared portal origins.
const base=new URL(self.registration.scope)
const prefix='timelog-next-shell:'+base.pathname+':'
const cacheName=prefix+'v0.1.0-d4dc30c4b466'
const paths=['','mini','style.css','views.css','app.mjs','routines.mjs','calendar.mjs','gestures.mjs','stats.mjs','timeline.mjs','sync.mjs','notion-ui.mjs','model.mjs','icon.svg','manifest.webmanifest']
  .map(path=>new URL(path,base).href)
self.addEventListener('install',event=>event.waitUntil(
  caches.open(cacheName).then(cache=>cache.addAll(paths)).then(()=>self.skipWaiting())
))
self.addEventListener('activate',event=>event.waitUntil((async()=>{
  const keys=await caches.keys()
  await Promise.all(keys.filter(key=>key.startsWith(prefix) && key!==cacheName).map(key=>caches.delete(key)))
  await self.clients.claim()
})()))
self.addEventListener('fetch',event=>{
  const request=event.request
  if(request.method!=='GET') return
  const url=new URL(request.url)
  if(request.mode==='navigate'){
    url.search=''
  }
  // Only serve this version's public shell. API calls always go to the server.
  if(!paths.includes(url.href)) return
  event.respondWith(caches.open(cacheName).then(async cache=>
    (await cache.match(url.href)) ?? fetch(request)))
})
