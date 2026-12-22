import {stamp} from './timeline.mjs'
import {shiftDay} from './model.mjs'

const clamp=(v,lo,hi)=>Math.min(hi,Math.max(lo,v))
const hour=3600000
const hints={
  record:'拖选时段后点右侧分类 · 未选时切换计时',
  edit:'点方块查看详情 · 拖动可移动，拖两端调时长',
  done:'点计划方块完成，再点可取消'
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

export function askOverlap(description,choices,onGap,onOverwrite,gapLabel='仅使用空白时段'){
  const dialog=document.querySelector('#overlap')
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

export function gridControls(panel,{read,send,message}) {
  let tool='record',selection,drag,ignore,frame
  const bubble=document.createElement('output')
  bubble.className='range-preview'
  bubble.hidden=true
  document.body.append(bubble)
  let step=Number(localStorage.getItem('timelog.snap'))
  if(![1,5,10,15,30].includes(step)) step=15
  const grid=()=>panel.querySelector('.daily')
  const day=()=>Number(panel.querySelector('.calendar')?.dataset.day)
  // Resolve collisions before sending one versioned, undoable operation.
  function commitRange(s,source,category){
    const {start,end,planned,version}=s
    if(source?.startTs===start && source.endTs===end) return
    const records=planned?read().todos:read().entries
    const {hits,gaps}=availability(records,source?.id,start,end)
    const exact=!source && hits.length===1 && hits[0].startTs===start && hits[0].endTs===end
    function applyRange(startTs,endTs,overwrite=false){
      if(read().version!==version) return message(new Error('记录已更新，请重新选择时段'))
      // Keep the original block ID and notes when repainting its entire range.
      if(exact && overwrite)
        return send({type:'reclassify',id:hits[0].id,planned,category})
      const type=source?(planned?'movePlan':'move'):(planned?'paintPlan':'paint')
      send({type,id:source?.id??crypto.randomUUID(),splitId:crypto.randomUUID(),startTs,endTs,category,overwrite})
    }
    if(!hits.length) return applyRange(start,end)
    const range=(a,b)=>stamp(a,true).slice(11)+' – '+(b===shiftDay(s.day,1)?'24:00:00':stamp(b,true).slice(11))
    const name=id=>read().categories.find(c=>c.id===id)?.name??'未分类'
    const description=exact ? range(start,end)+' · '+name(hits[0].category)+' → '+name(category)+'，保留原备注。' :
      range(start,end)+' 与 '+hits.length+' 个'+(planned?'计划':'时间块')+'重叠。'+
      (gaps.length?'仅使用空白会将时长调整为所选区间。':'目标时段没有空白。')+
      (hits.some(r=>!r.endTs)?'覆盖后，正在计时的记录将从覆盖结束处继续。':'')
    askOverlap(description,gaps.map(([a,b])=>range(a,b)),gaps.length?i=>applyRange(...gaps[i]):null,
      ()=>applyRange(start,end,true))
  }
  function paintPreview(){
    const rail=panel.querySelector('.workbench')
    bubble.hidden=true
    if(!rail) return
    const s=selection
    panel.querySelector('[data-clear]').hidden=!s
    const status=panel.querySelector('#selection')
    const label=s?`${s.planned?'计划':'实际'} ${stamp(s.start)} – ${s.end===shiftDay(day(),1)?'24:00':stamp(s.end)}`:''
    status.textContent=s?.invalid?s.invalid:s?label+(s.move?(s.overlap?' · 时段重叠':' · 松开保存'):s.overlap?' · 点分类处理重叠':' · 点分类记录'):hints[tool]
    rail.classList.toggle('selecting',!!s)
    for(const lane of rail.querySelectorAll('.lane')){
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
    const anchor=drag?.x??(box.left+box.width*(parseFloat(lane.style.getPropertyValue('--from'))+
      parseFloat(lane.style.getPropertyValue('--span'))/2)/100)
    bubble.textContent=label+(s.invalid?' · '+s.invalid:s.overlap?' · 重叠':'')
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
    paintPreview()
  }
  function refresh(){
    const el=grid()
    if(!el || (selection && (selection.day!==day() || selection.store!==read().store ||
       selection.compare!==el.classList.contains('compare')))) cancel()
    if(!el) return
    if(selection && !selection.move){
      selection.version=read().version
      selection.overlap=overlaps(selection)
    }
    if(tool==='done' && !el.classList.contains('compare')) tool='record'
    el.dataset.tool=tool
    panel.querySelector('#snap').value=String(step)
    for(const b of panel.querySelectorAll('[data-tool]')) b.setAttribute('aria-pressed',b.dataset.tool===tool)
    paintPreview()
  }
  function point(d,x,y){
    const rect=d.lanes[0].getBoundingClientRect()
    // Rows have fractional CSS heights on phones. Measure actual boundaries.
    const i=d.lanes.findIndex(l=>y<l.getBoundingClientRect().bottom)
    const lane=d.lanes.at(i),offset=Number(lane.dataset.offset)
    const minute=60*(clamp((x-rect.left)/rect.width,offset,1)-offset)
    return Number(lane.dataset.slot)+Math.round(minute/step)*step*60000
  }
  function overlaps(s,id){
    return (s.planned?read().todos:read().entries).some(r=>r.id!==id && r.startTs<s.end && (r.endTs??Infinity)>s.start)
  }
  function preview(d,x,y){
    const at=point(d,x,y), unit=step*60000
    const last=d.planned?d.until:Math.min(Date.now(),d.until)
    let start=Math.min(d.anchor,at),end=Math.max(d.anchor,at)
    let invalid=d.blocked
    if(d.row && !invalid){
      const row=d.row
      // Vertical moves keep the exact minute even near a snap boundary.
      const vertical=Math.abs(x-d.x0)<5
      const delta=(vertical?point(d,d.x0,y):at)-d.anchor
      const edge=vertical && Math.abs(delta)>=hour?null:d.edge
      if(edge==='start'){
        start=clamp(row.startTs+delta,d.day,row.endTs-60000)
        end=row.endTs
      }else if(edge==='end'){
        start=row.startTs
        end=clamp(row.endTs+delta,row.startTs+60000,d.until)
      }else{
        const length=row.endTs-row.startTs
        start=clamp(row.startTs+delta,d.day,d.until-length)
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
    selection={start,end,planned:d.planned,day:d.day,compare:d.compare,version:d.version,store:read().store,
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
  panel.addEventListener('pointerdown',e=>{
    ignore=null
    const lane=e.target.closest('.lane')
    if(!lane || e.button!==0 || !e.isPrimary || tool==='done') return
    const planned=lane.dataset.type==='plan'
    const tile=e.target.closest('.tile')
    const date=day(),until=shiftDay(date,1)
    const d={pointer:e.pointerId,x0:e.clientX,y0:e.clientY,version:read().version,
      lanes:[...grid().querySelectorAll(`[data-type="${lane.dataset.type}"]`)],planned,
      day:date,until,compare:grid().classList.contains('compare')}
    d.anchor=point(d,e.clientX,e.clientY)
    if(tool==='edit'){
      if(!tile) return
      d.row=(planned?read().todos:read().entries).find(r=>r.id===(tile.dataset.plan??tile.dataset.entry))
      if(!d.row) return
      if(!d.row.endTs) d.blocked='请先停止计时'
      else if(d.row.startTs<date || d.row.endTs>until) d.blocked='跨日请点按编辑'
      const bounds=tile.getBoundingClientRect()
      if(bounds.width>=18 && d.row.endTs-d.row.startTs>=60000){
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
    drag.moved=true
    drag.x=e.clientX
    drag.y=e.clientY
    preview(drag,e.clientX,e.clientY)
    cancelAnimationFrame(frame)
    frame=requestAnimationFrame(autoScroll)
  })
  panel.addEventListener('pointerup',e=>{
    if(!drag || e.pointerId!==drag.pointer) return
    const d=drag
    drag=null
    cancelAnimationFrame(frame)
    if(!d.moved && Math.hypot(e.clientX-d.x0,e.clientY-d.y0)<5) return
    ignore=d.pointer
    preview(d,e.clientX,e.clientY)
    if(d.row && selection?.invalid){
      const reason=selection.invalid
      cancel()
      message(new Error(reason))
    }else if(d.row && selection){
      const range=selection
      cancel()
      commitRange(range,d.row)
    }
  })
  for(const type of ['pointercancel','lostpointercapture']){
    panel.addEventListener(type,e=>{
      if(drag?.pointer!==e.pointerId) return
      ignore=drag.pointer
      if(drag.row) cancel()
      else {drag=null;paintPreview()}
    })
  }
  function setStep(value){
    step=Number(value)
    localStorage.setItem('timelog.snap',step)
    cancel()
  }
  panel.addEventListener('change',e=>{if(e.target.id==='snap') setStep(e.target.value)})
  function click(e) {
    const b=e.target.closest('button')
    if(ignore!=null && e.target.closest('.daily')){
      ignore=null
      return true
    }
    if(b?.dataset.tool){
      if(tool===b.dataset.tool) return true
      tool=b.dataset.tool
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
    if(b?.dataset.paint){
      const category=b.dataset.paint
      if(selection?.invalid){message(new Error(selection.invalid));return true}
      if(selection){
        const range=selection
        cancel()
        commitRange(range,null,category)
      }else{
        const active=read().entries.find(r=>!r.endTs)
        if(active?.category!==category) send({type:'start',category,at:Date.now(),id:crypto.randomUUID(),target:active?.id??null})
      }
      return true
    }
    if(!e.target.closest('.daily')) return false
    if(tool==='done'){
      const row=read().todos.find(t=>t.id===b?.dataset.plan)
      if(row) send({type:'check',id:row.id,done:!row.done})
      return true
    }
    if(selection){cancel();return true}
    return false
  }
  return {refresh,click,cancel,setStep,getStep:()=>step,busy:()=>!!drag,selected:()=>!!selection}
}
