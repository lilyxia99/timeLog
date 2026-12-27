import {wall,instant,localLabel} from './calendar.mjs'
import {dayStart, shiftDay, slices} from './model.mjs'

export const pad=n=>String(n).padStart(2,'0')
export const esc=value=>String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
export function duration(ms) {
  const seconds=Math.max(0,Math.floor(ms/1000))
  return [Math.floor(seconds/3600),Math.floor(seconds/60)%60,seconds%60].map(pad).join(':')
}
export function stamp(ms,withDate=false) {
  const d=wall(ms)
  const day=[d.getUTCFullYear(),pad(d.getUTCMonth()+1),pad(d.getUTCDate())].join('-')
  const clock=pad(d.getUTCHours())+':'+pad(d.getUTCMinutes())
  return withDate ? day+'T'+clock+':'+pad(d.getUTCSeconds()) : clock
}
export function ink(hex) {
  const rgb=[1,3,5].map(i=>parseInt(hex.slice(i,i+2),16)/255)
    .map(v=>v<=0.04045?v/12.92:((v+0.055)/1.055)**2.4)
  return 0.2126*rgb[0]+0.7152*rgb[1]+0.0722*rgb[2] > 0.179 ? '#000000' : '#ffffff'
}
export function colors(c) {
  return `--fill:${c.colorHex};--ink:${ink(c.colorHex)}`
}
let firstWeekday=1
export function setWeekStart(value){ firstWeekday=Number(value)===0?0:1 }
export function weekDays(day) {
  const monday=shiftDay(day,-((wall(day).getUTCDay()+7-firstWeekday)%7))
  return Array.from({length:7},(_,i)=>shiftDay(monday,i))
}
export const sum=rows=>rows.reduce((s,r)=>s+r.to-r.from,0)
const hour=3600000
// Map elapsed intervals to wall-clock rows. Give a repeated hour its own
// row across the week, and leave missing hours blank on clock-change days.
export function hourSlots(day) {
  const end=shiftDay(day,1)
  const slots=[]
  for(let start=day; start<end;){
    const d=wall(start)
    const h=d.getUTCHours(), offset=d.getUTCMinutes()/60
    const next=Math.min(end,start+(60-d.getUTCMinutes())*60000)
    const key=slots.some(s=>s.key===h)?h+0.5:h
    slots.push({start,end:next,key,offset})
    start=next
  }
  return slots
}
export function fragments(row,slots) {
  return slots.filter(s=>row.from<s.end && row.to>s.start).map(s=>({
    key:s.key,
    a:s.offset+(Math.max(row.from,s.start)-s.start)/hour,
    b:s.offset+(Math.min(row.to,s.end)-s.start)/hour
  }))
}
const hourName=key=>pad(Math.floor(key))+(Number.isInteger(key)?'':'⁺')
const dayName=day=>localLabel(day,{month:'long',day:'numeric'})
export function taskProgress(done,total){
  const status=!total?'empty':done===total?'complete':'pending'
  return `<small class="task-progress ${status}" aria-label="待办完成 ${done}/${total}">${done}/${total}</small>`
}
function header(days,selected,now,todos) {
  return days.map(({date,rows},i)=>{
    const here=dayStart(now)===date
    const recorded=sum(rows)
    const tasks=todos?.filter(t=>t.startTs?t.startTs<shiftDay(date,1)&&t.endTs>date:dayStart(t.date)===date)
    const done=tasks?.filter(t=>t.done).length
    return `<button data-pick="${date}" aria-label="${dayName(date)}，${tasks?'待办完成 '+done+'/'+tasks.length:'已记录 '+duration(recorded)}"
      ${date===selected?'aria-pressed="true"':''} ${here?'aria-current="date"':''}>
      <span>周${'日一二三四五六'[wall(date).getUTCDay()]}</span><b>${wall(date).getUTCDate()}</b>
      ${tasks?taskProgress(done,tasks.length):`<small>${recorded?duration(recorded).slice(0,5):'—'}</small>`}</button>`
  }).join('')
}
export function tagBadges(row,tags){
  const names=(row.tagIds??[]).map(id=>tags.get(id)).filter(Boolean)
  return names.map(t=>`<em class="tag-badge" style="background:${esc(t.colorHex)};color:${ink(t.colorHex)}">${esc(t.name)}</em>`).join('')
}
function tagPrefix(row,tags){
  return (row.tagIds??[]).map(id=>tags.get(id)).filter(Boolean).map(t=>'#'+t.name+' ').join('')
}
function tag(row,cat,planned,day,tags) {
  const prefix=tagPrefix(row,tags)
  const end=row.to===shiftDay(day,1)?'24:00':stamp(row.to)
  const name=(planned && row.done?'✓ ':'')+(planned && row.text!==cat.name?row.text+' · ':'')+cat.name
  const details=`${name}  ${stamp(row.from)}–${end}  ${duration(row.to-row.from)}`
  const label=prefix+details+(row.notes?'  '+row.notes:'')
  return {
    attrs:`data-${planned?'plan':'entry'}="${row.id}" title="${esc(label)}" aria-label="${esc(label)}"`,
    badges:tagBadges(row,tags), name:esc(row.notes?.trim()||name), range:stamp(row.from)+'–'+end
  }
}
// Blend only the shared interval. Keeping it above the buttons avoids multiplying
// the label text and the dark theme background into the category colours.
function planLayers(parts,vertical=false){
  if(parts.length<2)return ''
  const stops=[...new Set(parts.flatMap(p=>[p.a,p.b]))].sort((a,b)=>a-b)
  return stops.slice(1).map((b,i)=>{
    const a=stops[i], active=parts.filter(p=>p.a<b && p.b>a)
    if(active.length<2)return ''
    const layers=active.map(({color})=>`linear-gradient(${color},${color})`).join(',')
    const position=vertical?`top:${a}%;height:${b-a}%`:`left:${a}%;width:${b-a}%`
    return `<i class="plan-layer" aria-hidden="true" style="${position};background-image:${layers}">${active.length}</i>`
  }).join('')
}
function track(data,cats,tags,now,planned=false) {
  const layers=new Map(data.slots.map(s=>[s.key,[]]))
  const byHour=new Map(data.slots.map(s=>[s.key,[]]))
  for (const row of data.rows) {
    const c=cats.get(row.category)
    const label=tag(row,c,planned,data.date,tags)
    const parts=fragments(row,data.slots)
    for(const [index,{key,a,b}] of parts.entries()) {
      if(planned)layers.get(key).push({a:100*a,b:100*b,color:c.colorHex})
      byHour.get(key).push(`<button class="tile${!index && row.from===row.startTs?' grip-left':''}${index===parts.length-1 && row.to===row.endTs?' grip-right':''}${planned && row.done?' done':''}" ${label.attrs}
        style="${colors(c)};left:${100*a}%;width:${100*(b-a)}%">
        <span class="tile-content">${index===0?label.badges:''}<span${row.notes?.trim()?' class="flow-note"':''}>${index && row.notes?.trim()?'':label.name}</span></span></button>`)
    }
  }
  return data.slots.map(s=>{
    const current=now>=s.start && now<s.end
    const marker=current?`<i class="needle" style="left:${100*(s.offset+(now-s.start)/hour)}%"></i>`:''
    return `<div class="lane ${current?'current':''}" data-slot="${s.start}" data-offset="${s.offset}" data-type="${planned?'plan':'entry'}">${byHour.get(s.key).join('')}${planLayers(layers.get(s.key))}${marker}</div>`
  })
}
function daily(data,plans,cats,tags,now,compare) {
  const ticks='<div class="ticks">'+[0,10,20,30,40,50,60].map(n=>`<span>${n}</span>`).join('')+'</div>'
  const actual=track(data,cats,tags,now)
  const expected=compare?track({...data,rows:plans},cats,tags,now,true):[]
  const titles=compare?`<b>计划</b><span></span><b>实际</b>${ticks}`:''
  const rows=data.slots.map((s,i)=>`${expected[i]??''}<span class="hour">${hourName(s.key)}</span>${actual[i]}`).join('')
  return `<div class="daily ${compare?'compare':''}" style="--count:${data.slots.length}">${titles}<span></span>${ticks}${rows}</div>`
}
function weekly(days,cats,tags,day,now,planned,from,until) {
  days=days.map(d=>({...d,slots:d.slots.filter(s=>s.key>=from && s.key<until)}))
  const keys=[...new Set(days.flatMap(d=>d.slots.map(s=>s.key)))].sort((a,b)=>a-b)
  const pct=100/keys.length
  const axis=keys.map(k=>`<span class="hour">${hourName(k)}</span>`).join('')
  const columns=days.map(data=>{
    const background=keys.map(key=>{
      const slot=data.slots.find(s=>s.key===key)
      return slot?`<div class="cell vslot" data-slot="${slot.start}" data-offset="${slot.offset}" data-type="${planned?'plan':'entry'}"></div>`:'<div class="cell skipped"></div>'
    }).join('')
    const layers=[]
    const blocks=data.rows.map(row=>{
      const c=cats.get(row.category)
      const label=tag(row,c,planned,data.date,tags)
      const segments=[]
      for (const part of fragments(row,data.slots)) {
        const index=keys.indexOf(part.key)
        const prev=segments.at(-1)
        if(prev && prev.to===index+part.a) prev.to=index+part.b
        else segments.push({from:index+part.a,to:index+part.b})
      }
      if(planned)for(const {from,to} of segments)layers.push({a:pct*from,b:pct*to,color:c.colorHex})
      const first=data.slots[0],last=data.slots.at(-1)
      const canStart=row.endTs && row.startTs>=first?.start
      const canEnd=row.endTs && row.endTs<=last?.end
      return segments.map(({from,to},i)=>`<button class="tile${planned && row.done?' done':''}" ${label.attrs}
        style="${colors(c)};top:${pct*from}%;height:${pct*(to-from)}%">
        <span>${label.badges}<span${row.notes?.trim()?' class="flow-note"':''}>${label.name}</span></span><span>${label.range}</span><span>${duration(row.to-row.from)}</span>
        ${canStart && !i?'<i data-resize="start" title="拖动调整开始时间"></i>':''}
        ${canEnd && i===segments.length-1?'<i data-resize="end" title="拖动调整结束时间"></i>':''}</button>`).join('')
    }).join('')
    const current=data.slots.find(s=>s.start<=now && now<s.end)
    const marker=current?`<i class="needle" style="top:${pct*(keys.indexOf(current.key)+current.offset+(now-current.start)/hour)}%"></i>`:''
    return `<div data-date="${data.date}" class="weekcol ${data.date===day?'selected':''}">${background}${blocks}${planLayers(layers,true)}${marker}</div>`
  }).join('')
  return `<div class="weekly" data-end="${pad(until)}" style="--count:${keys.length}"><div class="hours">${axis}</div>${columns}</div>`
}
function strip(days,day,now,todos) {
  return `<div class="weekline"><button data-shift="-7" aria-label="上周" title="上周">‹</button>
    <div class="daystrip">${header(days,day,now,todos)}</div>
    <button data-shift="7" aria-label="下周" title="下周">›</button></div>`
}
export function taskStrip(todos,day,now) {
  return strip(weekDays(day).map(date=>({date,rows:[]})),day,now,todos)
}
export function tools(categories,compare,icon,link=false,simple=false) {
  const modes=simple?{record:'记录',assign:'关联'}:
    compare?{record:'记录',edit:'修改',done:'完成'}:{record:'记录',edit:'修改'}
  if(link)modes.link='关联'
  if(!simple)modes.assign='关联'
  return `<div class="tools">
    <div class="palette">${categories.map(c=>`<button data-paint="${c.id}" style="${colors(c)}" title="${esc(c.name)}">${esc(c.name)}</button>`).join('')}</div>
    <div class="tool-tabs" role="group" aria-label="方块交互模式">${Object.entries(modes).map(([id,name])=>
      `<button data-tool="${id}">${icon({record:'grid',edit:'note',done:'check',link:'link',assign:'link'}[id])}${name}</button>`).join('')}</div>
  </div>`
}
export const snapOptions=[1,5,10,15,30].map(n=>`<option value="${n}">${n} 分钟</option>`).join('')
function allDay(state,day){
  const rows=state.todos.filter(t=>!t.startTs && dayStart(t.date)===day)
  const pages=Math.ceil(rows.length/4)
  const remaining=rows.filter(t=>!t.done).length
  const label=rows.length && !remaining?'<s>全天待办</s>':'全天待办'
  return `<details class="all-day"><summary><span>${label} ${remaining} ▾</span></summary>
    <div class="all-menu">${pages>1?`<div class="all-pager"><button data-page="-1" disabled>上一页</button><span>1 / ${pages}</span><button data-page="1">下一页</button></div>`:''}
    ${rows.map((t,i)=>{
      const c=state.categories.find(c=>c.id===t.category)
      return `<button ${i>=4?'hidden':''} data-all="${t.id}" class="${t.done?'checked':''}" style="--tag:${c?.colorHex??'var(--muted)'}"><span>${t.done?'✓ ':''}${esc(t.text)}</span><small>${esc(c?.name??'未分类')}</small></button>`
    }).join('')||'<p class="hint">当天没有未排时的待办</p>'}
    <button data-quick-task>＋ 添加待办</button></div></details>`
}
function hoursPicker(id,value,min,max,label){
  return `<select id="${id}" aria-label="${label}">${Array.from({length:max-min+1},(_,i)=>
    `<option value="${i+min}" ${value===i+min?'selected':''}>${pad(i+min)}:00</option>`).join('')}</select>`
}
export function calendarView(state,day,now,mode,icon,tasks=false,windowHours={from:6,until:24,kind:'plan'}) {
  const agenda=mode==='weekTodo',week=mode==='week'||agenda,compare=mode==='compare'
  const {from,until,kind}=windowHours
  const planned=agenda && kind==='plan'
  const days=weekDays(day).map(date=>({date,slots:hourSlots(date),rows:slices(state.entries,date,now)}))
  const selected=days.find(d=>d.date===day)
  const plans=compare?slices(state.todos.filter(t=>t.startTs),day,now):[]
  const cats=new Map(state.categories.map(c=>[c.id,c]))
  const shown=planned?days.map(d=>({...d,rows:slices(state.todos.filter(t=>t.startTs),d.date,now)})):days
  const tags=new Map((state.tags??[]).map(t=>[t.id,{name:t.name,colorHex:t.colorHex??state.categories.find(c=>c.id===t.category)?.colorHex??'#17332b'}]))
  const grid=week?weekly(shown,cats,tags,day,now,planned,agenda?from:0,agenda?until:24):daily(selected,plans,cats,tags,now,compare)
  const rows=week?days.flatMap(d=>d.rows):selected.rows
  const total=sum(rows)
  const live=rows.some(e=>!e.endTs) && (week?days:[selected]).some(d=>d.date===dayStart(now))
  const focus=document.body.classList.contains('focus-grid')
  const html=`<section class="calendar ${week?'seven':''}" data-day="${day}">
    <div class="heading"><h2>${agenda?'周待办':week?'不周山':compare?'计划与变化':day===dayStart(now)?'今日方块':'每日方块'}</h2>
    <div class="row">
      ${tasks?`<button class="link quick-task" data-quick-task>${icon('plus')}待办</button>`:''}
      ${agenda?`<select id="weekKind" aria-label="周待办内容"><option value="plan">计划</option><option value="entry" ${planned?'':'selected'}>实际</option></select>`:''}
      <select id="snap" aria-label="拖选精度">${snapOptions}</select>
      <button id="expand" aria-pressed="${focus}">${icon(focus?'shrink':'expand')}${focus?'退出全屏':'全屏'}</button>
    </div></div>
    ${strip(days,day,now,tasks?state.todos:null)}
    <div class="actionline">
      ${tasks?allDay(state,day):''}
      <select id="collisionMode" aria-label="记录重叠时"><option value="ask">每次询问</option><option value="overwrite">直接覆盖</option><option value="gaps">只填空白</option></select>
      ${tasks?`<select id="repeatScope" aria-label="修改重复待办时" title="修改重复待办时，全部修改会保留已完成和单独修改过的待办">
        <option value="one">重复 · 仅本次</option><option value="all">重复 · 改全部</option><option value="ask">重复 · 每次询问</option>
      </select>`:''}
      ${agenda?`<div class="hour-window">${hoursPicker('hourFrom',from,0,23,'显示开始小时')}–${hoursPicker('hourUntil',until,1,24,'显示结束小时')}</div>`:''}
      <span id="selection" aria-live="polite"></span><button data-clear hidden>取消</button>
      ${state.undo?'<button data-undo aria-label="撤销上次操作">撤销</button>':''}</div>
    <div class="workbench">${grid}${tools(state.categories,compare||planned,icon,compare)}</div>
    <div class="chartfoot"><span>${week?'全周':'当日'}已记录 <b ${live?'data-since="'+(now-total)+'"':''}>${duration(total)}</b></span>
      <span>${agenda?'显示 '+pad(from)+':00 – '+pad(until)+':00':compare?'计划 '+duration(sum(plans)):week?'点日期查看当天':'每行 1 小时'}</span></div>
  </section>`
  return {html,rows,live}
}

// Generate at local wall-clock times, then send absolute timestamps to the server.
export function repeatRanges(start,end,frequency,count,direction){
  if(!(end>start)) throw Error('结束时间必须晚于开始时间')
  if(!frequency) return [[start,end]]
  if(![1,-1].includes(direction)) throw Error('请选择重复方向')
  if(!Number.isInteger(count) || count<2 || count>90) throw Error('请填写 2 至 90 次，含本次')
  const ranges=[[start,end]]
  const origin=wall(start)
  let offset=0
  for(let i=1;i<count;i++){
    if(frequency==='monthly'){
      const d=wall(start)
      d.setUTCMonth(origin.getUTCMonth()+direction*i+1,0)
      d.setUTCDate(Math.min(origin.getUTCDate(),d.getUTCDate()))
      offset=Math.round((d-origin)/86400000)
    }else{
      do { offset+=direction*(frequency==='weekly'?7:1) }
      while(frequency==='weekday' && [0,6].includes(wall(shiftDay(start,offset)).getUTCDay()))
    }
    const pair=[start,end].map(ts=>{
      const d=wall(ts)
      d.setUTCDate(d.getUTCDate()+offset)
      const value=instant(d)
      if(!Number.isFinite(value) || +wall(value)!==+d) throw Error('重复时段遇到不存在的本地时间，请调整')
      return value
    })
    ranges.push(pair)
  }
  ranges.sort((a,b)=>a[0]-b[0])
  if(ranges.some(([a,b],i)=>a>=b || (i && a<ranges[i-1][1]))) throw Error('重复的时间块相互重叠，请缩短时长')
  return ranges
}

// An hour is a separate button. Lay out one continuous note across those buttons.
let noteLayout
export function flowNotes(panel,state){
  noteLayout?.disconnect()
  const grid=panel.querySelector('.daily')
  if(!grid?.querySelector('.flow-note')) return
  const tags=new Map((state.tags??[]).map(t=>[t.id,{name:t.name,colorHex:state.categories.find(c=>c.id===t.category)?.colorHex??'#17332b'}]))
  const context=document.createElement('canvas').getContext('2d')
  const segmenter=new Intl.Segmenter(undefined,{granularity:'grapheme'})
  noteLayout=new ResizeObserver(()=>{
    const remaining=new Map()
    for(const span of grid.querySelectorAll('.flow-note')){
      const {plan,entry}=span.closest('.tile').dataset
      const key=plan??entry
      if(!remaining.has(key)){
        const row=(plan?state.todos:state.entries).find(r=>r.id===key)
        remaining.set(key,row.notes.trim())
      }
      const text=remaining.get(key)
      if(!text || !span.clientWidth){span.textContent='';continue}
      const css=getComputedStyle(span)
      context.font=css.fontWeight+' '+css.fontSize+' '+css.fontFamily
      const width=span.clientWidth-parseFloat(css.paddingLeft)-parseFloat(css.paddingRight)-1
      let line='',used=0
      for(const {segment} of segmenter.segment(text)){
        if(segment.includes('\n')){used+=segment.length;break}
        if(context.measureText(line+segment).width>width)break
        line+=segment
        used+=segment.length
      }
      span.textContent=line
      remaining.set(key,text.slice(used))
    }
  })
  for(const node of grid.querySelectorAll('.flow-note')) noteLayout.observe(node.closest('.tile'))
}
