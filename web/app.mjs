import {dayStart, shiftDay, slices} from './model.mjs'
import {calendarView, colors, duration, esc, ink, stamp, sum, snapOptions, taskStrip, weekDays} from './timeline.mjs'
import {switches,categorySelect,ymd,distributionView,noteFeed,waterfallView,goalsView,editAllocation,editGoal,summaryNames} from './stats.mjs'
import {connect,request} from './sync.mjs'
import {gridControls} from './gestures.mjs'

const $ = selector=>document.querySelector(selector)
const paths={
  grid:'M3 4h18v16H3zM3 10h18M3 15h18M10 4v6M15 10v5M8 15v5',
  settings:'M4 6h8m4 0h4M4 12h3m4 0h9M4 18h9m4 0h3M16 6a2 2 0 1 1-4 0 2 2 0 1 1 4 0M11 12a2 2 0 1 1-4 0 2 2 0 1 1 4 0M17 18a2 2 0 1 1-4 0 2 2 0 1 1 4 0',
  week:'M3 4h18v16H3zM9 4v16M15 4v16',
  list:'M4 6h1M9 6h11M4 12h1M9 12h11M4 18h1M9 18h11',
  expand:'M4 9V4h5M15 4h5v5M4 15v5h5M15 20h5v-5',
  shrink:'M9 4v5H4M20 9h-5V4M4 15h5v5M15 20v-5h5',
  clock:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0 M12 7v6l4 2',
  stats:'M4 20V11M12 20V4M20 20V8',tasks:'M9 5H4v15h15v-6M9 11l3 3L21 4',
  stop:'M6 6h12v12H6z',note:'M15 5l4 4M4 20l5-1L21 7l-4-4L5 15z',
  calendar:'M3 6h18v15H3zM3 11h18M8 3v5M16 3v5',plus:'M12 5v14M5 12h14',
  left:'M15 5l-7 7 7 7',right:'M9 5l7 7-7 7',close:'M6 6l12 12M6 18L18 6',
  play:'M8 5l11 7-11 7z',check:'M4 13l5 5L20 6'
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
let state, running, client, tab='day', day=dayStart(Date.now()), latestDay=day, timeout
const preference='timelog.mode:'+new URL('./',location.href).pathname
const views={tasks:{overlay:'计划与变化',todo:'一个个来'},stats:{pie:'时间分布',waterfall:'备注瀑布流',goals:'一个小目标'}}
const selected={tasks:'overlay',stats:'pie'}
const options={scope:'actual',order:{},hidden:new Set(),search:'',ascending:false,limit:40,metric:'heatmap'}
let taskScope='1'
let customDays=5,visibleDays=31
const controls=gridControls($('#panel'),{read:()=>state,send,move:editEntry,message})
let mode=localStorage.getItem(preference)
$('#precision').innerHTML=snapOptions
$('#precision').onchange=e=>controls.setStep(e.target.value)
$('#resync').onclick=async e=>{
  const button=e.currentTarget
  button.disabled=true
  button.textContent='同步中…'
  try {await client.sync()}
  finally {button.disabled=false;button.textContent='立即同步'}
}
if(!['grid','list','week'].includes(mode)) mode='grid'
const category=id=>state.categories.find(c=>c.id===id)
function message(e) {
  $('#toast').textContent=e.message
  $('#toast').hidden=false
  clearTimeout(timeout)
  timeout=setTimeout(()=>$('#toast').hidden=true,4500)
}
function render(data,status) {
  const unchanged=state?.store===data.store && state?.version===data.version && !status.conflict && $('#conflict').hidden
  state=data
  running=data.entries.find(e=>!e.endTs)
  $('main').hidden=false
  $('#logout').hidden=!status.private
  $('#sync').className=status.connected && !status.queued && !status.conflict?'live':''
  $('#sync').textContent=status.conflict?'同步冲突':status.queued?`待同步 ${status.queued}`:status.connected?'已同步':'等待连接'
  $('#syncState').textContent=tab==='settings'?$('#sync').textContent:''
  $('#conflict').hidden=!status.conflict
  $('#conflict span').textContent=status.conflict || ''
  // Acknowledging a local write must not replace the grid under the next touch.
  if(unchanged) {tick();return}
  const active=running && category(running.category)
  const timer=$('.timer')
  timer.classList.toggle('tracking',!!running)
  timer.style.setProperty('--fill',active?.colorHex??'#103f36')
  timer.style.setProperty('--ink',active?ink(active.colorHex):'#ffffff')
  $('#running').innerHTML=icon('clock')+(active?esc(active.name):'尚未计时')
  $('#choose').textContent=running?'切换分类':'开始计时'
  $('#started').textContent=running?stamp(running.startTs)+' 开始':''
  $('#stop').hidden=$('#runningNote').hidden=!running
  $('#action').textContent=running?'切换分类':'选择分类开始计时'
  $('#categories').innerHTML=data.categories.map(c=>
    `<button data-cat="${c.id}" style="${colors(c)}" title="${esc(c.name)}" ${running?.category===c.id?'disabled':''}><span>${esc(c.name)}</span>${icon(running?.category===c.id?'check':'play')}</button>`).join('')
  draw()
  tick()
}
function tick() {
  if (document.hidden) return
  const now=Date.now()
  if (latestDay!==dayStart(now)) {
    if(day===latestDay) day=dayStart(now)
    latestDay=dayStart(now)
    draw()
  }
  $('#elapsed').textContent=duration(running?now-running.startTs:0)
  for(const el of document.querySelectorAll('[data-since]'))
    el.textContent=duration(now-Number(el.dataset.since))
}
function draw() {
  if(!state) return
  const now=Date.now()
  const timeline=!mini && tab==='day'
  const weekly=timeline && mode==='week'
  const blocks=(timeline && mode!=='list') || (tab==='tasks' && selected.tasks==='overlay')
  const fit=blocks && (compact.matches || document.body.classList.contains('focus-grid'))
  document.body.classList.toggle('block-view',blocks)
  document.body.classList.toggle('fit',fit)
  const dateLabel=d=>new Date(d).toLocaleDateString('zh-CN',{month:'long',day:'numeric'})
  const dates=weekDays(day)
  const shortDate=d=>stamp(d,true).slice(5,10).replace('-','/')
  $('#dateTitle').innerHTML=weekly?
    `<span class="long-range">${dateLabel(dates[0])} – ${dateLabel(dates[6])}</span><span class="short-range">${shortDate(dates[0])} – ${shortDate(dates[6])}</span>`:
    dateLabel(day)+' <small>'+new Date(day).toLocaleDateString('zh-CN',{weekday:'long'})+'</small>'
  $('#modes').hidden=!timeline
  const settings=tab==='settings'
  $('#views').hidden=mini || timeline || settings
  $('#settings').hidden=!settings
  $('.columns').hidden=$('.datebar').hidden=settings
  if(settings){
    document.body.dataset.view='settings'
    $('#panel').replaceChildren()
    controls.cancel()
    $('#precision').value=controls.getStep()
    $('#syncState').textContent=$('#sync').textContent
    $('#swatches').innerHTML=state.categories.map(c=>`<span style="${colors(c)}">${esc(c.name)}</span>`).join('')
    return
  }
  $('#syncState').textContent=''
  if(!mini && !timeline){
    $('#views').setAttribute('aria-label',tab==='tasks'?'待办视图':'统计视图')
    $('#views').innerHTML=switches('view',views[tab],selected[tab])
  }
  $('#today').textContent=weekly?'本周':'今天'
  $('#prev').setAttribute('aria-label',weekly?'上一周':'前一天')
  $('#next').setAttribute('aria-label',weekly?'下一周':'后一天')
  for (const b of document.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed',b.dataset.mode===mode)
  document.body.dataset.view=timeline?mode:selected[tab]??'other'
  $('#day').value=stamp(day,true).split('T')[0]
  const panel=$('#panel')
  const focused=panel.contains(document.activeElement)?document.activeElement:null
  const order=focused?[...panel.querySelectorAll('button,input')].indexOf(focused):-1
  const expanded=[...panel.querySelectorAll('[data-expand-note][aria-expanded=true]')].map(b=>b.dataset.expandNote)
  if(mini) panel.innerHTML=taskList(now)
  else if(tab==='tasks') {
    const overlay=selected.tasks==='overlay'
    panel.innerHTML=(overlay?calendarView(state,day,now,'compare',icon,true).html:'')+(fit?'':taskList(now))
  } else if(tab==='stats') {
    const renderStats={pie:distributionView,waterfall:waterfallView,goals:goalsView}
    // Keep the search field (including IME composition and selection) live during sync.
    if(selected.stats==='waterfall' && $('#noteFeed')){
      $('#noteFeed').innerHTML=noteFeed(state,day,options)
      $('.waterfall [data-flip]').textContent=options.ascending?'时间正序 ↓':'时间倒序 ↑'
      $('.waterfall time').textContent=ymd(day)
    } else panel.innerHTML=renderStats[selected.stats](state,day,now,options)
    for(const id of expanded) panel.querySelector(`[data-expand-note="${id}"]`)?.setAttribute('aria-expanded',true)
  } else panel.innerHTML=dayView(now)
  controls.refresh()
  if(order>=0 && !dialog.open) {
    const next=panel.querySelectorAll('button,input')[order]
    if(next && next!==focused && next.outerHTML===focused.outerHTML) {
      next.focus({preventScroll:true})
    }
  }
}
function dayView(now) {
  if(mode!=='list') return calendarView(state,day,now,mode,icon).html
  const rows=slices(state.entries,day,now)
  const total=sum(rows)
  const live=rows.some(e=>!e.endTs) && day===dayStart(now)
  const totals=state.categories.map(c=>({...c,ms:sum(rows.filter(e=>e.category===c.id))}))
    .filter(c=>c.ms>0).sort((a,b)=>b.ms-a.ms)
  const summary=`<section class="summary"><div class="heading"><h2>已记录时间</h2><span>${new Set(rows.map(e=>e.id)).size} 条记录</span></div>
    <strong ${live?'data-since="'+(now-total)+'"':''}>${duration(total)}</strong>
    <div class="strip">${totals.map(c=>`<div style="background:${c.colorHex};width:${c.ms/total*100}%"></div>`).join('')}</div>
    <div class="legend">${totals.map(c=>`<span>${dot(c)}${esc(c.name)} <b ${live&&running?.category===c.id?'data-since="'+(now-c.ms)+'"':''}>${duration(c.ms)}</b></span>`).join('')}</div></section>`
  const history=`<section class="history"><div class="heading"><h2>流水账</h2><button class="link" data-add>${icon('plus')}补录</button></div>
    ${rows.map(e=>{
      const c=category(e.category)
      const active=!e.endTs && live
      return `<button class="entry" data-entry="${e.id}"><span class="times">${stamp(e.from)}<br>${active?'现在':e.to===shiftDay(day,1)?'24:00':stamp(e.to)}</span>
        <span class="block" style="border-color:${c.colorHex}"><b>${esc(c.name)}</b><small>${esc(e.notes||'添加备注')}</small></span>
        <span class="length" ${active?'data-since="'+e.from+'"':''}>${duration(e.to-e.from)}</span>${icon('right')}</button>`
    }).join('')||`<div class="empty">${icon('clock')}<b>这一天还没有记录</b><button data-add>补录一段时间</button></div>`}</section>`
  return summary+history
}
function taskList(now) {
  const list=tab==='tasks' && selected.tasks==='todo'
  const all=list && taskScope==='all'
  const count=list && !all?(taskScope==='custom'?customDays:Number(taskScope)||1):1
  const until=shiftDay(day,count)
  const todos=state.todos.filter(t=>all || (t.startTs?t.startTs<until&&t.endTs>day:t.date>=day && t.date<until))
    .sort((a,b)=>a.date-b.date)
  const item=t=>{
    const date=ymd(t.date), multi=t.startTs && date!==ymd(t.endTs)
    const when=t.startTs?stamp(t.startTs)+'–'+(multi?ymd(t.endTs)+' ':'')+stamp(t.endTs):'未排时间'
    const cat=category(t.category)
    return `<div class="todo">
      <label><input type="checkbox" data-todo="${t.id}" aria-label="完成 ${esc(t.text)}" ${t.done?'checked':''}>
      <span>${esc(t.text)}<small>${all||multi?date+' · ':''}${when}${cat?' · '+esc(cat.name):''}</small></span></label>
      ${t.startTs?'':`<button class="link" data-plan="${t.id}">安排</button>`}
      <button class="link" data-${t.startTs?'plan':'memo'}="${t.id}">编辑</button>
      <button data-remove="${t.id}" aria-label="删除待办">${icon('close')}</button></div>`
  }
  const completed=todos.filter(t=>t.done),pending=todos.filter(t=>!t.done)
  const group=(name,rows)=>rows.length?`<h3>${name} · ${rows.length}</h3>${rows.map(item).join('')}`:''
  const agenda=count>1?Array.from({length:Math.min(count,visibleDays)},(_,i)=>{
    const date=shiftDay(day,i)
    const rows=todos.filter(t=>dayStart(Math.max(day,t.date))===date)
    const title=new Date(date).toLocaleDateString('zh-CN',{month:'short',day:'numeric',weekday:'short'})
    return `<div class="agenda"><div class="heading"><h3>${title} · ${rows.length}</h3>
      <button class="link" data-new-on="${date}" aria-label="${title} 添加待办">${icon('plus')}</button></div>
      ${rows.map(item).join('')||'<small>暂无待办</small>'}</div>`
  }).join('')+(count>visibleDays?'<button class="link" data-more-days>查看更多日期</button>':''):''
  return `<section class="tasks"><div class="heading"><h2>待办事项</h2><span>${completed.length} / ${todos.length}</span></div>
    ${list?taskStrip(state.todos,day,now)+`<div class="pills">${switches('taskscope',{1:'当日',3:'3 天',7:'7 天',custom:'自定义',all:'全部'},taskScope)}</div>
      ${taskScope==='custom'?`<label class="days-input">从所选日期起 <input id="daysCount" type="number" min="1" value="${customDays}"> 天</label>`:''}`:''}
    <div class="row"><button class="link" id="newTask">${icon('plus')}添加待办</button>
    ${tab==='tasks'?`<button class="link" data-schedule>${icon('plus')}时间块</button>`:''}</div>
    ${agenda||group('未完成',pending)+group('已完成',completed)}
    ${tab==='tasks'&&!todos.length&&!agenda?'<p class="hint">添加待办后，点「安排」就能放进计划方块。</p>':''}</section>`
}
function editTask(row,date=day) {
  edit(row?'编辑待办':'添加待办',`<label>内容<input required name="text" maxlength="300" value="${esc(row?.text??'')}"></label>
    <label>日期<input type="date" name="date" required value="${ymd(row?.date??date)}"></label>
    ${categorySelect(state.categories,row?.category,true)}`,
    f=>({type:row?'retodo':'todo',id:row?.id??crypto.randomUUID(),text:f.text,category:f.category,date:new Date(f.date+'T00:00').getTime()}),row?.id)
}

const dialog=$('#dialog')
dialog.addEventListener('click',e=>{
  const picker=dialog.querySelector('.category-picker[open]')
  if(!picker) return
  const option=e.target.closest('[data-option]')
  if(option){
    const summary=picker.querySelector('summary')
    $('#fields [name=category]').value=option.dataset.option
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
  }
})
function edit(title,html,handler,remove) {
  const version=state.version
  $('#form h2').textContent=title
  $('#formError').textContent=''
  $('#fields').innerHTML=html
  $('#remove').hidden=!remove
  async function commit(command) {
    try {
      if(['add','edit'].includes(command.type) && command.endTs>Date.now()+60000)
        throw new Error('实际时间不能在未来，请在计划栏安排')
      $('#save').disabled=true
      await client.send(command,version)
      dialog.close()
    } catch(e) {$('#formError').textContent=e.message}
    finally {$('#save').disabled=false}
  }
  $('#remove').onclick=()=>{if(confirm('确定删除这条记录？')) commit({type:'delete',id:remove})}
  $('#form').onsubmit=e=>{e.preventDefault();commit(handler(Object.fromEntries(new FormData(e.target))))}
  dialog.showModal()
}
function editEntry(row,slot,planned=false) {
  const notes=`<label>备注<textarea name="notes" maxlength="10000" rows="5">${esc(row?.notes??'')}</textarea></label>`
  if(!planned && row && !row.endTs) return edit('计时备注',notes,f=>({type:'note',id:row.id,notes:f.notes}))
  const now=Date.now()
  const end=slot?.end ?? row?.endTs ?? (planned?dayStart(row?.date??day)+36000000:day===dayStart(now)?(running?.startTs??now):day+36000000)
  const start=slot?.start??row?.startTs??end-1800000
  const fields=`${categorySelect(state.categories,row?.category)}
    <label>开始<input required type="datetime-local" name="start" step="1" value="${stamp(start,true)}"></label>
    <label>结束<input required type="datetime-local" name="end" step="1" value="${stamp(end,true)}"></label>`+(planned?`<label>计划名称<input name="text" maxlength="300" required value="${esc(row?.text??'')}"></label>`:notes)
  const parse=(v,original)=>original && new Date(stamp(original,true)).getTime()===new Date(v).getTime()?original:new Date(v).getTime()
  const title=planned?(row?(row.startTs?'编辑计划':'安排待办'):'新建计划'):(row?'编辑时间块':'补录时间')
  edit(title,fields,f=>({type:planned?(row?'replan':'plan'):(row?'edit':'add'),id:row?.id??crypto.randomUUID(),
    startTs:parse(f.start,row?.startTs),endTs:parse(f.end,row?.endTs),category:f.category,
    ...(planned?{text:f.text}:{notes:f.notes})}),row?.startTs?row.id:null)
  if(planned && row?.startTs) {
    const convert=document.createElement('button')
    convert.type='button'
    convert.className='link'
    convert.textContent='移回普通待办'
    convert.onclick=()=>{dialog.close();editTask(row)}
    $('#fields').append(convert)
  }
}
function send(op) { client.send(op,state.version).catch(e=>{message(e);draw()}) }
const chooser=$('#chooseDialog')
$('#choose').onclick=()=>{
  chooser.querySelector('.choices').innerHTML=$('#categories').innerHTML
  chooser.showModal()
}
chooser.querySelector('.heading button').onclick=()=>chooser.close()
$('#categories').onclick=chooser.querySelector('.choices').onclick=e=>{
  if(chooser.open) chooser.close()
  const id=e.target.closest('[data-cat]')?.dataset.cat
  if(id) send({type:'start',id:crypto.randomUUID(),category:id,at:Date.now(),target:running?.id??null})
}
$('#stop').onclick=()=>send({type:'stop',target:running.id,at:Date.now()})
$('#runningNote').onclick=()=>editEntry(running)
$('#cancel').onclick=()=>dialog.close()
$('#addCategory').onclick=$('#newCategory').onclick=()=>edit('新建分类','<label>名称<input required maxlength="24" name="name"></label><label>颜色<input name="colorHex" type="color" value="#127960"></label>',f=>({type:'category',id:crypto.randomUUID(),...f}))
function setMode(next) {
  window.scrollTo(0,0)
  mode=next
  if(mode==='list') document.body.classList.remove('focus-grid')
  localStorage.setItem(preference,mode)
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
  if(e.key==='Escape' && controls.selected() && !dialog.open) return controls.cancel()
  if(e.key==='Escape' && !dialog.open && document.body.classList.contains('focus-grid')) focusGrid()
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
    if(lane) fillSlot(lane,e.clientX)
    return
  }
  if(b.id==='expand') return focusGrid()
  if(b.dataset.shift) {day=shiftDay(day,Number(b.dataset.shift));draw();return}
  if(b.dataset.pick) {
    day=Number(b.dataset.pick)
    if(tab==='day' && mode==='week') setMode('grid')
    else draw()
    return
  }
  if(b.hasAttribute('data-schedule')) return editEntry(null,null,true)
  if(b.dataset.plan) return editEntry(state.todos.find(t=>t.id===b.dataset.plan),null,true)
  if(b.id==='newTask' || b.hasAttribute('data-quick-task')) return editTask()
  const d=b.dataset
  if(d.memo) return editTask(state.todos.find(t=>t.id===d.memo))
  if(d.taskscope){taskScope=d.taskscope;visibleDays=31;draw();return}
  if(d.newOn) return editTask(null,Number(d.newOn))
  if('moreDays' in d){visibleDays+=31;draw();return}
  if(d.scope){options.scope=d.scope;options.hidden.clear();draw();return}
  if(d.order){options.order[options.scope]=d.order;draw();return}
  if(d.hide){
    if(options.hidden.has(d.hide)) options.hidden.delete(d.hide)
    else options.hidden.add(d.hide)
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
  if('flip' in d){options.ascending=!options.ascending;draw();return}
  if('more' in d){options.limit+=40;draw();return}
  if(d.summary) return editSummary(d.summary,state.summaries?.find(s=>s.kind===d.summary && dayStart(s.date)===day))
  if(d.note) return editNote(d.note)
  if(d.expandNote) return b.setAttribute('aria-expanded',b.getAttribute('aria-expanded')!=='true')
  if(b.hasAttribute('data-add')) editEntry()
  if(b.dataset.entry) editEntry(state.entries.find(r=>r.id===b.dataset.entry))
  if(b.dataset.remove && confirm('确定删除待办？')) send({type:'delete',id:b.dataset.remove})
  if(b.dataset.date) { day=Number(b.dataset.date);draw() }
}
function editSummary(kind,row) {
  const date=new Date(day)
  date.setHours(kind==='morning'?8:22)
  edit(summaryNames[kind],`<label>${ymd(row?.date??day)}<textarea required name="notes" maxlength="10000" rows="6">${esc(row?.notes??'')}</textarea></label>`,
    f=>({type:'summary',id:row?.id??crypto.randomUUID(),kind,date:row?.date??date.getTime(),notes:f.notes}),row?.id)
}
function editNote(id) {
  const summary=state.summaries?.find(s=>s.id===id)
  if(summary) return editSummary(summary.kind,summary)
  const row=state.entries.find(e=>e.id===id)
  edit('编辑备注',`<label>备注<textarea name="notes" maxlength="10000" rows="6">${esc(row.notes)}</textarea></label>`,
    f=>({type:'note',id,notes:f.notes}))
}
$('#panel').ondblclick=e=>{
  const id=e.target.closest('[data-expand-note]')?.dataset.expandNote
  if(id) editNote(id)
}
$('#panel').oninput=e=>{
  if(e.target.id!=='searchNotes') return
  options.search=e.target.value
  options.limit=40
  $('#noteFeed').innerHTML=noteFeed(state,day,options)
}
$('#panel').onchange=e=>{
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
$('#today').onclick=()=>{day=dayStart(Date.now());draw()}
$('#prev').onclick=()=>{day=shiftDay(day,tab==='day'&&mode==='week'?-7:-1);draw()}
$('#next').onclick=()=>{day=shiftDay(day,tab==='day'&&mode==='week'?7:1);draw()}
$('#day').onchange=e=>{if(e.target.value){day=new Date(e.target.value+'T00:00').getTime();draw()}}
for(const b of document.querySelectorAll('nav button')) b.onclick=()=>{
  $('nav [aria-pressed=true]').setAttribute('aria-pressed',false)
  b.setAttribute('aria-pressed',true)
  document.body.classList.remove('focus-grid')
  window.scrollTo(0,0)
  tab=b.dataset.tab
  document.body.dataset.tab=tab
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
  client=await connect(render,()=>{$('main').hidden=true;dialog.close();chooser.close();$('#login').showModal()},message)
  setInterval(()=>{if(state)tick()},1000)
  setInterval(()=>{
    if(!state || document.hidden || mini || dialog.open || controls.busy() || document.activeElement?.id==='daysCount') return
    if($('.needle') || (running && ($('[data-since]') || (tab==='stats' && selected.stats!=='waterfall')))) draw()
  },30000)
  if('serviceWorker' in navigator) navigator.serviceWorker.register('./sw.js',{scope:'./'}).catch(message)
} catch(e) {message(e)}
