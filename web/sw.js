// Limit this worker to its own application shell on shared portal origins.
const base=new URL(self.registration.scope)
const prefix='timelog-next-shell:'+base.pathname+':'
const cacheName=prefix+'v13'
const paths=['','mini','style.css','views.css','app.mjs','gestures.mjs','stats.mjs','timeline.mjs','sync.mjs','notion-ui.mjs','model.mjs','icon.svg','manifest.webmanifest']
  .map(path=>new URL(path,base).href)
self.addEventListener('install',event=>event.waitUntil(
  caches.open(cacheName).then(cache=>cache.addAll(paths))
))
self.addEventListener('activate',event=>event.waitUntil(caches.keys().then(keys=>Promise.all(
  keys.filter(key=>key.startsWith(prefix) && key!==cacheName).map(key=>caches.delete(key))
))))
self.addEventListener('fetch',event=>{
  const request=event.request
  if(request.method!=='GET') return
  const url=new URL(request.url)
  if(request.mode==='navigate') url.searchParams.delete('view')
  if(!paths.includes(url.href)) return
  event.respondWith(fetch(request).catch(()=>caches.open(cacheName).then(cache=>cache.match(url.href))))
})
