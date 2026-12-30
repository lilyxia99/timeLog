import {validRule,due} from './routines.mjs'
import {dayStart,shiftDay,wall,instant} from './calendar.mjs'
// Pure transitions shared by the offline client and the authoritative server.
// Times are UTC epoch milliseconds. Calendar boundaries belong to the viewer.
export class Invalid extends Error {}
export class Conflict extends Error {}
export const collections=['entries','categories','todos','goals','allocations','summaries','tags','routines']
export const goalKinds={dailyMinimum:'每天至少',dailyMaximum:'每天不超过',weeklyTotal:'本周累计',monthlyTotal:'本月累计',weeklyDayMinimum:'每周指定日',monthlyCompletionCount:'完成待办次数'}
function requireValue(ok, reason = '请求格式有误') {
  if (!ok) throw new Invalid(reason)
}
export const uuid = value => typeof value === 'string' &&
  /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(value)
function time(t) {
  requireValue(Number.isSafeInteger(t) && t > 0 && t < 8640000000000000, '时间无效')
  return t
}
function text(s, max = 10000) {
  requireValue(typeof s === 'string' && s.length <= max, '内容过长或格式有误')
  return s
}
export function neighbors(rows,id){
  const sorted=rows.filter(r=>r.startTs).sort((a,b)=>a.startTs-b.startTs || (a.endTs??Infinity)-(b.endTs??Infinity) || a.id.localeCompare(b.id))
  const i=sorted.findIndex(r=>r.id===id)
  return i<0?[]:[sorted[i-1],sorted[i+1]]
}
function checkedTags(state,ids){
  requireValue(Array.isArray(ids) && ids.length<=50,'每条记录最多关联 50 个标签')
  requireValue(ids.every(id=>state.tags?.some(t=>t.id===id)),'有标签已移除或数据尚未同步，请立即同步后重试')
  return [...new Set(ids)]
}
export function changes(state,op){
  const patch=transition(state,op)
  if(['generate','tag','routine','undoPaint'].includes(op.type))return patch
  const edited=new Set([op.id,...(Array.isArray(op.slots)?op.slots.map(x=>x[0]):[])])
  for(const key of ['todos','entries','allocations']){
    for(const row of [...(patch[key]??[])]){
      if(!edited.has(row.id))continue
      const old=state[key]?.find(t=>t.id===row.id)
      for(const field of ['linkedTodoIds','tagIds','routine','slotIndex','occurrence','exception','listOrder'])
        if(old?.[field]!==undefined && row[field]===undefined)row[field]=old[field]
      if(key==='todos'){
        if(op.projectId!==undefined){
          requireValue(uuid(op.projectId),'项目编号无效')
          row.projectId=op.projectId
        }else if(old?.projectId && old.category===row.category)row.projectId=old.projectId
        else if(old?.category!==row.category)delete row.projectId
      }
      if(op.routine!==undefined){
        const rule=state.routines?.find(r=>r.id===op.routine)
        requireValue(rule || op.routine===null,'找不到重复任务')
        row.routine=op.routine
        if((old?.routine??null)!==row.routine){
          delete row.slotIndex
          delete row.occurrence
          if(rule && !op.tagIds)row.tagIds=rule.tagIds
        }
      }
      if(op.tagIds!==undefined)row.tagIds=checkedTags(state,op.tagIds)
      if(!old?.occurrence || key!=='todos' || ['check','links'].includes(op.type))continue
      if(!op.following){row.exception=true;continue}
      const rule=state.routines.find(r=>r.id===old.routine)
      requireValue(rule && row.routine===old.routine,'重复任务关联已改变，请重新打开待办')
      requireValue(row.startTs && row.endTs,'请先选择计划时段')
      const index=ruleSlot(rule,old)
      row.slotIndex=index
      const a=wall(row.startTs,rule.zone),b=wall(row.endTs,rule.zone)
      const delta=+a-wall(old.startTs,rule.zone)
      requireValue(+b-a>0 && +b-a<86400000,'重复时段需小于一天')
      const times=rule.times.slice()
      times[index]=dateKeyTime(a)+'-'+dateKeyTime(b)
      const updated={...rule,name:row.text,notes:row.notes??'',category:row.category,tagIds:row.tagIds??[],times}
      requireValue(validRule(updated),'请检查重复时段')
      patch.routines=[updated]
      const related=state.todos.filter(t=>t.routine===rule.id && t.occurrence && t.startTs &&
        (op.allOccurrences===true || t.startTs>old.startTs) &&
        !t.done && !t.exception && !patch.todos.some(x=>x.id===t.id) && !patch.deleted?.includes(t.id))
      for(const t of related){
        const changes={category:row.category,tagIds:updated.tagIds,text:row.text,notes:updated.notes}
        if(ruleSlot(rule,t)===index && (index<rule.times.length ||
          (t.slotIndex===old.slotIndex && dateKeyTime(wall(t.startTs,rule.zone))===dateKeyTime(wall(old.startTs,rule.zone))))){
          changes.slotIndex=index
          const start=+wall(t.startTs,rule.zone)+delta
          changes.date=changes.startTs=instant(start,rule.zone)
          changes.endTs=instant(start+(+b-a),rule.zone)
          if(changes.endTs<=changes.startTs)changes.endTs=changes.startTs+(+b-a)
        }
        patch.todos.push({...t,...changes})
      }
      delete patch.undo
    }
  }
  return patch
}
// Existing occurrences may predate slot indices or a reordering of the rule.
function ruleSlot(rule,todo){
  const {times,zone}=rule
  const start=dateKeyTime(wall(todo.startTs,zone))
  const end=dateKeyTime(wall(todo.endTs,zone))
  const exact=times.indexOf(start+'-'+end)
  if(exact>=0)return exact
  if(Number.isInteger(todo.slotIndex) && times[todo.slotIndex])return todo.slotIndex
  const sameStart=times.findIndex(t=>t.startsWith(start+'-'))
  if(sameStart>=0)return sameStart
  // Restore a missing slot without replacing a different daily period.
  return times.length
}
function dateKeyTime(d){return d.toISOString().slice(11,16)}
function transition(state, op) {

  requireValue(op && uuid(op.operationId) && uuid(op.deviceId) && Number.isSafeInteger(op.version))
  if (op.version !== state.version) throw new Conflict('其他设备已修改记录')
  const {entries, categories, todos, goals=[], allocations=[], summaries=[]} = state
  const current = entries.find(e => e.endTs === null)
  const target = entries.find(e => e.id === op.id)
  function completion(previous){
    if(op.done===undefined)return previous?.done??false
    requireValue(typeof op.done==='boolean')
    return op.done
  }
  function taskNotes(previous){
    const notes=text(op.notes??previous?.notes??'')
    return notes?{notes}:{}
  }
  const category = () => {
    requireValue(categories.some(c => c.id === op.category), '找不到分类')
    return op.category
  }
  function fresh() {
    requireValue(uuid(op.id) && !collections.some(key=>state[key]?.some(r=>r.id===op.id)), '编号已存在')
    return op.id
  }
  const close = () => {
    if (!current || op.target !== current.id) throw new Conflict('计时已经改变')
    requireValue(time(op.at) >= current.startTs, '结束不能早于开始')
    return {...current, endTs:op.at}
  }
  let extraSplit=0,reserveExtra
  function replaceRange(plan,row,source,affected,splitId){
    let split=false
    const key=plan?'todos':'entries',start=row.startTs,end=row.endTs??Infinity
    const updated=[row],deleted=[],inserted=source?[]:[row.id]
    for(const old of affected){
      const left=old.startTs<start, right=old.endTs===null || old.endTs>end
      // Preserve the active timer's ID on its continuing right-hand segment.
      if(left && right){
        if(split){
          splitId=op.extraSplits?.[extraSplit++]
          if(plan && op.type==='seriesPlan') reserveExtra(splitId)
        }
        split=true
        requireValue(!inserted.includes(splitId) && uuid(splitId) && splitId!==row.id &&
          !collections.some(k=>state[k]?.some(r=>r.id===splitId)), '拆分编号无效')
        inserted.push(splitId)
      }
      if(left) updated.push({...old,id:right && !old.endTs?splitId:old.id,endTs:start})
      if(right) updated.push({...old,id:left && old.endTs?splitId:old.id,startTs:end,...(plan?{date:end}:{})})
      if(!left && !right) deleted.push(old.id)
    }
    return {[key]:updated,deleted,undo:{[key]:source?[source,...affected]:affected,deleted:inserted,operationId:op.operationId}}
  }
  function linkTask(entry,todo,starting=false,overrides=null){
    requireValue(todo && entry,'待办或时间块已移除')
    const routineId=overrides?overrides.routine:todo.routine
    const rule=state.routines?.find(r=>r.id===routineId)
    requireValue(!routineId || rule,'找不到重复任务')
    const linked=new Set(entry.linkedTodoIds??[])
    const todoNotes=overrides?overrides.notes:todo.notes
    const categoryName=categories.find(c=>c.id===entry.category)?.name
    const includeTitle=starting && (!todoNotes || (todo.text!==categoryName && todo.text!==todoNotes))
    const notes=[overrides?null:entry.notes,includeTitle?todo.text:null,linked.has(todo.id)?null:todoNotes].filter(Boolean).join('\n')
    linked.add(todo.id)
    const tagIds=checkedTags(state,[...new Set([...(entry.tagIds??[]),...(overrides?overrides.tagIds:todo.tagIds??[]),...(rule?.tagIds??[])])])
    return {...entry,notes:text(notes),linkedTodoIds:[...linked],tagIds,...(rule?{routine:rule.id}:{})}
  }
  switch(op.type) {
    case 'linkTodo':return {entries:[linkTask(target,todos.find(t=>t.id===op.todoId))]}
    case 'links':{
      const todo=todos.find(t=>t.id===op.id)
      requireValue(todo||target,'找不到记录')
      return todo?{todos:[{...todo}]}:{entries:[{...target}]}
    }
    case 'tag':
    case 'routine':{
      const key=op.type==='tag'?'tags':'routines'
      const old=state[key]?.find(r=>r.id===op.id)
      if(!old)fresh()
      const name=text(op.name,100).trim()
      requireValue(name && !state[key]?.some(t=>t.id!==op.id && t.name===name),'请输入不重复的名称')
      const row={id:op.id,name,category:category()}
      if(key==='tags' && op.colorHex!==undefined){
        requireValue(typeof op.colorHex==='string' && /^#[a-f0-9]{6}$/i.test(op.colorHex),'配色无效')
        row.colorHex=op.colorHex
      } else if(key==='tags' && old?.colorHex) row.colorHex=old.colorHex
      if(Number.isFinite(old?.order)) row.order=old.order
      if(key==='routines'){
        const {pattern,param,since,times,enabled,zone}=op
        requireValue(typeof zone==='string' && zone.length<=80)
        try{wall(0,zone)}catch{throw new Invalid('时区无效')}
        Object.assign(row,{pattern,param,since,times,enabled,zone,tagIds:checkedTags(state,op.tagIds),notes:text(op.notes??'')})
        requireValue(validRule(row),'请检查重复周期、日期和时段')
        if(old?.through)row.through=old.through
      }
      return {[key]:[row]}
    }
    case 'catalogOrder':{
      const out={}
      for(const key of ['routines','tags']){
        const ids=op[key]
        if(ids===undefined)continue
        requireValue(Array.isArray(ids) && ids.length===(state[key]?.length??0) &&
          new Set(ids).size===ids.length && ids.every(id=>state[key].some(t=>t.id===id)),'顺序无效')
        out[key]=ids.map((id,index)=>({...state[key].find(t=>t.id===id),order:index}))
      }
      requireValue(Object.keys(out).length,'顺序无效')
      return out
    }
    case 'generate':{
      const r=state.routines.find(r=>r.id===op.id)
      requireValue(r?.enabled)
      const {items,last}=due(r,op.at,r.zone)
      requireValue(items.length===op.ids.length && new Set(op.ids).size===items.length)
      return {routines:[{...r,through:last}],todos:items.map(({date,index,startTs,endTs},i)=>{
        const id=op.ids[i]
        requireValue(uuid(id) && !collections.some(k=>state[k]?.some(t=>t.id===id)))
        return {id,category:r.category,tagIds:r.tagIds,routine:r.id,occurrence:date,slotIndex:index,
          text:r.name,notes:r.notes,done:false,startTs,endTs,date:startTs}
      })}
    }
    case 'start': {
      if ((current?.id ?? null) !== op.target) throw new Conflict('计时已经改变')
      const row = {id:fresh(), category:category(), startTs:time(op.at), endTs:null, notes:text(op.notes ?? '')}
      requireValue(entries.every(e => !e.endTs || e.endTs <= row.startTs), '开始时间与已有记录重叠')
      if(op.todoId!==undefined){
        const todo=todos.find(t=>t.id===op.todoId)
        requireValue(todo && (op.linkOverrides || !todo.category || todo.category===row.category),'待办已移除或分类已改变')
        requireValue(!current?.linkedTodoIds?.includes(todo.id),'该待办正在计时')
        // Play from the edit-plan dialog carries the form's current
        // category/notes/tags/routine, even before the plan is saved.
        const overrides=op.linkOverrides?{notes:text(op.linkNotes??''),tagIds:op.linkTagIds??[],routine:op.linkRoutine||null}:null
        Object.assign(row,linkTask(row,todo,true,overrides))
      }
      return {entries:current ? [close(),row] : [row]}
    }
    case 'stop': return {entries:[close()]}
    case 'editRunning': {
      if(!current || current.id!==op.id) throw new Conflict('计时已经改变，请重新打开详情')
      const startTs=time(op.startTs), at=time(op.at)
      const endTs=op.endTs===null ? null : time(op.endTs)
      requireValue(startTs<=at && (endTs===null || endTs<=at),'实际时间不能在未来')
      requireValue(endTs===null || startTs<endTs,'结束时间必须晚于开始时间')
      const row={...current,startTs,endTs,category:category(),notes:text(op.notes)}
      const hits=entries.filter(r=>r.id!==row.id && r.startTs<(endTs??Infinity) && r.endTs>startTs)
      requireValue(!hits.length || op.overwrite===true,'目标时段已有记录，请确认是否覆盖')
      return replaceRange(false,row,current,hits,op.splitId)
    }
    case 'reclassify': {
      const key=op.planned?'todos':'entries'
      const old=state[key].find(r=>r.id===op.id)
      requireValue(old && (op.planned || old.startTs),'找不到原时间块')
      const row={...old,category:category()}
      if(op.notes!==undefined) row.notes=text(op.notes)
      if(op.planned && old.text===categories.find(c=>c.id===old.category)?.name)
        row.text=categories.find(c=>c.id===row.category).name
      return {[key]:[row],undo:{[key]:[old],operationId:op.operationId}}
    }
    case 'note':
      requireValue(target, '记录不存在')
      return {entries:[{...target, notes:text(op.notes)}]}
    case 'tagEntry':{
      const key=op.planned?'todos':'entries'
      const row=state[key].find(r=>r.id===op.id)
      requireValue(row,'记录不存在')
      const tagIds=checkedTags(state,[...new Set([...(row.tagIds??[]),op.tagId])])
      return {[key]:[{...row,tagIds}],undo:{[key]:[row],operationId:op.operationId}}
    }
    case 'merge':
    case 'mergePlan': {
      const key=op.type==='merge'?'entries':'todos'
      const main=state[key].find(r=>r.id===op.id)
      const other=neighbors(state[key],op.id).find(r=>r && r.id===op.other)
      requireValue(main?.endTs && other?.endTs,'只能合并相邻的已结束记录或已排期计划')
      const startTs=Math.min(main.startTs,other.startTs),endTs=Math.max(main.endTs,other.endTs)
      const notes=text([main.notes,other.notes].filter(Boolean).join('\n'))
      const merged={...main,startTs,endTs,notes}
      if(key==='todos') merged.date=startTs
      return {[key]:[merged],deleted:[other.id],undo:{[key]:[main,other],operationId:op.operationId}}
    }
    case 'move':
    case 'movePlan':
    case 'paint':
    case 'paintPlan': {
      const plan=op.type==='paintPlan' || op.type==='movePlan', key=plan?'todos':'entries'
      const moving=op.type==='move' || op.type==='movePlan'
      const source=moving?state[key].find(r=>r.id===op.id):null
      if(moving) requireValue(source?.endTs,'请选择已结束的记录或已排期的计划')
      const start=time(op.startTs), end=time(op.endTs)
      requireValue(start<end && (op.type==='movePlan' || end-start<=26*3600000),'选区时间无效')
      const row={...(source??{id:fresh(),category:category()}),startTs:start,endTs:end}
      if(plan){
        row.date=start
        if(!source) Object.assign(row,{text:categories.find(c=>c.id===row.category).name,done:false})
      }else if(!source) row.notes=''
      const affected=plan && op.stack===true?[]:state[key].filter(r=>r.id!==row.id && r.startTs && r.startTs<end && (r.endTs??Infinity)>start)
      requireValue(!moving || !affected.length || op.overwrite===true,'目标时段已有记录，请确认是否覆盖')
      return replaceRange(plan,row,source,affected,op.splitId)
    }
    case 'series':
    case 'seriesPlan': {
      const plan=op.type==='seriesPlan',key=plan?'todos':'entries'
      const source=state[key].find(r=>r.id===op.id)
      if(op.editing) requireValue(source && (plan || source.endTs),'原时间块不存在或仍在计时')
      else fresh()
      const slots=op.slots
      requireValue(Array.isArray(slots) && slots.length && slots.length<=90,'一次最多生成 90 条')
      const title=plan?text(op.text,300).trim():null
      if(plan) requireValue(title,'请填写计划名称')
      const template={category:category(),notes:text(op.notes)}
      const used=new Set(collections.flatMap(k=>(state[k]??[]).map(r=>r.id)))
      const reserve=id=>{requireValue(uuid(id) && !used.has(id),'重复编号无效');used.add(id)}
      reserveExtra=reserve
      const original=new Map(state[key].map(r=>[r.id,r]))
      const records=new Map(original)
      records.delete(op.id)
      const touched=new Set()
      let last=0,found=false
      // Explicit local-calendar timestamps keep server and offline replay identical.
      for(const slot of slots){
        requireValue(Array.isArray(slot) && slot.length===4)
        const [id,startTs,endTs,splitId]=slot
        if(id===op.id){requireValue(!found);found=true}
        else reserve(id)
        reserve(splitId)
        requireValue(time(startTs)>=last && time(endTs)>startTs,'重复时段之间不能重叠，结束时间必须晚于开始时间')
        last=endTs
        const row={...template,id,startTs,endTs}
        if(plan) Object.assign(row,{date:startTs,text:title,done:id===op.id && completion(source)})
        const hits=plan && op.stack===true?[]:[...records.values()].filter(r=>r.startTs && r.startTs<endTs && (r.endTs??Infinity)>startTs)
        requireValue(!hits.length || op.overwrite===true,'目标时段已有记录，请确认是否覆盖')
        const patch=replaceRange(plan,row,null,hits,splitId)
        for(const r of patch[key]){records.set(r.id,r);touched.add(r.id)}
        for(const removed of patch.deleted){records.delete(removed);touched.add(removed)}
      }
      requireValue(found && last===op.endTs,'重复时间范围无效')
      const ids=[...touched]
      return {[key]:ids.map(id=>records.get(id)).filter(Boolean),deleted:ids.filter(id=>!records.has(id)),
        undo:{[key]:ids.map(id=>original.get(id)).filter(Boolean),deleted:ids.filter(id=>!original.has(id)),operationId:op.operationId}}
    }
    case 'reorderEntries': {
      // Keep gaps in their original positions between consecutive records.
      const sorted=entries.slice().sort((a,b)=>a.startTs-b.startTs)
      const a=sorted.findIndex(r=>r.id===op.id),b=sorted.findIndex(r=>r.id===op.to)
      requireValue(a>=0 && b>=0 && a!==b,'请选择另一条记录')
      const lo=Math.min(a,b),rows=sorted.slice(lo,Math.max(a,b)+1)
      requireValue(rows.every(r=>r.endTs && r.endTs>=r.startTs) &&
        rows.at(-1).endTs-rows[0].startTs<=26*3600000,'只可排序当天已结束的记录')
      const order=rows.slice()
      order.splice(b-lo,0,...order.splice(a-lo,1))
      let cursor=rows[0].startTs
      const moved=order.map((r,i)=>{
        if(i) cursor+=rows[i].startTs-rows[i-1].endTs
        const startTs=cursor
        cursor+=r.endTs-r.startTs
        return {...r,startTs,endTs:cursor}
      })
      return {entries:moved,undo:{entries:rows,operationId:op.operationId}}
    }
    case 'undoPaint': {
      if(!state.undo || op.target!==state.undo.operationId) throw new Conflict('记录已更新，无法撤销')
      const {operationId,...inverse}=state.undo
      return inverse
    }
    case 'add':
    case 'edit': {
      if (op.type === 'edit') requireValue(target?.endTs, '请选择已结束的记录')
      else fresh()
      const startTs = time(op.startTs), endTs = time(op.endTs)
      requireValue(startTs < endTs, '结束时间必须晚于开始时间')
      requireValue(entries.every(e => e.id === op.id || endTs <= e.startTs || (e.endTs && startTs >= e.endTs)), '与已有记录重叠，请调整时间')
      return {entries:[{id:op.id, category:category(), startTs, endTs, notes:text(op.notes)}]}
    }
    case 'category':
    case 'editCategory': {
      if(op.type==='editCategory') requireValue(categories.some(c=>c.id===op.id),'找不到原分类')
      else fresh()
      const name = text(op.name, 24).trim()
      requireValue(name && !categories.some(c => c.id!==op.id && c.name === name), '分类名称为空或已存在')
      requireValue(typeof op.colorHex === 'string' && /^#[a-f0-9]{6}$/i.test(op.colorHex))
      return {categories:[{id:op.id,name,colorHex:op.colorHex}]}
    }
    case 'plan':
    case 'replan': {
      const previous = todos.find(t => t.id === op.id)
      if (op.type === 'plan') fresh()
      else requireValue(previous, '找不到原待办')
      const startTs = time(op.startTs), endTs = time(op.endTs)
      requireValue(startTs < endTs, '结束时间必须晚于开始时间')
      requireValue(op.stack===true || todos.every(t => !t.startTs || t.id === op.id || t.endTs <= startTs || t.startTs >= endTs),
        '与已有计划重叠，请调整时间')
      const title = text(op.text,300).trim()
      requireValue(title, '请填写计划名称')
      return {todos:[{id:op.id,date:startTs,startTs,endTs,category:category(),text:title,...taskNotes(previous),done:completion(previous)}]}
    }
    case 'summary': {
      const {date,kind}=op
      time(date)
      requireValue(['morning','evening'].includes(kind))
      if(!summaries.some(s=>s.id===op.id)) fresh()
      requireValue(!summaries.some(s=>s.id!==op.id && s.date===date && s.kind===kind),'已有此时段总结')
      const notes=text(op.notes).trim()
      requireValue(notes,'请填写总结')
      return {summaries:[{id:op.id,date,kind,notes}]}
    }
    case 'goal': {
      if (!goals.some(g=>g.id===op.id)) fresh()
      const title=text(op.text,80).trim()
      requireValue(title && Object.hasOwn(goalKinds,op.kind) && typeof op.kind==='string','请选择目标规则并填写名称')
      requireValue(Number.isInteger(op.amount) && op.amount>=1 && op.amount<=50000,'目标值需为正整数')
      const mask=op.kind==='weeklyDayMinimum'?op.mask:127
      requireValue(Number.isInteger(mask) && mask>0 && mask<=127,'至少选择一天')
      const period=op.kind==='monthlyCompletionCount'?op.period:'day'
      requireValue(['day','week','month'].includes(period))
      // Optional heatmap color; absent means follow the category color.
      if(op.colorHex!==undefined)
        requireValue(typeof op.colorHex==='string' && /^#[a-f0-9]{6}$/i.test(op.colorHex),'配色无效')
      return {goals:[{id:op.id,category:category(),kind:op.kind,text:title,amount:op.amount,mask,period,
        ...(op.colorHex?{colorHex:op.colorHex}:{})}]}
    }
    case 'allocate': {
      if (!allocations.some(a=>a.id===op.id)) fresh()
      const {startMin,endMin}=op
      requireValue(Number.isInteger(startMin) && Number.isInteger(endMin) &&
        0<=startMin && startMin<endMin && endMin<=1440,'请在一天内分配时间，结束需晚于开始')
      requireValue(allocations.every(a=>a.id===op.id || endMin<=a.startMin || startMin>=a.endMin),'与已有分配重叠，请调整时段')
      return {allocations:[{id:op.id,startMin,endMin,category:category()}]}
    }
    case 'orderTasks':{
      const ids=op.ids
      requireValue(Array.isArray(ids) && ids.includes(op.id) && new Set(ids).size===ids.length)
      const byId=new Map(todos.map(t=>[t.id,t]))
      const date=time(op.date)
      return {todos:ids.map((id,listOrder)=>{
        const row=byId.get(id)
        requireValue(row && !row.startTs && (id===op.id || row.date===date))
        return {...row,date,listOrder}
      })}
    }
    case 'retodo':
    case 'todo': {
      const title = text(op.text, 300).trim()
      requireValue(title, '请输入待办')
      const previous=todos.find(t=>t.id===op.id)
      if(op.type==='todo') fresh()
      else requireValue(previous,'找不到原待办')
      return {todos:[{id:op.id, date:time(op.date), text:title, ...taskNotes(previous), done:completion(previous),
        ...(op.category?{category:category()}:{}),
        ...(op.tagIds!==undefined?{tagIds:checkedTags(state,op.tagIds)}:{})}]}
    }
    case 'check': {
      const todo = todos.find(t => t.id === op.id)
      requireValue(todo && typeof op.done === 'boolean')
      return {todos:[{...todo,done:op.done}]}
    }
    case 'delete':
      requireValue(target?.endTs || [...todos,...goals,...allocations,...summaries].some(t => t.id === op.id), '请先停止计时')
      return {deleted:[op.id]}
    default: throw new Invalid('操作类型未知')
  }
}
export function apply(state, patch) {
  const result = {...state, version:patch.version}
  if(patch.undo) result.undo=patch.undo
  else delete result.undo
  const removed = new Set(patch.deleted)
  for (const key of collections) {
    const rows = new Map((state[key]??[]).map(row => [row.id, row]))
    for (const row of patch[key] ?? []) rows.set(row.id,row)
    result[key] = [...rows.values()].filter(row => !removed.has(row.id))
  }
  return result
}
export {dayStart,shiftDay}
export function slices(entries, day, now) {
  const from = dayStart(day), to = shiftDay(from,1)
  return entries.filter(e => e.startTs < to && (e.endTs ?? now) >= from)
    .map(e => ({...e, from:Math.max(e.startTs,from), to:Math.min(e.endTs ?? now,to)}))
    .filter(e => e.to > e.from || (e.startTs >= from && e.endTs === null))
    .sort((a,b) => b.from-a.from)
}
