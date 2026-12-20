import {dayStart, shiftDay, slices} from './model.mjs'
import {connect,request} from './sync.mjs'

const $ = selector=>document.querySelector(selector)
const paths={
  clock:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0 M12 7v6l4 2',
  stats:'M4 20V11M12 20V4M20 20V8',tasks:'M9 5H4v15h15v-6M9 11l3 3L21 4',
  stop:'M6 6h12v12H6z',note:'M15 5l4 4M4 20l5-1L21 7l-4-4L5 15z',
  calendar:'M3 6h18v15H3zM3 11h18M8 3v5M16 3v5',plus:'M12 5v14M5 12h14',
  left:'M15 5l-7 7 7 7',right:'M9 5l7 7-7 7',close:'M6 6l12 12M6 18L18 6',
  play:'M8 5l11 7-11 7z',check:'M4 13l5 5L20 6'
}
const icon = id=>`<svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="${['play','stop'].includes(id)?'currentColor':'none'}" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[id]}"/></svg>`
document.querySelectorAll('[data-icon]').forEach(el=>el.outerHTML=icon(el.dataset.icon))
const esc = value=>String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const dot = category=>`<i class="dot" style="background:${category.colorHex}"></i>`
const pad = n=>String(n).padStart(2,'0')
function duration(ms) {
  const seconds=Math.max(0,Math.floor(ms/1000))
  return [Math.floor(seconds/3600),Math.floor(seconds/60)%60,seconds%60].map(pad).join(':')
}
function stamp(ms,withDate=false) {
  const d=new Date(ms)
  const day=[d.getFullYear(),pad(d.getMonth()+1),pad(d.getDate())].join('-')
  const clock=pad(d.getHours())+':'+pad(d.getMinutes())
  return withDate ? day+'T'+clock+':'+pad(d.getSeconds()) : clock
}
const mini=location.pathname.endsWith('/mini')
document.body.classList.toggle('mini',mini)
let state, running, client, tab='day', day=dayStart(Date.now()), latestDay=day, timeout
const category=id=>state.categories.find(c=>c.id===id)
function message(e) {
  $('#toast').textContent=e.message
  $('#toast').hidden=false
  clearTimeout(timeout)
  timeout=setTimeout(()=>$('#toast').hidden=true,4500)
}
function render(data,status) {
  state=data
  running=data.entries.find(e=>!e.endTs)
  $('main').hidden=false
  $('#logout').hidden=!status.private
  $('#sync').className=status.connected && !status.queued && !status.conflict?'live':''
  $('#sync').textContent=status.conflict?'同步冲突':status.queued?`待同步 ${status.queued}`:status.connected?'已同步':'等待连接'
  $('#conflict').hidden=!status.conflict
  $('#conflict span').textContent=status.conflict || ''
  $('#running').innerHTML=running?dot(category(running.category))+esc(category(running.category).name):icon('clock')+'尚未计时'
  $('#started').textContent=running?stamp(running.startTs)+' 开始':''
  $('#stop').hidden=$('#runningNote').hidden=!running
  $('#action').textContent=running?'切换分类':'选择分类开始计时'
  $('#categories').innerHTML=data.categories.map(c=>
    `<button data-cat="${c.id}" ${running?.category===c.id?'disabled':''}>${dot(c)}<span>${esc(c.name)}</span>${icon(running?.category===c.id?'check':'play')}</button>`).join('')
  draw()
  tick()
}
function tick() {
  const now=Date.now()
  if (latestDay!==dayStart(now)) {
    if(day===latestDay) day=dayStart(now)
    latestDay=dayStart(now)
    draw()
  }
  if (document.hidden) return
  $('#elapsed').textContent=duration(running?now-running.startTs:0)
  for(const el of document.querySelectorAll('[data-since]'))
    el.textContent=duration(now-Number(el.dataset.since))
}
function draw() {
  if(!state) return
  const now=Date.now()
  $('#dateTitle').innerHTML=new Date(day).toLocaleDateString('zh-CN',{month:'long',day:'numeric'})+
    ' <small>'+new Date(day).toLocaleDateString('zh-CN',{weekday:'long'})+'</small>'
  $('#day').value=stamp(day,true).split('T')[0]
  const rows=slices(state.entries,day,now)
  const total=rows.reduce((sum,e)=>sum+e.to-e.from,0)
  const live=rows.some(e=>!e.endTs)&&day===dayStart(now)
  const totals=state.categories.map(c=>({...c,ms:rows.filter(e=>e.category===c.id).reduce((n,e)=>n+e.to-e.from,0)}))
    .filter(c=>c.ms>0).sort((a,b)=>b.ms-a.ms)
  const summary=`<section class="summary"><div class="heading"><h2>已记录时间</h2><span>${rows.length} 条记录</span></div>
    <strong ${live?'data-since="'+(now-total)+'"':''}>${duration(total)}</strong>
    <div class="strip">${totals.map(c=>`<div style="background:${c.colorHex};width:${c.ms/total*100}%"></div>`).join('')}</div>
    <div class="legend">${totals.map(c=>`<span>${dot(c)}${esc(c.name)} <b>${duration(c.ms)}</b></span>`).join('')}</div></section>`
  const history=`<section class="history"><div class="heading"><h2>流水账</h2><button class="link" data-add>${icon('plus')}补录</button></div>
    ${rows.map(e=>{
      const c=category(e.category)
      const active=!e.endTs && live
      return `<button class="entry" data-entry="${e.id}"><span class="times">${stamp(e.from)}<br>${active?'现在':e.to===shiftDay(day,1)?'24:00':stamp(e.to)}</span>
        <span class="block" style="border-color:${c.colorHex}"><b>${esc(c.name)}</b><small>${esc(e.notes||'添加备注')}</small></span>
        <span class="length" ${active?'data-since="'+e.from+'"':''}>${duration(e.to-e.from)}</span>${icon('right')}</button>`
    }).join('')||`<div class="empty">${icon('clock')}<b>这一天还没有记录</b><button data-add>补录一段时间</button></div>`}</section>`
  const todos=state.todos.filter(t=>dayStart(t.date)===day).sort((a,b)=>a.done-b.done)
  const tasks=`<section class="tasks"><div class="heading"><h2>待办事项</h2><span>${todos.filter(t=>t.done).length} / ${todos.length}</span></div>
    <button class="link" id="newTask">${icon('plus')}添加待办</button>
    ${todos.map(t=>`<div class="todo"><label><input type="checkbox" data-todo="${t.id}" ${t.done?'checked':''}><span>${esc(t.text)}</span></label><button data-remove="${t.id}" aria-label="删除待办">${icon('close')}</button></div>`).join('')}</section>`
  let week=''
  if(tab==='stats'){
    const days=Array.from({length:7},(_,i)=>shiftDay(day,i-6))
    const values=days.map(d=>slices(state.entries,d,now).reduce((s,e)=>s+e.to-e.from,0))
    week=`<section><h2>最近七天</h2><div class="week">${days.map((d,i)=>`<button data-date="${d}" title="${duration(values[i])}"><small>${duration(values[i]).slice(0,5)}</small><i style="height:${Math.max(3,values[i]/Math.max(...values,1)*120)}px"></i>${new Date(d).getDate()}日</button>`).join('')}</div></section>`
  }
  $('#panel').innerHTML=mini||tab==='tasks'?tasks:tab==='stats'?summary+week:summary+history+tasks
}
const dialog=$('#dialog')
function edit(title,html,handler,remove) {
  const version=state.version
  $('#form h2').textContent=title
  $('#formError').textContent=''
  $('#fields').innerHTML=html
  $('#remove').hidden=!remove
  async function commit(command) {
    try {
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
function editEntry(row) {
  const notes=`<label>备注<textarea name="notes" maxlength="10000" rows="5">${esc(row?.notes??'')}</textarea></label>`
  if(row && !row.endTs) return edit('计时备注',notes,f=>({type:'note',id:row.id,notes:f.notes}))
  const end=row?.endTs ?? (day===dayStart(Date.now())?(running?.startTs??Date.now()):day+36000000)
  const start=row?.startTs??end-1800000
  const fields=`<label>分类<select name="category">${state.categories.map(c=>`<option value="${c.id}" ${row?.category===c.id?'selected':''}>${esc(c.name)}</option>`).join('')}</select></label>
    <label>开始<input required type="datetime-local" name="start" step="1" value="${stamp(start,true)}"></label>
    <label>结束<input required type="datetime-local" name="end" step="1" value="${stamp(end,true)}"></label>`+notes
  const parse=(v,original)=>original && new Date(stamp(original,true)).getTime()===new Date(v).getTime()?original:new Date(v).getTime()
  edit(row?'编辑时间块':'补录时间',fields,f=>({type:row?'edit':'add',id:row?.id??crypto.randomUUID(),
    startTs:parse(f.start,row?.startTs),endTs:parse(f.end,row?.endTs),category:f.category,notes:f.notes}),row?.id)
}
function send(op) { client.send(op,state.version).catch(e=>{message(e);draw()}) }
$('#categories').onclick=e=>{
  const id=e.target.closest('[data-cat]')?.dataset.cat
  if(id) send({type:'start',id:crypto.randomUUID(),category:id,at:Date.now(),target:running?.id??null})
}
$('#stop').onclick=()=>send({type:'stop',target:running.id,at:Date.now()})
$('#runningNote').onclick=()=>editEntry(running)
$('#cancel').onclick=()=>dialog.close()
$('#newCategory').onclick=()=>edit('新建分类','<label>名称<input required maxlength="24" name="name"></label><label>颜色<input name="colorHex" type="color" value="#127960"></label>',f=>({type:'category',id:crypto.randomUUID(),...f}))
$('#panel').onclick=e=>{
  const b=e.target.closest('button')
  if(!b) return
  if(b.id==='newTask') edit('添加待办','<label>内容<input required name="text" maxlength="300"></label>',f=>({type:'todo',id:crypto.randomUUID(),date:day,...f}))
  if(b.hasAttribute('data-add')) editEntry()
  if(b.dataset.entry) editEntry(state.entries.find(r=>r.id===b.dataset.entry))
  if(b.dataset.remove && confirm('确定删除待办？')) send({type:'delete',id:b.dataset.remove})
  if(b.dataset.date) { day=Number(b.dataset.date);draw() }
}
$('#panel').onchange=e=>send({type:'check',id:e.target.dataset.todo,done:e.target.checked})
$('#today').onclick=()=>{day=dayStart(Date.now());draw()}
$('#prev').onclick=()=>{day=shiftDay(day,-1);draw()}
$('#next').onclick=()=>{day=shiftDay(day,1);draw()}
$('#day').onchange=e=>{if(e.target.value){day=new Date(e.target.value+'T00:00').getTime();draw()}}
for(const b of document.querySelectorAll('nav button')) b.onclick=()=>{
  $('nav [aria-pressed=true]').setAttribute('aria-pressed',false)
  b.setAttribute('aria-pressed',true)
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
  client=await connect(render,()=>{$('main').hidden=true;dialog.close();$('#login').showModal()},message)
  setInterval(()=>{if(state)tick()},1000)
  setInterval(()=>{if(state && running && !document.hidden)draw()},30000)
  if('serviceWorker' in navigator) navigator.serviceWorker.register('./sw.js',{scope:'./'}).catch(message)
} catch(e) {message(e)}
