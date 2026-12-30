import {patterns,dateKey} from './routines.mjs'
import {setZone,wall,instant,parseClock,localLabel,localTime} from './calendar.mjs'
import {dayStart, shiftDay, slices, neighbors} from './model.mjs'
import {tagBadges,flowNotes,tools,repeatRanges,calendarView, colors, duration, esc, ink, stamp, sum, snapOptions, taskProgress, taskStrip, weekDays, setWeekStart} from './timeline.mjs'
import {scopes,switches,categorySelect,ymd,distributionView,noteFeed,waterfallView,goalsView,editAllocation,editGoal,summaryNames} from './stats.mjs'
import {connect,request} from './sync.mjs'
import {notionSettings} from './notion-ui.mjs'
import {gridControls,availability,askOverlap} from './gestures.mjs'

const $ = selector=>document.querySelector(selector)
const paths={
  home:'M3 10l9-7 9 7v10h-6v-7H9v7H3z',
  grid:'M3 4h18v16H3zM3 10h18M3 15h18M10 4v6M15 10v5M8 15v5',
  settings:'M4 6h8m4 0h4M4 12h3m4 0h9M4 18h9m4 0h3M16 6a2 2 0 1 1-4 0 2 2 0 1 1 4 0M11 12a2 2 0 1 1-4 0 2 2 0 1 1 4 0M17 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0',
  week:'M3 4h18v16H3zM9 4v16M15 4v16',
  list:'M4 6h1M9 6h11M4 12h1M9 12h11M4 18h1M9 18h11',
  expand:'M4 9V4h5M15 4h5v5M4 15v5h5M15 20h5v-5',
  shrink:'M9 4v5H4M20 9h-5V4M4 15h5v5M15 20v-5h5',
  clock:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0 M12 7v6l4 2',
  stats:'M4 20V11M12 20V4M20 20V8',tasks:'M9 5H4v15h15v-6M9 11l3 3L21 4',
  stop:'M6 6h12v12H6z',note:'M15 5l4 4M4 20l5-1L21 7l-4-4L5 15z',swap:'M4 7h13M13 3l4 4-4 4M20 17H7M11 13l-4 4 4 4',
  calendar:'M3 6h18v15H3zM3 11h18M8 3v5M16 3v5',plus:'M12 5v14M5 12h14',
  left:'M15 5l-7 7 7 7',right:'M9 5l7 7-7 7',close:'M6 6l12 12M6 18L18 6',
  link:'M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-2 2M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l2-2',play:'M8 5l11 7-11 7z',check:'M4 13l5 5L20 6'
}
const icon = id=>`<svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="${['play','stop'].includes(id)?'currentColor':'none'}" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[id]}"/></svg>`
document.querySelectorAll('[data-icon]').forEach(el=>el.outerHTML=icon(el.dataset.icon))
const dot = category=>`<i class="dot" style="background:${category.colorHex}"></i>`
const mini=location.pathname.endsWith('/mini')
document.body.classList.toggle('mini',mini)
const compact=matchMedia('(max-width:920px),(max-height:500px)')
compact.onchange=()=>draw()
const appearance=$('#theme')
const systemDark=matchMedia('(prefers-color-scheme: dark)')
function setTheme(){
  const dark=appearance.value==='dark' || appearance.value==='auto' && systemDark.matches
  document.documentElement.dataset.theme=dark?'dark':'light'
  $('meta[name=theme-color]').content=dark?'#101815':'#076b57'
}
appearance.value=localStorage.getItem('timelog.theme')??'auto'
appearance.onchange=()=>{localStorage.setItem('timelog.theme',appearance.value);setTheme()}
systemDark.onchange=setTheme
setTheme()
const zonePicker=$('#zone')
const zoneKey='timelog.zone:'+location.pathname
let systemZone=Intl.DateTimeFormat().resolvedOptions().timeZone
let systemOffset=new Date().getTimezoneOffset()
zonePicker.add(new Option('跟随系统 · '+systemZone,''))
const popular={'America/New_York':'纽约','Asia/Shanghai':'北京 / 上海','America/Los_Angeles':'洛杉矶','Europe/London':'伦敦','Asia/Tokyo':'东京','Asia/Hong_Kong':'香港','UTC':'协调世界时'}
for(const id of new Set([...Object.keys(popular),...(Intl.supportedValuesOf?.('timeZone')??[])])){
  zonePicker.add(new Option(popular[id]?popular[id]+' · '+id:id,id))
}
zonePicker.value=localStorage.getItem(zoneKey)??''
if(zonePicker.selectedIndex<0)zonePicker.value=''
setZone(zonePicker.value||systemZone)
let sourceZone,serverZone,rawState
function viewData(data){
  return {...data,todos:data.todos.map(t=>t.startTs?t:{...t,date:dayStart(instant(wall(t.date,sourceZone)))})}
}
// Keep the cached midnights and the wall clock in the same zone until
// the entire view can switch together, including after waking from sleep.
function refreshZone(){
  if(document.hidden || !state || inlineNote || controls.busy() || $('dialog[open]'))return
  const next=Intl.DateTimeFormat().resolvedOptions().timeZone
  systemOffset=new Date().getTimezoneOffset()
  if(next===systemZone)return
  systemZone=next
  zonePicker.options[0].textContent='跟随系统 · '+next
  if(!serverZone)sourceZone=next
  if(!zonePicker.value)applyZone()
}
window.addEventListener('focus',refreshZone)
document.addEventListener('visibilitychange',refreshZone)
zonePicker.onchange=()=>{
  localStorage.setItem(zoneKey,zonePicker.value)
  applyZone()
}
function applyZone(){
  const today=day===latestDay,previous=wall(day)
  setZone(zonePicker.value||systemZone)
  latestDay=dayStart(Date.now())
  day=today?latestDay:dayStart(instant(previous))
  controls.cancel()
  state=viewData(rawState)
  if(running) $('#started').textContent=stamp(running.startTs)+' 开始'
  draw()
}
let state, running, client, tab=mini?'day':'home', day=dayStart(Date.now()), latestDay=day, timeout
const preference='timelog.mode:'+new URL('./',location.href).pathname
const prefKey=key=>preference+':'+state.store+':'+key
function loadSet(key,fallback=[]){
  try {
    const ids=JSON.parse(localStorage.getItem(prefKey(key)))
    if(Array.isArray(ids)) return new Set(ids)
  } catch {}
  return new Set(fallback)
}
function saveSet(key,values){
  localStorage.setItem(prefKey(key),JSON.stringify([...values]))
}
const homeCalendars={grid:'日方块',week:'周视图',compare:'计划与变化'}
const homeSections={timer:'计时器',groups:'分类快捷键',summary:'已记录时间',...homeCalendars,stats:'统计',tasks:'当天待办',history:'流水账'}
let homeCalendar

let home,homeOrder=[],homeCols={},homeRatio=39,hiddenSummary
const views={tasks:{overlay:'计划与变化',todo:'一个个来',weekTodo:'周待办',catalog:'重复和 tag'},stats:{pie:'时间分布',waterfall:'备注瀑布流',goals:'一个小目标'}}
const selected={tasks:'overlay',stats:'pie'}
const sections={home:homeCalendars,day:{grid:'日方块',week:'周视图',list:'流水账'},...views}
const sectionLabels={home:'首页方块',day:'时间轴',tasks:'待办',stats:'统计'}
const weekWindow={from:6,until:24,kind:'plan'}
const weekMode=()=>tab==='day'&&mode==='week'||tab==='tasks'&&selected.tasks==='weekTodo'
function layoutOrder(key,names){
  const container=$('#'+key)
  const ids=[...new Set([...loadSet(key),...Object.keys(names)])].filter(k=>Object.hasOwn(names,k))
  container.innerHTML=ids.map((id,i)=>`<div><span>${names[id]}</span>
    <button aria-label="${names[id]}上移" data-index="${i}" data-delta="-1" ${i?'':'disabled'}>↑</button>
    <button aria-label="${names[id]}下移" data-index="${i}" data-delta="1" ${i===ids.length-1?'disabled':''}>↓</button></div>`).join('')
  container.onclick=e=>{
    const {index,delta}=e.target.dataset
    if(!delta)return
    ids.splice(Number(index)+Number(delta),0,...ids.splice(Number(index),1))
    saveSet(key,ids)
    tabDefaults()
  }
  return Object.fromEntries(ids.map(id=>[id,names[id]]))
}
function tabDefaults(){
  views.stats=sections.stats=layoutOrder('statsOrder',views.stats)
  options.scopes=layoutOrder('scopeOrder',scopes)
  const pick=$('#defaultScope')
  pick.replaceChildren(new Option('上次打开的视图','last'),...Object.entries(options.scopes).map(([id,name])=>new Option(name,id)))
  const saved=localStorage.getItem(prefKey('defaultScope'))
  pick.value=Object.hasOwn(scopes,saved)?saved:'last'
  pick.onchange=()=>{
    localStorage.setItem(prefKey('defaultScope'),pick.value)
    loadScope()
  }
  $('#tabDefaults').replaceChildren(...Object.entries(sections).map(([key,choices])=>{
    const label=document.createElement('label'),select=document.createElement('select')
    label.textContent=sectionLabels[key]
    select.dataset.defaultView=key
    select.add(new Option('上次打开的视图','last'))
    for(const [id,name] of Object.entries(choices)) select.add(new Option(name,id))
    const pref=prefKey('default:'+key),value=localStorage.getItem(pref)
    select.value=Object.hasOwn(choices,value)?value:'last'
    select.onchange=()=>localStorage.setItem(pref,select.value)
    label.append(select)
    return label
  }))
}
function hiddenKey(){return 'stats:'+options.scope+(options.dimension==='category'?'':':'+options.dimension)}
function loadScope(){
  options.dimension=localStorage.getItem(prefKey('dimension'))||'category'
  options.period=localStorage.getItem(prefKey('period'))||'all'
  for(const key of ['from','to']){
    const value=localStorage.getItem(prefKey(key))
    options[key]=/^\d{4}-\d\d-\d\d$/.test(value) && Number.isFinite(Date.parse(value))?value:''
  }
  const scope=localStorage.getItem(prefKey('defaultScope'))
  const last=localStorage.getItem(prefKey('lastScope'))
  options.scope=[scope,last,'actual'].find(id=>Object.hasOwn(scopes,id))
  options.hidden=loadSet(hiddenKey())
}
function enterTab(key){
  if(key==='stats')loadScope()
  tab=key
  const choices=sections[key]
  if(!choices) return
  const fixed=localStorage.getItem(prefKey('default:'+key))
  const last=localStorage.getItem(key==='home'?prefKey('calendar'):key==='day'?preference:prefKey('last:'+key))
  const view=[fixed,last,...Object.keys(choices)].find(id=>Object.hasOwn(choices,id) && (key!=='home'||home.has(id)))
  if(key==='home') homeCalendar=view
  else if(key==='day') mode=view
  else selected[key]=view
}
const startupViews={last:'上次打开的视图',day:'时间轴（按标签设置）',tasks:'待办（按标签设置）',stats:'统计（按标签设置）',home:'首页',grid:'日方块',week:'周视图',list:'流水账',...views.tasks,...views.stats,settings:'设置'}
const tabs=[...document.querySelectorAll('nav [data-tab]')]
function arrange(order){
  const sorted=[...new Set([...order,...tabs.map(b=>b.dataset.tab)])]
    .map(id=>tabs.find(b=>b.dataset.tab===id)).filter(Boolean)
  $('nav').append(...sorted)
  $('#tabOrder').innerHTML=sorted.map((b,i)=>`<div><span>${b.textContent}</span>
    <button aria-label="${b.textContent}上移" data-move="-1" ${i?'':'disabled'}>↑</button>
    <button aria-label="${b.textContent}下移" data-move="1" ${i===sorted.length-1?'disabled':''}>↓</button></div>`).join('')
}
$('#tabOrder').onclick=e=>{
  const delta=Number(e.target.dataset.move)
  if(!delta) return
  const i=[...$('#tabOrder').children].indexOf(e.target.parentNode)
  const order=[...document.querySelectorAll('nav [data-tab]')].map(b=>b.dataset.tab)
  order.splice(i+delta,0,...order.splice(i,1))
  arrange(order)
  saveSet('tabs',order)
}
$('#firstDay').onchange=e=>{
  localStorage.setItem(prefKey('weekStart'),e.target.value)
  setWeekStart(e.target.value)
  setupShortcut()
}
const startup=$('#startup')
startup.replaceChildren(...Object.entries(startupViews).map(([id,label])=>new Option(label,id)))
startup.onchange=()=>localStorage.setItem(prefKey('startup'),startup.value)
function selectView(view){
  if(Object.hasOwn(views.tasks,view)){
    selected.tasks=view
    tab='tasks'
  }else if(Object.hasOwn(views.stats,view)){
    selected.stats=view
    tab='stats'
  }else if(['grid','week','list'].includes(view)){
    mode=view
    tab='day'
  }else enterTab(view)
  for(const b of document.querySelectorAll('nav button')) b.setAttribute('aria-pressed',b.dataset.tab===tab)
}
const options={scope:'actual',order:{},hidden:new Set(),search:'',ascending:false,extra:0,metric:'heatmap',
  goalRange:Number(localStorage.getItem(preference+':goalRange'))||35,goalPick:null}
let taskScope='1',todoToolsOpen=false
let customDays=5,visibleDays=31
const notion=notionSettings(()=>state.categories)
function setupShortcut(){
  const site=new URL('./',import.meta.url)
  const category=$('#quickCategory')
  const option=category.selectedOptions[0]
  const allowed=site.protocol==='https:' && $('#logout').hidden && !!option
  $('#setupLink').hidden=!allowed
  $('#setupInfo').textContent=allowed?'将连接 '+site.href+'，在 App 里确认后生效。':'请在手机打开服务器的私网免登录 HTTPS 首页设置。'
  if(!allowed) return
  const link=new URL('timeloglink://setup')
  link.search=new URLSearchParams({site:site.href,category:option.value,sunday:String($('#firstDay').value==='0')})
  $('#setupLink').href=link.href
  $('#setupLink').textContent='设置「'+option.text+'」为常用计时 ↗'
  category.style.backgroundColor=option.dataset.fill
  category.style.color=ink(option.dataset.fill)
}
$('#quickCategory').onchange=e=>{
  localStorage.setItem(prefKey('quickCategory'),e.target.value)
  setupShortcut()
}
$('#shortcutURL').textContent=new URL('api/v1/shortcut',import.meta.url).href
$('#copyAPI').onclick=async e=>{
  const copy=e.currentTarget
  try{
    await navigator.clipboard.writeText($('#shortcutURL').textContent)
    copy.textContent='已复制'
  }catch{copy.textContent='请长按地址复制'}
  setTimeout(()=>{copy.textContent='复制接口地址'},2000)
}
const controls=gridControls($('#panel'),{selectedDay:()=>day,sourceDate:d=>instant(Date.parse(ymd(d)+'T00:00Z'),sourceZone),previewDay:date=>{day=date;draw(true)},read:()=>state,send,message,editTask,scheduleTask:t=>editEntry(t,null,true),quickTodo:(category,tag)=>editTask(null,day,{category,tagIds:tag?[tag]:[]})})
const modeKeys={record:'Shift+R',edit:'Shift+T',done:'Shift+W'}
const modeNames={record:'记录',edit:'修改',done:'完成'}
const modePref=preference+':keys'
function setupModeKeys(){
  const keys='ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
  const choices=['',...[...keys].map(k=>'Shift+'+k),...keys]
  const selects=[]
  const update=()=>{
    for(const select of selects){
      select.value=modeKeys[select.dataset.modeKey]
      for(const option of select.options)
        option.disabled=!!option.value && option.value!==select.value && Object.values(modeKeys).includes(option.value)
    }
  }
  const defaults={...modeKeys}
  const saved=localStorage.getItem(modePref)?.split(',')
  if(saved?.length===3 && saved.every(k=>choices.includes(k)) &&
     new Set(saved.filter(Boolean)).size===saved.filter(Boolean).length)
    Object.keys(modeKeys).forEach((id,i)=>modeKeys[id]=saved[i])
  for(const [id,name] of Object.entries(modeNames)){
    const label=document.createElement('label')
    const select=document.createElement('select')
    select.dataset.modeKey=id
    for(const key of choices)select.add(new Option(key.replace('+',' + ')||'关闭',key))
    select.onchange=()=>{
      modeKeys[id]=select.value
      localStorage.setItem(modePref,Object.values(modeKeys).join(','))
      update()
    }
    selects.push(select)
    label.append(name+'模式',select)
    $('#modeKeys').append(label)
  }
  $('#resetModeKeys').onclick=()=>{
    Object.assign(modeKeys,defaults)
    localStorage.removeItem(modePref)
    update()
  }
  update()
}
setupModeKeys()
let mode=localStorage.getItem(preference)
$('#precision').innerHTML=snapOptions
$('#precision').onchange=e=>controls.setStep(e.target.value)
const syncNow=$('#syncNow')
syncNow.onclick=async ()=>{
  syncNow.disabled=true
  syncNow.setAttribute('aria-busy','true')
  try{
    if(!await client.sync())
      throw Error($('#sync').textContent)
    const config=await request('notion')
    if(!config.enabled || !config.inbound){
      message({message:'TimeLog 已同步 · Notion 自动读取未开启'})
      return
    }
    const result=await request('notion',{action:'pull'})
    if(!await client.sync()) throw Error($('#sync').textContent)
    if(result.inbound?.error || result.catalog?.error) throw Error(result.inbound?.error || result.catalog.error)
    message({message:result.inbound.skipped?'已读取 Notion · 跳过 '+result.inbound.skipped+' 条重叠或字段不全的记录':'已读取 Notion 最新数据'})
  }catch(e){message(e)}
  finally{syncNow.disabled=false;syncNow.removeAttribute('aria-busy')}
}
$('#resync').onclick=async e=>{
  const button=e.currentTarget
  button.disabled=true
  button.textContent='同步中…'
  try {await client.sync()}
  finally {button.disabled=false;button.textContent='立即同步'}
}
if(!['grid','list','week'].includes(mode)) mode='grid'
const category=id=>state.categories.find(c=>c.id===id)
const tagColor=t=>t.colorHex??category(t.category)?.colorHex??'#17332b'
function message(e) {
  $('#toast').textContent=e.message
  $('#toast').hidden=false
  clearTimeout(timeout)
  timeout=setTimeout(()=>$('#toast').hidden=true,4500)
}
let shellStatus='正在准备离线页面…',lastSync
function offlineStatus(){
  const box=$('#offlineAccess')
  const status=box.disabled?'正在保存…':!box.checked?'离线访问已关闭':shellStatus
  $('#offlineState').textContent=status+(lastSync?' · 上次同步 '+localTime(lastSync):'')
}
$('#offlineAccess').onchange=async e=>{
  const box=e.target
  box.disabled=true
  offlineStatus()
  try {await client.setOfflineAccess(box.checked)}
  catch(err){box.checked=!box.checked;message(err)}
  finally {box.disabled=false;offlineStatus()}
}
function render(data,status) {
  const unchanged=sourceZone===(status.calendarZone||systemZone) && state?.store===data.store && state?.version===data.version &&
    state?.undo?.operationId===data.undo?.operationId && !status.conflict && $('#conflict').hidden
  const storeChanged=data.store!==state?.store
  rawState=data
  serverZone=status.calendarZone
  sourceZone=serverZone||systemZone
  state=viewData(data)
  if(storeChanged){
    home=loadSet('home',['timer','groups','summary'])
    homeOrder=[...new Set([...loadSet('homeOrder'),...Object.keys(homeSections)])].filter(id=>Object.hasOwn(homeSections,id))
    try{homeCols=JSON.parse(localStorage.getItem(prefKey('homeCols')))||{}}catch{homeCols={}}
    homeRatio=Math.min(70,Math.max(25,Number(localStorage.getItem(prefKey('homeRatio')))||39))
    $('#homeRatio').value=homeRatio
    $('#homeRatioLabel').textContent=homeRatio+'% / '+(100-homeRatio)+'%'
    tabDefaults()
    try{
      const w=JSON.parse(localStorage.getItem(prefKey('weekWindow')))
      if(Number.isInteger(w?.from)&&Number.isInteger(w.until)&&w.from>=0&&w.from<w.until&&w.until<=24)
        Object.assign(weekWindow,{from:w.from,until:w.until,kind:w.kind==='entry'?'entry':'plan'})
    }catch{}
    const initial=localStorage.getItem(prefKey('startup'))
    startup.value=Object.hasOwn(startupViews,initial)?initial:'home'
    arrange(loadSet('tabs'))
    $('#firstDay').value=localStorage.getItem(prefKey('weekStart'))??'1'
    setWeekStart($('#firstDay').value)
    const target=new URL(location.href).searchParams.get('view')
    const open=Object.hasOwn(startupViews,target)?target:startup.value
    const last=localStorage.getItem(prefKey('lastPage'))
    if(!mini) selectView(open==='last'?(last!=='last' && Object.hasOwn(startupViews,last)?last:'home'):open)
    hiddenSummary=loadSet('summary',['free'])
    loadScope()
  }
  running=data.entries.find(e=>!e.endTs)
  $('main').hidden=false
  $('#logout').hidden=!status.private
  if(!$('#offlineAccess').disabled) $('#offlineAccess').checked=status.offlineAccess
  lastSync=status.lastSync
  offlineStatus()
  $('#sync').className=status.connected && !status.queued && !status.conflict?'live':''
  $('#sync').textContent=status.conflict?'同步冲突':status.queued?`待同步 ${status.queued}`:status.connected?'已同步':'离线 · 本机记录'
  $('#sync').title=$('#sync').textContent
  $('#syncState').textContent=tab==='settings'?$('#sync').textContent:''
  $('#conflict').hidden=!status.conflict
  $('#conflict span').textContent=status.conflict || ''
  // Acknowledging a local write must not replace the grid under the next touch.
  if(unchanged) {tick();return}
  const active=running && category(running.category)
  const timer=$('.timer')
  timer.classList.toggle('tracking',!!running)
  timer.title=running?'点击空白处编辑当前时间块详情':''
  $('#stop').title='停止计时'
  timer.style.setProperty('--fill',active?.colorHex??'#103f36')
  timer.style.setProperty('--ink',active?ink(active.colorHex):'#ffffff')
  const runningTitle=running?.notes?.trim()?running.notes.trim():active?.name
  const runNote=running?.notes?.trim()
  $('#running').classList.toggle('has-note',!!runNote)
  $('#running').title=running?'点击编辑备注':''
  $('#running').innerHTML=icon('clock')+(active?
    `<span class="run-cat">${esc(active.name)}</span>`+(runNote?`<span class="run-note">${esc(runNote)}</span>`:''):'尚未计时')
  const titleEl=$('#runningTitle')
  titleEl.hidden=!running
  if(running && !titleEl.querySelector('textarea')) titleEl.textContent=runningTitle
  $('#choose').textContent=running?'切换分类':'开始计时'
  $('#started').textContent=running?stamp(running.startTs)+' 开始':''
  $('#stop').hidden=$('#runningNote').hidden=!running
  $('#action').textContent=running?'切换分类':'选择分类开始计时'
  $('#categories').innerHTML=data.categories.map(c=>
    `<button data-cat="${c.id}" style="${colors(c)}" title="${esc(c.name)}" ${running?.category===c.id?'disabled':''}><span>${esc(c.name)}</span>${icon(running?.category===c.id?'check':'play')}</button>`).join('')
  draw()
  tick()
}
// Move the red now-line every second without a full redraw, so it keeps
// tracking the clock even while a gesture/selection/dialog blocks draw()
// (the 30s redraw alone left it parked at the last record's end).
function growRunning(now) {
  // Extend the running entry's tile to the needle. One or two style writes a
  // second on the existing tick; no redraw, no layout reads.
  if(!running) return
  const hour=3600000, sel=`[data-entry="${running.id}"]`
  for(const lane of document.querySelectorAll('.lane[data-type="entry"]')) {
    const start=Number(lane.dataset.slot), offset=Number(lane.dataset.offset)||0
    if(now<start || now>=start+hour) continue
    const edge=100*(offset+(now-start)/hour)
    let tile=lane.querySelector(`:scope > .tile${sel}`)
    if(!tile) {
      const source=document.querySelector(`.lane[data-type="entry"] > .tile${sel}`)
      if(source) { tile=source.cloneNode(true); tile.classList.remove('grip-left','grip-right'); lane.append(tile) }
      else {
        const cat=state.categories.find(c=>c.id===running.category)
        if(!cat) return
        tile=document.createElement('button')
        tile.className='tile'; tile.dataset.entry=running.id
        tile.style.cssText=colors(cat)
        tile.innerHTML=`<span class="tile-content"><span>${esc(running.notes?.trim()||cat.name)}</span></span>`
        lane.append(tile)
      }
      tile.style.left=(100*offset)+'%'
    }
    const width=Math.max(0,edge-(parseFloat(tile.style.left)||0))
    if(Math.abs(width-(parseFloat(tile.style.width)||0))>0.01) tile.style.width=width+'%'
  }
  for(const col of document.querySelectorAll('.weekcol')) {
    const needle=col.querySelector(':scope > .needle')
    const tile=col.querySelector(`:scope > .tile${sel}`)
    if(!needle || !tile) continue
    const height=Math.max(0,(parseFloat(needle.style.top)||0)-(parseFloat(tile.style.top)||0))
    if(Math.abs(height-(parseFloat(tile.style.height)||0))>0.01) tile.style.height=height+'%'
  }
}
function updateNeedles(now=Date.now()) {
  const hour=3600000
  growRunning(now)
  for(const lane of document.querySelectorAll('.lane[data-slot]')) {
    const start=Number(lane.dataset.slot), offset=Number(lane.dataset.offset)||0
    const current=now>=start && now<start+hour
    let needle=lane.querySelector(':scope > .needle')
    if(current) {
      if(!needle) { needle=document.createElement('i'); needle.className='needle'; lane.append(needle) }
      needle.style.left=(100*(offset+(now-start)/hour))+'%'
    } else needle?.remove()
    lane.classList.toggle('current',current)
  }
  for(const col of document.querySelectorAll('.weekcol')) {
    const cells=[...col.children].filter(el=>el.classList.contains('cell'))
    const index=cells.findIndex(cell=>cell.dataset.slot &&
      now>=Number(cell.dataset.slot) && now<Number(cell.dataset.slot)+hour)
    let needle=col.querySelector(':scope > .needle')
    if(index>=0) {
      const cell=cells[index], start=Number(cell.dataset.slot), offset=Number(cell.dataset.offset)||0
      if(!needle) { needle=document.createElement('i'); needle.className='needle'; col.append(needle) }
      needle.style.top=(100/cells.length*(index+offset+(now-start)/hour))+'%'
    } else needle?.remove()
  }
}
function tick() {
  if (document.hidden) return
  const now=Date.now()
  updateNeedles(now)
  if(new Date(now).getTimezoneOffset()!==systemOffset)refreshZone()
  if (latestDay!==dayStart(now)) {
    if(day===latestDay) day=dayStart(now)
    latestDay=dayStart(now)
    draw()
  }
  $('#elapsed').textContent=duration(running?now-running.startTs:0)
  for(const el of document.querySelectorAll('[data-since]'))
    el.textContent=duration(now-Number(el.dataset.since))
  const remaining=$('[data-until]')
  if(remaining) remaining.textContent=duration(Number(remaining.dataset.until)-now)
}
// On timeline (calendar) pages the top datebar row is redundant: the view
// switch already names the view, so the date + weekday replaces the white
// panel title and the 今天/‹/›/picker tools move into the calendar heading.
// On wide screens the task view switch and the slim timer share one row,
// the timer taking the remaining (shorter) space.
function layoutCalendar(isHome,panel){
  if(isHome || mini || document.body.classList.contains('focus-grid')) return
  const heading=panel.querySelector('.calendar > .heading')
  if(!heading) return
  heading.querySelector('h2').replaceWith($('#dateTitle'))
  heading.querySelector('.row').before($('#dateTools'))
  $('.datebar').hidden=true
  if(tab==='tasks' && document.body.classList.contains('slim-clock') && !compact.matches){
    const row=document.createElement('div')
    row.id='switchRow'
    $('#views').before(row)
    row.append($('#views'),$('aside'))
  }
}
function draw(taskDrag=false) {
  // Keep the live textarea, caret and IME composition intact during sync.
  if(!state || inlineNote) return
  if(controls.busy() && taskDrag!==true){
    // Preserve the captured pointer across WebSocket updates.
    if(!draw.deferred){
      draw.deferred=setTimeout(()=>{draw.deferred=null;draw()},120)
    }
    return
  }
  // Rescue nodes layoutCalendar() moved into the panel / switch row, before
  // the panel re-render would destroy them.
  const switchRow=$('#switchRow')
  if(switchRow){
    switchRow.before($('#views'))
    $('.columns').prepend($('aside'))
    switchRow.remove()
  }
  if($('#dateTools').parentElement!==$('.datebar'))
    $('.datebar').append($('#dateTitle'),$('#dateTools'))
  const oldHome=$('#homeCol1')
  if(oldHome){
    $('aside').append($('.timer'),$('.groups'))
    oldHome.remove()
    $('#homeCol2')?.remove()
  }
  const now=Date.now()
  const isHome=tab==='home'
  const timeline=!mini && tab==='day'
  document.body.classList.toggle('slim-clock',!mini && ((timeline && mode==='list') || (tab==='tasks' && ['overlay','weekTodo'].includes(selected.tasks))))
  document.body.dataset.tab=tab
  if(!mini){
    const last=timeline?mode:selected[tab]??tab
    if(localStorage.getItem(prefKey('lastPage'))!==last) localStorage.setItem(prefKey('lastPage'),last)
  }
  $('#editHome').hidden=!isHome
  $('.timer').hidden=isHome && !home.has('timer')
  $('.groups').hidden=isHome && !home.has('groups')
  $('aside').hidden=isHome && !home.has('timer') && !home.has('groups')
  const weekly=weekMode()
  const blocks=(timeline && mode!=='list') || (tab==='tasks' && ['overlay','weekTodo'].includes(selected.tasks))
  const fit=blocks && (compact.matches || document.body.classList.contains('focus-grid'))
  document.body.classList.toggle('block-view',blocks)
  document.body.classList.toggle('fit',fit)
  const dateLabel=d=>localLabel(d,{month:'long',day:'numeric'})
  const dates=weekDays(day)
  const shortDate=d=>stamp(d,true).slice(5,10).replace('-','/')
  $('#dateTitle').innerHTML=weekly?
    `<span class="long-range">${dateLabel(dates[0])} – ${dateLabel(dates[6])}</span><span class="short-range">${shortDate(dates[0])} – ${shortDate(dates[6])}</span>`:
    dateLabel(day)+' <small>'+localLabel(day,{weekday:'long'})+'</small>'
  $('#modes').hidden=!timeline
  const settings=tab==='settings'
  $('#views').hidden=mini || timeline || settings || isHome
  $('#settings').hidden=!settings
  notion.visible(settings)
  $('.columns').hidden=settings
  $('.datebar').hidden=settings || tab==='tasks' && selected.tasks==='catalog'
  if(settings){
    document.body.dataset.view='settings'
    $('#panel').replaceChildren()
    controls.cancel()
    const quick=$('#quickCategory')
    quick.replaceChildren(...state.categories.map(c=>{
      const option=new Option(c.name,c.id)
      option.dataset.fill=c.colorHex
      option.style.backgroundColor=c.colorHex
      option.style.color=ink(c.colorHex)
      return option
    }))
    const saved=localStorage.getItem(prefKey('quickCategory'))
    if(state.categories.some(c=>c.id===saved)) quick.value=saved
    setupShortcut()
    $('#precision').value=controls.getStep()
    $('#syncState').textContent=$('#sync').textContent
    drawHomeChoices()
    $('#swatches').innerHTML=state.categories.map(c=>`<button data-category-edit="${c.id}" style="${colors(c)}">${esc(c.name)}</button>`).join('')
    return
  }
  $('#syncState').textContent=''
  if(!mini && !timeline && !isHome){
    $('#views').setAttribute('aria-label',tab==='tasks'?'待办视图':'统计视图')
    $('#views').innerHTML=switches('view',views[tab],selected[tab])
  }
  $('#today').textContent=weekly?'本周':'今天'
  $('#prev').setAttribute('aria-label',weekly?'上一周':'前一天')
  $('#next').setAttribute('aria-label',weekly?'下一周':'后一天')
  for (const b of document.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed',b.dataset.mode===mode)
  if(timeline || views[tab]){
    const key=timeline?preference:prefKey('last:'+tab)
    const value=timeline?mode:selected[tab]
    if(localStorage.getItem(key)!==value) localStorage.setItem(key,value)
  }
  document.body.dataset.view=timeline?mode:selected[tab]??'other'
  $('#day').value=stamp(day,true).split('T')[0]
  const panel=$('#panel')
  const focused=panel.contains(document.activeElement)?document.activeElement:null
  const order=focused?[...panel.querySelectorAll('button,input')].indexOf(focused):-1
  if(mini) panel.innerHTML=taskList(now)
  else if(tab==='tasks' && selected.tasks==='catalog') panel.innerHTML=catalogView()
  else if(tab==='tasks') {
    const calendar=selected.tasks==='overlay'?'compare':selected.tasks==='weekTodo'?'weekTodo':null
    panel.innerHTML=(calendar?calendarView(state,day,now,calendar,icon,true,weekWindow).html:'')+(fit||calendar==='weekTodo'?'':taskList(now))
  } else if(tab==='stats') {
    const renderStats={pie:distributionView,waterfall:waterfallView,goals:goalsView}
    // Keep the search field (including IME composition and selection) live during sync.
    if(selected.stats==='waterfall' && $('#noteFeed')){
      $('#noteFeed').innerHTML=noteFeed(state,day,options)
      $('.waterfall [data-flip]').textContent=options.ascending?'时间正序 ↓':'时间倒序 ↑'

    } else panel.innerHTML=renderStats[selected.stats](state,day,now,options)
  } else panel.innerHTML=dayView(now)
  layoutHome(isHome,panel)
  layoutCalendar(isHome,panel)
  panel.hidden=isHome && !panel.childElementCount
  if(isHome && !home.size){
    panel.hidden=false
    panel.innerHTML='<section class="empty">首页暂时没有内容，点「编辑首页」选择要显示的项目。</section>'
  }
  const palette=panel.querySelector('.palette')
  if(palette && state.tags?.length){
    const switcher=document.createElement('button')
    switcher.id='tagPalette'
    switcher.textContent=tagPalette?'标签 ⇄':'分类 ⇄'
    switcher.title=tagPalette?'切换到分类':'切换到标签'
    switcher.onclick=()=>{tagPalette=!tagPalette;draw()}
    palette.classList.toggle('tag-palette',tagPalette)
    if(tagPalette)palette.innerHTML=sortedTags().map(t=>`<button data-paint="${t.category}" data-tag="${t.id}" style="${colors({colorHex:tagColor(t)})}" title="${esc(t.name)}">${esc(t.name)}</button>`).join('')
    palette.prepend(switcher)
    const scrollKey=tagPalette?'tags':'categories'
    palette.scrollTop=paletteScroll[scrollKey]
    palette.addEventListener('scroll',()=>{paletteScroll[scrollKey]=palette.scrollTop},{passive:true})
  }
  const todoTools=panel.querySelector('.todo-tools')
  if(todoTools){
    const toggle=todoTools.querySelector('.todo-tools-toggle')
    toggle.onclick=()=>{
      todoToolsOpen=!todoToolsOpen
      todoTools.classList.toggle('open',todoToolsOpen)
      toggle.setAttribute('aria-expanded',todoToolsOpen)
      toggle.querySelector('span').textContent=todoToolsOpen?'▴':'▾'
    }
    // Picking a category/tag on mobile collapses the menu so the todo
    // list (or the association target) is visible again.
    todoTools.querySelector('.palette')?.addEventListener('click',e=>{
      if(e.target.closest('[data-paint]') && matchMedia('(max-width:640px)').matches){
        todoToolsOpen=false
        todoTools.classList.remove('open')
        toggle.setAttribute('aria-expanded','false')
        toggle.querySelector('span').textContent='▾'
      }
    })
  }
  if($('#repeatScope')) $('#repeatScope').value=repeatScope()
  controls.refresh()
  for(const button of panel.querySelectorAll('button[data-tool]')){
    const id=button.dataset.tool,key=modeKeys[id]
    if(key){
      button.title=modeNames[id]+'模式 · '+key.replace('+',' + ')
      button.setAttribute('aria-keyshortcuts',key)
    }
  }
  flowNotes(panel,state)
  if(order>=0 && !dialog.open) {
    const next=panel.querySelectorAll('button,input')[order]
    if(next && next!==focused && next.outerHTML===focused.outerHTML) {
      next.focus({preventScroll:true})
    }
  }
}
function layoutHome(isHome,panel){
  const columns=$('.columns'),aside=$('aside')
  let col1=$('#homeCol1'),col2=$('#homeCol2')
  if(!isHome){
    if(col1){aside.append($('.timer'),$('.groups'));col1.remove();col2.remove()}
    return
  }
  if(!col1){
    col1=document.createElement('div');col1.id='homeCol1'
    col2=document.createElement('div');col2.id='homeCol2'
    panel.append(col1,col2)
  }
  columns.style.setProperty('--home-col1',homeRatio+'%')
  const calIds=Object.keys(homeCalendars).filter(id=>home.has(id))
  const calKey=calIds.sort((a,b)=>homeOrder.indexOf(a)-homeOrder.indexOf(b))[0]
  const keyOf=el=>el.classList.contains('summary')?'summary':el.classList.contains('homeCalendar')?calKey:
    el.classList.contains('homeStats')?'stats':el.classList.contains('tasks')?'tasks':
    el.classList.contains('history')?'history':null
  const items=[['timer',$('.timer')],['groups',$('.groups')],
    ...[...panel.children].map(el=>[keyOf(el),el]).filter(([key])=>key)]
  items.sort((a,b)=>homeOrder.indexOf(a[0])-homeOrder.indexOf(b[0]))
  for(const [key,el] of items) (homeColOf(key)===1?col1:col2).append(el)
}
function dayView(now) {
  const isHome=tab==='home'
  if(!isHome && mode!=='list') return calendarView(state,day,now,mode,icon).html
  const rows=slices(state.entries,day,now)
  const live=rows.some(e=>!e.endTs) && day===dayStart(now)
  const show=key=>!isHome || home.has(key)
  const summary=isHome && show('summary')?summaryView(rows,now,live):''
  const tasks=isHome && home.has('tasks')?taskList(now):''
  const charts=isHome && home.has('stats')?`<div class="homeStats">${distributionView(state,day,now,options)}</div>`:''
  const calendar=isHome?homeCalendarView(now):''
  const calIndex=Math.min(...Object.keys(homeCalendars).filter(id=>home.has(id)).map(id=>homeOrder.indexOf(id)),99)
  const parts=[[homeOrder.indexOf('summary'),summary],[calIndex,calendar],[homeOrder.indexOf('stats'),charts],[homeOrder.indexOf('tasks'),tasks]]
    .filter(([,html])=>html).sort((a,b)=>a[0]-b[0])
  const content=parts.map(([,html])=>html).join('')
  if(!show('history')) return content
  const history=`<div class="heading"><h2>流水账</h2>${state.undo&&!calendar?'<button class="link" data-undo>撤销上次操作</button>':''}<button class="link" data-add>${icon('plus')}补录</button></div>
    ${rows.map(e=>{
      const c=category(e.category)
      const active=!e.endTs && live
      return `<button class="entry" style="${colors(c)}" data-entry="${e.id}"><span class="times" title="修改模式下长按时间拖动排序">${stamp(e.from)}<br>${active?'现在':e.to===shiftDay(day,1)?'24:00':stamp(e.to)}</span>
        <span class="block" title="${esc(c.name)}"><b ${e.notes?.trim()?'hidden':''}>${esc(c.name)}</b><small data-quick-note>${esc(drafts.get(e.id)?.failed?'未保存 · '+drafts.get(e.id).value:e.notes||'添加备注')}</small></span>
        <span class="entry-meta"><span class="entry-tags">${tagBadges(e,new Map((state.tags??[]).map(t=>[t.id,{name:t.name,colorHex:tagColor(t)}])))}</span><span class="length" ${active?'data-since="'+e.from+'"':''}>${duration(e.to-e.from)}</span></span>${icon('right')}</button>`
    }).join('')||`<div class="empty">${icon('clock')}<b>这一天还没有记录</b><button data-add>补录一段时间</button></div>`}`
  if(!isHome)return `<section class="history ledger" data-day="${day}"><div>${history}</div>${tools(state.categories,false,icon)}</section>`
  const historyHtml=`<section class="history">${history}</section>`
  return [...parts,[homeOrder.indexOf('history'),historyHtml]].sort((a,b)=>a[0]-b[0]).map(([,html])=>html).join('')
}
function homeCalendarView(now){
  const enabled=Object.entries(homeCalendars).filter(([id])=>home.has(id))
  if(!enabled.length) return ''
  if(!enabled.some(([id])=>id===homeCalendar)) homeCalendar=enabled[0][0]
  const tabs=enabled.length>1?`<div class="pills" aria-label="首页时间视图">${switches('calendar',Object.fromEntries(enabled),homeCalendar)}</div>`:''
  return `<div class="homeCalendar fit">${tabs}${calendarView(state,day,now,homeCalendar,icon,homeCalendar==='compare').html}</div>`
}
function summaryView(rows,now,live){
  const visible=rows.filter(r=>!hiddenSummary.has(r.category))
  const total=sum(visible)
  const ticking=live && !hiddenSummary.has(running?.category)
  const remaining=Math.max(0,shiftDay(day,1)-day-sum(rows))
  const totals=state.categories.map(c=>({...c,ms:sum(rows.filter(e=>e.category===c.id))}))
    .filter(c=>c.ms>0 || live && running?.category===c.id).sort((a,b)=>b.ms-a.ms)
  const filtered=totals.some(c=>hiddenSummary.has(c.id))
  totals.push({id:'free',name:'剩余时间',colorHex:'#9fada9',ms:remaining})
  const shown=totals.filter(c=>!hiddenSummary.has(c.id) && c.ms>0)
  const capacity=shown.reduce((n,c)=>n+c.ms,0)
  const labels=totals.map(c=>{
    const timer=!live?'':c.id==='free'?`data-until="${now+c.ms}"`:running.category===c.id?`data-since="${now-c.ms}"`:''
    return `<button data-summary-id="${c.id}" aria-pressed="${!hiddenSummary.has(c.id)}">${dot(c)}<span>${esc(c.name)}</span><b ${timer}>${duration(c.ms)}</b></button>`
  }).join('')
  return `<section class="summary"><div class="heading"><h2>已记录时间</h2><small>点分类显示或隐藏</small></div>
    <div class="summaryTotal"><strong ${ticking?'data-since="'+(now-total)+'"':''}>${duration(total)}</strong>
    <small>${filtered?'所选分类 · ':''}${visible.length} 条记录</small></div>
    <div class="strip">${shown.map(c=>`<div style="background:${c.colorHex};width:${c.ms/capacity*100}%"></div>`).join('')}</div>
    <div class="legend">${labels}</div></section>`
}
$('#editHome').onclick=()=>{
  $('nav [data-tab=settings]').click()
  $('#homeChoices input').focus()
}
const homeColOf=id=>homeCols[id]===2||(homeCols[id]!==1&&!['timer','groups'].includes(id))?2:1
function drawHomeChoices(){
  $('#homeChoices').innerHTML=homeOrder.map((id,i)=>
    `<div><span>${homeSections[id]}</span>
    <button type="button" class="home-col" aria-label="${homeSections[id]}所在列" data-home-col="${id}">第${homeColOf(id)}列</button>
    <button type="button" aria-label="${homeSections[id]}上移" data-home-move="-1" data-index="${i}" ${i?'':'disabled'}>↑</button>
    <button type="button" aria-label="${homeSections[id]}下移" data-home-move="1" data-index="${i}" ${i===homeOrder.length-1?'disabled':''}>↓</button>
    <input type="checkbox" data-home="${id}" aria-label="在首页显示${homeSections[id]}" ${home.has(id)?'checked':''}></div>`).join('')
}
$('#homeRatio').oninput=e=>{
  homeRatio=Number(e.target.value)
  $('#homeRatioLabel').textContent=homeRatio+'% / '+(100-homeRatio)+'%'
  localStorage.setItem(prefKey('homeRatio'),homeRatio)
  draw()
}
$('#homeChoices').onclick=e=>{
  const colId=e.target.dataset.homeCol
  if(colId){
    homeCols[colId]=homeColOf(colId)===1?2:1
    localStorage.setItem(prefKey('homeCols'),JSON.stringify(homeCols))
    drawHomeChoices()
    draw()
    return
  }
  const delta=Number(e.target.dataset.homeMove)
  if(!delta) return
  const i=Number(e.target.dataset.index)
  homeOrder.splice(i+delta,0,...homeOrder.splice(i,1))
  saveSet('homeOrder',homeOrder)
  drawHomeChoices()
  draw()
}
$('#homeChoices').onchange=e=>{
  const id=e.target.dataset.home
  if(e.target.checked) home.add(id)
  else home.delete(id)
  saveSet('home',home)
}
function taskList(now) {
  const list=tab==='tasks' && selected.tasks==='todo'
  const all=list && taskScope==='all'
  const count=list && !all?(taskScope==='custom'?customDays:Number(taskScope)||1):1
  const until=shiftDay(day,count)
  const todos=state.todos.filter(t=>all || (t.startTs?t.startTs<until&&t.endTs>day:t.date>=day && t.date<until))
    .sort((a,b)=>a.date-b.date || (a.listOrder??0)-(b.listOrder??0))
  const item=t=>{
    const date=ymd(t.date), multi=t.startTs && date!==ymd(t.endTs)
    const when=t.startTs?stamp(t.startTs)+'–'+(multi?ymd(t.endTs)+' ':'')+stamp(t.endTs):'未排时间'
    const cat=category(t.category)
    const timing=running?.linkedTodoIds?.includes(t.id)
    const action=timing?'正在计时':cat?'开始计时':'选择分类计时'
    return `<div class="todo" style="--task-color:${cat?.colorHex??'transparent'}">
      <button class="todo-grip" data-grip="${t.id}" aria-label="长按拖动待办" title="长按排序或拖至日期"><i></i></button>
      <input type="checkbox" data-todo="${t.id}" aria-label="完成 ${esc(t.text)}" ${t.done?'checked':''}>
      <button class="task-title" data-${t.startTs?'plan':'memo'}="${t.id}"><span>${t.routine?'↻ ':''}${esc(t.text)}${t.notes?`<small class="task-note">${esc(t.notes)}</small>`:''}<small>${all||multi?date+' · ':''}${when}${cat?' · '+esc(cat.name):''}</small></span></button>
      ${t.startTs?'':`<button class="link" data-plan="${t.id}">安排</button>`}
      <button class="link task-play" data-start-task="${t.id}" title="${action}" aria-label="${action} · ${esc(t.text)}" ${timing?'disabled':''}>${icon(timing?'clock':'play')}</button>
      <button data-remove="${t.id}" aria-label="删除待办">${icon('close')}</button></div>`
  }
  const completed=todos.filter(t=>t.done),pending=todos.filter(t=>!t.done)
  const group=(name,rows)=>rows.length?`<h3>${name} · ${rows.length}</h3>${rows.map(item).join('')}`:''
  const agenda=count>1?Array.from({length:Math.min(count,visibleDays)},(_,i)=>{
    const date=shiftDay(day,i)
    const rows=todos.filter(t=>dayStart(Math.max(day,t.date))===date)
    const title=localLabel(date,{month:'short',day:'numeric',weekday:'short'})
    return `<div class="agenda"><div class="heading"><h3>${title} ${taskProgress(rows.filter(t=>t.done).length,rows.length)}</h3>
      <button class="link" data-new-on="${date}" aria-label="${title} 添加待办">${icon('plus')}</button></div>
      ${rows.map(item).join('')||'<small>暂无待办</small>'}</div>`
  }).join('')+(count>visibleDays?'<button class="link" data-more-days>查看更多日期</button>':''):''
  return `<section class="tasks"><div class="heading"><h2>待办事项</h2>${list&&state.undo?.todos?'<button class="link" data-undo>撤销上次操作</button>':''}${taskProgress(completed.length,todos.length)}</div>
    ${list?`<div class="todo-sticky">${taskStrip(state.todos,day,now)}<div class="todo-tools${todoToolsOpen?' open':''}"><button class="todo-tools-toggle" aria-expanded="${todoToolsOpen}">分类 / 标签 · 模式 <span>${todoToolsOpen?'▴':'▾'}</span></button><div class="todo-tools-panel">${tools(state.categories,false,icon,false,true)}</div></div></div><div class="pills">${switches('taskscope',{1:'当日',3:'3 天',7:'7 天',custom:'自定义',all:'全部'},taskScope)}</div>
      ${taskScope==='custom'?`<label class="days-input">从所选日期起 <input id="daysCount" type="number" min="1" value="${customDays}"> 天</label>`:''}`:''}
    <div class="row"><button class="link" id="newTask">${icon('plus')}添加待办</button>
    ${tab==='tasks'?`<button class="link" data-schedule>${icon('plus')}时间块</button>`:''}</div>
    ${agenda||group('未完成',pending)+group('已完成',completed)}
    ${tab==='tasks'&&!todos.length&&!agenda?'<p class="hint">添加待办后，点「安排」就能放进计划方块。</p>':''}</section>`
}
function noteField(row){
  return `<label>备注<textarea name="notes" maxlength="10000" rows="3">${esc(row?.notes??'')}</textarea></label>`
}
function notionPages(row){
  const pages=document.createElement('div')
  $('#fields').append(pages)
  request('notion?entry='+encodeURIComponent(row.id)).then(({links})=>{
    for(const link of links){
      if(!/^https:\/\/www\.notion\.so\/[0-9a-f]{32}$/i.test(link.url)) continue
      const a=document.createElement('a')
      a.href=link.url
      a.target='_blank'
      a.rel='noopener noreferrer'
      a.className='notion-page'
      a.textContent='在 Notion 打开 · '+link.name+' ↗'
      pages.append(a)
    }
  }).catch(()=>{}) // Keep local editing available offline.
}
function completionField(row){
  return `<label class="finish-timer"><input type="checkbox" name="done" ${row?.done?'checked':''}>已完成</label>`
}
function editTask(row,date=day,preset=null) {
  edit(row?'编辑待办':'添加待办',`<label>内容<input required name="text" maxlength="300" value="${esc(row?.text??'')}"></label>
    <label>日期<input type="date" name="date" required value="${ymd(row?.date??date)}"></label>
    ${categorySelect(state.categories,row?.category??preset?.category,true)}${noteField(row)}${completionField(row)}`,
    f=>({type:row?'retodo':'todo',id:row?.id??crypto.randomUUID(),text:f.text,notes:f.notes,category:f.category,done:!!f.done,date:instant(Date.parse(f.date+'T00:00Z'),sourceZone),...(preset?.tagIds?{tagIds:preset.tagIds}:{})}),row?.id,row??null)
  if(row) notionPages(row)
}

let tagPalette=false,linkCatalog=false,chosenRule
const paletteScroll={tags:0,categories:0}
const byOrder=rows=>[...(rows??[])].sort((a,b)=>(a.order??Infinity)-(b.order??Infinity))
const sortedTags=()=>byOrder(state.tags)
const sortedRoutines=()=>byOrder(state.routines)
function catalogView(){
  const rule=state.routines.find(r=>r.id===chosenRule)
  function list(key,label){
    const rules=key==='routines'
    const items=(rules?sortedRoutines():sortedTags()).map(r=>{
      const active=rules?r===rule:rule?.tagIds.includes(r.id)
      const related=rules?sortedTags().filter(t=>r.tagIds.includes(t.id)):sortedRoutines().filter(t=>t.tagIds.includes(r.id))
      const info=rules?(r.enabled?patterns[r.pattern]+' '+esc(r.param):'已暂停')+' · '+r.times.join(' / '):esc(category(r.category).name)
      return `<div class="catalog-item"><button class="rule-item" data-kind="${key}" data-id="${r.id}" ${linkCatalog?'aria-pressed="'+!!active+'"':''}>
        <span><i class="dot" style="background:${rules?category(r.category).colorHex:tagColor(r)}"></i>${esc(r.name)}<small>${info}</small>${related.length?`<small>${related.map(t=>esc(t.name)).join(' · ')}</small>`:''}</span>${linkCatalog?(active?'✓':rules?'':'＋'):'›'}</button>${linkCatalog?'':`<button class="catalog-play" data-play-kind="${key}" data-id="${r.id}" aria-label="开始计时 ${esc(r.name)}">▶</button>`}</div>`
    }).join('')
    return `<section><div class="heading"><h3>${label} · ${state[key].length}</h3><button class="link" data-kind="${key}">＋ 新建</button></div>${items||'<p class="hint">暂无'+label+'</p>'}</section>`
  }
  return `<div class="catalog-bar"><span>${linkCatalog?(rule?'已选 '+esc(rule.name)+' · 点击标签关联或取消':'先选择重复任务，再选择标签'):'重复和 tag'}</span>${linkCatalog?'':'<button class="link" id="catalogSort">⇅ 排序</button>'}<button class="link" id="catalogMode" aria-pressed="${linkCatalog}">${linkCatalog?'结束关联':'关联模式'}</button></div>
    <div class="catalog-grid">${list('routines','重复任务')}${list('tags','标签')}</div>`
}
function catalogClick({kind,id}){
  const row=state[kind].find(t=>t.id===id)
  if(!linkCatalog || !row)return editDefinition(kind,row)
  if(kind==='routines'){chosenRule=id;draw();return}
  const rule=state.routines.find(r=>r.id===chosenRule)
  if(!rule)return message(new Error('请先选择重复任务'))
  const tagIds=new Set(rule.tagIds)
  if(!tagIds.delete(id))tagIds.add(id)
  send({...rule,type:'routine',tagIds:[...tagIds]})
}
function sortCatalog(){
  const order={routines:sortedRoutines().map(r=>r.id),tags:sortedTags().map(t=>t.id)}
  const column=(key,label)=>`<div class="sort-col"><h3>${label}</h3><div data-sort-col="${key}"></div></div>`
  edit('排序',`<div class="sort-grid">${column('routines','重复任务')}${column('tags','标签')}</div>
    <p class="hint">用 ↑ ↓ 调整顺序，保存后编辑界面也按这个顺序显示。</p>`,
    ()=>({type:'catalogOrder',routines:order.routines,tags:order.tags}))
  const paint=key=>{
    const box=document.querySelector(`[data-sort-col="${key}"]`)
    box.innerHTML=order[key].map((id,index)=>{
      const row=state[key].find(r=>r.id===id)
      const color=key==='routines'?category(row.category).colorHex:tagColor(row)
      return `<div class="sort-row"><i class="dot" style="background:${color}"></i><span>${esc(row.name)}</span>
        <button type="button" data-sort="${key}:${index}:-1" ${index?'':'disabled'} aria-label="上移 ${esc(row.name)}">↑</button>
        <button type="button" data-sort="${key}:${index}:1" ${index<order[key].length-1?'':'disabled'} aria-label="下移 ${esc(row.name)}">↓</button></div>`
    }).join('')
    for(const b of box.querySelectorAll('[data-sort]'))b.onclick=()=>{
      const [k,i,d]=b.dataset.sort.split(':').map((v,j)=>j?+v:v)
      const j=i+d
      ;[order[k][i],order[k][j]]=[order[k][j],order[k][i]]
      paint(k)
    }
  }
  paint('routines');paint('tags')
}
function tagChecks(row){
  const sorted=sortedTags()
  return `<div class="tag-caption">关联标签（Tag） · 可多选</div><div class="tag-list" role="group" aria-label="关联标签">${sorted.map(t=>`<label style="${colors({colorHex:tagColor(t)})}"><input type="checkbox" name="tagId" value="${t.id}" ${row?.tagIds?.includes(t.id)?'checked':''}>${esc(t.name)}</label>`).join('')}</div>`
}
function linkFields(row){
  const names=state.todos.filter(t=>row?.linkedTodoIds?.includes(t.id)).map(t=>esc(t.text))
  const linked=names.length?'<p class="hint">已关联待办 · '+names.join('、')+'</p>':''
  if(!state.tags?.length && !state.routines?.length)return linked
  return linked+`<div class="link-fields">
    <label>关联重复任务<select name="routine"><option value="">不关联</option>${sortedRoutines().map(r=>`<option value="${r.id}" ${r.id===row?.routine?'selected':''}>${esc(r.name)}</option>`).join('')}</select></label>
    ${tagChecks(row)}</div>`
}
function readLinks(form){
  return {tagIds:new FormData(form).getAll('tagId'),routine:form.elements.routine.value||null}
}
function editDefinition(key,row){
  const rule=key==='routines'
  const prompts={daily:'',interval:'间隔天数（如 2）',weekly:'星期几（周一为 1，多个用英文逗号分隔）',monthly:'每月几号（1–31，短月跳过）',nth:'第几个星期几（如 2,5 表示第二个周五）'}
  const html=`<label>名称<input name="name" maxlength="100" required value="${esc(row?.name??'')}"></label>`+
    (rule?categorySelect(state.categories,row?.category):
      `<div class="tag-cat-row">${categorySelect(state.categories,row?.category,false,'默认分类')}<label>配色<input type="color" name="colorHex" value="${row?.colorHex??category(row?.category)?.colorHex??'#7fb069'}"></label></div>`)+
    (rule?`<label>重复方式<select name="pattern">${Object.entries(patterns).map(([v,n])=>`<option value="${v}" ${row?.pattern===v?'selected':''}>${n}</option>`).join('')}</select></label>
    <label id="ruleParam"><span></span><input name="param" value="${esc(row?.param??'')}"></label>
    <label>生效日期<input type="date" name="since" required value="${row?.since??dateKey(wall(Date.now(),sourceZone))}"></label>
    <label>时段 · ${esc(row?.zone??sourceZone)}</label><div id="times"></div>
    <button class="link" type="button" id="addTime">＋ 添加时段</button>
    ${tagChecks(row)}<label class="finish-timer"><input type="checkbox" name="enabled" ${row?.enabled===false?'':'checked'}>自动生成</label>
    <p class="hint">每周五生成下周计划。规则变更用于下一批，已排期的计划可在详情中选择「本次及以后」。</p>`:'')
  edit((row?'编辑':'新建')+(rule?'重复待办':'标签'),html,f=>{
    const op={type:rule?'routine':'tag',id:row?.id??crypto.randomUUID(),name:f.name,category:f.category}
    if(!rule)op.colorHex=f.colorHex
    if(rule){
      const data=new FormData($('#form')),ends=data.getAll('to')
      Object.assign(op,{times:data.getAll('from').map((a,i)=>a+'-'+ends[i]),enabled:!!f.enabled,tagIds:data.getAll('tagId'),
        since:f.since,pattern:f.pattern,param:f.pattern==='daily'?'':f.param.trim().replaceAll('，',','),zone:row?.zone??sourceZone,notes:row?.notes??''})
    }
    return op
  })
  if(!rule)return
  const picker=$('#fields select[name=pattern]')
  picker.onchange=()=>{
    $('#ruleParam span').textContent=prompts[picker.value]
    $('#ruleParam').hidden=picker.value==='daily'
  }
  picker.onchange()
  function add(t){
    const div=document.createElement('div')
    div.className='row'
    div.innerHTML=`<input type="time" aria-label="开始" name="from" required value="${t.slice(0,5)}"> – <input type="time" aria-label="结束" name="to" required value="${t.slice(6)}"><button type="button" aria-label="移除时段">×</button>`
    timeRail(div)
  }
  ;(row?.times??['08:00-08:30']).forEach(add)
  $('#addTime').onclick=()=>add('09:00-09:30')
}
function timeRail(div){
  const [a,b]=div.querySelectorAll('input')
  const rail=document.createElement('div')
  rail.className='time-rail'
  rail.hidden=true
  rail.innerHTML=`<div class="rail-track"><div class="rail-bar"><i data-edge="start"></i><i data-edge="end"></i></div></div><div class="rail-labels"></div>`
  const track=rail.firstChild,bar=track.firstChild
  const toggle=document.createElement('button')
  toggle.type='button'
  toggle.className='link'
  toggle.textContent='显示时间轴'
  const wrap=document.createElement('div')
  wrap.append(div,toggle,rail)
  $('#times').append(wrap)
  div.querySelector('button').onclick=()=>wrap.remove()
  const clock=n=>new Date(((n%1440+1440)%1440)*60000).toISOString().slice(11,16)
  let origin,span,drag
  function paint(){
    const start=a.valueAsNumber/60000
    const length=(b.valueAsNumber/60000-start+1440)%1440
    if(!length){bar.hidden=true;return}
    bar.hidden=false
    if(!drag){
      span=Math.max(240,Math.ceil(length/60)*60+120)
      origin=Math.floor((start-(span-length)/2)/30)*30
      rail.lastChild.innerHTML=[0,1,2,3,4].map(i=>'<span>'+clock(origin+i*span/4)+'</span>').join('')
    }
    const x=drag?.start??start
    bar.style.left=(x-origin)*100/span+'%'
    bar.style.width=length*100/span+'%'
  }
  toggle.onclick=()=>{
    rail.hidden=!rail.hidden
    toggle.textContent=rail.hidden?'显示时间轴':'收起时间轴'
    paint()
  }
  div.oninput=paint
  bar.onpointerdown=e=>{
    if(!e.isPrimary||e.button!==0)return
    const from=a.valueAsNumber/60000
    drag={x:e.clientX,edge:e.target.dataset.edge,from,to:from+(b.valueAsNumber/60000-from+1440)%1440}
    bar.setPointerCapture(e.pointerId)
  }
  bar.onpointermove=e=>{
    if(!drag||!bar.hasPointerCapture(e.pointerId))return
    const step=controls.getStep()
    const delta=Math.round((e.clientX-drag.x)*span/track.clientWidth/step)*step
    let {from,to,edge}=drag
    if(edge==='start')from=Math.max(origin,to-1439,Math.min(to-1,from+delta))
    else if(edge==='end')to=Math.min(origin+span,from+1439,Math.max(from+1,to+delta))
    else{
      const shift=Math.max(origin-from,Math.min(origin+span-to,delta))
      from+=shift;to+=shift
    }
    drag.start=from
    a.value=clock(from);b.value=clock(to)
    paint()
  }
  bar.onlostpointercapture=()=>{drag=null;paint()}
}
function repeatScope(){
  const value=localStorage.getItem(prefKey('repeatScope'))
  return ['all','ask'].includes(value)?value:'one'
}
function askSeries(op,submit){
  const old=state.todos.find(r=>r.id===op.id)
  if(!old?.occurrence || old.exception || !['replan','movePlan','seriesPlan','reclassify'].includes(op.type) ||
    op.following!==undefined || (op.routine!==undefined && op.routine!==old.routine))return false
  const scope=repeatScope()
  if(scope==='one')return false
  if(scope==='all'){
    submit({...op,following:true,allOccurrences:true})
    return true
  }
  const modal=$('#seriesScope')
  modal.onclick=e=>{
    const b=e.target.closest('button')
    if(!b)return
    modal.close()
    if(b.value)submit({...op,following:b.value==='future'})
  }
  modal.showModal()
  return true
}

$('#manageRules').onclick=()=>{selectView('catalog');window.scrollTo(0,0);draw()}
const dialog=$('#dialog')
for(const modal of document.querySelectorAll('dialog:not(#login)')){
  function outside(e){
    const rect=modal.getBoundingClientRect()
    return e.target===modal && (e.clientX<rect.left || e.clientX>rect.right || e.clientY<rect.top || e.clientY>rect.bottom)
  }
  let startedOutside=false
  modal.addEventListener('pointerdown',e=>{startedOutside=outside(e)})
  modal.addEventListener('click',e=>{
    if(startedOutside && outside(e)) modal.close()
    startedOutside=false
  })
}
dialog.addEventListener('click',e=>{
  const picker=dialog.querySelector('.category-picker[open]')
  if(!picker) return
  const option=e.target.closest('[data-option]')
  if(option){
    const summary=picker.querySelector('summary')
    $('#fields [name=category]').value=option.dataset.option
    $('#fields [name=category]').dispatchEvent(new Event('change'))
    summary.style.cssText=option.style.cssText
    summary.querySelector('span').textContent=option.textContent
    for(const b of picker.querySelectorAll('button')) b.setAttribute('aria-pressed',b===option)
    picker.open=false
    summary.focus({preventScroll:true})
  }else if(!picker.contains(e.target)) picker.open=false
})
dialog.addEventListener('cancel',e=>{
  const picker=dialog.querySelector('.category-picker[open]')
  if(picker){
    e.preventDefault()
    picker.open=false
    picker.querySelector('summary').focus()
    return
  }
  const projectList=dialog.querySelector('.project-list:not([hidden])')
  if(projectList){
    e.preventDefault()
    projectList.hidden=true
    const search=dialog.querySelector('.project-field input[type=search]')
    search.value=search.dataset.selected??''
    search.setAttribute('aria-expanded','false')
    search.focus({preventScroll:true})
  }
})
function edit(title,html,handler,remove,association) {
  const version=state.version
  $('#form h2').textContent=title
  $('#save').textContent='保存'
  $('#formError').textContent=''
  const linked=association!==undefined
  const original=association
  $('#fields').innerHTML=html
  if(linked && $('#fields [name=done]') && $('#fields [name=category]')){
    // Searchable 作品 / 项目 picker: the project list is long, so a native
    // select is hard to scan. Typing filters by name (every word must
    // match); the chosen id rides in the hidden projectId field, and
    // leaving it on 不指定 keeps the existing Notion relation, as before.
    const cat=$('#fields [name=category]')
    const field=document.createElement('div')
    field.className='project-field'
    field.hidden=true
    const hidden=document.createElement('input')
    hidden.type='hidden';hidden.name='projectId'
    const search=document.createElement('input')
    search.type='search';search.placeholder='搜索作品 / 项目'
    search.setAttribute('aria-label','搜索作品 / 项目')
    search.setAttribute('role','combobox');search.setAttribute('aria-expanded','false')
    search.autocomplete='off'
    const list=document.createElement('div')
    list.className='project-list';list.setAttribute('role','listbox');list.hidden=true
    field.append('作品 / 项目',hidden,search,list)
    $('#fields [name=notes]').closest('label').after(field)
    let projects=[],selectedName='',active=-1
    const all=()=>[{id:'',name:'不指定 · 保留已有关系'},...projects]
    const matches=()=>{
      const terms=search.value.trim().toLowerCase().split(/\s+/).filter(Boolean)
      return all().filter(p=>terms.every(t=>p.name.toLowerCase().includes(t)))
    }
    function render(){
      const items=matches()
      if(active>=items.length)active=items.length-1
      list.replaceChildren(...items.map((p,i)=>{
        const b=document.createElement('button')
        b.type='button';b.setAttribute('role','option')
        b.setAttribute('aria-selected',String(hidden.value===p.id))
        b.classList.toggle('active',i===active)
        b.textContent=(hidden.value===p.id?'✓ ':'')+p.name
        b.onmousedown=e=>e.preventDefault() // keep focus so blur does not close first
        b.onclick=()=>choose(p)
        return b
      }))
      if(!items.length){
        const empty=document.createElement('div')
        empty.className='project-empty';empty.textContent='没有匹配的作品 / 项目'
        list.append(empty)
      }
    }
    function open(){list.hidden=false;search.setAttribute('aria-expanded','true');render()}
    function close(restore=true){
      list.hidden=true;search.setAttribute('aria-expanded','false');active=-1
      if(restore)search.value=selectedName
    }
    function choose(p){
      hidden.value=p.id
      selectedName=p.id?p.name:''
      search.dataset.selected=selectedName
      search.value=selectedName
      close()
    }
    search.onfocus=()=>{search.select();open()}
    search.onclick=open
    search.oninput=()=>{active=matches().length?0:-1;open()}
    search.onblur=()=>close()
    search.onkeydown=e=>{
      if(e.isComposing)return
      const items=matches()
      if(e.key==='ArrowDown'||e.key==='ArrowUp'){
        e.preventDefault()
        if(list.hidden)open()
        active=Math.max(0,Math.min(items.length-1,active+(e.key==='ArrowDown'?1:-1)))
        render()
        list.children[active]?.scrollIntoView({block:'nearest'})
      }else if(e.key==='Enter'){
        e.preventDefault()
        if(!list.hidden && items[active>=0?active:0])choose(items[active>=0?active:0])
      }else if(e.key==='Escape' && !list.hidden){
        e.preventDefault();e.stopPropagation();close()
      }
    }
    request('notion').then(({routes})=>{
      if(!cat.isConnected)return
      cat.onchange=()=>{
        const route=routes?.find(r=>r.projectGroups?.[cat.value]?.length)
        field.hidden=!route
        hidden.value='';selectedName='';search.dataset.selected='';search.value='';close()
        projects=route?route.projectGroups[cat.value].map(id=>({id,name:route.projectNames?.[id]??id})):[]
      }
      cat.onchange()
    }).catch(()=>{}) // Offline edits keep the existing relation.
  }
  if(linked){
    $('#fields').insertAdjacentHTML('beforeend',linkFields(original))
    const repeat=$('#fields [name=repeat]')
    const routine=$('#fields [name=routine]')
    if(repeat && routine)repeat.closest('label').after(routine.closest('label'))
  }
  const selector=$('#fields [name=routine]')
  if(selector)for(const box of document.querySelectorAll('#fields [name=tagId]')){
    box.onchange=()=>{
      if(box.checked && !selector.value && document.querySelectorAll('#fields [name=tagId]:checked').length===1){
        const tag=state.tags.find(t=>t.id===box.value)
        $('#fields [data-option="'+tag.category+'"]')?.click()
      }
    }
  }
  if(selector)selector.onchange=()=>{
    const r=state.routines.find(x=>x.id===selector.value)
    if(!r)return
    $('#fields [data-option="'+r.category+'"]')?.click()
    for(const box of document.querySelectorAll('#fields [name=tagId]'))if(r.tagIds.includes(box.value))box.checked=true
    const list=$("#fields .tag-list")
    if(list)list.scrollLeft=0
  }
  $('#remove').hidden=!remove
  async function commit(command) {
    try {
      if(askSeries(command,commit))return
      if(command.ranges){
        if(version!==state.version) throw Error('记录已更新，请重新打开详情')
        command=prepareBlocks(command,commit)
        if(!command) return
      }
      if(['add','edit'].includes(command.type) && command.endTs>Date.now()+60000)
        throw new Error('实际时间不能在未来，请在计划栏安排')
      $('#save').disabled=true
      await client.send(command,version)
      dialog.close()
    } catch(e) {$('#formError').textContent=e.message}
    finally {$('#save').disabled=false}
  }
  $('#remove').onclick=()=>{if(confirm('确定删除这条记录？')) commit({type:'delete',id:remove})}
  $('#form').onsubmit=e=>{
    e.preventDefault()
    try {
      const values=Object.fromEntries(new FormData(e.target))
      const op=handler(values)
      if(values.projectId)op.projectId=values.projectId
      if(selector){
        const links=readLinks(e.target)
        if(links.routine || original?.routine)op.routine=links.routine
        if(links.tagIds.length || original?.tagIds?.length)op.tagIds=links.tagIds
      }
      commit(op)
    }
    catch(err){$('#formError').textContent=err.message}
  }
  const note=$('#fields textarea[name=notes]')
  const block=note && $('#fields .category-picker')
  const quiet=block && $('#panel :is(.daily,.weekly,.ledger)[data-tool=edit]') && matchMedia('(pointer:coarse)').matches
  if(quiet){
    $('#form h2').tabIndex=-1
    $('#form h2').autofocus=true
  }else if(note && ((block && (remove || $('#fields .finish-timer'))) || !$('#fields input:not([type=hidden])'))) note.autofocus=true
  dialog.showModal()
  if(note){
    const fitNote=()=>{
      note.style.height='auto'
      note.style.height=(note.scrollHeight+note.offsetHeight-note.clientHeight)+'px'
    }
    fitNote()
    note.addEventListener('input',fitNote)
  }
  $('#form h2').autofocus=false
  if(note?.autofocus){
    note.focus()
    note.setSelectionRange(note.value.length,note.value.length)
  }
  return commit
}
function mergeActions(row,planned,commitMerge){
  const rows=planned?state.todos:state.entries
  const bar=document.createElement('div')
  bar.className='merge-actions'
  const original=new URLSearchParams(new FormData($('#form'))).toString()
  neighbors(rows,row.id).forEach((other,i)=>{
    if(!other?.endTs) return
    const direction=i?'下一条':'上一条'
    const button=document.createElement('button')
    button.type='button'
    button.className='link'
    button.textContent='合并'+direction
    button.onclick=()=>{
      if(new URLSearchParams(new FormData($('#form'))).toString()!==original){
        $('#formError').textContent='请先保存修改，再合并。'
        return
      }
      const modal=$('#mergeDialog')
      const start=Math.min(row.startTs,other.startTs),end=Math.max(row.endTs,other.endTs)
      const gap=end-start-(row.endTs-row.startTs)-(other.endTs-other.startTs)
      const format=t=>stamp(t,true).replace('T',' ')
      $('#mergeRange').textContent=format(start)+' 至 '+format(end)+(gap>0?'，包含空档 '+duration(gap):'')
      $('#mergeHint').textContent=(planned?'保留主计划的名称、分类和完成状态':'保留主记录的分类')+'，合并两条备注。'+(planned?'':'已同步的 Notion 页面不会自动删除。')
      const choices=[row,other].map((main,index)=>{
        const choice=document.createElement('button')
        choice.textContent='以'+(index?direction:'本条')+'为主 · '+(planned?main.text:category(main.category).name)+' '+stamp(main.startTs)+'–'+stamp(main.endTs)
        choice.style.cssText=colors(category(main.category))
        choice.onclick=()=>{
          modal.close()
          commitMerge({type:planned?'mergePlan':'merge',id:main.id,other:index?row.id:other.id})
        }
        return choice
      })
      $('#mergeChoices').replaceChildren(...choices)
      modal.showModal()
    }
    bar.append(button)
  })
  if(bar.childElementCount) $('#fields').append(bar)
}
function prepareBlocks({ranges,...command},commit){
  const planned=['plan','replan'].includes(command.type)
  const editing=['edit','replan'].includes(command.type)
  const records=planned?state.todos:state.entries
  if(!planned && ranges.at(-1)[1]>Date.now()+60000) throw Error('实际记录不能在未来，请减少次数、向前补录或改用计划')
  const items=ranges.map(([a,b])=>({a,b,...availability(records,command.id,a,b)}))
  const conflicts=items.filter(x=>x.hits.length)
  if(!conflicts.length && items.length===1) return command
  if(planned && editing && items.length===1){
    const old=records.find(r=>r.id===command.id)
    if(old?.startTs===command.startTs && old.endTs===command.endTs)return {...command,stack:true}
  }
  if(command.type==='editRunning'){
    const [{a,b,hits,gaps}]=items
    const live=command.endTs===null
    const choices=live?gaps.filter(([,to])=>to===b):gaps
    const fmt=t=>stamp(t,true).replace('T',' ')
    const range=([from,to])=>fmt(from)+' — '+(live?'现在':fmt(to))
    askOverlap(range([a,b])+'，与 '+hits.length+' 个时间块重叠。',
      choices.map(range),choices.length?i=>commit({...command,startTs:choices[i][0],endTs:live?null:choices[i][1]}):null,
      ()=>commit({...command,overwrite:true}))
    return
  }
  function batch(selected,overwrite){
    const slots=selected.map(({a,b,id})=>[id,a,b,crypto.randomUUID()])
    const extraSplits=planned && overwrite?conflicts.flatMap(x=>x.hits.slice(1).map(()=>crypto.randomUUID())):[]
    return {...command,extraSplits,type:planned?'seriesPlan':'series',editing,overwrite,slots,endTs:slots.at(-1)[2]}
  }
  for(const item of items) item.id=item.a===command.startTs?command.id:crypto.randomUUID()
  if(!conflicts.length) return batch(items,false)
  const live=conflicts.some(x=>x.hits.some(r=>!r.endTs))
  const warning=live?' 覆盖后，当前计时从覆盖结束处继续。':''
  const fmt=t=>stamp(t,true).replace('T',' ')
  const stack=planned?()=>commit({...batch(items,false),stack:true}):null
  const replace=()=>commit(batch(items,true))
  if(items.length===1){
    const [{a,b,hits,gaps}]=items
    askOverlap(`${fmt(a)} 至 ${fmt(b)}，与 ${hits.length} 个${planned?'计划':'时间块'}重叠。${warning}`,
      gaps.map(([from,to])=>fmt(from)+' — '+fmt(to)),
      gaps.length?i=>commit(batch([{id:command.id,a:gaps[i][0],b:gaps[i][1]}],false)):null,replace,undefined,stack)
  }else{
    const free=items.filter(x=>x.gaps.length).map(item=>{
      const [a,b]=item.gaps.reduce((best,g)=>g[1]-g[0]>best[1]-best[0]?g:best)
      return {...item,a,b}
    })
    const canUse=free.length && (!editing || free.some(x=>x.id===command.id))
    if(canUse && !editing && !free.some(x=>x.id===command.id)) free[0].id=command.id
    const dates=conflicts.slice(0,4).map(x=>ymd(x.a)).join('、')+(conflicts.length>4?' 等':'')
    const hint=canUse?`仅用空白会保留每次最长的空档，写入 ${free.length} 条，跳过 ${items.length-free.length} 条。`:'原时段没有可用空白。'
    askOverlap(`共 ${items.length} 次，${dates} 有 ${conflicts.length} 次重叠。${hint}${warning}`,[],
      canUse?()=>commit(batch(free,false)):null,replace,'仅用每次最长空档',stack)
  }
}
function editEntry(row,slot,planned=false) {
  const now=Date.now()
  const end=slot?.end ?? row?.endTs ?? (planned?parseClock(ymd(row?.date??day)+'T10:00'):day===dayStart(now)?(running?.startTs??now):parseClock(ymd(day)+'T10:00'))
  const start=slot?.start??row?.startTs??end-1800000
  function endpoint(key,label,value){
    const [date,time]=stamp(value,true).split('T')
    return `<div><label>${label}<input required type="date" name="${key}Date" value="${date}"></label>
      <input required aria-label="${label}时间" type="time" name="${key}" step="1" value="${time}"></div>`
  }
  const parse=(v,original)=>original && Date.parse(stamp(original,true)+'Z')===Date.parse(v+'Z')?original:parseClock(v)
  if(!planned && row && !row.endTs){
    edit('编辑计时中的时间块',`${categorySelect(state.categories,row.category)}${noteField(row)}
      <div class="time-pair">${endpoint('start','开始',row.startTs)}${endpoint('end','结束',now)}</div>
      <label class="finish-timer"><input type="checkbox" name="finish">指定结束时间并停止计时</label>
      <div class="hint">默认继续计时。修改会应用到整段记录，包括跨天部分。</div>`,f=>{
        const at=Date.now()
        const startTs=parse(f.startDate+'T'+f.start,row.startTs)
        const endTs=f.finish?parse(f.endDate+'T'+f.end):null
        if(startTs>at || endTs>at) throw Error('实际时间不能在未来')
        if(endTs!==null && endTs<=startTs) throw Error('结束时间必须晚于开始时间')
        return {type:'editRunning',id:row.id,category:f.category,notes:f.notes,startTs,endTs,at,
          ranges:[[startTs,endTs??at]],splitId:crypto.randomUUID()}
      },null,row)
    const {finish,endDate,end:endTime}=$('#form').elements
    finish.onchange=()=>{
      endDate.disabled=endTime.disabled=!finish.checked
      if(finish.checked){
        const [date,time]=stamp(Date.now(),true).split('T')
        endDate.value=date
        endTime.value=time
      }
      $('#save').textContent=finish.checked?'保存并停止':'保存'
    }
    finish.onchange()
    return
  }
  const fields=`${categorySelect(state.categories,row?.category)}${noteField(row)}
    <div class="time-pair">${endpoint('start','开始',start)}${endpoint('end','结束',end)}</div>
    ${planned?completionField(row):''}
    <div class="repeat-row"><label>重复<select name="repeat">
      <option value="">不重复</option><option value="daily">每天</option><option value="weekday">工作日（周一至五）</option>
      <option value="weekly">每周</option><option value="monthly">每月</option>
    </select></label>
    <label hidden>次数（含本次）<input type="number" inputmode="numeric" name="count" value="7" min="2" max="90" disabled></label>
    <label hidden>方向<select name="direction"><option value="1">向后排</option><option value="-1" ${planned?'':'selected'}>向前补</option></select></label></div>
    <div class="hint" id="repeatPreview" aria-live="polite" hidden></div>`
  const title=planned?(row?(row.startTs?(row.exception?'编辑计划 · 仅这一次':'编辑计划'):'安排待办'):'新建计划'):(row?'编辑时间块':'补录时间')
  function ranges(f){
    return repeatRanges(parse(f.startDate+'T'+f.start,row?.startTs),parse(f.endDate+'T'+f.end,row?.endTs),
      f.repeat,Number(f.count),Number(f.direction))
  }
  const commitMerge=edit(title,fields,f=>{
    const dates=ranges(f)
    const [startTs,endTs]=Number(f.direction)<0?dates.at(-1):dates[0]
    // Preserve custom task and Notion titles when editing a scheduled plan.
    const text=planned && row?.text && row.text!==category(row.category)?.name ? row.text : category(f.category).name
    return {type:planned?(row?'replan':'plan'):(row?'edit':'add'),id:row?.id??crypto.randomUUID(),
      startTs,endTs,category:f.category,notes:f.notes,ranges:dates,...(planned?{text,done:!!f.done}:{})}
  },row?.startTs?row.id:null,row??null)
  const form=$('#form'),preview=$('#repeatPreview')
  if(planned && row){
    const picker=form.querySelector('.category-picker')
    const wrap=document.createElement('div')
    wrap.className='category-play-row'
    picker.before(wrap)
    wrap.append(picker)
    const play=document.createElement('button')
    play.type='button'
    play.className='plan-play'
    const timing=running?.linkedTodoIds?.includes(row.id)
    play.innerHTML=icon(timing?'clock':'play')
    play.title=play.ariaLabel=timing?'该待办正在计时':'开始计时并关联此待办'
    play.disabled=!!timing
    play.onclick=()=>{
      const category=form.elements.category.value
      if(!category)return message(new Error('请先选择分类'))
      dialog.close()
      send({type:'start',id:crypto.randomUUID(),category,todoId:row.id,at:Date.now(),
        target:running?.id??null,linkOverrides:true,linkNotes:form.elements.notes.value,
        linkTagIds:new FormData(form).getAll('tagId'),linkRoutine:form.elements.routine?.value||null})
    }
    wrap.append(play)
  }
  function previewDates(){
    const enabled=!!form.elements.repeat.value
    for(const control of [form.elements.count,form.elements.direction]) control.parentElement.hidden=!enabled
    form.elements.count.disabled=!enabled
    preview.hidden=!enabled
    $('#formError').textContent=''
    if(!enabled) return
    try{
      const dates=ranges(Object.fromEntries(new FormData(form)))
      const future=!planned && dates.at(-1)[1]>Date.now()+60000
      preview.classList.toggle('invalid',future)
      preview.textContent=`${ymd(dates[0][0])} 至 ${ymd(dates.at(-1)[0])} · 共 ${dates.length} 次，含本次。`+
        (future?'实际记录不能在未来。':'各次可独立编辑，保存后可整批撤销。')
    }catch(err){preview.classList.add('invalid');preview.textContent=err.message}
  }
  for(const el of form.querySelectorAll('.repeat-row select,.repeat-row input,.time-pair input')) el.oninput=previewDates
  if(row?.endTs) mergeActions(row,planned,commitMerge)
  if(row) notionPages(row)
  if(planned && row?.startTs) {
    const convert=document.createElement('button')
    convert.type='button'
    convert.className='link'
    convert.textContent='移回普通待办'
    convert.onclick=()=>{dialog.close();editTask(row)}
    $('#fields').append(convert)
  }
}
function send(op) { if(askSeries(op,send))return; client.send(op,state.version).catch(e=>{message(e);draw()}) }
const chooser=$('#chooseDialog')
function startCategory(category,todoId){
  send({type:'start',id:crypto.randomUUID(),category,todoId,at:Date.now(),target:running?.id??null})
}
function chooseCategory(todoId){
  const choices=chooser.querySelector('.choices')
  choices.innerHTML=$('#categories').innerHTML
  if(todoId)for(const button of choices.querySelectorAll('button:disabled'))button.disabled=false
  choices.onclick=e=>{
    const id=e.target.closest('[data-cat]')?.dataset.cat
    if(!id)return
    chooser.close()
    startCategory(id,todoId)
  }
  chooser.showModal()
}
$('#choose').onclick=()=>chooseCategory()
chooser.querySelector('.heading button').onclick=()=>chooser.close()
$('#categories').onclick=e=>{
  const id=e.target.closest('[data-cat]')?.dataset.cat
  if(id)startCategory(id)
}
$('#stop').onclick=()=>send({type:'stop',target:running.id,at:Date.now()})
$('#runningNote').onclick=()=>{if(running)chooseCategory()}
$('#running').onclick=()=>{
  if(!running || inlineNote) return
  if(document.body.classList.contains('slim-clock')||document.body.classList.contains('fit')) editNote(running.id)
  else editRunningInline()
}
function editRunningInline(){
  const id=running.id,original=running.notes??'',box=$('#running')
  const input=document.createElement('textarea')
  input.name='notes';input.maxLength=10000;input.placeholder='添加备注'
  input.setAttribute('aria-label','备注');input.value=original
  box.replaceChildren(input)
  inlineNote=box
  const fit=()=>{input.style.height='auto';input.style.height=Math.min(input.scrollHeight,innerHeight*0.5)+'px'}
  fit();input.oninput=fit
  let done=false
  const finish=async save=>{
    if(done)return;done=true
    const value=input.value;inlineNote=null
    if(save && value!==original){
      try{await client.send({type:'note',id,notes:value},state.version)}
      catch(err){message(err)}
    }
    draw()
  }
  input.onblur=()=>finish(true)
  input.onkeydown=e=>{
    if(e.isComposing)return
    if(e.key==='Escape'){e.preventDefault();input.onblur=null;finish(false)}
    if(e.key==='Enter'&&(e.metaKey||e.ctrlKey)){e.preventDefault();input.blur()}
  }
  input.focus({preventScroll:true})
  input.setSelectionRange(input.value.length,input.value.length)
}
$('#runningTitle').onclick=()=>editRunningTitle()
// Blank space on the timer card (padding, elapsed time, start time, gaps
// between buttons) opens the running block's detail editor. The note text
// keeps its inline edit and the buttons keep their own actions. Remember
// whether an inline note edit was open at pointerdown, so the click that
// blurs/saves it does not also pop the detail dialog open.
let timerPointerInline=false
$('.timer').addEventListener('pointerdown',()=>{timerPointerInline=!!inlineNote})
$('.timer').onclick=e=>{
  if(!running || inlineNote || timerPointerInline) return
  if(e.target.closest('button,textarea,input,select,a,label,#running,#runningTitle')) return
  if(getSelection()?.toString()) return
  editEntry(running)
}
$('#cancel').onclick=()=>dialog.close()
function editCategory(row){
  edit(row?'编辑分类':'新建分类',`<label>名称<input required maxlength="24" name="name" value="${esc(row?.name??'')}"></label>
    <label>颜色<input name="colorHex" type="color" value="${row?.colorHex??'#127960'}"></label>`,
    f=>({type:row?'editCategory':'category',id:row?.id??crypto.randomUUID(),...f}))
}
$('#addCategory').onclick=()=>editCategory()
$('#swatches').onclick=e=>{
  const b=e.target.closest('[data-category-edit]')
  if(b) editCategory(category(b.dataset.categoryEdit))
}
function setMode(next) {
  window.scrollTo(0,0)
  mode=next
  if(mode==='list') document.body.classList.remove('focus-grid')
  draw()
}
$('#modes').onclick=e=>{
  const b=e.target.closest('[data-mode]')
  if(b) setMode(b.dataset.mode)
}
$('#views').onclick=e=>{
  const b=e.target.closest('[data-view]')
  if(!b) return
  document.body.classList.remove('focus-grid')
  window.scrollTo(0,0)
  selected[tab]=b.dataset.view
  draw()
}
function focusGrid() {
  document.body.classList.toggle('focus-grid')
  window.scrollTo(0,0)
  draw()
  $('#expand')?.focus({preventScroll:true})
}
document.addEventListener('keydown',e=>{
  if(e.key==='Enter' && (e.metaKey || e.ctrlKey) && !e.isComposing &&
     e.target.matches('#dialog[open] #fields textarea[name=notes]')){
    e.preventDefault()
    if(!e.repeat && !$('#save').disabled && !$('dialog[open]:not(#dialog)'))
      $('#form').requestSubmit($('#save'))
    return
  }
  const character=/^Digit[0-9]$/.test(e.code)?e.code.slice(-1):e.key
  if(!e.defaultPrevented && !e.repeat && !e.isComposing && !e.ctrlKey && !e.metaKey && !e.altKey &&
     /^[a-z0-9]$/i.test(character) && !e.target.isContentEditable &&
     !e.target.closest('input, textarea, select, [role=textbox]') && !$('dialog[open]') && !controls.busy()){
    const key=(e.shiftKey?'Shift+':'')+character.toUpperCase()
    const id=Object.keys(modeKeys).find(mode=>modeKeys[mode]===key)
    const button=id && $('#panel button[data-tool='+id+']')
    if(button?.getClientRects().length){
      e.preventDefault()
      button.click()
      return
    }
  }
  if(e.key==='Escape' && controls.selected() && !dialog.open) return controls.cancel()
  if(e.key==='Escape' && !$('dialog[open]') && document.body.classList.contains('focus-grid')) focusGrid()
})
function fillSlot(lane,x) {
  const box=lane.getBoundingClientRect()
  const at=Number(lane.dataset.slot)
  const minute=Math.floor(60*((x-box.left)/box.width-Number(lane.dataset.offset)))
  const clicked=at+Math.max(0,minute)*60000
  const planned=lane.dataset.type==='plan'
  const records=planned?state.todos.filter(t=>t.startTs):state.entries
  const start=Math.max(at+Math.max(0,Math.floor(minute/15))*900000,
    ...records.filter(t=>t.endTs && t.endTs<=clicked).map(t=>t.endTs))
  const end=Math.min(start+900000,planned?Infinity:Date.now(),
    ...records.filter(t=>t.startTs>clicked).map(t=>t.startTs))
  if(end<=start) return message(new Error('未来的时间可以在计划栏安排'))
  editEntry(null,{start,end},planned)
}
$('#panel').onclick=e=>{
  if(controls.click(e)) return
  const b=e.target.closest('button')
  if(!b) {
    const lane=e.target.closest('[data-slot]')
    if(lane?.matches('.lane')) fillSlot(lane,e.clientX)
    return
  }
  if(b.dataset.playKind){
    const row=state[b.dataset.playKind].find(x=>x.id===b.dataset.id)
    if(row)send({type:'start',id:crypto.randomUUID(),category:row.category,tagIds:b.dataset.playKind==='tags'?[row.id]:row.tagIds,...(b.dataset.playKind==='routines'?{routine:row.id,notes:row.name}:{}),at:Date.now(),target:running?.id??null})
    return
  }
  if(b.id==='catalogMode'){linkCatalog=!linkCatalog;chosenRule=null;draw();return}
  if(b.id==='catalogSort')return sortCatalog()
  if(b.dataset.kind && b.closest('.catalog-grid'))return catalogClick(b.dataset)
  if(b.dataset.summaryId){
    const id=b.dataset.summaryId
    if(hiddenSummary.has(id)) hiddenSummary.delete(id)
    else hiddenSummary.add(id)
    saveSet('summary',hiddenSummary)
    draw()
    return
  }
  if(b.dataset.calendar){
    homeCalendar=b.dataset.calendar
    localStorage.setItem(prefKey('calendar'),homeCalendar)
    draw()
    return
  }
  if(tab==='home' && b.id==='expand'){
    selectView(homeCalendar==='compare'?'overlay':homeCalendar)
    window.scrollTo(0,0)
    draw()
    return
  }
  if(b.id==='expand') return focusGrid()
  if(b.dataset.shift) {day=jumpWeek(Number(b.dataset.shift));draw();return}
  if(b.dataset.pick) {
    day=Number(b.dataset.pick)
    if(tab==='home' && homeCalendar==='week'){
      selectView('grid')
      window.scrollTo(0,0)
      draw()
    }else if(tab==='day' && mode==='week') setMode('grid')
    else draw()
    return
  }
  if(b.hasAttribute('data-schedule')) return editEntry(null,null,true)
  if(b.dataset.startTask){
    const task=state.todos.find(t=>t.id===b.dataset.startTask)
    if(!task || running?.linkedTodoIds?.includes(task.id))return
    return task.category?startCategory(task.category,task.id):chooseCategory(task.id)
  }
  if(b.dataset.plan) return editEntry(state.todos.find(t=>t.id===b.dataset.plan),null,true)
  if(b.id==='newTask' || b.hasAttribute('data-quick-task')) return editTask()
  const d=b.dataset
  if(d.memo) return editTask(state.todos.find(t=>t.id===d.memo))
  if(d.taskscope){taskScope=d.taskscope;visibleDays=31;draw();return}
  if(d.newOn) return editTask(null,Number(d.newOn))
  if('moreDays' in d){visibleDays+=31;draw();return}
  if('recompute' in d){draw();return}
  if(d.scope){localStorage.setItem(prefKey('lastScope'),d.scope);options.scope=d.scope;options.hidden=loadSet(hiddenKey());draw();return}
  if(d.order){options.order[options.scope]=d.order;draw();return}
  if(d.hide){
    if(options.hidden.has(d.hide)) options.hidden.delete(d.hide)
    else options.hidden.add(d.hide)
    saveSet(hiddenKey(),options.hidden)
    draw()
    return
  }
  if('goal' in d) return editGoal(edit,state,d.goal)
  if(b.id==='allocateDial'){
    if(!e.detail) return editAllocation(edit,state,'')
    const rect=b.getBoundingClientRect()
    const angle=Math.atan2(e.clientX-rect.left-rect.width/2,rect.top+rect.height/2-e.clientY)
    const minute=Math.floor((angle*720/Math.PI+1440)%1440)
    const row=state.allocations?.find(a=>minute>=a.startMin && minute<a.endMin)
    return editAllocation(edit,state,row?.id??'',minute)
  }
  if('allocate' in d) return editAllocation(edit,state,d.allocate)
  if(d.metric){options.metric=d.metric;draw();return}
  if(d.goalrange){options.goalRange=Number(d.goalrange);localStorage.setItem(preference+':goalRange',d.goalrange);draw();return}
  if(d.goalpick){
    const [id,date]=d.goalpick.split('|')
    const pick={id,date:Number(date)}
    options.goalPick=options.goalPick?.id===id&&options.goalPick.date===pick.date?null:pick
    draw();return
  }
  if('flip' in d){options.ascending=!options.ascending;draw();return}
  if(d.notemode){
    options.noteMode=d.notemode
    options.extra=0
    $('#panel').innerHTML=''
    draw()
    return
  }
  if(d.turn){
    const date=wall(day)
    if(options.noteMode==='month'){
      date.setUTCMonth(date.getUTCMonth()+Number(d.turn),1)
      day=instant(date)
    }else day=shiftDay(day,7*Number(d.turn))
    draw()
    return
  }
  if('more' in d){options.extra+=7;draw();return}
  if(d.summary) return editSummary(d.summary,state.summaries?.find(s=>s.kind===d.summary && dayStart(s.date)===day))
  if(d.note) return editNote(d.note)
  if(d.noteDay){
    day=dayStart(Number(d.noteDay))
    selectView('grid')
    draw()
    window.scrollTo(0,0)
    return
  }
  if(b.hasAttribute('data-add')) editEntry()
  if(b.dataset.entry && e.target.closest('[data-quick-note]')) return writeInline(b)
  if(b.dataset.entry) editEntry(state.entries.find(r=>r.id===b.dataset.entry))
  if(b.dataset.remove && confirm('确定删除待办？')) send({type:'delete',id:b.dataset.remove})
  if(b.dataset.date) { day=Number(b.dataset.date);draw() }
}
function editSummary(kind,row) {
  const date=wall(day)
  date.setUTCHours(kind==='morning'?8:22)
  edit(summaryNames[kind],`<label>${ymd(row?.date??day)}<textarea required name="notes" maxlength="10000" rows="6">${esc(row?.notes??'')}</textarea></label>`,
    f=>({type:'summary',id:row?.id??crypto.randomUUID(),kind,date:row?.date??instant(date),notes:f.notes}),row?.id)
}
let inlineNote
let noteWrites=Promise.resolve()
const drafts=new Map()
function writeInline(entry){
  const id=entry.dataset.entry
  const original=state.entries.find(r=>r.id===id)
  if(!original || inlineNote) return
  const card=document.createElement('div')
  card.className='entry writing'
  card.dataset.entry=id
  card.style.cssText=entry.style.cssText
  card.replaceChildren(...entry.children)
  const editor=document.createElement('div')
  editor.className='inline-note'
  editor.innerHTML=`<textarea name="notes" rows="2" maxlength="10000" aria-label="流水账备注" placeholder="添加备注"></textarea>
    <div class="note-actions"><button hidden type="button" class="note-discard">放弃修改</button><button type="button" class="note-save">保存</button></div>`
  const label=card.querySelector('[data-quick-note]')
  label.replaceWith(editor)
  entry.replaceWith(card)
  const input=editor.querySelector('textarea')
  const events=new AbortController(),{signal}=events
  const viewport=window.visualViewport
  const room=()=>viewport?.height??innerHeight
  function position(){
    if(signal.aborted || document.activeElement!==input) return
    const top=(viewport?.offsetTop??0)+$('header').getBoundingClientRect().height+18
    window.scrollBy({top:card.getBoundingClientRect().top-top,behavior:'instant'})
  }
  let manual=false
  function size(height){
    manual=true
    input.style.height=Math.max(56,Math.min(height,room()*0.65))+'px'
  }
  function fit(){
    if(manual) return
    input.style.height='auto'
    input.style.height=Math.max(56,Math.min(input.scrollHeight,room()*0.65))+'px'
  }
  input.oninput=fit
  let saving=false
  function save(next){
    if(saving) return
    saving=true
    const value=input.value
    const previous=drafts.get(id)
    const expected=previous?.failed?original.notes:previous?.value??original.notes
    // Keep focus changes inside the tap event so iOS retains its keyboard.
    if(next){
      events.abort()
      label.textContent=value||'添加备注'
      card.querySelector('.block b').hidden=!!value.trim()
      editor.replaceWith(label)
      entry.replaceChildren(...card.children)
      card.replaceWith(entry)
      inlineNote=null
      writeInline(next)
    }else input.readOnly=true
    const draft={value}
    drafts.set(id,draft)
    noteWrites=noteWrites.then(async()=>{
      if(value!==expected || previous?.failed){
        const current=state.entries.find(r=>r.id===id)
        if(!current || current.notes!==expected) throw Error('这条备注已在其他设备修改，请复制文字后放弃修改，再重新编辑。')
        await client.send({type:'note',id,notes:value},state.version)
      }
      if(drafts.get(id)===draft) drafts.delete(id)
      if(!next) close()
    }).catch(err=>{
      draft.failed=true
      message(err)
      if(next){label.textContent='未保存 · '+value;return}
      saving=false
      input.readOnly=false
      editor.querySelector('.note-discard').hidden=false
      input.focus()
    })
  }
  function close(){
    events.abort()
    drafts.delete(id)
    inlineNote=null
    draw()
  }
  inlineNote=editor
  document.addEventListener('click',e=>{
    if(editor.contains(e.target)) return
    // The first tap outside finishes writing without opening the entry details.
    if(!e.target.closest('nav button')){
      e.preventDefault()
      e.stopPropagation()
    }
    save(e.target.closest('[data-quick-note]')?.closest('button.entry'))
  },{capture:true,signal})
  editor.querySelector('.note-save').onclick=()=>save()
  editor.querySelector('.note-discard').onclick=close
  input.onkeydown=e=>{
    if(e.isComposing || saving) return
    if(e.key==='Escape'){e.preventDefault();close()}
    if(e.key==='Enter' && (e.metaKey||e.ctrlKey)){e.preventDefault();save()}
  }
  viewport?.addEventListener('resize',position,{signal})
  input.value=drafts.get(id)?.value??original.notes
  fit()
  input.focus({preventScroll:true})
  input.setSelectionRange(input.value.length,input.value.length)
  input.scrollTop=input.scrollHeight
  requestAnimationFrame(position)
}
function editRunningTitle() {
  if(!running || inlineNote) return
  const id=running.id, original=running.notes??'', fallback=category(running.category)?.name??''
  const box=$('#runningTitle')
  const input=document.createElement('textarea')
  input.name='notes'; input.maxLength=10000; input.placeholder='添加备注'
  input.setAttribute('aria-label','备注')
  input.value=original
  box.replaceChildren(input)
  inlineNote=box
  const fit=()=>{input.style.height='auto';input.style.height=Math.min(input.scrollHeight,innerHeight*0.4)+'px'}
  fit()
  input.oninput=fit
  let done=false
  const finish=async save=>{
    if(done) return
    done=true
    const value=input.value
    inlineNote=null
    box.textContent=(save?value:original).trim()||fallback
    if(save && value!==original){
      try{ await client.send({type:'note',id,notes:value},state.version) }
      catch(err){ message(err) }
    }
    draw()
  }
  input.onblur=()=>finish(true)
  input.onkeydown=e=>{
    if(e.isComposing) return
    if(e.key==='Escape'){e.preventDefault();input.onblur=null;finish(false)}
    if(e.key==='Enter' && (e.metaKey||e.ctrlKey)){e.preventDefault();input.blur()}
  }
  input.focus({preventScroll:true})
  input.setSelectionRange(input.value.length,input.value.length)
}
function editNote(id) {
  const summary=state.summaries?.find(s=>s.id===id)
  if(summary) return editSummary(summary.kind,summary)
  const row=state.entries.find(e=>e.id===id)
  edit('编辑备注',`<label>备注<textarea name="notes" maxlength="10000" rows="9">${esc(row.notes)}</textarea></label>`,
    f=>({type:'note',id,notes:f.notes}))
}
window.addEventListener('scroll',()=>{
  const more=$('#noteFeed [data-more]')
  if(more && window.scrollY>0 && more.getBoundingClientRect().top<=innerHeight) more.click()
},{passive:true})
$('#panel').oninput=e=>{
  if(e.target.id!=='searchNotes') return
  options.search=e.target.value
  options.extra=0
  $('#noteFeed').innerHTML=noteFeed(state,day,options)
}
$('#panel').onchange=e=>{
  const {id,value}=e.target
  if(id==='repeatScope'){
    localStorage.setItem(prefKey('repeatScope'),value)
    return
  }
  if(id==='memoRange'){
    options.noteRange=value
    options.extra=0
    if(value==='custom'){
      options.since=shiftDay(day,-6)
      options.until=day
    }
    $('#panel').innerHTML=''
    return draw()
  }
  if(id==='since'||id==='until'){
    if(!value){e.target.value=ymd(options[id]);return}
    options[id]=parseClock(value+'T00:00')
    if(options.since>options.until){
      const other=id==='since'?'until':'since'
      options[other]=options[id]
      $('#'+other).value=value
    }
    return draw()
  }
  const filter=e.target.dataset.statFilter
  if(filter==='dimension' || filter==='period'){
    options[filter]=e.target.value
    localStorage.setItem(prefKey(filter),e.target.value)
    options.hidden=loadSet(hiddenKey())
    draw()
    $('#panel [data-stat-filter="'+filter+'"]')?.focus({preventScroll:true})
    return
  }
  const bound=e.target.dataset.bound
  if(bound && e.target.value){
    options[bound]=e.target.value
    localStorage.setItem(prefKey(bound),e.target.value)
    draw()
    return
  }
  if(['hourFrom','hourUntil','weekKind'].includes(id)){
    const n=Number(e.target.value)
    if(id==='weekKind')weekWindow.kind=e.target.value
    if(id==='hourFrom'){weekWindow.from=n;weekWindow.until=Math.max(n+1,weekWindow.until)}
    if(id==='hourUntil'){weekWindow.until=n;weekWindow.from=Math.min(n-1,weekWindow.from)}
    localStorage.setItem(prefKey('weekWindow'),JSON.stringify(weekWindow))
    controls.cancel()
    draw()
    return
  }
  if(e.target.id==='daysCount'){
    const count=e.target.valueAsNumber
    if(Number.isSafeInteger(count) && count>0 && Number.isFinite(shiftDay(day,count))) customDays=count
    else message(new Error('请输入有效的正整数天数'))
    visibleDays=31
    draw()
    return
  }
  if(e.target.dataset.todo) send({type:'check',id:e.target.dataset.todo,done:e.target.checked})
}
function jumpWeek(delta){
  const days=weekDays(day)
  if(delta>0 && day===days[6]) return shiftDay(day,1)
  if(delta<0 && day===days[0]) return shiftDay(day,-1)
  return shiftDay(day,delta)
}
$('#today').onclick=()=>{day=dayStart(Date.now());draw()}
$('#prev').onclick=()=>{day=weekMode()?jumpWeek(-7):shiftDay(day,-1);draw()}
$('#next').onclick=()=>{day=weekMode()?jumpWeek(7):shiftDay(day,1);draw()}
$('#day').onchange=e=>{if(e.target.value){day=parseClock(e.target.value+'T00:00');draw()}}
for(const b of document.querySelectorAll('nav button')) b.onclick=()=>{
  if(tab===b.dataset.tab){
    const selector={day:'#modes [data-mode]',home:'.homeCalendar [data-calendar]',tasks:'#views [data-view]:not([data-view=catalog])',stats:'#views [data-view]'}[tab]
    const options=selector?[...document.querySelectorAll(selector)]:[]
    const index=options.findIndex(option=>option.getAttribute('aria-pressed')==='true')
    if((index>=0 || tab==='tasks') && options.length>1){
      controls.cancel()
      options[(index+1)%options.length].click()
      if(tab==='home') $('.homeCalendar')?.scrollIntoView({block:'nearest'})
      return
    }
  }
  $('nav [aria-pressed=true]').setAttribute('aria-pressed',false)
  b.setAttribute('aria-pressed',true)
  document.body.classList.remove('focus-grid')
  window.scrollTo(0,0)
  enterTab(b.dataset.tab)
  draw()
}
$('#conflict button').onclick=()=>client.resolve().catch(message)
$('#logout').onclick=()=>client.logout().catch(message)
$('#login').oncancel=e=>e.preventDefault()
$('#auth').onsubmit=async e=>{
  e.preventDefault()
  try { await request('login',Object.fromEntries(new FormData(e.target)));location.reload() }
  catch(e){$('#auth p').textContent=e.message}
}
try {
  client=await connect(render,()=>{$('main').hidden=true;document.querySelectorAll('dialog[open]').forEach(modal=>modal.close());$('#login').showModal()},message)
  syncNow.disabled=false
  setInterval(()=>{if(state)tick()},1000)
  setInterval(()=>{
    if(!state || document.hidden || mini || $('dialog[open]') || controls.busy() || document.activeElement?.id==='daysCount') return
    if(!$('.all-day[open]') && ($('.needle') || (running && ($('[data-since]') || (tab==='stats' && selected.stats!=='waterfall'))))) draw()
  },30000)
  if('serviceWorker' in navigator){
    navigator.serviceWorker.register('./sw.js',{scope:'./'}).then(()=>navigator.serviceWorker.ready)
      .then(()=>{shellStatus='离线页面已就绪';offlineStatus()})
      .catch(()=>{shellStatus='离线页面准备失败，请联网刷新';offlineStatus()})
  }else {shellStatus='无法缓存页面，请使用 HTTPS 打开';offlineStatus()}
} catch(e) {message(e)}
