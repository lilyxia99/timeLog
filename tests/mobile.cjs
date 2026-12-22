// Run with Playwright, local Chrome and a disposable store.
const {chromium}=require('playwright')
const assert=require('node:assert/strict')
const {once}=require('node:events')
const {randomUUID}=require('node:crypto')
;(async()=>{
  const {openStore}=await import('../server/store.mjs')
  const {service}=await import('../server/http.mjs')
  const {dayStart,shiftDay}=await import('../web/model.mjs')
  const db=openStore(':memory:')
  const {categories,store}=db.read().snapshot,deviceId=randomUUID()
  const write=fields=>db.write({store,deviceId,version:db.version,operationId:randomUUID(),id:randomUUID(),...fields})
  const day=shiftDay(dayStart(Date.now()),-1)
  for(let i=0;i<12;i++){
    const startTs=day+(i+4)*3600000
    write({type:'add',category:categories[i%10].id,startTs,endTs:startTs+3600000,notes:'记录 '+i})
  }
  const api=service(db)
  api.listen(0)
  await once(api.server,'listening')
  const browser=await chromium.launch({channel:'chrome',headless:true})
  try {
    const page=await browser.newPage({viewport:{width:390,height:844},hasTouch:true})
    const errors=[]
    page.on('pageerror',e=>errors.push(e.message))
    page.setDefaultTimeout(4500)
    const shot=async name=>{
      if(process.env.SHOTS) await page.screenshot({path:process.env.SHOTS+'/'+name+'.png',fullPage:true})
    }
    await page.goto('http://127.0.0.1:'+api.server.address().port)
    await page.waitForSelector('#sync.live')
    await page.evaluate(()=>localStorage.setItem('timelog.mode:/','compare'))
    await page.reload()
    await page.tap('nav [data-tab=day]')
    await page.waitForSelector('.daily:not(.compare)')
    assert.deepEqual(await page.locator('#modes button').allTextContents(),['日方块','周视图','流水账'])
    await page.tap('nav [data-tab=settings]')
    await page.selectOption('#theme','dark')
    await page.selectOption('#precision','5')
    await page.tap('#resync')
    await page.waitForSelector('#sync.live')
    await shot('settings390')
    await page.reload()
    await page.tap('nav [data-tab=day]')
    await page.waitForSelector('#sync.live')
    assert.equal(await page.inputValue('#snap'),'5')
    assert.equal(await page.getAttribute('html','data-theme'),'dark')
    const at=day+20*3600000
    const liveId=randomUUID()
    write({type:'start',id:liveId,at,target:null,category:categories[0].id,notes:'进行中'})
    await page.reload()
    await page.tap('nav [data-tab=day]')
    await page.waitForSelector('.tracking')
    await page.tap('#prev')
    await page.tap('button[data-tool=edit]')
    await page.locator('.tile[data-entry="'+liveId+'"]').last().tap()
    await page.tap('.category-picker summary')
    await page.locator('[data-option]').nth(4).tap()
    await page.tap('#save')
    await page.waitForSelector('#dialog',{state:'hidden'})
    await page.waitForSelector('#sync.live')
    const timer=db.read().snapshot.entries.find(r=>!r.endTs)
    assert.equal(timer.id,liveId)
    assert.equal(timer.startTs,at)
    assert.equal(timer.category,categories[4].id)
    assert.equal(timer.notes,'进行中')
    await page.tap('button[data-tool=record]')
    await page.locator('[data-entry]').first().tap()
    const startBox=await page.locator('[name=start]').boundingBox()
    const endBox=await page.locator('[name=end]').boundingBox()
    assert.equal(startBox.y,endBox.y)
    assert.ok(startBox.x+startBox.width<=endBox.x && endBox.x+endBox.width<=390)
    assert.ok(await page.evaluate(()=>document.activeElement.name==='notes'))
    const picker=page.locator('.category-picker')
    await picker.locator('summary').tap()
    const colors=selector=>page.locator(selector).evaluateAll(nodes=>nodes.map(n=>getComputedStyle(n).backgroundColor))
    const palette=await colors('.palette button')
    assert.equal(palette.length,10)
    assert.deepEqual(await colors('[data-option]'),palette)
    await shot('picker390')
    await picker.locator('button').nth(8).tap()
    assert.deepEqual(await colors('.category-picker summary'),[palette[8]])
    await page.tap('#save')
    await page.waitForSelector('#dialog',{state:'hidden'})
    await page.waitForSelector('#sync.live')
    assert.equal(db.read().snapshot.entries.find(e=>e.notes==='记录 0').category,categories[8].id)
    async function fit(view){
      const {width,height}=page.viewportSize()
      const name=view+width+'x'+height
      const layout=await page.evaluate(()=>{
        const doc=document.documentElement
        const nodes=[...document.querySelectorAll('nav button,.hour,.lane,.weekcol,.tools button,.calendar,.palette')]
        const problems=nodes.filter(el=>{
          const {top,left,width,height,right,bottom}=el.getBoundingClientRect()
          return top<0||left<0||right>innerWidth+1||bottom>innerHeight+1||width<1||height<1||
            (el.matches('.palette')&&el.scrollHeight>el.clientHeight+1)
        }).map(el=>el.className||el.textContent)
        return {problems,overflow:[doc.scrollWidth-innerWidth,doc.scrollHeight-innerHeight],
          gap:innerHeight-document.querySelector('.calendar').getBoundingClientRect().bottom}
      })
      await shot(name)
      assert.deepEqual(layout.problems,[],name)
      assert.deepEqual(layout.overflow,[0,0],name)
      assert.ok(layout.gap<=12,name+' bottom gap '+layout.gap)
      assert.equal(await page.locator('.summary,.history,.tasks:visible').count(),0)
      assert.equal(await page.locator('.hour').count()>=23,true)
      if(view==='overlay') assert.ok((await page.locator('.lane[data-type=plan]').first().boundingBox()).x>=30)
      if(view!=='week'){
        assert.equal(await page.locator('[data-paint]:visible').count(),10)
        assert.equal(await page.locator('.tool-tabs button:visible').count(),view==='overlay'?3:2)
      }
    }
    for(const [width,height] of [[605,767],[390,844],[320,568],[375,667],[430,932],[768,1024],[844,390],[667,375]]){
      await page.setViewportSize({width,height})
      await page.tap('nav [data-tab=day]')
      await page.tap('[data-mode=grid]')
      await fit('day')
      await page.tap('[data-mode=week]')
      await fit('week')
      await page.tap('#choose')
      await page.tap('#chooseDialog .heading button')
      await page.tap('nav [data-tab=tasks]')
      await fit('overlay')
      assert.ok(await page.isVisible('.timer.tracking'))
    }
    await page.setViewportSize({width:375,height:667})
    await page.tap('nav [data-tab=day]')
    await page.tap('[data-mode=list]')
    assert.equal(await page.locator('.summary,.groups:visible').count(),0)
    assert.ok(await page.isVisible('.timer.tracking'))
    assert.ok((await page.locator('.history').boundingBox()).width>340)
    await shot('ledger375')
    const cycle=async(tab,key,ids)=>{
      for(const id of ids){
        await page.tap('nav [data-tab='+tab+']')
        assert.equal(await page.getAttribute('button[data-'+key+'='+id+']','aria-pressed'),'true')
      }
    }
    await cycle('day','mode',['grid','week','list'])
    await cycle('tasks','view',['overlay','todo','overlay'])
    await cycle('stats','view',['pie','waterfall','goals','pie'])
    for(const tab of ['day','stats']){
      await page.tap('nav [data-tab='+tab+']')
      assert.ok(await page.evaluate(()=>{
        window.scrollTo(0,document.documentElement.scrollHeight)
        return window.scrollY>0 && document.querySelector('header').getBoundingClientRect().top===0
      }),tab)
    }
    await page.tap('nav [data-tab=settings]')
    for(let i=0;i<5;i++){
      await page.tap('#addCategory')
      await page.fill('[name=name]','新分类 '+i)
      await page.tap('#save')
      await page.waitForSelector('#dialog',{state:'hidden'})
    }
    await page.tap('nav [data-tab=tasks]')
    assert.equal(await page.locator('[data-paint]:visible').count(),15)
    assert.ok(await page.locator('.palette').evaluate(el=>el.scrollHeight<=el.clientHeight+1))
    await shot('extra-categories')
    assert.deepEqual(errors,[])
    console.log('PASS mobile blocks, palette, sticky navigation, picker, settings and preferences')
  }finally{await browser.close();api.server.close();db.close()}
})().catch(e=>{console.error(e);process.exit(1)})
