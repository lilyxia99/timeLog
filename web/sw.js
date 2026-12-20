// API data is never placed in the HTTP cache.
const cacheName='timelog-shell-v1'
const files=['/','/mini','/style.css','/app.mjs','/sync.mjs','/model.mjs','/icon.svg','/manifest.webmanifest']
self.addEventListener('install',e=>e.waitUntil(caches.open(cacheName).then(c=>c.addAll(files))))
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(keys=>Promise.all(
  keys.filter(k=>k.startsWith('timelog-shell-') && k!==cacheName).map(k=>caches.delete(k))
))))
self.addEventListener('fetch',e=>{
  const url=new URL(e.request.url)
  if(e.request.method==='GET' && url.origin===location.origin && files.includes(url.pathname))
    e.respondWith(fetch(e.request).catch(()=>caches.match(url.pathname)))
})
