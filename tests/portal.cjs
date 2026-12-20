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
    api=service(db,{origin,token,basePath})
    api.server.listen(0,'127.0.0.1')
    await once(api.server,'listening')
    tls.on('request',(req,res)=>api.server.emit('request',req,res))
    tls.on('upgrade',(req,socket,head)=>api.server.emit('upgrade',req,socket,head))
    const keyFile=join(dir,'test-key')
    writeFileSync(keyFile,token,{mode:0o600})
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
      await page.fill('#login input',token)
      await page.click('#auth button')
      await page.waitForSelector('#sync.live')
      const cookie=(await page.context().cookies())[0]
      assert(cookie.secure && cookie.httpOnly && cookie.path===basePath)
      assert.equal((await page.context().cookies(origin+'/timelog/')).length,0)
      assert.equal(await page.evaluate(async()=> (await navigator.serviceWorker.ready).scope),origin+basePath)
      const manifest=await page.evaluate(async()=> (await fetch('./manifest.webmanifest')).json())
      assert.equal(new URL(manifest.start_url,page.url()).href,origin+basePath)
      return page
    }
    const a=await open(1440), b=await open(390)
    await a.locator('#categories button').first().click()
    await b.locator('#running').filter({hasText:'创作'}).waitFor()
    await b.goto(origin+basePath+'mini')
    await b.waitForSelector('#sync.live')
    await b.tap('#stop')
    await a.locator('#running').filter({hasText:'尚未计时'}).waitFor()
    await b.waitForSelector('#sync.live')
    await b.click('#logout')
    await b.waitForSelector('#login[open]')
    assert.equal((await b.context().cookies()).length,0)
    assert.deepEqual(problems,[])
    console.log('PASS secure subpath / PWA scope / scoped session / two-device WSS / mini / logout')
  } finally {
    await browser?.close()
    tls?.close()
    api?.server.close()
    db.close()
    rmSync(dir,{recursive:true,force:true})
  }
})().catch(e=>{console.error(e);process.exit(1)})
