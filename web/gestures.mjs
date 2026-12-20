import {stamp} from './timeline.mjs'
import {shiftDay} from './model.mjs'

const clamp=(v,lo,hi)=>Math.min(hi,Math.max(lo,v))
const hour=3600000
const hints={
  record:'拖选时段后点右侧分类 · 未选时切换计时',
  edit:'点方块查看详情 · 拖动可移动，拖两端调时长',
  done:'点计划方块完成，再点可取消'
}

export function gridControls(panel,{read,send,move,message}) {
  let tool='record',selection,drag,ignore,frame
  let step=Number(localStorage.getItem('timelog.snap'))
  if(![1,5,10,15,30].includes(step)) step=15
  const grid=()=>panel.querySelector('.daily')
  const day=()=>Number(panel.querySelector('.calendar')?.dataset.day)
  function paintPreview(){
    const rail=panel.querySelector('.workbench')
    if(!rail) return
    const s=selection
    panel.querySelector('[data-clear]').hidden=!s
    const status=panel.querySelector('#selection')
    const label=s?`${s.planned?'计划':'实际'} ${stamp(s.start)} – ${s.end===shiftDay(day(),1)?'24:00':stamp(s.end)}`:''
    status.textContent=s?.invalid?'未来时段请在计划栏安排':s?label+(s.move?' · 松开修改':s.overlap?' · 点分类覆盖':' · 点分类记录'):hints[tool]
    rail.classList.toggle('selecting',!!s)
    for(const lane of rail.querySelectorAll('.lane')){
      const at=Number(lane.dataset.slot)
      const offset=Number(lane.dataset.offset)
      const left=s?Math.max(s.start,at):0, right=s?Math.min(s.end,at+hour*(1-offset)):0
      if(!s || s.invalid || s.planned!==(lane.dataset.type==='plan') || left>=right){
        lane.classList.remove('marked')
        continue
      }
      lane.classList.add('marked')
      lane.style.setProperty('--from',100*(offset+(left-at)/hour)+'%')
      lane.style.setProperty('--span',100*(right-left)/hour+'%')
    }
  }
  function cancel(){
    if(frame) cancelAnimationFrame(frame)
    drag=null
    selection=null
    paintPreview()
  }
  function refresh(){
    const el=grid()
    if(drag || !el || (selection && (selection.day!==day() || selection.version!==read().version ||
       selection.compare!==el.classList.contains('compare')))) cancel()
    if(!el) return
    if(tool==='done' && !el.classList.contains('compare')) tool='record'
    el.dataset.tool=tool
    panel.querySelector('#snap').value=String(step)
    for(const b of panel.querySelectorAll('[data-tool]')) b.setAttribute('aria-pressed',b.dataset.tool===tool)
    paintPreview()
  }
  function point(d,x,y){
    const rect=d.lanes[0].getBoundingClientRect()
    const i=clamp(Math.floor((y-rect.top)/rect.height),0,d.lanes.length-1)
    const lane=d.lanes[i],offset=Number(lane.dataset.offset)
    const minute=60*(clamp((x-rect.left)/rect.width,offset,1)-offset)
    return Number(lane.dataset.slot)+Math.round(minute/step)*step*60000
  }
  function preview(d,x,y){
    const at=point(d,x,y), unit=step*60000
    const last=d.planned?d.until:Math.min(Date.now(),d.until)
    let start=Math.min(d.anchor,at),end=Math.max(d.anchor,at)
    if(d.row){
      const row=d.row
      const delta=at-d.anchor
      if(d.edge==='start'){
        start=clamp(row.startTs+delta,d.day,row.endTs-60000)
        end=row.endTs
      }else if(d.edge==='end'){
        start=row.startTs
        end=clamp(row.endTs+delta,row.startTs+60000,last)
      }else{
        const length=row.endTs-row.startTs
        start=clamp(row.startTs+delta,d.day,last-length)
        end=start+length
      }
    }else if(start===end){
      start=Math.min(d.until-unit,start)
      end=start+unit
    }
    end=Math.min(end,last)
    if(end<=start){
      selection={invalid:true,day:d.day,version:d.version,compare:d.compare}
      paintPreview()
      return
    }
    const rows=d.planned?read().todos:read().entries
    selection={start,end,planned:d.planned,day:d.day,compare:d.compare,version:d.version,move:!!d.row,
      overlap:rows.some(r=>r.id!==d.row?.id && r.startTs<end && (r.endTs??Infinity)>start)}
    paintPreview()
  }
  function autoScroll(){
    if(!drag?.moved) return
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
      if(!d.row?.endTs || d.row.startTs<date || d.row.endTs>until || d.row.endTs-d.row.startTs<60000) return
      const bounds=tile.getBoundingClientRect()
      if(bounds.width>34){
        if(e.clientX-bounds.left<10 && d.row.startTs>=Number(lane.dataset.slot)) d.edge='start'
        if(bounds.right-e.clientX<10 && d.row.endTs<=Number(lane.dataset.slot)+hour) d.edge='end'
      }
    }
    drag=d
    ;(tile??lane).setPointerCapture(e.pointerId)
  })
  panel.addEventListener('pointermove',e=>{
    if(!drag || e.pointerId!==drag.pointer) return
    if(!drag.moved && Math.hypot(e.clientX-drag.x0,e.clientY-drag.y0)<5) return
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
    if(!d.moved) return
    ignore=d.pointer
    preview(d,e.clientX,e.clientY)
    if(d.row && selection && !selection.invalid){
      const {start,end}=selection
      cancel()
      move(d.row,{start,end},d.planned)
    }
  })
  for(const type of ['pointercancel','lostpointercapture']){
    panel.addEventListener(type,e=>{if(drag?.pointer===e.pointerId) cancel()})
  }
  function setStep(value){
    step=Number(value)
    localStorage.setItem('timelog.snap',step)
    cancel()
  }
  panel.addEventListener('change',e=>{if(e.target.id==='snap') setStep(e.target.value)})
  function click(e) {
    const b=e.target.closest('button')
    if(ignore!=null && e.detail && e.target.closest('.daily')){
      ignore=null
      return true
    }
    if(b?.dataset.tool){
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
      if(selection?.invalid) return true
      if(selection){
        const {start,end,planned,version}=selection
        cancel()
        if(version!==read().version) message(new Error('记录已更新，请重新选择时段'))
        else send({type:planned?'paintPlan':'paint',id:crypto.randomUUID(),splitId:crypto.randomUUID(),
          startTs:start,endTs:end,category})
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
