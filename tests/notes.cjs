const {chromium}=require('playwright')
const {once}=require('node:events')
const assert=require('node:assert/strict')
;(async()=>{
  const {openStore}=await import('../server/store.mjs')
  const {service}=await import('../server/http.mjs')
  const db=openStore(':memory:')
  const api=service(db)
  api.listen(0)
  await once(api.server,'listening')
  const browser=await chromium.launch({channel:'chrome',headless:true})
  try{
    const page=await browser.newPage({viewport:{width:390,height:844},hasTouch:true,colorScheme:'dark'})
    const errors=[]
    page.on('pageerror',e=>{errors.push(e.message);console.error(e)})
    page.setDefaultTimeout(3500)
    const {store,categories}=db.read().snapshot
    const base=+new Date('2025-12-17T00:00:00'),hour=3600000
    const note='今天想喝杯咖啡再出门，顺路买点水果。'.repeat(2)
    const range={category:categories[0].id,startTs:base+6*hour,endTs:base+12*hour,notes:note}
    const write=fields=>db.write({deviceId:crypto.randomUUID(),id:crypto.randomUUID(),operationId:crypto.randomUUID(),version:db.version,store,...fields})
    write({...range,type:'plan',text:'早上'})
    write({...range,type:'add'})
    write({...range,type:'add',startTs:base+13*hour,endTs:base+14*hour,notes:''})
    const url='http://127.0.0.1:'+api.server.address().port
    for(const device of [page,await browser.newPage()]){
      const tap=selector=>device.locator(selector).first()[device===page?'tap':'click']()
      await device.goto(url)
      await device.waitForSelector('#sync.live')
      await tap('nav [data-tab=tasks]')
      await device.fill('#day','2025-12-17')
      await device.waitForFunction(()=>document.querySelectorAll('[data-plan] .flow-note')[1]?.textContent)
      assert.equal((await device.locator('[data-plan] .flow-note').allTextContents()).join(''),note)
      for(const mode of ['edit','record']){
        await tap('button[data-tool='+mode+']')
        for(const lane of ['plan','entry']){
          await tap('.tile[data-'+lane+']')
          const focus=await device.evaluate(()=>document.activeElement.name==='notes' && document.activeElement.selectionStart===document.activeElement.value.length)
          assert.equal(focus,device!==page || mode==='record',mode+lane)
          await tap('#cancel')
        }
      }
      await tap('nav [data-tab=day]')
      await tap('[data-mode=list]')
      await tap('[data-quick-note]')
      await device.fill('.inline-note textarea','第一条')
      await tap('[data-quick-note]')
      assert.ok(await device.evaluate(()=>document.activeElement.value.startsWith('今天') && document.activeElement.selectionStart===document.activeElement.value.length))
      await device.fill('.inline-note textarea',note+'好')
      await tap('.note-save')
      await device.waitForSelector('.inline-note',{state:'detached'})
      assert.deepEqual(await device.locator('[data-quick-note]').allTextContents(),['第一条',note+'好'])
    }
    assert.deepEqual(errors,[])
    console.log('PASS note focus, continuation and inline handoff')
  }finally{await browser.close();api.server.close();db.close()}
})().catch(e=>{console.error(e);process.exit(1)})
