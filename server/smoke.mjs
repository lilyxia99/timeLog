// Read-only checks from within the running container. No token is printed.
import {request} from 'node:http'
import {once} from 'node:events'
import {readFileSync} from 'node:fs'
import assert from 'node:assert/strict'
import WebSocket from 'ws'

const {APP_ORIGIN:origin,BASE_PATH:base='/timelog-next/',PORT='4317',TIMELOG_TOKEN_FILE}=process.env
const direct=process.env.TIMELOG_ACCESS==='private-network'
const token=direct?null:readFileSync(TIMELOG_TOKEN_FILE,'utf8').trim()
const host=new URL(origin).host
function get(path,auth) {
  return new Promise((resolve,reject)=>{
    const req=request({hostname:'127.0.0.1',port:PORT,path,headers:{Host:host,...(auth?{Authorization:'Bearer '+token}:{})}},res=>{
      res.resume()
      res.on('end',()=>resolve(res.statusCode))
    })
    req.on('error',reject)
    req.setTimeout(5000,()=>req.destroy(Error('Timeout')))
    req.end()
  })
}
const wsURL='ws://127.0.0.1:'+PORT+base+'api/v1/events'
assert.equal(await get(base+'health'),200)
assert.equal(await get(base+'mini'),200)
assert.equal(await get('/timelog/'),404)
assert.equal(await get(base+'api/v1/state'),direct?200:401)
if(!direct) assert.equal(await get(base+'api/v1/state',true),200)
await new Promise((resolve,reject)=>{
  const ws=new WebSocket(wsURL,{headers:{Host:host,Origin:direct?'https://other.invalid':origin},handshakeTimeout:5000})
  ws.on('unexpected-response',(_,res)=>{res.resume();res.statusCode===403?resolve():reject(Error('Unexpected status'))})
  ws.on('open',()=>{ws.close(); reject(Error('Missing WebSocket authentication'))})
  ws.on('error',reject)
})
for(let i=0;i<2;i++){
  const ws=new WebSocket(wsURL,{headers:{Host:host,...(direct?{Origin:origin}:{Authorization:'Bearer '+token})},handshakeTimeout:5000})
  try {
    const [data]=await once(ws,'message',{signal:AbortSignal.timeout(5000)})
    assert(Number.isSafeInteger(JSON.parse(data).version))
  } finally {ws.close()}
}
console.log('PASS health / base path / API and WebSocket access and reconnect',direct?'private-network':'session')
