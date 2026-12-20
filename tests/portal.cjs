// Temporary HTTPS listener on loopback, dispatch the same unstripped path as Caddy.
const {chromium}=require('playwright')
const {once}=require('node:events')
const assert=require('node:assert/strict')
const {createServer}=require('node:https')
const {execFileSync}=require('node:child_process')
const {X509Certificate,createHash,randomBytes}=require('node:crypto')
const {mkdtempSync,readFileSync,rmSync,writeFileSync}=require('node:fs')
const {tmpdir}=require('node:os')
const {join}=require('node:path')
;(async()=>{
  const dir=mkdtempSync(join(tmpdir(),'timelog-portal-'))
  const {service}=await import('../server/http.mjs')
  const {openStore}=await import('../server/store.mjs')
  const db=openStore(':memory:')
  const token=randomBytes(32).toString('hex')
  const basePath='/timelog-next/'
  let browser,tls,api
  try {
    execFileSync('openssl',['req','-x509','-newkey','rsa:2048','-nodes','-days','1',
      '-subj','/CN=localhost','-keyout',join(dir,'key'),'-out',join(dir,'cert')],{stdio:'ignore'})
    const cert=readFileSync(join(dir,'cert'))
    const pin=createHash('sha256').update(new X509Certificate(cert).publicKey.export({format:'der',type:'spki'})).digest('base64')
    tls=createServer({key:readFileSync(join(dir,'key')),cert})
    tls.listen(0,'127.0.0.1')
    await once(tls,'listening')
    const origin='https://127.0.0.1:'+tls.address().port
    const direct=process.env.TIMELOG_ACCESS==='private-network'
    api=service(db,{origin,basePath,...(direct?{access:'private-network'}:{token})})
    api.server.listen(0,'127.0.0.1')
    await once(api.server,'listening')
    tls.on('request',(req,res)=>api.server.emit('request',req,res))
    tls.on('upgrade',(req,socket,head)=>api.server.emit('upgrade',req,socket,head))
    const keyFile=join(dir,'test-key')
    if(!direct) writeFileSync(keyFile,token,{mode:0o600})
    const run=require('node:util').promisify(require('node:child_process').execFile)
    const check=await run(process.execPath,['server/smoke.mjs'],{
      env:{...process.env,PORT:String(api.server.address().port),APP_ORIGIN:origin,TIMELOG_TOKEN_FILE:keyFile,BASE_PATH:basePath},timeout:12000})
    console.log(check.stdout.trim())
    browser=await chromium.launch({channel:'chrome',headless:true,args:['--ignore-certificate-errors-spki-list='+pin]})
    const problems=[]
    async function open(width){
      const page=await browser.newPage({viewport:{width,height:850},hasTouch:width<500})
      page.setDefaultTimeout(7000)
      page.on('pageerror',err=>problems.push(err.message))
      page.on('request',req=>{if(!req.url().startsWith(origin+basePath.slice(0,-1)))problems.push(req.url())})
      await page.goto(origin+basePath.slice(0,-1))
      if(!direct){
        await page.fill('#login input',token)
        await page.click('#auth button')
      }
      await page.waitForSelector('#sync.live')
      const cookie=(await page.context().cookies())[0]
      if(direct){
        assert.equal(cookie,undefined)
        assert.equal(await page.isVisible('#login'),false)
        assert.equal(await page.isVisible('#logout'),false)
      } else assert(cookie.secure && cookie.httpOnly && cookie.path===basePath)
      assert.equal((await page.context().cookies(origin+'/timelog/')).length,0)
      assert.equal(await page.evaluate(async()=> (await navigator.serviceWorker.ready).scope),origin+basePath)
      const manifest=await page.evaluate(async()=> (await fetch('./manifest.webmanifest')).json())
      assert.equal(new URL(manifest.start_url,page.url()).href,origin+basePath)
      return page
    }
    const a=await open(1440), b=await open(390)
    await a.click('nav [data-tab=settings]')
    assert.equal(await a.isVisible('#setupLink'),direct)
    if(direct){
      await a.selectOption('#quickCategory',{label:'睡觉'})
      const deep=new URL(await a.getAttribute('#setupLink','href'))
      assert.equal(deep.searchParams.get('site'),origin+basePath)
      assert.equal(deep.searchParams.get('category'),db.read().snapshot.categories.find(c=>c.name==='睡觉').id)
    }
    if(!direct){
      await a.check('#offlineAccess')
      await a.waitForSelector('#offlineAccess:enabled:checked')
    }
    await a.waitForSelector('#offlineState:has-text("已就绪")')
    await a.context().setOffline(true)
    await a.goto(origin+basePath+'?view=home')
    await a.locator('#categories button').first().click()
    await a.waitForSelector('#sync:has-text("待同步 1")',{state:'attached'})
    await a.reload()
    await a.waitForSelector('#stop')
    await a.click('#stop')
    await a.waitForSelector('#sync:has-text("待同步 2")',{state:'attached'})
    await a.context().setOffline(false)
    await a.waitForSelector('#sync.live')
    await a.click('nav [data-tab=home]')
    await a.locator('#categories button').first().click()
    await b.locator('#running').filter({hasText:'创作'}).waitFor()
    await b.goto(origin+basePath+'mini')
    await b.waitForSelector('#sync.live')
    await b.tap('#stop')
    await a.locator('#running').filter({hasText:'尚未计时'}).waitFor()
    await b.waitForSelector('#sync.live')
    const url=origin+basePath+'api/v1/shortcut'
    const client=await require('playwright').request.newContext({ignoreHTTPSErrors:true})
    const headers={'X-TimeLog-Client':'shortcut'}
    if(!direct){
      assert.equal((await client.get(url,{headers})).status(),401)
      headers.Authorization='Bearer '+token
    }
    const post=data=>client.post(url,{headers,data})
    const start=await post({action:'start',category:'睡觉'})
    assert.equal(start.status(),200)
    const id=(await start.json()).running.id
    await a.locator('#running').filter({hasText:'睡觉'}).waitFor()
    assert.equal((await (await post({action:'start',category:'睡觉'})).json()).running.id,id)
    assert.equal((await (await post({action:'note',notes:'测试'})).json()).running.notes,'测试')
    const day=new Date().setHours(0,0,0,0)
    const until=new Date().setHours(24,0,0,0)
    const params=new URLSearchParams({day,until,week:day,month:day})
    const widget=await (await client.get(origin+basePath+'api/v1/widget?'+params,{headers})).json()
    assert.equal(widget.running.id,id)
    assert.ok(widget.blocks.length && Array.isArray(widget.progress))
    assert.ok(!('notes' in widget.running))
    assert.equal((await post({action:'stop',target:'wrong'})).status(),409)
    assert.equal((await post({action:'stop',target:id})).status(),200)
    assert.equal((await (await client.get(url,{headers})).json()).running,null)
    assert.equal((await client.post(url,{headers:{...headers,Origin:'https://invalid.invalid'},data:{action:'stop'}})).status(),403)
    if(direct) assert.equal((await client.post(origin+basePath+'api/v1/notion',{headers,data:{action:'enable'}})).status(),403)
    await client.dispose()
    if(!direct) {
      await b.click('#logout')
      await b.waitForSelector('#login[open]')
    } else {
      await b.reload()
      await b.waitForSelector('#sync.live')
      assert.equal(await b.isVisible('#login'),false)
    }
    assert.equal((await b.context().cookies()).length,0)
    assert.deepEqual(problems,[])
    console.log('PASS secure subpath / PWA scope / two-device WSS / mini',direct?'no login':'scoped session + logout')
  } finally {
    await browser?.close()
    tls?.close()
    api?.server.close()
    db.close()
    rmSync(dir,{recursive:true,force:true})
  }
})().catch(e=>{console.error(e);process.exit(1)})
