// Pure transitions shared by the offline client and the authoritative server.
// Times are UTC epoch milliseconds. Calendar boundaries belong to the viewer.
export class Invalid extends Error {}
export class Conflict extends Error {}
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
export function changes(state, op) {
  requireValue(op && uuid(op.operationId) && uuid(op.deviceId) && Number.isSafeInteger(op.version))
  if (op.version !== state.version) throw new Conflict('其他设备已修改记录')
  const {entries, categories, todos} = state
  const current = entries.find(e => e.endTs === null)
  const target = entries.find(e => e.id === op.id)
  const category = () => {
    requireValue(categories.some(c => c.id === op.category), '找不到分类')
    return op.category
  }
  function fresh() {
    requireValue(uuid(op.id) && ![...entries, ...categories, ...todos].some(r => r.id === op.id), '编号已存在')
    return op.id
  }
  const close = () => {
    if (!current || op.target !== current.id) throw new Conflict('计时已经改变')
    requireValue(time(op.at) >= current.startTs, '结束不能早于开始')
    return {...current, endTs:op.at}
  }
  switch(op.type) {
    case 'start': {
      if ((current?.id ?? null) !== op.target) throw new Conflict('计时已经改变')
      const row = {id:fresh(), category:category(), startTs:time(op.at), endTs:null, notes:text(op.notes ?? '')}
      requireValue(entries.every(e => !e.endTs || e.endTs <= row.startTs), '开始时间与已有记录重叠')
      return {entries:current ? [close(),row] : [row]}
    }
    case 'stop': return {entries:[close()]}
    case 'note':
      requireValue(target, '记录不存在')
      return {entries:[{...target, notes:text(op.notes)}]}
    case 'add':
    case 'edit': {
      if (op.type === 'edit') requireValue(target?.endTs, '请选择已结束的记录')
      else fresh()
      const startTs = time(op.startTs), endTs = time(op.endTs)
      requireValue(startTs < endTs, '结束时间必须晚于开始时间')
      requireValue(entries.every(e => e.id === op.id || endTs <= e.startTs || (e.endTs && startTs >= e.endTs)), '与已有记录重叠，请调整时间')
      return {entries:[{id:op.id, category:category(), startTs, endTs, notes:text(op.notes)}]}
    }
    case 'category': {
      const name = text(op.name, 24).trim()
      requireValue(name && !categories.some(c => c.name === name), '分类名称为空或已存在')
      requireValue(typeof op.colorHex === 'string' && /^#[a-f0-9]{6}$/i.test(op.colorHex))
      return {categories:[{id:fresh(),name,colorHex:op.colorHex}]}
    }
    case 'plan':
    case 'replan': {
      const previous = todos.find(t => t.id === op.id)
      if (op.type === 'plan') fresh()
      else requireValue(previous?.startTs, '找不到原计划')
      const startTs = time(op.startTs), endTs = time(op.endTs)
      requireValue(startTs < endTs, '结束时间必须晚于开始时间')
      requireValue(todos.every(t => !t.startTs || t.id === op.id || t.endTs <= startTs || t.startTs >= endTs),
        '与已有计划重叠，请调整时间')
      const title = text(op.text,300).trim()
      requireValue(title, '请填写计划名称')
      return {todos:[{id:op.id,date:startTs,startTs,endTs,category:category(),text:title,done:previous?.done ?? false}]}
    }
    case 'todo': {
      const title = text(op.text, 300).trim()
      requireValue(title, '请输入待办')
      return {todos:[{id:fresh(), date:time(op.date), text:title, done:false}]}
    }
    case 'check': {
      const todo = todos.find(t => t.id === op.id)
      requireValue(todo && typeof op.done === 'boolean')
      return {todos:[{...todo,done:op.done}]}
    }
    case 'delete':
      requireValue(target?.endTs || todos.some(t => t.id === op.id), '请先停止计时')
      return {deleted:[op.id]}
    default: throw new Invalid('操作类型未知')
  }
}
export function apply(state, patch) {
  const result = {...state, version:patch.version}
  const removed = new Set(patch.deleted)
  for (const key of ['entries','categories','todos']) {
    const rows = new Map(state[key].map(row => [row.id, row]))
    for (const row of patch[key] ?? []) rows.set(row.id,row)
    result[key] = [...rows.values()].filter(row => !removed.has(row.id))
  }
  return result
}
export function dayStart(date) {
  const d = new Date(date)
  d.setHours(0,0,0,0)
  return d.getTime()
}
export function shiftDay(date,n) {
  const d = new Date(dayStart(date))
  d.setDate(d.getDate()+n)
  return d.getTime()
}
export function slices(entries, day, now) {
  const from = dayStart(day), to = shiftDay(from,1)
  return entries.filter(e => e.startTs < to && (e.endTs ?? now) >= from)
    .map(e => ({...e, from:Math.max(e.startTs,from), to:Math.min(e.endTs ?? now,to)}))
    .filter(e => e.to > e.from || (e.startTs >= from && e.endTs === null))
    .sort((a,b) => b.from-a.from)
}
