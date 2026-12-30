import {wall,instant,localLabel} from './calendar.mjs'
import {dayStart,shiftDay,slices,goalKinds} from './model.mjs'
import {tagBadges,colors,duration,esc,pad,stamp,weekDays} from './timeline.mjs'

export const scopes={actual:'当天实际',planned:'当天计划',target:'目标分配',month:'当月平均',history:'历史累计'}
const presentations={desc:'降序',asc:'升序',clock:'实际分布'}
export const clock=m=>pad(Math.floor(m/60))+':'+pad(m%60)
export const ymd=ms=>stamp(ms,true).slice(0,10)
export const switches=(key,names,selected)=>Object.entries(names).map(([id,label])=>
  `<button data-${key}="${id}" aria-pressed="${selected===id}">${label}</button>`).join('')
const dayMs=86400000
const percent=n=>Math.round(n*1000)/10+'%'
const short=day=>localLabel(day,{month:'numeric',day:'numeric'})
function monthBounds(day) {
  const d=wall(day), year=d.getUTCFullYear(), month=d.getUTCMonth()
  return [instant(Date.UTC(year,month,1)),instant(Date.UTC(year,month+1,1))]
}

// Split only entries intersecting the requested window, in local calendar time.
export function dailyTotals(entries,start,end,now) {
  const result=new Map()
  for (const row of entries) {
    let from=Math.max(row.startTs,start)
    const until=Math.min(row.endTs??now,end)
    while (from<until) {
      const day=dayStart(from), to=Math.min(shiftDay(day,1),until)
      const bucket=result.get(day)??new Map()
      bucket.set(row.category,(bucket.get(row.category)??0)+to-from)
      result.set(day,bucket)
      from=to
    }
  }
  return result
}

export function distribution(state,day,now,scope) {
  let capacity=shiftDay(day,1)-day, rows=[], divisor=1
  const totals=new Map()
  if(scope==='month'){
    const [start,end]=monthBounds(day)
    divisor=wall(end-1).getUTCDate()
    capacity=(end-start)/divisor
    for(const bucket of dailyTotals(state.entries,start,end,now).values()){
      for(const [id,ms] of bucket) totals.set(id,(totals.get(id)??0)+ms/divisor)
    }
  } else {
    if(scope==='target'){
      capacity=dayMs
      rows=(state.allocations??[]).map(a=>({...a,from:a.startMin*60000,to:a.endMin*60000}))
    } else {
      const source=scope==='planned'?state.todos.filter(t=>t.startTs):state.entries
      rows=slices(source,day,now).map(r=>({...r,from:r.from-day,to:r.to-day}))
    }
    rows.sort((a,b)=>a.from-b.from)
    for(const r of rows) totals.set(r.category,(totals.get(r.category)??0)+r.to-r.from)
  }
  const items=state.categories.map(c=>({...c,ms:totals.get(c.id)??0})).filter(c=>c.ms>0)
  const total=items.reduce((n,c)=>n+c.ms,0)
  items.push({id:'free',name:'剩余时间',colorHex:'#e4ebe8',ms:Math.max(0,capacity-total)})
  return {items,rows,total,capacity,divisor}
}

function recent(state,day,now){
  const dates=Array.from({length:7},(_,i)=>shiftDay(day,i-6))
  const buckets=dailyTotals(state.entries,dates[0],shiftDay(day,1),now)
  const totals=dates.map(d=>[...(buckets.get(d)?.values()??[])].reduce((a,b)=>a+b,0))
  const high=Math.max(...totals,1)
  return `<section class="recent"><h2>最近七天</h2><div class="week">${dates.map((d,i)=>{
    const bars=state.categories.map(c=>{
      const ms=buckets.get(d)?.get(c.id)
      return ms?`<span style="background:${c.colorHex};height:${ms/high*100}%" title="${esc(c.name)} · ${duration(ms)}"></span>`:''
    }).join('')
    return `<button data-date="${d}" aria-pressed="${d===day}" title="${duration(totals[i])}"><small>${duration(totals[i]).slice(0,5)}</small>
      <i>${bars}</i>${wall(d).getUTCDate()}日</button>`
  }).join('')}</div></section>`
}
// Lay out the two sides independently and keep leader lines in angular order.
function pieLabels(parts,total,capacity,rotation){
  let angle=rotation*Math.PI/180
  const points=parts.filter(c=>c.ms).map(c=>{
    const mid=angle+Math.PI*c.ms/total
    angle+=2*Math.PI*c.ms/total
    return {c,x:Math.sin(mid),y:-Math.cos(mid)}
  })
  const sides=[-1,1].map(side=>points.filter(p=>p.x*side>=0).sort((a,b)=>a.y-b.y))
  const height=Math.max(234,Math.max(...sides.map(s=>s.length))*34+8)
  const labels=sides.map((items,i)=>{
    const sign=i?1:-1
    let last=-height/2-16
    return items.map(({c,x,y},index)=>{
      const top=Math.max(last+34,Math.min(y*107,height/2-18-34*(items.length-1-index)))
      last=top
      const chars=Array.from(c.name)
      const name=chars.length>8?chars.slice(0,7).join('')+'…':c.name
      const ratio=c.ms/capacity
      return `<g><title>${esc(c.name)} · ${percent(ratio)}</title>
        <polyline fill="none" stroke="${c.colorHex}" stroke-width="1.6" points="${x*90},${y*90} ${x*94},${y*94} ${sign*96},${y*94} ${sign*111},${top} ${sign*117},${top}"/>
        <text x="${sign*121}" y="${top-2}" text-anchor="${i?'start':'end'}" fill="currentColor"
          ${chars.length>5?'textLength="82" lengthAdjust="spacingAndGlyphs"':''}>${esc(name)}</text>
        <text x="${sign*121}" y="${top+13}" text-anchor="${i?'start':'end'}" fill="var(--muted)">${ratio<0.0005?'&lt;0.1%':percent(ratio)}</text></g>`
    }).join('')
  }).join('')
  return `<svg class="pie-labels" viewBox="-212 ${-height/2} 424 ${height}">${labels}</svg>`
}

const periods={all:'全部',day:'当天',week:'当周',month:'当月',year:'当年',custom:'自定义'}
const dimensions={category:'分类',tags:'标签',routines:'重复任务'}
function statSelect(key,label,choices,value){
  return `<select data-stat-filter="${key}" aria-label="${label}">${Object.entries(choices).map(([id,name])=>
    `<option value="${id}" ${value===id?'selected':''}>${name}</option>`).join('')}</select>`
}
function periodBounds(day,range,options){
  if(range==='week'){
    const first=weekDays(day)[0]
    return [first,shiftDay(first,7)]
  }
  if(range==='month')return monthBounds(day)
  if(range==='year'){
    const year=wall(day).getUTCFullYear()
    return [instant(Date.UTC(year,0,1)),instant(Date.UTC(year+1,0,1))]
  }
  if(range==='custom'){
    const start=instant(Date.parse(options.from||ymd(day)))
    const end=instant(Date.parse(options.to||ymd(day)))
    return [start,shiftDay(end,1)]
  }
  return range==='day'?[day,shiftDay(day,1)]:[0,Infinity]
}
// Count real elapsed time. The same row can contribute once to each selected tag.
export function breakdown(state,day,now,options){
  const {scope,dimension='category'}=options
  const range=scope==='history'?options.period:scope==='month'?'month':'day'
  const [start,end]=periodBounds(day,range,options)
  const divisor=scope==='month'?wall(end-1).getUTCDate():1
  const groups=new Map()
  const names=new Map((state[dimension==='category'?'categories':dimension]??[]).map(r=>[r.id,r]))
  const source=scope==='target'?state.allocations??[]:scope==='planned'?state.todos:state.entries
  for(const row of source){
    let a=scope==='target'?row.startMin*60000:Math.max(start,row.startTs)
    const b=scope==='target'?row.endMin*60000:Math.min(end,row.endTs??now)
    if(!(a<b))continue
    const keys=dimension==='tags'?row.tagIds:dimension==='routines'?[row.routine]:[row.category]
    const buckets=(keys?.length?keys:['none']).map(k=>{
      const id=k||'none'
      if(!groups.has(id)){
        const item=names.get(id)
        const cat=dimension==='category'?item:state.categories.find(c=>c.id===item?.category)
        groups.set(id,{id,name:item?.name??(dimension==='tags'?'无标签':'未关联'),color:item?.colorHex??cat?.colorHex??'#909c99',ms:0,hours:Array(24).fill(0)})
      }
      return groups.get(id)
    })
    for(const g of buckets)g.ms+=(b-a)/divisor
    while(a<b){
      const d=scope==='target'?new Date(a):wall(a)
      const next=Math.min(b,a+3600000-(+d%3600000+3600000)%3600000)
      for(const g of buckets)g.hours[d.getUTCHours()]+=next-a
      a=next
    }
  }
  return [...groups.values()].sort((a,b)=>b.ms-a.ms)
}
function insight(state,day,now,options,header){
  const {scope,dimension='category',period='all',hidden}=options
  const history=scope==='history'
  const custom=history && period==='custom'
  const groups=breakdown(state,day,now,options)
  const visible=groups.filter(g=>!hidden.has(g.id))
  const max=visible[0]?.ms||1
  const filter=groups.map(g=>`<button data-hide="${g.id}" aria-pressed="${!hidden.has(g.id)}"><i class="dot" style="background:${g.color}"></i>${esc(g.name)}</button>`).join('')
  const bars=visible.map(g=>`<div class="usage"><div class="heading"><span>${esc(g.name)}</span><b>${duration(Math.round(g.ms))}</b></div>
    <div><i style="width:${100*g.ms/max}%;background:${g.color}"></i></div></div>`).join('')
  const hours=visible.map(g=>{
    const peak=Math.max(...g.hours),h=g.hours.indexOf(peak)
    return `<div class="usage"><div class="heading"><span>${esc(g.name)}</span><small>最常在 ${pad(h)} 时</small></div>
      <div class="hour-density">${g.hours.map((ms,i)=>`<i title="${pad(i)} 点 · 累计 ${duration(ms)}" style="background:${g.color};opacity:${ms?0.25+.75*ms/peak:0}"></i>`).join('')}</div></div>`
  }).join('')
  const dates=custom?`<div class="custom-dates"><input type="date" aria-label="统计起始" data-bound="from" value="${options.from||ymd(day)}">至<input type="date" aria-label="统计截止" data-bound="to" value="${options.to||ymd(day)}"></div>`:''
  return `<section class="distribution">${header}${dates}
    <div class="heading"><h2>${({history:'历史累计',month:'当月日均',planned:'当天计划',target:'目标分配',actual:'当天实际'})[scope]}</h2><button class="link" data-recompute>重新计算</button></div>
    <div class="usage-filter">${filter}</div>
    ${bars||'<p class="hint">当前范围没有可显示的时段。</p>'}
    <p class="hint">${dimension==='tags'?'每个标签分别计入整段时长，多标签的时长会重复计入。':''}${scope==='month'?'按所选月份的全部自然日计算。':''}${dimension==='routines'?'实际时长只计入明确关联的记录。':''}</p>
    ${scope==='target'?'<button class="link" data-allocate="">＋ 分配时间</button>':''}</section>
    ${hours?`<section><h2>${scope==='target'||scope==='planned'?'时段分布':'实际分布'}</h2><p class="hint">每格一小时。同一行颜色越深，表示在该小时投入的时间越多。</p>
      <div class="heading hour-scale"><small>00</small><small>06</small><small>12</small><small>18</small><small>24</small></div>${hours}</section>`:''}`
}

export function distributionView(state,day,now,options) {
  const {scope,hidden}=options
  const header=`<div class="pills scopes">${switches('scope',options.scopes??scopes,scope)}</div>
    <div class="stat-filters">
      ${statSelect('dimension','统计维度',dimensions,options.dimension??'category')}
      ${scope==='history'?statSelect('period','时间范围',periods,options.period??'all'):''}
    </div>`
  if(scope==='history' || (options.dimension && options.dimension!=='category') || (scope==='month' && options.order.month==='clock'))
    return insight(state,day,now,options,header)+(scope==='month' && options.dimension==='category'?'<section><button class="link" data-order="desc">返回平均占比</button></section>':'')
  const order=options.order[scope]??(scope==='target'?'clock':'desc')
  const {items,rows,total,capacity,divisor}=distribution(state,day,now,scope)
  const useClock=order==='clock'
  const byId=new Map(items.map(c=>[c.id,c]))
  const groups=items.slice().sort((a,b)=>order==='asc'?a.ms-b.ms:b.ms-a.ms)
  const visible=groups.filter(c=>!hidden.has(c.id))
  const amount=visible.reduce((n,c)=>n+c.ms,0)
  // Put the median slice boundary at twelve to spread small labels over both sides.
  const sectors=visible.filter(c=>c.ms>0)
  const rotation=useClock || sectors.length<4?0:
    -360*sectors.slice(0,Math.floor(sectors.length/2)).reduce((n,c)=>n+c.ms,0)/amount
  let pos=0
  const stops=useClock?rows.flatMap(r=>{
    if(hidden.has(r.category)) return []
    const a=r.from/capacity*100,b=r.to/capacity*100
    return [`var(--gap) ${a}%`,`${byId.get(r.category).colorHex} ${a}% ${b}%`,`var(--gap) ${b}%`]
  }):sectors.map(c=>{
    const start=pos
    pos+=c.ms/amount*100
    return `${c.colorHex} ${start}% ${pos}%`
  })
  const choices=presentations
  const target=scope==='target'
  const label=scope==='month'?`全月 ${divisor} 天日均`:target?'每日已分配':scope==='planned'?'已计划':'已记录'
  const shown=hidden.size?visible.filter(c=>c.id!=='free').reduce((s,c)=>s+c.ms,0):total
  const legend=groups.map(c=>`<button class="statrow" data-hide="${c.id}" aria-pressed="${!hidden.has(c.id)}" title="显示或隐藏此分类">
    <i class="dot" style="background:${c.colorHex}"></i><span>${esc(c.name)}</span><b>${duration(c.ms)}</b>
    <small>${percent(c.ms/capacity)}</small></button>`).join('')
  const allocations=(state.allocations??[]).slice().sort((a,b)=>a.startMin-b.startMin)
  const schedule=target?`<section class="schedule"><div class="heading"><h2>每日时间分配</h2><button class="link" data-allocate="">＋ 分配时间</button></div>
    ${allocations.map(a=>`<button class="statrow" data-allocate="${a.id}"><i class="dot" style="background:${byId.get(a.category).colorHex}"></i>
    <span>${esc(byId.get(a.category).name)}</span>${clock(a.startMin)} – ${clock(a.endMin)} ›</button>`).join('')||
    '<p class="hint">设置理想的一天。每个时段每天通用，不会写入实际记录。</p>'}</section>`:''
  return `<section class="distribution">${header}
    <div class="pills sort">${switches('order',choices,order)}</div>
    ${scope==='month'?'<button class="link" data-recompute>重新计算</button>':''}<div class="dist-body"><div class="wheel ${useClock?'dial':'labeled'}">
    ${useClock?'<span>00</span><span>06</span><span>12</span><span>18</span>':''}
    ${useClock?'':pieLabels(sectors,amount,capacity,rotation)}
    <div class="donut" style="--gap:${hidden.has('free')?'#f7f9f8':'#e4ebe8'};background:${stops.length?'conic-gradient(from '+rotation+'deg, '+stops.join(',')+')':'var(--gap)'}">
      ${target&&useClock?'<button id="allocateDial" aria-label="点选表盘分配时间"></button>':''}
      <div><small>${label}</small><strong>${duration(Math.round(shown))}</strong>
      <small>${percent(shown/capacity)}</small></div>
    </div></div><div class="statlegend">${legend}
    <div class="hint">${target&&useClock?'点表盘设置时段':'点分类切换显示'} · 占比按全天计算</div></div></div></section>
    ${schedule}${recent(state,day,now)}`
}

export const summaryNames={morning:'早上总结',evening:'夜间总结'}
function noteCalendar(rows,day,mode){
  const month=mode==='month', anchor=wall(day)
  const first=month?shiftDay(day,1-anchor.getUTCDate()):day
  const start=weekDays(first)[0]
  const end=wall(first)
  if(month) end.setUTCMonth(end.getUTCMonth()+1,0)
  const last=weekDays(instant(end))[6]
  const counts=new Map()
  for(const row of rows){
    const date=ymd(row.startTs)
    counts.set(date,(counts.get(date)||0)+1)
  }
  let cells=''
  for(let date=start;date<=last;date=shiftDay(date,1)){
    const n=counts.get(ymd(date))||0
    cells+=`<button data-date="${date}" aria-pressed="${date===day}" aria-label="${ymd(date)}，${n} 条备注"
      class="${month && wall(date).getUTCMonth()!==anchor.getUTCMonth()?'outside':''}">${wall(date).getUTCDate()}<small>${n||'–'}</small></button>`
  }
  return `<div class="heading"><button class="link" data-turn="-1">‹ 上${month?'月':'周'}</button>
    <b>${month?ymd(day).slice(0,7):ymd(start)+' 至 '+ymd(last)}</b><button class="link" data-turn="1">下${month?'月':'周'} ›</button></div>
    <div class="memo-grid">${weekDays(day).map(d=>'<small>周'+'日一二三四五六'[wall(d).getUTCDay()]+'</small>').join('')}${cells}</div>
    <p class="hint">日期下方为备注数，点日期查看当天全文</p>`
}
export function noteFeed(state,day,{search,ascending,noteMode='list',noteRange='7',extra=0,since,until}) {
  const calendar=noteMode!=='list', custom=noteRange==='custom'
  const from=calendar?day:custom?since:noteRange==='all'?-Infinity:shiftDay(day,1-Number(noteRange)-extra)
  const to=!calendar && custom?until:day
  const cutoff=shiftDay(to,1), query=search.toLowerCase().trim()
  const names=new Map(state.categories.map(c=>[c.id,c]))
  names.set('morning',{colorHex:'#e4ae25',name:summaryNames.morning})
  names.set('evening',{colorHex:'#6f67b1',name:summaryNames.evening})
  const summaries=(state.summaries??[]).map(s=>({...s,startTs:s.date,category:s.kind}))
  const matches=state.entries.concat(summaries).filter(e=> e.notes.trim() &&
    (e.notes+' '+names.get(e.category).name).toLowerCase().includes(query))
  const rank=e=>e.kind==='morning'?-1:e.kind==='evening'?1:0
  const rows=matches.filter(e=>e.startTs>=from && e.startTs<cutoff)
    .sort((a,b)=>(ascending?1:-1)*(dayStart(a.startTs)-dayStart(b.startTs)||rank(a)-rank(b)||a.startTs-b.startTs))
  const more=!calendar && !custom && matches.some(e=>e.startTs<from)
  const intro=calendar?noteCalendar(matches,day,noteMode):
    `<p class="hint">${Number.isFinite(from)?ymd(from)+' 至 ':'截至 '}${ymd(to)} · 点备注查看详情</p>`
  let prev
  const html=rows.map(row=>{
    const date=ymd(row.startTs),c=names.get(row.category)
    const header=date!==prev?`<h3>${date}</h3>`:''
    prev=date
    return `${header}<div class="memo" style="${colors(c)}"><button class="memo-body" data-${row.kind?'note':'entry'}="${row.id}">
      <b>${esc(c.name)} <small>${row.kind?'':stamp(row.startTs)+'–'+(row.endTs?stamp(row.endTs):'现在')}</small> ${tagBadges(row,new Map((state.tags??[]).map(t=>[t.id,{name:t.name,colorHex:t.colorHex??state.categories.find(c=>c.id===t.category)?.colorHex??'#17332b'}])))}</b>
      <span>${esc(row.notes)}</span></button>
      <button class="link" data-note-day="${row.startTs}" aria-label="跳转到 ${date} 时间轴" title="跳转到 ${date} 时间轴">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
          <path d="M20 10c0 5-8 12-8 12S4 15 4 10a8 8 0 1 1 16 0Z"/><circle cx="12" cy="10" r="2.6"/>
        </svg>
      </button><button class="link" data-note="${row.id}">编辑</button></div>`
  }).join('')
  return intro+(html||'<p class="hint">没有符合条件的备注</p>')+
    (more?'<button data-more class="link">加载更早 7 天</button>':'')
}
export function waterfallView(state,day,now,options) {
  const mode=options.noteMode||'list', range=options.noteRange||'7'
  return `<section class="waterfall"><div class="heading"><h2>备注瀑布流</h2><button class="link" data-flip>${options.ascending?'时间正序 ↓':'时间倒序 ↑'}</button></div>
    <div class="pills">${switches('notemode',{list:'瀑布流',week:'周历',month:'月历'},mode)}</div>
    ${mode==='list'?`<div class="memo-range"><select aria-label="备注时间范围" id="memoRange">
      ${Object.entries({7:'近 7 天',30:'近 30 天',all:'全部',custom:'自定义'}).map(([k,v])=>`<option value="${k}" ${k===range?'selected':''}>${v}</option>`).join('')}</select>
      ${range==='custom'?`<input aria-label="起始日期" type="date" id="since" value="${ymd(options.since)}">至<input aria-label="结束日期" type="date" id="until" value="${ymd(options.until)}">`:''}</div>`:''}
    <input id="searchNotes" type="search" placeholder="搜索备注或分类" aria-label="搜索备注或分类" value="${esc(options.search)}">
    <div class="row">${Object.entries(summaryNames).map(([kind,name])=>`<button class="link" data-summary="${kind}">${name}</button>`).join('')}</div>
    <div id="noteFeed">${noteFeed(state,day,options)}</div></section>`
}

export function goalSeries(state,day,now,metric='heatmap',range=35) {
  if(!state.goals?.length) return []
  const trend=metric==='trend'
  const length=trend?14:metric==='progress'?1:[35,91,364].includes(range)?range:35
  const timeline={day:Array.from({length},(_,i)=>shiftDay(day,i-length+1))}
  const anchor=wall(day)
  // Sample completed weeks/months at their end and the selected period through the selected day.
  if(trend){
    timeline.week=timeline.day.map((_,i)=>i===13?day:shiftDay(weekDays(day)[0],(i-12)*7-1))
    timeline.month=timeline.day.map((_,i)=>i===13?day:instant(Date.UTC(anchor.getUTCFullYear(),anchor.getUTCMonth()+i-12,0)))
  }
  const firstDay=trend?timeline.month[0]:timeline.day[0]
  const start=Math.min(monthBounds(firstDay)[0],weekDays(firstDay)[0])
  const totals=dailyTotals(state.entries,start,shiftDay(day,1),now)
  const checks=new Map()
  for(const t of state.todos){
    if(!t.done || !t.category) continue
    const key=dayStart(t.date)+'/'+t.category
    checks.set(key,(checks.get(key)??0)+1)
  }
  return (state.goals??[]).map(goal=>{
    const count=goal.kind==='monthlyCompletionCount'
    const period=count?goal.period:goal.kind==='weeklyTotal'?'week':goal.kind==='monthlyTotal'?'month':'day'
    const maximum=goal.kind==='dailyMaximum'
    const points=timeline[trend?period:'day'].map(date=>{
      const first=period==='month'?monthBounds(date)[0]:period==='week'?weekDays(date)[0]:date
      let value=0
      for(let d=first;d<=date;d=shiftDay(d,1)){
        value+=count?(checks.get(d+'/'+goal.category)??0):(totals.get(d)?.get(goal.category)??0)/60000
      }
      const enabled=date<=now && !!(goal.mask & (1<<((wall(date).getUTCDay()+6)%7)))
      const met=enabled && (maximum?value<=goal.amount && shiftDay(date,1)<=now:value>=goal.amount)
      return {date,value,enabled,met}
    })
    return {goal,count,period,points,maximum}
  })
}

export function goalsView(state,day,now,options) {
  const {metric}=options
  const range=[35,91,364].includes(options.goalRange)?options.goalRange:35
  const cols={35:7,91:13,364:26}[range]
  const cards=goalSeries(state,day,now,metric,range).map(({goal,count,period,points,maximum})=>{
    const cat=state.categories.find(c=>c.id===goal.category)
    const last=points.at(-1)
    const ratio=last.value/goal.amount
    const description=count?({day:'每日',week:'每周',month:'每月'}[period]+'完成待办'):goalKinds[goal.kind]
    const unit=count?'次':'分钟'
    const status=!last.enabled?'未到考核日':last.met?'已达成':maximum?(ratio>1?'已超出':'未超出'):'进行中'
    // The percent is today's value against the target, not a share of days.
    const ratioText=(maximum?'已用 ':'完成 ')+percent(ratio)
    const text=p=>count?p.value+' 次':duration(Math.round(p.value*60000))
    const top=Math.max(goal.amount,...points.map(p=>p.value))
    const days=points
    const scale={day:'每天',week:'每周',month:'每月'}[period]
    // Clicking a square only inspects that day inside the card; it must not
    // move the whole app's selected date (that was impossible to undo).
    const picked=options.goalPick?.id===goal.id?days.find(p=>p.date===options.goalPick.date):null
    const buttons=days.map(p=>{
      const label=ymd(p.date)+' · '+text(p)+' · '+(!p.enabled?'未考核':p.met?'已达成':'未达成')
      return `<button data-goalpick="${goal.id}|${p.date}" aria-label="${label}" aria-pressed="${p===picked}" title="${label}" class="${!p.enabled?'inactive':p.met?'met':''}${p===picked?' picked':''}" style="--size:${percent(p.value/top)}"></button>`
    }).join('')
    const caption=picked?`${localLabel(picked.date,{month:'long',day:'numeric',weekday:'short'})} · ${text(picked)} · ${!picked.enabled?'未考核':picked.met?'已达成':'未达成'}（再点一次取消）`:
      metric==='trend'?scale+' · 虚线为目标值 · 点按查看':'深色代表达成 · 点按查看那天'
    const graph=metric==='progress'?`<div class="progress"><i style="width:${percent(Math.min(1,ratio))}"></i></div>`:
      `<div class="${metric} range-${range}" style="--threshold:${percent(goal.amount/top)};--cols:${cols}">${buttons}</div>
      <div class="graph-caption"><span>${short(days[0].date)}</span><span>${caption}</span><span>${short(day)}</span></div>`
    return `<section class="goal" style="${colors({colorHex:goal.colorHex??cat.colorHex})}"><div class="heading"><h2><i class="dot"></i>${esc(goal.text)}</h2><button class="link" data-goal="${goal.id}">编辑</button></div>
      <p class="hint">${esc(cat.name)} · ${description} ${goal.amount} ${unit}</p>
      <div class="heading"><strong>${text(last)}</strong><span>${status} · ${ratioText}</span></div>${graph}</section>`
  }).join('')
  return `<section class="goals-top"><div class="heading"><h2>一个小目标</h2><button data-goal="" class="link">＋ 添加目标</button></div>
    <div class="goal-switches"><div class="pills">${switches('metric',{heatmap:'热力图',progress:'目标进度',trend:'趋势'},metric)}</div>
    ${metric==='heatmap'?`<div class="pills" aria-label="热力图范围">${switches('goalrange',{35:'近一个月',91:'近三个月',364:'近一年'},String(range))}</div>`:''}</div>
    ${cards?'':'<p class="hint">选择一个分类，按记录时长或待办完成次数追踪目标。</p>'}</section>
    <div class="goals">${cards}</div>`
}

export function categorySelect(categories,selected,optional=false,label='分类') {
  // Native option backgrounds are ignored by some mobile pickers.
  const items=optional?[{id:'',name:'无分类'},...categories]:categories
  const current=items.find(c=>c.id===selected)??items[0]
  const style=c=>c.colorHex?colors(c):''
  return `<div class="category-field">${label}
    <input type="hidden" name="category" value="${current.id}">
    <details class="category-picker">
      <summary style="${style(current)}"><span>${esc(current.name)}</span></summary>
      <div class="choices" role="group" aria-label="分类">
        ${items.map(c=>`<button type="button" data-option="${c.id}" style="${style(c)}" aria-pressed="${current===c}">${esc(c.name)}</button>`).join('')}
      </div>
    </details></div>`
}
export function editGoal(edit,state,id) {
  const goal=state.goals?.find(g=>g.id===id)
  const kinds=Object.entries(goalKinds).map(([key,name])=>`<option value="${key}" ${goal?.kind===key?'selected':''}>${name}</option>`).join('')
  const days=[...'一二三四五六日'].map((name,i)=>`<label><input type="checkbox" value="${1<<i}" name="d${i}" ${(goal?.mask??31)&(1<<i)?'checked':''}>${name}</label>`).join('')
  const catColor=state.categories.find(c=>c.id===goal?.category)?.colorHex??state.categories[0]?.colorHex??'#127960'
  edit(goal?'编辑目标':'添加目标',`<label>目标名称<input name="text" required maxlength="80" value="${esc(goal?.text??'')}" placeholder="例如 每天创作一小时"></label>
    ${categorySelect(state.categories,goal?.category)}<label>规则<select name="kind">${kinds}</select></label>
    <label><span id="amountUnit"></span><input type="number" name="amount" min="1" max="50000" value="${goal?.amount??60}" required></label>
    <div class="goal-color"><label>热力图配色<input type="color" name="colorHex" value="${goal?.colorHex??catColor}"></label>
    <label class="finish-timer"><input type="checkbox" name="colorFollow" ${goal?.colorHex?'':'checked'}>跟随分类颜色</label></div>
    <div id="weekdays">${days}</div>
    <label id="period">周期<select name="period"><option value="day">每日</option><option value="week">每周</option><option value="month">每月</option></select></label>`,
    f=>({type:'goal',id:id||crypto.randomUUID(),category:f.category,kind:f.kind,period:f.period,text:f.text,amount:Number(f.amount),
      ...(f.colorFollow?{}:{colorHex:f.colorHex}),
      mask:Array.from({length:7},(_,i)=>Number(f['d'+i]??0)).reduce((a,b)=>a+b,0)}),id)
  const form=document.querySelector('#form')
  form.elements.period.value=goal?.period??'month'
  const syncColor=()=>{
    const follow=form.elements.colorFollow.checked
    form.elements.colorHex.disabled=follow
    if(follow)form.elements.colorHex.value=state.categories.find(c=>c.id===form.elements.category.value)?.colorHex??catColor
  }
  form.elements.colorFollow.onchange=syncColor
  form.elements.category.addEventListener('change',syncColor)
  syncColor()
  const toggle=()=>{
    const count=form.elements.kind.value==='monthlyCompletionCount'
    form.querySelector('#amountUnit').textContent=count?'目标次数（按待办所属日期）':'目标时长（分钟）'
    form.querySelector('#period').hidden=!count
    form.querySelector('#weekdays').hidden=form.elements.kind.value!=='weeklyDayMinimum'
  }
  form.elements.kind.onchange=toggle
  toggle()
}
export function editAllocation(edit,state,id,minute) {
  const list=state.allocations??[]
  const row=list.find(a=>a.id===id)
  let start=0
  for(const a of [...list].sort((a,b)=>a.startMin-b.startMin)){
    if(a.startMin>start) break
    start=a.endMin
  }
  if(start>=1440) start=0
  if(minute!==undefined) start=Math.max(Math.floor(minute/15)*15,...list.filter(a=>a.endMin<=minute).map(a=>a.endMin))
  const end=Math.min(start+60,...list.filter(a=>a.startMin>start).map(a=>a.startMin),1440)
  const minutes=t=>Number(t.slice(0,2))*60+Number(t.slice(3))
  edit(row?'编辑时间分配':'分配时间',categorySelect(state.categories,row?.category)+
    `<label>开始<input name="start" type="time" value="${clock(row?.startMin??start)}" required></label>
    <label>结束（00:00 代表当天结束）<input name="end" type="time" value="${clock((row?.endMin??end)%1440)}" required></label>`,
    f=>({type:'allocate',id:id||crypto.randomUUID(),category:f.category,startMin:minutes(f.start),endMin:minutes(f.end)||1440}),id,row??null)
}
