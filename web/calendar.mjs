// UTC fields on a wall date represent the selected calendar's local clock.
// Only real instants (epoch milliseconds) cross the sync boundary.
let zone
const formats=new Map()
export function setZone(value){
  if(value) formatter(value)
  zone=value||undefined
  days.clear()
  instants.clear()
}
function formatter(name){
  if(!formats.has(name)) formats.set(name,new Intl.DateTimeFormat('en-GB',{
    timeZone:name,year:'numeric',month:'2-digit',day:'2-digit',
    hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'
  }))
  return formats.get(name)
}
export function wall(ms,name=zone){
  const d=new Date(ms)
  if(!name)return new Date(+d-d.getTimezoneOffset()*60000)
  const p=Object.fromEntries(formatter(name).formatToParts(d).map(x=>[x.type,x.value]))
  return new Date(Date.UTC(+p.year,p.month-1,+p.day,+p.hour,+p.minute,+p.second,d.getUTCMilliseconds()))
}
export function instant(clock,name=zone){
  const d=new Date(clock)
  if(!name)return +new Date(d.getUTCFullYear(),d.getUTCMonth(),d.getUTCDate(),d.getUTCHours(),d.getUTCMinutes(),d.getUTCSeconds(),d.getUTCMilliseconds())
  // Try the pre-transition offset first for a repeated hour. In a gap,
  // advance by the gap length (manual form inputs reject that adjustment).
  const guess=t=>+d+(t-wall(t,name))
  const first=guess(+d-86400000)
  if(+wall(first,name)===+d)return first
  const last=guess(+d+86400000)
  return +wall(last,name)===+d?last:first
}
export function parseClock(text,name=zone){
  const clock=Date.parse(text+'Z')
  if(!Number.isFinite(clock))throw Error('请填写日期和时间')
  const ms=instant(clock,name)
  if(+wall(ms,name)!==clock)throw Error('所选时区不存在这个时间，请调整')
  return ms
}
export function localLabel(ms,options){
  return new Date(ms).toLocaleDateString('zh-CN',{...options,timeZone:zone})
}
export function localTime(ms){
  return new Date(ms).toLocaleString('zh-CN',{timeZone:zone})
}
const days=new Map(),instants=new Map()
export function shiftDay(ms,n){
  if(!n && instants.has(+ms))return instants.get(+ms)
  const d=wall(ms)
  const key=Date.UTC(d.getUTCFullYear(),d.getUTCMonth(),d.getUTCDate()+n)
  if(!days.has(key)){
    if(days.size>1000)days.clear()
    days.set(key,instant(key))
  }
  const value=days.get(key)
  if(!n){
    if(instants.size>1500)instants.clear()
    instants.set(+ms,value)
  }
  return value
}
export const dayStart=ms=>shiftDay(ms,0)

// Shared by the settings preview and the Notion notes worker.
export const defaultNoteTitle='{h}:{mm} {A} ---> {YYYY}-{MM}-{DD}'
export function noteTitle(template,start,zone,category){
  if(typeof template!=='string' || !template.trim() || template.length>160 || /[\r\n]/.test(template))
    throw Error('请填写 1 至 160 个字符的单行标题模板')
  const d=wall(start,zone),h=d.getUTCHours()
  const pad=n=>String(n).padStart(2,'0')
  const values={YYYY:d.getUTCFullYear(),MM:pad(d.getUTCMonth()+1),DD:pad(d.getUTCDate()),
    h:h%12||12,hh:pad(h%12||12),HH:pad(h),mm:pad(d.getUTCMinutes()),ss:pad(d.getUTCSeconds()),
    A:h<12?'AM':'PM',分类:category}
  return template.trim().replace(/\{[^{}]*\}|[{}]/g,token=>{
    const key=token.slice(1,-1)
    if(!Object.hasOwn(values,key))throw Error('无法识别的时间代码：'+token)
    return values[key]
  })
}
