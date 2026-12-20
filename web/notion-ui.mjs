import {request} from './sync.mjs'
import {uuid} from './model.mjs'

// BackupExporter uses ISO 8601 dates. Never upload the backup file itself.
export function legacyRows(payload){
  if(!Array.isArray(payload?.entries)||!Array.isArray(payload.categories)) throw Error('请选择旧版 TimeLog 导出的 JSON 备份')
  const categories=new Map(payload.categories.map(c=>[String(c.id).toLowerCase(),c.name]))
  const ids=new Set(), rows=[]
  for(const r of payload.entries){
    const startTs=Date.parse(r?.startTs),endTs=Date.parse(r?.endTs)
    if(!uuid(r?.id)||!Number.isFinite(startTs)||!Number.isFinite(endTs)||endTs<=startTs||
      endTs>Date.now()+60000||ids.has(r.id.toLowerCase())||typeof r.notes!=='string'||r.notes.length>10000) continue
    const category=categories.get(String(r.categoryId).toLowerCase())
    ids.add(r.id.toLowerCase())
    rows.push({id:r.id.toLowerCase(),startTs,endTs,category:typeof category==='string'&&category.trim()?category:'未分类',notes:r.notes})
  }
  return {rows,skipped:payload.entries.length-rows.length}
}

export function notionSettings(){
  const $=s=>document.querySelector(s)
  const toggle=$('#notionEnabled'),file=$('#iosFile'),submit=$('#iosSend')
  let status,active=false,pending=false,timer,selected=[]
  function display(data){
    status=data
    $('#notionActions').hidden=!data.configured
    if(!data.configured){
      $('#notionState').textContent='未配置 · 同步已关闭'
      $('#notionInfo').textContent='在服务器连接已有 Notion 时间记录库，并映射时间、标题和唯一编号后即可开启。当前不会上传任何记录。'
      return
    }
    const last=data.lastSuccess?' · 上次成功 '+new Date(data.lastSuccess).toLocaleString('zh-CN'):''
    $('#notionState').textContent=(data.enabled?'已开启':'已关闭')+' · 待同步 '+data.pending+' · 已同步 '+data.done+' · 失败 '+data.failed+last
    toggle.checked=data.enabled
    toggle.disabled=!data.enabled && !data.verified
    $('#notionHistory').hidden=!data.enabled
    $('[data-notion=retry]').hidden=!data.failed
    $('#notionInfo').textContent=(data.verified?'字段检查通过。':data.enabled?'':'请先检查连接与字段。')+
      '服务器后台单向写入分类、时间'+(data.fields.includes('minutes')?'、时长':'')+(data.fields.includes('notes')?'、备注':'')+
      '。关闭会暂停发送，已排队的记录保留。删除时间块不会删除 Notion 页面。'
    $('#notionError').textContent=data.error??''
  }
  async function update(action){
    if(pending) return
    pending=true
    clearTimeout(timer)
    $('#notionError').textContent=''
    $('#notion').setAttribute('aria-busy','true')
    $('#notionActions').inert=true
    try{
      if(action==='legacy'){
        // Keep each request below the server's 64 KiB limit, including UTF-8 notes.
        let batch=[],size=0
        const flush=async()=>{
          display(await request('notion',{action,rows:batch}))
          batch=[];size=0
        }
        for(const row of selected){
          const bytes=new Blob([JSON.stringify(row)]).size+1
          if(size+bytes>64000) await flush()
          batch.push(row);size+=bytes
        }
        if(batch.length) await flush()
        $('#iosPreview').textContent='已提交 '+selected.length+' 条，已入队的相同编号会跳过。'
        selected=[];file.value='';submit.disabled=true
      }else display(await request('notion',action?{action}:undefined))
    }catch(e){
      toggle.checked=!!status?.enabled
      if(!status) $('#notionState').textContent='暂时无法获取同步状态'
      $('#notionError').textContent=e.message
    }finally{
      pending=false
      $('#notion').removeAttribute('aria-busy')
      $('#notionActions').inert=false
      if(active && status?.enabled && status.pending && !document.hidden) timer=setTimeout(()=>update(),6000)
    }
  }
  $('#notionRefresh').onclick=()=>update()
  for(const b of document.querySelectorAll('[data-notion]')) b.onclick=()=>{
    const action=b.dataset.notion
    if(action==='backfill' && !confirm('检查网页中的 '+status.available+' 条已结束记录，并将尚未入队的记录补传到 Notion？')) return
    update(action)
  }
  toggle.onchange=()=>update(toggle.checked?'enable':'disable')
  file.onchange=async()=>{
    selected=[];submit.disabled=true
    const input=file.files[0]
    $('#iosPreview').textContent=''
    if(!input) return
    try{
      const parsed=legacyRows(JSON.parse(await input.text()))
      if(file.files[0]!==input) return
      selected=parsed.rows
      $('#iosPreview').textContent=selected.length+' 条可补传，跳过 '+parsed.skipped+' 条运行中、无效或重复记录。'
      submit.disabled=!selected.length
    }catch{$('#iosPreview').textContent='无法读取，请使用旧版 TimeLog 导出的 JSON 文件。'}
  }
  submit.onclick=()=>{if(selected.length && confirm('将 '+selected.length+' 条旧版时间记录发送到服务器并补传至 Notion？')) update('legacy')}
  document.addEventListener('visibilitychange',()=>{
    if(document.hidden) clearTimeout(timer)
    else if(active) update()
  })
  return {visible(value){
    if(value===active) return
    active=value
    if(value) update()
    else clearTimeout(timer)
  }}
}
