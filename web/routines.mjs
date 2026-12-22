import {wall,instant} from './calendar.mjs'

const dayMs=86400000
export const patterns={daily:'每天',interval:'每隔数天',weekly:'每周',monthly:'每月几号',nth:'每月第几个星期几'}
export const dateKey=d=>new Date(d).toISOString().slice(0,10)
export function validRule(r){
  const n=Number(r.param)
  return typeof r.enabled==='boolean' && /^\d{4}-\d\d-\d\d$/.test(r.since) &&
    Number.isFinite(Date.parse(r.since)) && dateKey(Date.parse(r.since))===r.since &&
    Array.isArray(r.times) && r.times.length>0 && r.times.length<=12 &&
    new Set(r.times).size===r.times.length &&
    r.times.every(t=>typeof t==='string' && /^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$/.test(t) && t.slice(0,5)!==t.slice(6)) &&
    typeof r.param==='string' && r.param.length<=30 &&
    (r.pattern==='daily' || r.pattern==='interval' && Number.isInteger(n) && n>=1 && n<=366 ||
     r.pattern==='weekly' && /^[1-7](,[1-7]){0,6}$/.test(r.param) ||
     r.pattern==='monthly' && Number.isInteger(n) && n>=1 && n<=31 ||
     r.pattern==='nth' && /^[1-5],[1-7]$/.test(r.param))
}
export function matches(r,date){
  if(!r.enabled || date<r.since)return false
  const d=new Date(date),weekday=d.getUTCDay()||7
  switch(r.pattern){
    case 'daily':return true
    case 'interval':return ((+d-Date.parse(r.since))/dayMs)%Number(r.param)===0
    case 'weekly':return r.param.split(',').includes(String(weekday))
    case 'monthly':return d.getUTCDate()===Number(r.param)
    case 'nth':return r.param===Math.ceil(d.getUTCDate()/7)+','+weekday
  }
}
export function horizon(now,zone){
  const d=wall(now,zone),w=d.getUTCDay()||7
  return [dateKey(d),dateKey(+d+(7-w+(w>=5?7:0))*dayMs)]
}
export function slot(date,time,zone){
  const [a,b]=time.split('-')
  const start=Date.parse(date+'T'+a+'Z'),end=Date.parse(date+'T'+b+'Z')+(b<=a?dayMs:0)
  const startTs=instant(start,zone),until=instant(end,zone)
  return {startTs,endTs:until>startTs?until:startTs+end-start}
}
export function due(r,now,zone){
  const [today,last]=horizon(now,zone)
  const items=[]
  for(let at=Date.parse(today);at<=Date.parse(last);at+=dayMs){
    const date=dateKey(at)
    if(date<=r.through || !matches(r,date))continue
    for(const [index,time] of r.times.entries())items.push({date,index,...slot(date,time,zone)})
  }
  return {items,last}
}
