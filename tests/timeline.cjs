// Playwright with a disposable SQLite store. Set SHOTS for layout screenshots.
const {chromium}=require('playwright')
const assert=require('node:assert/strict')
const {once}=require('node:events')
const {randomUUID}=require('node:crypto')

;(async()=>{
  const {openStore}=await import('../server/store.mjs')
  const {service}=await import('../server/http.mjs')
  const {weekDays,stamp}=await import('../web/timeline.mjs')
  const {shiftDay}=await import('../web/model.mjs')
  const db=openStore(':memory:')
  const {categories,store}=db.read().snapshot, deviceId=randomUUID()
  const write=fields=>db.write({store,deviceId,version:db.version,operationId:randomUUID(),id:randomUUID(),...fields})
  const monday=shiftDay(weekDays(Date.now())[0],-7)
  for(let i=0;i<7;i++) {
    const day=shiftDay(monday,i)
    const rows=[[0,7+i/4,8],[7+i/4,9,3],[9,9.5,5],[9.5,12,1],[12,13,7],[13,15,0],
      [15,15.5,2],[15.5,17+i/3,4],[19,19.5,9],[20,21,6],[21,23,7]]
    for(const [start,end,index] of rows) {
      write({type:'add',category:categories[index].id,startTs:day+start*3600000,endTs:day+end*3600000,notes:''})
    }
    write({type:'plan',text:'上午会议',category:categories[1].id,startTs:day+9*3600000,endTs:day+11*3600000})
  }
  const api=service(db)
  api.listen(0)
  await once(api.server,'listening')
  const browser=await chromium.launch({channel:'chrome',headless:true})
  try {
    const page=await browser.newPage({viewport:{width:619,height:726}})
    const errors=[]
    page.on('pageerror',e=>errors.push(e.message))
    page.setDefaultTimeout(6000)
    await page.goto('http://127.0.0.1:'+api.server.address().port)
    await page.waitForSelector('#sync.live')
    await page.click('nav [data-tab=day]')
    const color=selector=>page.locator(selector).evaluate(el=>getComputedStyle(el).backgroundColor)
    for(const index of [0,8,1]){
      const btn=page.locator('.palette button').nth(index)
      await btn.click()
      await page.waitForSelector('#categories button:nth-child('+(index+1)+'):disabled',{state:'attached'})
      assert.equal(await color('.timer'),await btn.evaluate(el=>getComputedStyle(el).backgroundColor))
    }
    const mode=name=>page.click('[data-mode='+name+']')
    const shot=async(name,fullPage=false)=>{
      assert.ok(await page.evaluate(()=>document.body.scrollWidth<=innerWidth),name)
      if(process.env.SHOTS) await page.screenshot({path:process.env.SHOTS+'/'+name+'.png',fullPage})
    }
    await mode('week')
    await page.click('#prev')
    assert.equal(await page.locator('.weekcol').count(),7)
    assert.equal(await page.locator('.weekcol .tile').count(),77)
    assert.equal(await page.locator('.daystrip button').first().getAttribute('data-pick'),String(monday))
    await shot('week619',true)
    await page.click('#expand')
    for(const [width,height] of [[320,640],[390,844],[619,726],[1024,768],[1440,970]]) {
      await page.setViewportSize({width,height})
      await shot('week'+width+'full')
      assert.ok(await page.locator('.weekly').evaluate(el=>el.getBoundingClientRect().bottom<=innerHeight),'fit '+width)
    }
    await page.keyboard.press('Escape')
    await page.locator('[data-pick]').first().click()
    assert.equal(await page.inputValue('#day'),stamp(monday,true).slice(0,10))
    assert.equal(await page.locator('.daily .lane').count(),24)
    await shot('grid1440')
    const half=page.locator('.lane').nth(9).locator('.tile').first()
    assert.equal(await half.evaluate(el=>el.style.width),'50%')
    await half.click()
    await page.waitForSelector('#dialog[open]')
    await page.click('#cancel')
    const total=await page.textContent('.chartfoot b')
    await page.click('nav [data-tab=tasks]')
    assert.equal(await page.locator('.lane').count(),48)
    await page.locator('.lane[data-type=plan]').nth(13).click()
    await page.fill('input[name=text]','复盘')
    await page.click('#save')
    await page.waitForSelector('.lane [data-plan]:has-text("复盘")')
    assert.equal(await page.textContent('.chartfoot b'),total)
    await shot('compare1440')
    for(const [width,height] of [[320,640],[390,844],[619,726],[768,960],[921,760]]){
      await page.setViewportSize({width,height})
      await shot('compare'+width,true)
    }
    await page.reload()
    await page.click('nav [data-tab=day]')
    await page.waitForSelector('.daily:not(.compare)')
    await mode('list')
    await page.waitForSelector('.history')
    assert.equal(await page.locator('.calendar').count(),0)
    assert.deepEqual(errors,[])
    console.log('PASS category colors, day, week, comparison, planning, list and compact layouts')
  } finally {
    await browser.close()
    api.server.close()
    db.close()
  }
})().catch(e=>{console.error(e);process.exit(1)})
