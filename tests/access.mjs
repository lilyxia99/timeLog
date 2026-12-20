import { request } from 'node:http'
import { randomBytes } from 'node:crypto'
import { once } from 'node:events'
import { strict as assert } from 'node:assert'
import { pathToFileURL } from 'node:url'
import { resolve } from 'node:path'

const dir=pathToFileURL(resolve(process.argv[2]??'.','server')+'/')
const {service}=await import(new URL('http.mjs',dir))
const {openStore}=await import(new URL('store.mjs',dir))
const origin='https://timelog.example.invalid'
const token=randomBytes(32).toString('hex')
const db=openStore(':memory:')
const {server}=service(db,{origin,token})
server.listen(0,'127.0.0.1')
await once(server,'listening')
function call(path,body,headers={}) {
  return new Promise((accept,reject)=>{
    const r=request({hostname:'127.0.0.1',port:server.address().port,path,method:body?'POST':'GET',
      headers:{Host:new URL(origin).host,Origin:origin,'Content-Type':'application/json',...headers}},res=>{
      res.resume()
      res.on('end',()=>accept(res))
    })
    r.on('error',reject)
    r.end(body?JSON.stringify(body):undefined)
  })
}
try {
  const state='/api/v1/state'
  assert.equal((await call('/')).statusCode,200)
  assert.equal((await call(state)).statusCode,401)
  assert.equal((await call('/api/v1/login',{token:'bad'})).statusCode,401)
  assert.equal((await call('/api/v1/login',{token},{Origin:'https://other.invalid'})).statusCode,403)
  const result=await call('/api/v1/login',{token})
  const cookie=result.headers['set-cookie'][0]
  assert.match(cookie,/Secure; HttpOnly; SameSite=Strict/)
  const headers={Cookie:cookie.split(';')[0]}
  assert.equal((await call(state,null,headers)).statusCode,200)
  assert.equal((await call('/api/v1/commands',{}, {...headers,Origin:'https://other.invalid'})).statusCode,403)
  assert.equal((await call('/api/v1/logout',{},headers)).statusCode,200)
  assert.equal((await call(state,null,headers)).statusCode,401)
  console.log('PASS origin, authentication, cookie and logout')
} finally {server.close();db.close()}
