import {stamp,ink} from './timeline.mjs'
import {wall,instant} from './calendar.mjs'
import {dayStart,shiftDay} from './model.mjs'

const clamp=(v,lo,hi)=>Math.min(hi,Math.max(lo,v))
const hour=3600000
const policies=['ask','overwrite','gaps']

function rangeLabel(a,b,day,seconds=false){
  const next=shiftDay(day,1)
  if(a<day || b>next){
    const fmt=t=>stamp(t,true).slice(5,seconds?19:16).replace('T',' ')
    return fmt(a)+' – '+fmt(b)
  }
  const clock=t=>seconds?stamp(t,true).slice(11):stamp(t)
  return clock(a)+' – '+(b===next?(seconds?'24:00:00':'24:00'):clock(b))
}

export function availability(records,id,start,end){
  const hits=records.filter(r=>r.id!==id && r.startTs && r.startTs<end && (r.endTs??Infinity)>start)
    .sort((a,b)=>a.startTs-b.startTs)
  const gaps=[]
  let cursor=start
  for(const r of hits){
    if(cursor<r.startTs) gaps.push([cursor,r.startTs])
    cursor=Math.max(cursor,r.endTs??Infinity)
  }
  if(cursor<end) gaps.push([cursor,end])
  return {hits,gaps}
}

export function askOverlap(description,choices,onGap,onOverwrite,gapLabel='仅使用空白时段',onStack){
  const dialog=document.querySelector('#overlap')
  const stack=dialog.querySelector('#stackPlans')
  stack.hidden=!onStack
  stack.onclick=()=>{dialog.close();onStack?.()}
  const gap=dialog.querySelector('#gap')
  dialog.querySelector('#collision').textContent=description
  gap.replaceChildren(...choices.map((label,i)=>new Option(label,i)))
  dialog.querySelector('#gapLabel').hidden=!choices.length
  const useGap=dialog.querySelector('#useGap')
  useGap.textContent=gapLabel
  useGap.disabled=!onGap
  useGap.onclick=()=>{dialog.close();onGap(gap.selectedIndex)}
  dialog.querySelector('#overwrite').onclick=()=>{dialog.close();onOverwrite()}
  dialog.querySelector('#keepOriginal').onclick=()=>dialog.close()
  dialog.showModal()
  dialog.querySelector('#keepOriginal').focus()
}

export function gridControls(panel,{selectedDay,sourceDate,previewDay,read,send,message,editTask,scheduleTask,quickTodo}) {
  let sorting,linkSource,assignSource
  let tool='record',selection,drag,ignore,frame
  const bubble=document.createElement('output')
  bubble.className='range-preview'
  bubble.hidden=true
  document.body.append(bubble)
  const planStack=document.createElement('div')
  planStack.className='plan-stack'
  planStack.hidden=true
  document.body.append(planStack)
  const hidePlanStack=()=>{planStack.hidden=true}
  document.addEventListener('pointerdown',e=>{
    if(!planStack.hidden && !planStack.contains(e.target))hidePlanStack()
  },true)
  document.addEventListener('keydown',e=>{if(e.key==='Escape')hidePlanStack()})
  let step=Number(localStorage.getItem('timelog.snap'))
  if(![1,5,10,15,30].includes(step)) step=15
  const grid=()=>panel.querySelector('.daily,.weekly,.ledger')
  let policy=localStorage.getItem('timelog.collision')
  if(!policies.includes(policy))policy='ask'
  const day=()=>Number(panel.querySelector('.calendar')?.dataset.day)
  // Resolve collisions before sending one versioned, undoable operation.
  function commitRange(s,source,category,tag){
    const links=tag?{tagIds:[tag]}:{}
    const {start,end,planned,version}=s
    if(source?.startTs===start && source.endTs===end) return
    const records=planned?read().todos:read().entries
    const {hits,gaps}=availability(records,source?.id,start,end)
    const exact=!s.task && !source && hits.length===1 && hits[0].startTs===start && hits[0].endTs===end
    function applyRange(startTs,endTs,overwrite=false,stack=false){
      const extraSplits=planned && overwrite?hits.slice(1).map(()=>crypto.randomUUID()):[]
      if(read().version!==version) return message(new Error('记录已更新，请重新选择时段'))
      if(s.task){
        const {id,text,notes='',category:cat}=s.task
        return send({...links,type:'seriesPlan',editing:true,id,text,notes,category:category??cat,
          slots:[[id,startTs,endTs,crypto.randomUUID()]],endTs,overwrite,stack,extraSplits})
      }
      // Keep the original block ID and notes when repainting its entire range.
      if(exact && overwrite)
        return send({...links,type:'reclassify',id:hits[0].id,planned,category})
      const type=source?(planned?'movePlan':'move'):(planned?'paintPlan':'paint')
      send({...links,type,id:source?.id??crypto.randomUUID(),splitId:crypto.randomUUID(),startTs,endTs,category,overwrite,stack,extraSplits})
    }
    if(!hits.length) return applyRange(start,end)
    if(!source && policy==='overwrite')return applyRange(start,end,true)
    if(!source && policy==='gaps'){
      if(!gaps.length)return message(new Error('所选时段没有空白'))
      if(s.task || gaps.length===1)return applyRange(...gaps[0])
      if(gaps.length>90)return message(new Error('空白时段过多，请缩小范围'))
      const slots=gaps.map(([a,b])=>[crypto.randomUUID(),a,b,crypto.randomUUID()])
      return send({...links,type:planned?'seriesPlan':'series',slots,id:slots[0][0],endTs:slots.at(-1)[2],
        category,notes:'',text:read().categories.find(c=>c.id===category).name})
    }
    const range=(a,b)=>rangeLabel(a,b,s.day,true)
    const name=id=>read().categories.find(c=>c.id===id)?.name??'未分类'
    const description=exact ? range(start,end)+' · '+name(hits[0].category)+' → '+name(category)+'，保留原备注。' :
      range(start,end)+' 与 '+hits.length+' 个'+(planned?'计划':'时间块')+'重叠。'+
      (gaps.length?'仅使用空白会将时长调整为所选区间。':'目标时段没有空白。')+
      (hits.some(r=>!r.endTs)?'覆盖后，正在计时的记录将从覆盖结束处继续。':'')
    askOverlap(description,gaps.map(([a,b])=>range(a,b)),gaps.length?i=>applyRange(...gaps[i]):null,
      ()=>applyRange(start,end,true),undefined,planned?()=>applyRange(start,end,false,true):null)
  }
  function paintPreview(){
    const rail=panel.querySelector('.workbench')
    bubble.hidden=true
    if(!rail) return
    const s=selection
    panel.querySelector('[data-clear]').hidden=!s
    const status=panel.querySelector('#selection')
    const label=s?`${s.planned?'计划':'实际'} ${rangeLabel(s.start,s.end,s.day)}`:''
    status.textContent=s?.invalid??label
    rail.classList.toggle('selecting',!!s)
    for(const lane of rail.querySelectorAll('.lane,.vslot')){
      const at=Number(lane.dataset.slot)
      const offset=Number(lane.dataset.offset)
      const left=s?Math.max(s.start,at):0, right=s?Math.min(s.end,at+hour*(1-offset)):0
      if(!s || s.planned!==(lane.dataset.type==='plan') || left>=right){
        lane.classList.remove('marked')
        continue
      }
      lane.classList.add('marked')
      lane.style.setProperty('--from',100*(offset+(left-at)/hour)+'%')
      lane.style.setProperty('--span',100*(right-left)/hour+'%')
    }
    if(!s) return
    const lanes=rail.querySelectorAll('.marked')
    const lane=lanes[s.reverse?0:lanes.length-1]
    if(!lane) return
    const box=lane.getBoundingClientRect()
    if(box.bottom<0 || box.top>innerHeight) return
    const vertical=lane.matches('.vslot')
    const anchor=drag?.x??(vertical?box.left+box.width/2:(box.left+box.width*(parseFloat(lane.style.getPropertyValue('--from'))+
      parseFloat(lane.style.getPropertyValue('--span'))/2)/100))
    bubble.textContent=label+(s.task&&!s.task.category?' · 点分类安排':'')+(s.invalid?' · '+s.invalid:s.overlap?' · 重叠':'')
    bubble.classList.toggle('warning',!!s.invalid || s.overlap)
    bubble.hidden=false
    const top=drag?.y??box.top
    bubble.style.left=clamp(anchor-bubble.offsetWidth/2,4,innerWidth-bubble.offsetWidth-4)+'px'
    bubble.style.top=clamp(top>bubble.offsetHeight+50?top-bubble.offsetHeight-(drag?42:6):box.bottom+8,4,innerHeight-bubble.offsetHeight-4)+'px'
  }
  for(const event of ['scroll','resize']) window.addEventListener(event,()=>{if(selection) paintPreview()},{passive:true})
  function cancel(){
    if(frame) cancelAnimationFrame(frame)
    drag=null
    selection=null
    linkSource=null
    paintPreview()
  }
  function refresh(){
    const el=grid()
    if(drag?.list)return
    if(!el || (selection && (selection.viewDay!==day() || selection.week!==el.matches('.weekly') || selection.store!==read().store ||
       selection.compare!==el.classList.contains('compare')))) cancel()
    if(tool==='link' && !panel.querySelector('button[data-tool=link]'))tool='record'
    if(tool==='assign' && !panel.querySelector('button[data-tool=assign]'))tool='record'
    if(!el){
      for(const b of panel.querySelectorAll('[data-tool]')) b.setAttribute('aria-pressed',b.dataset.tool===tool)
      if(tool==='assign')paintAssign()
      return
    }
    if(selection && !selection.move){
      if(selection.task){
        const task=read().todos.find(t=>t.id===selection.task.id)
        if(!task || task.startTs)return cancel()
        selection.task=task
      }
      selection.version=read().version
      selection.overlap=overlaps(selection)
    }
    if(tool==='done' && !panel.querySelector('[data-tool=done]')) tool='record'
    el.dataset.tool=tool
    if(!el.matches('.ledger')){
      panel.querySelector('#snap').value=String(step)
      panel.querySelector('#collisionMode').value=policy
    }
    for(const b of panel.querySelectorAll('[data-tool]')) b.setAttribute('aria-pressed',b.dataset.tool===tool)
    paintPreview()
    const source=tool==='link' && linkSource?.day===day() && read()[linkSource.actual?'entries':'todos'].find(t=>t.id===linkSource.id)
    if(!source)linkSource=null
    for(const tile of panel.querySelectorAll('.tile[data-plan],.tile[data-entry],.task-title,[data-all]'))
      tile.classList.toggle('link-source',!!source && (linkSource.actual?tile.dataset.entry:tile.dataset.plan??tile.dataset.memo??tile.dataset.all)===source.id)
    const foot=panel.querySelector('.calendar .chartfoot span:last-child')
    if(foot){
      foot.dataset.normal??=foot.textContent
      foot.textContent=tool==='link'?(source?(linkSource.actual?'点待办关联 · '+stamp(source.startTs):'点实际块关联 · '+source.text):'点待办和实际块，顺序不限'):foot.dataset.normal
    }
    for(const b of panel.querySelectorAll('button[data-paint]'))b.disabled=tool==='link'
    if(tool==='assign')paintAssign(foot)
  }
  function paintAssign(foot){
    for(const tile of panel.querySelectorAll('.tile[data-entry],.ledger .entry[data-entry]'))
      tile.classList.toggle('link-source',assignSource?.kind==='entry' && tile.dataset.entry===assignSource.id)
    for(const tile of panel.querySelectorAll('.tile[data-plan],.task-title'))
      tile.classList.toggle('link-source',assignSource?.kind==='todo' &&
        (tile.dataset.plan??tile.dataset.memo)===assignSource.id)
    for(const b of panel.querySelectorAll('button[data-paint]'))
      b.classList.toggle('assign-source',!!assignSource && assignSource.kind!=='entry' && assignSource.kind!=='todo' &&
        (assignSource.kind==='tag'?b.dataset.tag===assignSource.id:!b.dataset.tag && b.dataset.paint===assignSource.id))
    if(foot)foot.textContent=!assignSource?'点分类/标签、实际块或待办块，顺序不限':
      assignSource.kind==='entry'?'再点分类/标签应用，或点待办块关联':
      assignSource.kind==='todo'?'再点分类/标签应用，或点实际块关联':'再点时间块或待办完成关联'
  }
  function point(d,x,y){
    const rect=d.lanes[0].getBoundingClientRect()
    // Rows have fractional CSS heights on phones. Measure actual boundaries.
    const i=d.lanes.findIndex(l=>y<l.getBoundingClientRect().bottom)
    const lane=d.lanes.at(i),offset=Number(lane.dataset.offset)
    if(d.week){
      const box=lane.getBoundingClientRect()
      const minutes=60*(clamp((y-box.top)/box.height,offset,1)-offset)
      return Number(lane.dataset.slot)+Math.round(minutes/step)*step*60000
    }
    const minute=60*(clamp((x-rect.left)/rect.width,offset,1)-offset)
    return Number(lane.dataset.slot)+Math.round(minute/step)*step*60000
  }
  function overlaps(s,id){
    return (s.planned?read().todos:read().entries).some(r=>r.id!==id && r.startTs<s.end && (r.endTs??Infinity)>s.start)
  }
  function preview(d,x,y){
    if(d.week && d.row && !d.edge){
      const lane=document.elementFromPoint(x,y)?.closest('.weekcol')?.querySelector('.vslot')
      if(lane)Object.assign(d,track(lane))
    }
    const at=point(d,x,y), unit=step*60000
    const last=d.planned?(d.row?Infinity:d.until):Math.min(Date.now(),d.until)
    let start=Math.min(d.anchor,at),end=Math.max(d.anchor,at)
    let invalid=d.blocked
    if(d.row && !invalid){
      const row=d.row
      // Vertical moves keep the exact minute even near a snap boundary.
      const vertical=!d.week && Math.abs(x-d.x0)<5
      const delta=d.week && d.edge
        ? point(d,x,y-d.grabOffset)-point(d,x,d.y0-d.grabOffset)
        : (vertical?point(d,d.x0,y):at)-d.anchor
      const edge=vertical && Math.abs(delta)>=hour?null:d.edge
      d.adjustment={edge,delta}
      if(edge==='start'){
        start=clamp(row.startTs+delta,d.first,row.endTs-60000)
        end=row.endTs
      }else if(edge==='end'){
        start=row.startTs
        end=clamp(row.endTs+delta,row.startTs+60000,d.until)
      }else{
        const length=row.endTs-row.startTs
        // Visible hours constrain the pointer, not the extent of a plan.
        start=d.planned?row.startTs+delta:clamp(row.startTs+delta,d.first,d.until-length)
        end=start+length
      }
    }else if(start===end){
      start=Math.min(d.until-unit,start)
      end=start+unit
    }
    if(!invalid && end>last){
      if(!d.row && start<last) end=last
      else invalid='未来时间请用计划'
    }
    selection={start,end,viewDay:day(),week:!!d.week,task:d.task,planned:d.planned,day:d.day,compare:d.compare,version:d.version,store:read().store,
      move:!!d.row,invalid,reverse:at<d.anchor}
    selection.overlap=overlaps(selection,d.row?.id)
    paintPreview()
  }
  function autoScroll(){
    if(!drag?.moved || document.body.classList.contains('fit')) return
    const delta=drag.y<34?-8:drag.y>innerHeight-34?8:0
    if(!delta) return
    const old=scrollY
    window.scrollBy(0,delta)
    if(scrollY!==old){
      preview(drag,drag.x,drag.y)
      frame=requestAnimationFrame(autoScroll)
    }
  }
  function track(lane){
    const column=lane.closest('.weekcol')
    const date=column?Number(column.dataset.date):day()
    const planned=lane.dataset.type==='plan'
    const lanes=[...(column??grid()).querySelectorAll('[data-type="'+lane.dataset.type+'"]')]
    return {week:!!column,day:date,first:column?Number(lanes[0].dataset.slot):date,planned,lanes,compare:grid().matches('.compare'),
      until:column?Number(lanes.at(-1).dataset.slot)+hour:shiftDay(date,1)}
  }
  function listTarget(d,under,y){
    panel.querySelector('.drop-before,.drop-after')?.classList.remove('drop-before','drop-after')
    d.insert=null
    const row=under?.closest('.todo')
    const id=row?.querySelector('[data-grip]')?.dataset.grip
    const target=read().todos.find(t=>t.id===id)
    if(!target || target.id===d.task.id || !!target.startTs!==!!d.task.startTs)return
    const box=row.getBoundingClientRect(),before=y<box.top+box.height/2
    row.classList.add(before?'drop-before':'drop-after')
    d.insert={target,before}
  }
  function dropList(d){
    panel.querySelector('.drop-before,.drop-after')?.classList.remove('drop-before','drop-after')
    const t=d.task
    if(d.version!==read().version)return message(new Error('记录已更新，请重新拖动'))
    if(d.insert){
      const {target,before}=d.insert
      if(!t.startTs){
        const ids=[...panel.querySelectorAll('[data-grip]')].map(b=>b.dataset.grip).filter(id=>{
          const r=read().todos.find(x=>x.id===id)
          return r && !r.startTs && r.date===target.date && id!==t.id
        })
        ids.splice(ids.indexOf(target.id)+(before?0:1),0,t.id)
        return send({type:'orderTasks',id:t.id,ids,date:sourceDate(target.date)})
      }
      const length=t.endTs-t.startTs
      const startTs=before?target.startTs-length:target.endTs
      return send({type:'movePlan',id:t.id,startTs,endTs:startTs+length,stack:true})
    }
    if(d.hover==null){
      if(selectedDay()!==d.origin)previewDay(d.origin)
      return
    }
    if(selectedDay()!==d.hover)previewDay(d.hover)
    if(!t.startTs)return send({type:'retodo',id:t.id,date:sourceDate(d.hover),text:t.text,notes:t.notes,category:t.category,done:t.done})
    const startTs=instant(+wall(d.hover)+(+wall(t.startTs)-+wall(dayStart(t.startTs))))
    if(startTs!==t.startTs)send({type:'movePlan',id:t.id,startTs,endTs:startTs+t.endTs-t.startTs,stack:true})
  }
  function taskPreview(d,x,y){
    d.menu?.classList.add('lifting')
    const under=document.elementFromPoint(x,y)
    if(d.list)listTarget(d,under,y)
    const pick=under?.closest('.daystrip [data-pick]')
    const date=pick?Number(pick.dataset.pick):null
    if(d.hover!==date){
      clearTimeout(d.timer)
      d.hover=date
      if(date!==null && date!==selectedDay() && drag===d){
        d.timer=setTimeout(()=>{
          if(drag===d && d.hover===date)previewDay(date)
        },350)
      }
    }
    if(pick){
      selection=null
      paintPreview()
      if(drag===d){
        bubble.textContent=stamp(date,true).slice(5,10)+(d.list?' · 保留原排期':' · 松开移至全天，继续拖到计划栏排时')
        bubble.classList.remove('warning')
        bubble.hidden=false
        bubble.style.left=clamp(x-bubble.offsetWidth/2,4,innerWidth-bubble.offsetWidth-4)+'px'
        bubble.style.top=Math.max(4,pick.getBoundingClientRect().top-bubble.offsetHeight-6)+'px'
      }
      return
    }
    if(d.list){bubble.hidden=true;return}
    const lane=under?.closest('.lane')??under?.closest('.weekcol')?.querySelector('.vslot')
    selection=null
    if(!lane || lane.dataset.type!=='plan')return paintPreview()
    Object.assign(d,track(lane))
    const length=d.task.startTs?d.task.endTs-d.task.startTs:Math.max(30,step)*60000
    const start=Math.min(point(d,x,y),d.until-step*60000)
    selection={start,end:d.task.startTs?start+length:Math.min(d.until,start+length),day:d.day,
      viewDay:day(),week:d.week,planned:true,task:d.task,compare:d.compare,version:d.version,store:read().store}
    selection.overlap=overlaps(selection)
    paintPreview()
  }
  // The left time label is the drag handle on touch screens, so the rest
  // of the ledger still scrolls and accepts inline note edits.
  function sortable(el){
    const row=read().entries.find(r=>r.id===el?.dataset.entry)
    const date=Number(grid().dataset.day)
    return row?.endTs && row.startTs>=date && row.endTs<=shiftDay(date,1)
  }
  panel.addEventListener('pointerdown',e=>{
    const row=e.target.closest('.ledger .entry')
    if(tool!=='edit'||!row||!e.isPrimary||e.button!==0||e.target.closest('[data-quick-note],textarea'))return
    const d=sorting={row,x:e.clientX,y:e.clientY,id:e.pointerId,version:read().version}
    d.timer=setTimeout(()=>{
      if(!sortable(row))return message(new Error('仅可排序当天已结束的记录'))
      row.setPointerCapture(d.id)
      row.classList.add('lifting')
      d.active=true
    },340)
  })
  function endSort(e){
    const d=sorting
    if(!d || d.id!==e.pointerId)return
    clearTimeout(d.timer)
    sorting=null
    if(!d.active)return
    d.row.classList.remove('lifting')
    d.target?.classList.remove('drop')
    ignore=d.id
    if(e.type==='pointerup' && d.target && d.version===read().version)
      send({type:'reorderEntries',id:d.row.dataset.entry,to:d.target.dataset.entry})
  }
  panel.addEventListener('pointermove',e=>{
    const d=sorting
    if(!d||d.id!==e.pointerId)return
    if(!d.active){
      if(Math.hypot(e.clientX-d.x,e.clientY-d.y)>8)endSort(e)
      return
    }
    if(e.clientY<65 || e.clientY>innerHeight-35)window.scrollBy(0,e.clientY<65?-12:12)
    d.target?.classList.remove('drop')
    const row=document.elementFromPoint(e.clientX,e.clientY)?.closest('.ledger .entry')
    d.target=row && row!==d.row && sortable(row)?row:null
    d.target?.classList.add('drop')
  })
  for(const name of ['pointerup','pointercancel','lostpointercapture'])window.addEventListener(name,endSort)
  // Extend the grab area into empty space, never over a neighbouring block.
  function weeklyGrip(column,tile,e){
    const reach=e.pointerType==='touch'?18:12
    if(tile){
      const box=tile.getBoundingClientRect()
      const y=e.clientY-box.top,x=(e.clientX-box.left)/box.width
      const h=Math.min(reach,box.height*.28)
      // Stagger the two grips so short blocks still have a movable centre.
      const edge=e.target.closest('[data-resize]')?.dataset.resize ??
        (y<h || (x<.4 && y<Math.min(reach,box.height*.65))?'start':
         y>box.height-h || (x>.6 && box.height-y<Math.min(reach,box.height*.65))?'end':null)
      return tile.querySelector('[data-resize="'+edge+'"]')
    }
    let nearest,distance=reach
    for(const grip of column.querySelectorAll('[data-resize]')){
      const box=grip.parentElement.getBoundingClientRect()
      const start=grip.dataset.resize==='start'
      const gap=start?box.top-e.clientY:e.clientY-box.bottom
      if(gap>=0 && gap<distance){nearest=grip;distance=gap}
    }
    return nearest
  }
  panel.addEventListener('pointerdown',e=>{
    ignore=null
    if(e.button!==0 || !e.isPrimary)return
    const grip=e.target.closest('[data-grip]')
    if(grip){
      const task=read().todos.find(t=>t.id===grip.dataset.grip)
      drag={task,list:true,origin:selectedDay(),pointer:e.pointerId,x0:e.clientX,y0:e.clientY,version:read().version,ready:e.pointerType==='mouse'}
      panel.setPointerCapture(e.pointerId)
      const hold=drag
      hold.press=setTimeout(()=>{if(drag===hold){hold.ready=true;grip.style.color='var(--brand)'}},270)
      return
    }
    if(tool==='link'||tool==='done'||tool==='assign')return
    const base={pointer:e.pointerId,x0:e.clientX,y0:e.clientY,version:read().version}
    const item=e.target.closest('[data-all]')
    if(item && (tool==='record'||tool==='edit')){
      const task=read().todos.find(t=>t.id===item.dataset.all)
      if(!task || !panel.querySelector('[data-type=plan]'))return
      drag={...base,task,origin:day(),menu:item.closest('details')}
      item.setPointerCapture(e.pointerId)
      return
    }
    const lane=e.target.closest('.lane')??e.target.closest('.weekcol')?.querySelector('.vslot')
    if(!lane)return
    const d={...base,...track(lane)}
    const {planned,until}=d
    let tile=e.target.closest('.tile')
    d.anchor=point(d,e.clientX,e.clientY)
    if(tool==='edit'){
      if(d.week){
        const grip=weeklyGrip(lane.closest('.weekcol'),tile,e)
        if(grip){
          tile=grip.parentElement
          d.edge=grip.dataset.resize
          const box=tile.getBoundingClientRect()
          d.grabOffset=e.clientY-(d.edge==='start'?box.top:box.bottom)
        }
      }
      if(!tile) return
      d.row=(planned?read().todos:read().entries).find(r=>r.id===(tile.dataset.plan??tile.dataset.entry))
      if(!d.row) return
      if(planned)d.candidates=plansAt(e.clientX,e.clientY)
      if(!d.row.endTs) d.blocked='请先停止计时'
      else if(!planned && !d.edge && (d.row.startTs<d.first || d.row.endTs>until)) d.blocked='超出显示范围，请点按编辑'
      const bounds=tile.getBoundingClientRect()
      if(!d.week && bounds.width>=18 && d.row.endTs-d.row.startTs>=60000){
        const grip=Math.min(e.pointerType==='touch'?26:18,bounds.width*0.28)
        if(e.clientX-bounds.left<grip && d.row.startTs>=Number(lane.dataset.slot)) d.edge='start'
        if(bounds.right-e.clientX<grip && d.row.endTs<=Number(lane.dataset.slot)+hour) d.edge='end'
      }
    }
    drag=d
    ;(tile??lane).setPointerCapture(e.pointerId)
  })
  // Keep a captured grid drag local even when the finger crosses the viewport edge.
  panel.addEventListener('touchmove',e=>{
    if(drag && e.touches.length===1 && e.cancelable) e.preventDefault()
  },{passive:false})
  panel.addEventListener('dragstart',e=>{if(e.target.closest('.daily')) e.preventDefault()})
  panel.addEventListener('pointermove',e=>{
    if(!drag || e.pointerId!==drag.pointer) return
    if(!drag.moved && Math.hypot(e.clientX-drag.x0,e.clientY-drag.y0)<5) return
    if(e.cancelable) e.preventDefault()
    // Keep capture on the persistent panel when a date switch replaces the grid.
    if(drag.list && !drag.ready)return
    if(drag.row && drag.compare && drag.planned && !drag.task && document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-pick]')){
      drag.task=drag.row
      drag.origin=day()
      cancelAnimationFrame(frame)
    }
    if(drag.task && !panel.hasPointerCapture(e.pointerId))panel.setPointerCapture(e.pointerId)
    drag.moved=true
    drag.x=e.clientX
    drag.y=e.clientY
    if(drag.task)return taskPreview(drag,e.clientX,e.clientY)
    preview(drag,e.clientX,e.clientY)
    cancelAnimationFrame(frame)
    frame=requestAnimationFrame(autoScroll)
  })
  panel.addEventListener('pointerup',e=>{
    if(!drag || e.pointerId!==drag.pointer) return
    const d=drag
    drag=null
    cancelAnimationFrame(frame)
    clearTimeout(d.press)
    if(d.list){
      clearTimeout(d.timer)
      bubble.hidden=true
      panel.querySelector('[data-grip="'+d.task.id+'"]')?.style.removeProperty('color')
      if(d.moved)dropList(d)
      return
    }
    if(!d.moved && Math.hypot(e.clientX-d.x0,e.clientY-d.y0)<5) return
    ignore=d.pointer
    if(d.row && d.compare && d.planned && document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-pick]')){
      d.task=d.row
      d.origin??=day()
    }
    if(d.task){
      taskPreview(d,e.clientX,e.clientY)
      if(d.menu){d.menu.classList.remove('lifting');d.menu.open=false}
      clearTimeout(d.timer)
      if(d.hover!=null){
        const {id,category,text,notes,done}=d.task
        if(d.version!==read().version)return message(new Error('记录已更新，请重新拖动'))
        if(day()!==d.hover)previewDay(d.hover)
        if(d.task.startTs || d.origin!==d.hover)send({type:'retodo',id,date:sourceDate(d.hover),category,text,notes,done})
        return
      }
      if(selection?.task?.category){
        const range=selection
        cancel()
        commitRange(range,d.row??null,range.task.category)
      }else if(!selection){
        if(day()!==d.origin)previewDay(d.origin)
        message(new Error('请拖到日期或计划时间栏'))
      }
      return
    }
    preview(d,e.clientX,e.clientY)
    if(d.row && selection?.invalid){
      const reason=selection.invalid
      cancel()
      message(new Error(reason))
    }else if(d.row && selection){
      const range=selection
      cancel()
      if(d.candidates?.length>1)choosePlan(d.candidates,d,{x:d.x??d.x0,y:d.y??d.y0})
      else commitRange(range,d.row)
    }
  })
  for(const type of ['pointercancel','lostpointercapture']){
    panel.addEventListener(type,e=>{
      if(drag?.pointer!==e.pointerId) return
      if(type==='lostpointercapture' && drag.task && e.target!==panel && panel.hasPointerCapture(e.pointerId))return
      const taskDrag=drag.task && drag
      clearTimeout(drag.timer)
      clearTimeout(drag.press)
      if(drag.list)listTarget(drag,null,0)
      ignore=drag.pointer
      drag.menu?.classList.remove('lifting')
      if(drag.row || drag.task){
        cancel()
        if(taskDrag && selectedDay()!==taskDrag.origin)previewDay(taskDrag.origin)
      }
      else {drag=null;paintPreview()}
    })
  }
  function setStep(value){
    step=Number(value)
    localStorage.setItem('timelog.snap',step)
    cancel()
  }
  panel.addEventListener('change',e=>{if(e.target.id==='snap') setStep(e.target.value)})
  panel.addEventListener('change',e=>{
    if(e.target.id==='collisionMode'){
      policy=e.target.value
      localStorage.setItem('timelog.collision',policy)
    }
  })
  document.addEventListener('pointerdown',e=>{
    const menu=panel.querySelector('.all-day[open]')
    if(menu && !menu.contains(e.target))menu.open=false
  })
  function plansAt(x,y){
    return [...new Set(document.elementsFromPoint(x,y).filter(el=>el.matches('.tile[data-plan]')).map(el=>el.dataset.plan))]
  }
  function applyAssign(source,target){
    const planned=target.kind==='todo'
    const row=read()[planned?'todos':'entries'].find(r=>r.id===target.id)
    if(!row)return
    if(source.kind==='category'){
      const name=read().categories.find(c=>c.id===source.id)?.name
      if(row.category!==source.id){send({type:'reclassify',id:row.id,planned,category:source.id});message({message:'关联成功 · 已改为分类「'+name+'」'})}
      else message({message:'已经是分类「'+name+'」'})
    }else{
      const name=read().tags?.find(t=>t.id===source.id)?.name
      if(!(row.tagIds??[]).includes(source.id)){send({type:'tagEntry',id:row.id,planned,tagId:source.id});message({message:'关联成功 · 已加标签「'+name+'」'})}
      else message({message:'已经有标签「'+name+'」'})
    }
  }
  function assignTarget(kind,id){
    if(assignSource && assignSource.kind!=='entry' && assignSource.kind!=='todo'){
      applyAssign(assignSource,{kind,id});assignSource=null
    }else if(assignSource && assignSource.kind!==kind){
      const entry=read().entries.find(r=>r.id===(kind==='entry'?id:assignSource.id))
      const todo=read().todos.find(t=>t.id===(kind==='todo'?id:assignSource.id))
      if(entry && todo){
        if(todo.routine && entry.routine && todo.routine!==entry.routine &&
          !confirm('此时间块已关联其他重复任务，是否替换？原标签和备注都会保留。'))return
        send({type:'linkTodo',id:entry.id,todoId:todo.id})
        message({message:'关联成功 · 待办的备注和标签已追加到实际时间块'})
      }
      assignSource=null
    }else{
      assignSource={kind,id}
      message({message:'已选中'+(kind==='todo'?'待办块':'实际时间块')+' · 再点分类/标签，或点另一类时间块关联'})
    }
    refresh()
  }
  function pickSource(id,actual=false){
    if(!linkSource || linkSource.actual===actual || linkSource.day!==day()){
      linkSource={id,actual,day:day()}
    }else{
      const todo=read().todos.find(t=>t.id===(actual?linkSource.id:id))
      const entry=read().entries.find(t=>t.id===(actual?id:linkSource.id))
      if(todo && entry){
        if(todo.routine && entry.routine && todo.routine!==entry.routine &&
          !confirm('此时间块已关联其他重复任务，是否替换？原标签和备注都会保留。'))return
        send({type:'linkTodo',id:entry.id,todoId:todo.id})
      }
      linkSource=null
    }
    refresh()
  }
  // The chosen plan can be longer or shorter than the topmost block.
  // Replay the gesture on its own endpoints, never copy the preview's times.
  function draggedPlan(d,row){
    const {edge,delta}=d.adjustment
    if(edge==='start')return [clamp(row.startTs+delta,d.first,row.endTs-60000),row.endTs]
    if(edge==='end')return [row.startTs,clamp(row.endTs+delta,row.startTs+60000,d.until)]
    return [row.startTs+delta,row.endTs+delta]
  }
  function choosePlan(ids,gesture,point){
    const modal=document.querySelector('#planPicker')
    const done=tool==='done'
    const title=gesture?'选择要调整时间的计划':tool==='link'||tool==='assign'?'选择要关联的待办':done?'选择要切换完成状态的计划':'选择要修改的计划'
    modal.querySelector('h2').textContent=title
    modal.querySelector('button').onclick=()=>modal.close()
    const rows=read().todos.filter(t=>ids.includes(t.id)).sort((a,b)=>a.startTs-b.startTs)
    const buttons=rows.map(t=>{
      const c=read().categories.find(c=>c.id===t.category)
      const button=document.createElement('button')
      button.style.borderLeftColor=c.colorHex
      button.style.background=c.colorHex
      button.style.color=ink(c.colorHex)
      const title=document.createElement('b'),detail=document.createElement('small')
      title.textContent=(t.done?'✓ ':'')+t.text
      detail.textContent=stamp(t.startTs)+' – '+stamp(t.endTs)+' · '+c.name+(t.notes?' · '+t.notes:'')
      if(gesture){
        const [start,end]=draggedPlan(gesture,t)
        detail.textContent=stamp(t.startTs)+' – '+stamp(t.endTs)+' → '+rangeLabel(start,end,gesture.day)
      }
      button.append(title,detail)
      button.onclick=()=>{
        hidePlanStack()
        if(modal.open)modal.close()
        const row=read().todos.find(r=>r.id===t.id)
        if(!row)return message(new Error('计划已移除'))
        if(gesture){
          if(read().version!==gesture.version)return message(new Error('记录已更新，请重新拖动'))
          const [startTs,endTs]=draggedPlan(gesture,row)
          if(startTs!==row.startTs || endTs!==row.endTs)
            send({type:'movePlan',id:row.id,startTs,endTs,stack:true})
        }else if(tool==='link')pickSource(row.id)
        else if(tool==='assign')assignTarget('todo',row.id)
        else if(done)send({type:'check',id:row.id,done:!row.done})
        else scheduleTask(row)
      }
      return button
    })
    if(point){
      const head=document.createElement('small')
      head.textContent=title+' · '+rows.length+' 个重叠'
      planStack.replaceChildren(head,...buttons)
      planStack.hidden=false
      const w=planStack.offsetWidth,h=planStack.offsetHeight
      planStack.style.left=Math.min(Math.max(8,point.x-w/2),innerWidth-w-8)+'px'
      planStack.style.top=(point.y-h-10>=8?point.y-h-10:Math.min(point.y+14,innerHeight-h-8))+'px'
      buttons[0]?.focus({preventScroll:true})
    }else{
      modal.querySelector('.plan-list').replaceChildren(...buttons)
      modal.showModal()
    }
  }
  function click(e) {
    const b=e.target.closest('button')
    if(ignore!=null && e.target.closest('.daily,.weekly,.all-day,.ledger .entry')){
      ignore=null
      return true
    }
    if(b?.dataset.page){
      const menu=b.closest('.all-menu')
      const items=[...menu.querySelectorAll('[data-all]')]
      const pages=Math.ceil(items.length/4)
      const n=Number(menu.dataset.index??0)+Number(b.dataset.page)
      menu.dataset.index=n
      items.forEach((item,i)=>item.hidden=Math.floor(i/4)!==n)
      menu.querySelector('.all-pager span').textContent=(n+1)+' / '+pages
      menu.querySelector('[data-page="-1"]').disabled=n===0
      menu.querySelector('[data-page="1"]').disabled=n===pages-1
      return true
    }
    if(b?.dataset.all){
      const task=read().todos.find(t=>t.id===b.dataset.all)
      b.closest('details').open=false
      if(tool==='link')pickSource(task.id)
      else if(tool==='done')send({type:'check',id:task.id,done:!task.done})
      else if(tool==='edit') editTask(task)
      else if(selection?.planned && !selection.invalid){
        const range={...selection,task}
        if(!task.category){selection=range;paintPreview()}
        else{cancel();commitRange(range,null,task.category)}
      }else scheduleTask(task)
      return true
    }
    if(b?.dataset.tool){
      if(tool===b.dataset.tool) return true
      tool=b.dataset.tool
      assignSource=null
      cancel()
      refresh()
      return true
    }
    if(b?.hasAttribute('data-clear')){cancel();return true}
    if(b?.hasAttribute('data-undo')){
      const undo=read().undo
      if(undo) send({type:'undoPaint',target:undo.operationId})
      return true
    }
    if(b?.dataset.paint && tool==='assign'){
      const source=b.dataset.tag?{kind:'tag',id:b.dataset.tag}:{kind:'category',id:b.dataset.paint}
      if(assignSource?.kind==='entry'||assignSource?.kind==='todo'){
        applyAssign(source,assignSource);assignSource=null
      }else{
        assignSource=source
        const name=source.kind==='tag'?read().tags?.find(t=>t.id===source.id)?.name:read().categories.find(c=>c.id===source.id)?.name
        message({message:'已选中'+(source.kind==='tag'?'标签':'分类')+'「'+name+'」 · 再点时间块或待办'})
      }
      refresh()
      return true
    }
    if(b?.dataset.paint && tool==='record' && b.closest('.todo-tools')){
      quickTodo?.(b.dataset.paint,b.dataset.tag)
      return true
    }
    if(b?.dataset.paint){
      const category=b.dataset.paint
      if(selection?.invalid){message(new Error(selection.invalid));return true}
      if(selection){
        const range=selection
        cancel()
        commitRange(range,null,category,b.dataset.tag)
      }else{
        if(grid()?.matches('.ledger') && tool==='edit')return true
        const active=read().entries.find(r=>!r.endTs)
        if(active?.category!==category || (active.tagIds??[]).join()!==(b.dataset.tag??'')) send({tagIds:b.dataset.tag?[b.dataset.tag]:[],type:'start',category,at:Date.now(),id:crypto.randomUUID(),target:active?.id??null})
      }
      return true
    }
    if(tool==='assign' && b?.matches('.task-title')){
      assignTarget('todo',b.dataset.plan??b.dataset.memo)
      return true
    }
    if(tool==='assign' && b?.closest('.ledger') && b?.dataset.entry){
      assignTarget('entry',b.dataset.entry)
      return true
    }
    if(tool==='link' && b?.matches('.task-title')){
      pickSource(b.dataset.plan??b.dataset.memo)
      return true
    }
    if(!e.target.closest('.daily,.weekly')) return false
    if(!selection && b?.dataset.plan && e.detail){
      const ids=plansAt(e.clientX,e.clientY)
      if(ids.length>1){choosePlan(ids,null,{x:e.clientX,y:e.clientY});return true}
    }
    if(tool==='assign'){
      if(b?.dataset.entry)assignTarget('entry',b.dataset.entry)
      else if(b?.dataset.plan)assignTarget('todo',b.dataset.plan)
      else {assignSource=null;refresh()}
      return true
    }
    if(tool==='link'){
      if(b?.dataset.plan)pickSource(b.dataset.plan)
      else if(b?.dataset.entry)pickSource(b.dataset.entry,true)
      else {linkSource=null;refresh()}
      return true
    }
    if(tool==='done'){
      const row=read().todos.find(t=>t.id===b?.dataset.plan)
      if(row) send({type:'check',id:row.id,done:!row.done})
      return true
    }
    if(selection){cancel();return true}
    return false
  }
  return {refresh,click,cancel,setStep,getStep:()=>step,busy:()=>!!drag||!!sorting,selected:()=>!!selection}
}
