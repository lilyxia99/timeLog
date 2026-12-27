import {localTime,defaultNoteTitle,noteTitle,instant} from './calendar.mjs'
import {request} from './sync.mjs'
import {esc,colors} from './timeline.mjs'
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

export function notionSettings(categories){
  const $=s=>document.querySelector(s)
  const toggle=$('#notionEnabled'),file=$('#iosFile'),submit=$('#iosSend')
  let status,active=false,pending=false,queuedAction,timer,selected=[]
  const editor=routeEditor($,categories,()=>status,display)
  function display(data){
    status=data
    $('#notionPull').hidden=!data.inbound || !data.enabled
    $('#futureTasks').hidden=!data.enabled || !data.inbound || !data.routes?.some(r=>r.kind==='plans')
    $('#futureTasks').disabled=pending
    if(data.inbound?.future){
      const f=data.inbound.future
      $('#futureResult').textContent=f.day+' 起 · 新增 '+f.added+' 条，已关联 '+f.known+' 条，冲突或缺少字段 '+f.skipped+' 条'
    }
    $('#notionImport').hidden=!data.inbound
    if(data.inbound){
      const s=data.inbound
      $('#notionImport').textContent=(data.enabled?'每 15 秒读取 Notion 新页面':'已暂停读取')+' · 已导入 '+s.count+
        (s.lastCheck?' · 上次检查 '+new Date(s.lastCheck).toLocaleTimeString('zh-CN'):'')+
        (s.skipped?' · 本轮跳过 '+s.skipped+' 条时间重叠或字段不全的记录':'')+
        (s.error?' · '+s.error:'')+(data.catalog?.error?' · '+data.catalog.error:'')
    }
    editor.load(data)
    $('#notionActions').hidden=!data.configured
    if(!data.configured){
      $('#notionState').textContent=data.hasToken?'密钥已保存 · 尚未选择数据库':'未配置 · 同步已关闭'
      $('#notionInfo').textContent='选择已有数据库和对应字段后即可开启。当前不会上传任何记录。'
      return
    }
    const last=data.lastSuccess?' · 上次成功 '+localTime(data.lastSuccess):''
    $('#notionState').textContent=(data.enabled?'已开启':'已关闭')+' · 待同步 '+data.pending+' · 已同步 '+data.done+' · 失败 '+data.failed+last
    if(data.enabled && data.daily){
      const {done,pending,failed}=data.daily
      const progress=pending?'今日待同步 '+pending:failed?'今日失败 '+failed:done?'今日已同步 '+done:'今日暂无已同步记录'
      const other=data.pending-pending
      $('#notionState').textContent=progress+(other?' · 其他日期待同步 '+other:'')+' ｜ '+$('#notionState').textContent
    }
    toggle.checked=data.enabled
    toggle.disabled=!data.enabled && !data.verified
    $('#notionHistory').hidden=!data.enabled
    $('#notionHistory details').hidden=!!data.routes?.length && data.routes.every(r=>['todos','plans','notes'].includes(r.kind))
    $('[data-notion=retry]').hidden=!data.failed
    $('#notionInfo').textContent=(data.verified?'字段检查通过。':data.enabled?'':'请先检查连接与字段。')+
      (data.inbound?'任务填写截止日期后导入，自动补齐空编号。完成状态双向同步。':'按各库规则单向写入 Notion。')+
      '暂停后保留队列。删除记录不会删除已写入的页面。'
    $('#notionError').textContent=data.error??''
  }
  async function update(action){
    if(pending){if(action) queuedAction=action;return}
    pending=true
    $('#futureTasks').disabled=true
    clearTimeout(timer)
    $('#notionError').textContent=''
    if(action) $('#notionActions').inert=true
    $('#notionRefresh').textContent='刷新中…'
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
      $('#futureTasks').disabled=false
      $('#notionRefresh').textContent='刷新状态'
      $('#notionActions').inert=false
      if(queuedAction){
        const next=queuedAction
        queuedAction=null
        update(next)
      }else if(active && status?.enabled && status.pending && !document.hidden) timer=setTimeout(()=>update(),2000)
    }
  }
  $('#notionRefresh').onclick=()=>update()
  for(const b of document.querySelectorAll('[data-notion]')) b.onclick=()=>{
    const action=b.dataset.notion
    if(action==='backfill' && !confirm('检查网页中的 '+status.available+' 条符合规则的记录，并将尚未入队的记录补传到 Notion？')) return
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
    else {clearTimeout(timer);$('#notionKey').value=''}
  }}
}

function routeEditor($,categories,status,display){
  const panel=$('#notionConfig'),key=$('#notionKey'),result=$('#sourceResult')
  const list=$('#sourceList'),cards=$('#routes')
  const labels={title:'标题',id:'唯一编号（文本）',start:'开始时间',end:'结束时间',category:'分类',minutes:'分钟',notes:'备注',done:'完成状态（复选框）'}
  let routes=[],cursor,dirty=false
  const connect=$('#connectNotion')
  let snapshot
  function autoRead(){
    if(!connect.open || !routes.some(r=>!r.options))return
    if(panel.inert)return
    work(async()=>{
      const failures=[]
      for(const r of routes){
        if(r.options)continue
        try{await schema(r,true)}catch(e){failures.push(r.name+' · '+e.message)}
      }
      return failures.join('；')||'字段已读取'
    })
  }
  connect.ontoggle=autoRead
  function load(data,force=false){
    panel.hidden=!data.editable
    if(!data.editable) return
    $('#saveKey').disabled=!!data.enabled
    $('#saveKey').textContent=data.hasToken?'更新密钥':'保存密钥'
    $('#keyState').textContent=data.hasToken?'服务器已保存 · 留空沿用':'验证后保存在服务器'
    $('#saveSources').disabled=!!data.enabled
    $('#saveSources').textContent=data.enabled?'请先暂停自动同步':'保存并验证'
    $('#disconnectNotion').hidden=!data.removable
    $('#disconnectNotion').disabled=data.enabled
    key.placeholder=data.hasToken?'密钥已保存，留空沿用':'输入 API Key'
    if(!force && (dirty||snapshot===JSON.stringify(data.routes))) return
    snapshot=JSON.stringify(data.routes)
    routes=structuredClone(data.routes)
    for(const r of routes)if(r.kind==='notes' && r.titleTemplate===undefined)r.titleTemplate=data.noteTitle??defaultNoteTitle
    dirty=false
    render()
    autoRead()
  }
  function render(){
    cards.replaceChildren()
    for(const r of routes){
      const notes=r.kind==='notes'
      const plans=r.kind==='plans'
      const tasks=plans || r.kind==='todos'
      const card=document.createElement('div')
      card.className='source-card'
      card.innerHTML=`<div class="row"><strong>${esc(r.name)}</strong><button class="link">移除</button></div>
        <label>同步内容<select data-kind><option value="entries">实际时间块</option><option value="notes">实际时间块备注（独立库）</option><option value="plans">仅计划时间块</option><option value="todos">待办（含计划）</option></select></label>
        <p class="hint">${notes?'只发送新增或修改的非空备注，清空备注会保留已有页面。':plans?'只同步有起止时间的计划，不含未排期的待办。':tasks?'未安排时间的待办只写日期，计划写入所选时间范围。可将完成状态映射到复选框。':'时间范围或分列模式下，开始计时就建页，停止时补上结束时间。「正在进行」复选框会同步更新。只写开始或结束时，停表后同步。'}</p>
        <label>同步全部分类<input type="checkbox" ${r.categories===null?'checked':''}></label>
        ${plans && r.categories?`<label>分类筛选<select data-filter><option value="include">只同步所选分类</option><option value="exclude">同步所选以外的分类</option></select></label>`:''}
        <div class="route-choices" ${r.categories===null?'hidden':''}></div>`
      const kind=card.querySelector('[data-kind]')
      kind.value=r.kind??'entries'
      kind.onchange=()=>{
        r.kind=kind.value
        r.titleTemplate=null
        delete r.projectGroups
        delete r.pages
        delete r.exclude
        if(r.kind!=='todos' && r.categories) r.categories=r.categories.filter(id=>id!=='uncategorized')
        if(['entries','notes'].includes(r.kind)) delete r.fields.done
        if(r.kind==='notes'){
          r.dateMode='start'
          delete r.fields.end
          delete r.fields.minutes
        }
        dirty=true
        render()
      }
      card.querySelector('button').onclick=()=>{routes=routes.filter(item=>item!==r);dirty=true;render()}
      card.querySelector('input').onchange=e=>{r.categories=e.target.checked?null:[];delete r.exclude;dirty=true;render()}
      const filter=card.querySelector('[data-filter]')
      if(filter){
        filter.value=r.exclude?'exclude':'include'
        filter.onchange=()=>{r.exclude=filter.value==='exclude';dirty=true;render()}
      }
      const choices=[...categories()]
      if(r.kind==='todos') choices.push({id:'uncategorized',name:'未分类',colorHex:'#98a4a1'})
      if(r.categories) for(const c of choices){
        const b=document.createElement('button')
        b.textContent=c.name
        b.style.cssText=colors(c)
        b.setAttribute('aria-pressed',r.categories.includes(c.id))
        b.onclick=()=>{
          dirty=true
          r.categories=r.categories.includes(c.id)?r.categories.filter(id=>id!==c.id):[...r.categories,c.id]
          b.setAttribute('aria-pressed',r.categories.includes(c.id))
          if(r.pages) render()
        }
        card.querySelector('.route-choices').append(b)
      }
      if(plans && (r.statuses?.length || r.excludedStatuses?.length)){
        const excluded=new Set(r.excludedStatuses??[])
        const heading=document.createElement('h3'),buttons=document.createElement('div'),help=document.createElement('p')
        heading.textContent='排除状态 · '+(r.statusField||'状态')
        buttons.className='route-choices'
        help.className='hint'
        help.textContent='选中的状态不会出现在待办中。保留 Notion 原页，状态改回后自动恢复。'
        for(const name of new Set([...(r.statuses??[]),...excluded])){
          const button=document.createElement('button')
          button.type='button'
          button.textContent=name
          button.style.cssText='--fill:var(--brand);--ink:var(--surface,white)'
          button.setAttribute('aria-pressed',excluded.has(name))
          button.onclick=()=>{
            if(excluded.has(name))excluded.delete(name)
            else excluded.add(name)
            r.excludedStatuses=[...excluded]
            dirty=true
            button.setAttribute('aria-pressed',excluded.has(name))
          }
          buttons.append(button)
        }
        card.append(heading,buttons,help)
      }
      const reload=document.createElement('button')
      reload.className='link'
      reload.textContent=r.options?'刷新字段':'读取可用字段'
      reload.onclick=()=>work(()=>schema(r))
      const hint=document.createElement('p')
      hint.className='hint'
      hint.textContent='请在 Notion 新建「文本」列 TimeLog ID，用来识别同一条记录。编号由系统填写，请勿选择数字、自动编号或备注列。'
      card.append(reload,hint)
      const modes={range:'同一列 · 写入整个范围',split:'两列 · 分别写入',start:'仅写开始时间',end:'仅写结束时间'}
      const mode=r.dateMode??(r.fields.end?'split':'range')
      for(const [field,label] of Object.entries(labels)){
        if(field==='done' && !tasks) continue
        if(notes && field==='minutes') continue
        if(field==='start' && notes){
          const label=document.createElement('label')
          label.innerHTML='<span>记录日期取自</span><select data-note-time><option value="start">实际开始时间</option><option value="range">实际开始和结束时间</option><option value="end">实际结束时间</option></select>'
          const select=label.querySelector('select')
          select.value=r.noteTime??'start'
          select.onchange=()=>{dirty=true;r.noteTime=select.value;render()}
          const help=document.createElement('p')
          help.className='hint'
          help.textContent={start:'只写开始时间。修改备注不会改变时间。',range:'计时中先写开始，停止后自动补齐结束。',end:'停止计时后才发送备注，日期和自动标题都使用结束时间。'}[select.value]
          card.append(label,help)
        }
        if(field==='start' && !notes){
          const choice=document.createElement('label')
          choice.textContent='时间写入方式'
          const picker=document.createElement('select')
          picker.dataset.dateMode=''
          for(const [id,name] of Object.entries(modes)) picker.add(new Option(name,id))
          picker.value=mode
          picker.onchange=()=>{dirty=true;r.dateMode=picker.value;render()}
          choice.append(picker)
          const help=document.createElement('p')
          help.className='hint'
          help.textContent={
            range:'选择一个日期属性，同时更新它的开始和结束时间。',
            split:'选择两个不同的日期属性，每列写入一个时间点。',
            start:'只更新开始，保留已有结束。新记录只写开始时间。',
            end:'保留已有开始，更新结束。空日期会先把结束时间作为单个时间点写入。'
          }[mode]
          card.append(choice,help)
        }
        if(field==='end' && mode!=='split') continue
        const wrapper=document.createElement('label')
        const required=(notes && field==='notes') || ['title','start','id','end'].includes(field)
        wrapper.textContent=(field==='start' && mode!=='split'?'日期属性':label)+(required?' *':'')
        const select=document.createElement('select')
        select.dataset.field=field
        select.add(new Option(required?'请选择':'不同步',''))
        for(const name of r.options?.[field]??(r.fields[field]?[r.fields[field]]:[]))
          select.add(new Option(name,name))
        select.value=r.fields[field]??''
        select.disabled=!r.options
        select.onchange=()=>{
          dirty=true
          r.fields[field]=select.value
          if(field==='category'){
            delete r.projectGroups
            delete r.categoryPages
            delete r.pages
            render()
            if(r.relations?.includes(select.value)) work(()=>loadPages(r))
          }
        }
        wrapper.append(select)
        card.append(wrapper)
      }
      if(r.projectGroups || r.categoryPages || r.relations?.includes(r.fields.category)){
        const button=document.createElement('button')
        button.className='link'
        button.textContent=r.pages?'刷新分类关联':r.projectGroups?'编辑关联项目 · 已选 '+Object.values(r.projectGroups).flat().length+' 项':'查看分类关联'
        button.onclick=()=>work(()=>loadPages(r))
        card.append(button)
        if(r.pages) for(const c of categories()){
          if(r.categories && r.categories.includes(c.id)===!!r.exclude) continue
          if(r.projectGroups){
            projectPicker(card,r,c)
            continue
          }
          const label=document.createElement('label')
          label.textContent=c.name
          const select=document.createElement('select')
          select.add(new Option('请选择关联页面',''))
          for(const page of r.pages) select.add(new Option(page.name,page.id))
          select.value=r.categoryPages[c.id]??''
          select.onchange=()=>{dirty=true;r.categoryPages[c.id]=select.value}
          label.append(select)
          card.append(label)
        }
      }
      naming(card,r)
      cards.append(card)
    }
  }
  function naming(card,r){
    const box=document.createElement('div')
    box.className='naming'
    box.innerHTML=`<label>自定义新页面标题<input type="checkbox"></label>
      <div><input aria-label="标题模板" maxlength="160" spellcheck="false">
      <p class="hint" aria-live="polite"></p><div class="noteCodes"></div>
      <button class="link">恢复默认</button> · ${r.kind==='notes'?(r.noteTime==='end'?'按实际结束时间生成':'按实际开始时间生成'):'仅新建时按开始时间生成'}</div>`
    const [toggle,input]=box.querySelectorAll('input')
    const body=box.querySelector('div')
    toggle.checked=r.titleTemplate!=null
    body.hidden=!toggle.checked
    input.value=r.titleTemplate??defaultNoteTitle
    const preview=()=>{
      const zone=status()?.timeZone??Intl.DateTimeFormat().resolvedOptions().timeZone
      const hint=box.querySelector('p')
      try{
        hint.textContent='示例 · '+noteTitle(input.value,instant(Date.UTC(2026,11,22,15,47,5),zone),zone,'创作')+'（'+zone+'）'
        input.setCustomValidity('')
      }catch(e){hint.textContent=e.message;input.setCustomValidity(e.message)}
    }
    input.oninput=toggle.onchange=()=>{
      dirty=true
      body.hidden=!toggle.checked
      r.titleTemplate=toggle.checked?input.value:null
      preview()
    }
    box.querySelector('button').onclick=()=>{input.value=defaultNoteTitle;input.oninput()}
    for(const [code,label] of Object.entries({YYYY:'年',MM:'月',DD:'日',h:'12 小时',hh:'补零',HH:'24 小时',mm:'分',ss:'秒',A:'AM/PM',分类:'分类名'})){
      const b=document.createElement('button')
      b.textContent='{'+code+'} '+label
      b.onclick=()=>{
        input.setRangeText('{'+code+'}',input.selectionStart,input.selectionEnd,'end')
        input.focus()
        input.oninput()
      }
      box.querySelector('.noteCodes').append(b)
    }
    preview()
    card.append(box)
  }
  function projectPicker(card,r,c){
    const box=document.createElement('details')
    box.className='project-map'
    box.innerHTML='<summary></summary><input type="search" placeholder="搜索关联页面"><div></div>'
    const ids=r.projectGroups[c.id]??=[]
    const update=()=>{box.querySelector('summary').textContent=c.name+' · 已选 '+ids.length+' 项'}
    update()
    const list=box.querySelector('div')
    for(const page of [...r.pages].sort((a,b)=>ids.includes(b.id)-ids.includes(a.id))){
      const label=document.createElement('label')
      const check=document.createElement('input')
      check.type='checkbox'
      check.checked=ids.includes(page.id)
      check.disabled=!check.checked && Object.values(r.projectGroups).some(set=>set.includes(page.id))
      check.dataset.page=page.id
      check.onchange=()=>{
        dirty=true
        if(check.checked)ids.push(page.id)
        else ids.splice(ids.indexOf(page.id),1)
        for(const other of card.querySelectorAll('[data-page]'))
          if(other!==check && other.dataset.page===page.id)other.disabled=check.checked
        update()
      }
      label.append(page.name,check)
      list.append(label)
    }
    box.querySelector('input').oninput=e=>{
      for(const row of list.children)row.hidden=!row.textContent.toLowerCase().includes(e.target.value.trim().toLowerCase())
    }
    card.append(box)
  }
  async function work(fn){
    panel.inert=true
    result.textContent='正在连接 Notion…'
    try{result.textContent=await fn()}
    catch(e){result.textContent=e.message}
    finally{panel.inert=false}
  }
  function call(action,params){
    return request('notion',{action,token:key.value.trim()||undefined,...params})
  }
  async function loadPages(r){
    const {pages}=await call('relation',{dataSourceId:r.dataSourceId,field:r.fields.category})
    r.pages=pages
    if(r.kind==='plans' && !r.categoryPages){
      r.projectGroups??={}
      render()
      return '可为每个分类勾选多个项目。每个项目只能对应一个分类。'
    }
    r.categoryPages??={}
    for(const c of categories()){
      const matches=pages.filter(p=>p.name===c.name)
      if(matches.length===1 && !r.categoryPages[c.id]) r.categoryPages[c.id]=matches[0].id
    }
    dirty=true
    render()
    return '请核对分类和关联页面后保存。'
  }
  async function schema(r,automatic=false){
    const {options,relations,statusField,statuses}=await call('schema',{dataSourceId:r.dataSourceId})
    if(automatic && !routes.includes(r))return
    r.statusField=statusField
    r.statuses=statuses
    r.options=options
    r.relations=relations
    if(automatic){
      render()
      return
    }
    dirty=true
    for(const field of Object.keys(labels)){
      if(!options[field]?.includes(r.fields[field])) delete r.fields[field]
    }
    r.fields.title??=options.title[0]
    if(options.start.length===1) r.fields.start??=options.start[0]
    r.fields.id??=options.id.find(name=>/^timelog[ _-]?id$/i.test(name))
    if(!routes.includes(r)) routes.push(r)
    render()
    return options.id.length?'已读取字段，请核对带 * 的必填项。':'请在 Notion 添加一个文本列用于保存 TimeLog ID，再刷新字段。'
  }
  function find(more){
    work(async()=>{
      const data=await call('discover',{query:$('#notionQuery').value,cursor:more?cursor:undefined})
      if(!more) list.replaceChildren()
      for(const source of data.sources) list.add(new Option(source.name+' · '+source.dataSourceId.slice(-6),source.dataSourceId))
      cursor=data.cursor
      $('#nextSource').hidden=!cursor
      $('#sourcePicker').hidden=!list.length
      return list.length?'已找到 '+list.length+' 个数据源，选择后点添加。':'未找到数据源，请检查集成授权或粘贴数据库链接。'
    })
  }
  $('#findSource').onclick=()=>find(false)
  $('#nextSource').onclick=()=>find(true)
  $('#addSource').onclick=()=>work(async()=>{
    const used=routes.filter(r=>r.dataSourceId===list.value)
    if(used.length>=2) throw Error('该库已有两条规则，请在已有规则中选择分类')
    const kind=used.length && !['todos','plans'].includes(used[0].kind)?'todos':'entries'
    return schema({kind,name:list.selectedOptions[0].text,dataSourceId:list.value,fields:{},categories:[]})
  })
  function reset(){
    key.value=''
    $('#notionQuery').value=''
    $('#sourcePicker').hidden=$('#nextSource').hidden=true
    list.replaceChildren()
    load(status(),true)
    result.textContent=''
  }
  $('#resetSources').onclick=reset
  $('#disconnectNotion').onclick=()=>{
    if(!confirm('清除网页保存的密钥和映射？历史页面和已暂停的同步队列会保留。')) return
    work(async()=>{
      display(await request('notion',{action:'disconnect'}))
      reset()
      return '已清除网页保存的连接。'
    })
  }
  $('#saveKey').onclick=()=>work(async()=>{
    if(!key.value.trim()) throw Error('请输入新密钥')
    const data=await call('saveKey',{timeZone:status()?.timeZone??Intl.DateTimeFormat().resolvedOptions().timeZone})
    key.value=''
    display(data)
    return '密钥已验证并保存到服务器。数据库和字段修改请另点「保存并验证」。'
  })
  $('#saveSources').onclick=()=>work(async()=>{
    const data=await call('save',{timeZone:status()?.timeZone??Intl.DateTimeFormat().resolvedOptions().timeZone,
      routes:routes.map(({dataSourceId,fields,categories,dateMode,kind,excludedStatuses,exclude,categoryPages,projectGroups,titleTemplate,noteTime})=>({dataSourceId,fields,categories,dateMode,kind,excludedStatuses,exclude,categoryPages,projectGroups,titleTemplate,noteTime:kind==='notes'?noteTime??'start':undefined}))})
    display(data)
    reset()
    for(const route of routes)await schema(route,true)
    return routes.length?'已保存，字段验证通过。开启自动同步后开始发送新记录。':'密钥已保存，尚未选择数据库。'
  })
  return {load}
}
