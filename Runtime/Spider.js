// Body of a WebKit async function. This page has no persistent website data.
const criteria = typeof payload.filters==='string' ? JSON.parse(payload.filters) : (payload.filters || {})
const filtered = Object.keys(criteria).length>0
const req = async (url, options={}) => {
  const type=options.headers?.['Content-Type']||options.headers?.['content-type']||'application/json'
  const input=options.body??options.data??''
  const encoded=typeof input==='string'?input:type.startsWith('application/x-www-form-urlencoded')?new URLSearchParams(input).toString():JSON.stringify(input)
  const response = await window.webkit.messageHandlers.ruinsFetch.postMessage({
    url:String(url), method:String(options.method||'GET').toUpperCase(),
    body:encoded,type
  })
  return response
}
const request = async (url, options)=> (await req(url, options)).content
// Restricted class reader. No class loading, native calls, loops or reflection.
async function localJar() {
  const fail=msg=>{throw Error(msg)}
  const zip=Uint8Array.from(atob(source),c=>c.charCodeAt(0))
  const view=new DataView(zip.buffer), u=i=>view.getUint16(i,true), v=i=>view.getUint32(i,true)
  const decode=b=>new TextDecoder().decode(b)
  let end=zip.length-22
  while(end>=Math.max(0,zip.length-65557)&&v(end)!==0x06054b50)end--
  if(end<0||v(end)!==0x06054b50) fail("JAR 格式无效")
  let pos=v(end+16), entry
  const target=payload.site.slice(4).replaceAll('.','/')+'.class'
  for(let i=0;i<Math.min(2048,u(end+10));i++){
    if(v(pos)!==0x02014b50)fail("JAR 目录异常")
    const name=decode(zip.slice(pos+46,pos+46+u(pos+28)))
    if(name===target||name.endsWith('/'+target)){entry=pos;break}
    pos+=46+u(pos+28)+u(pos+30)+u(pos+32)
  }
  if(entry==null)fail("找不到 "+target+"，不支持 Android DEX")
  const start=v(entry+42),a=start+30+u(start+26)+u(start+28),len=v(entry+24)
  if(len>524288)fail("class 超过 512 KB")
  let bytes=zip.slice(a,a+v(entry+20))
  if(u(entry+10)===8){
    if(typeof DecompressionStream==='undefined')fail("请使用未压缩的 JAR")
    const stream=new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate-raw'))
    const out=new Uint8Array(len),reader=stream.getReader()
    let n=0
    for(;;){
      const {done,value}=await reader.read()
      if(done)break
      if(n+value.length>len){await reader.cancel();fail("class 长度异常")}
      out.set(value,n);n+=value.length
    }
    bytes=out.slice(0,n)
  }else if(u(entry+10)!==0)fail("不支持的压缩方式")
  if(bytes.length!==len)fail("class 不完整")
  const d=new DataView(bytes.buffer)
  let p=0
  const one=()=>d.getUint8(p++),two=()=>one()*256+one(),four=()=>two()*65536+two()
  if(four()!==0xcafebabe)fail("class 文件无效")
  p+=4
  const cp=[], count=two()
  for(let i=1;i<count;i++){
    const tag=one()
    if(tag===1){const size=two();cp[i]=decode(bytes.slice(p,p+size));p+=size}
    else if([7,8,16,19,20].includes(tag))cp[i]={tag,x:two()}
    else if([9,10,11,12,17,18].includes(tag))cp[i]={tag,x:two(),y:two()}
    else if(tag===3||tag===4)p+=4
    else if(tag===5||tag===6){p+=8;i++}
    else if(tag===15)cp[i]={tag,kind:one(),ref:two()}
    else fail("未知常量类型")
  }
  p+=6
  const interfaces=two();p+=interfaces*2
  const methods=new Map()
  for(let group=0;group<2;group++){
    for(let j=two();j>0;j--){
      const flags=two(),name=cp[two()],desc=cp[two()]
      for(let k=two();k>0;k--){
        const key=cp[two()],length=four(),stop=p+length
        if(group===1&&key==='Code'&&desc.endsWith(')Ljava/lang/String;')){
          p+=4
          const size=four()
          if(size<=8192&&p+size<=stop)methods.set(name,{offset:p,size,flags,desc})
        }
        p=stop
      }
    }
  }
  const bootstrap=[]
  for(let attrs=two();attrs>0;attrs--){
    const name=cp[two()],length=four(),stop=p+length
    if(name==='BootstrapMethods'){
      for(let n=two();n>0;n--){
        const handle=cp[two()],ref=cp[handle?.ref],params=[]
        for(let j=two();j>0;j--)params.push(cp[two()])
        bootstrap.push({owner:cp[cp[ref?.x]?.x],name:cp[cp[ref?.y]?.x],params})
      }
    }
    p=stop
  }
  const {op,id,flag,wd,pg}=payload
  const method=methods.get(({search:'searchContent',detail:'detailContent',play:'playerContent',home:'homeVideoContent',classes:'homeContent',category:'categoryContent'})[op])
  if(!method)fail("此 JAR 缺少兼容的 "+op+" 方法")
  const args=op==='classes'?[true]:op==='category'?[id,String(pg||1),filtered,criteria]:op==='search'?[wd,false,pg]:op==='play'?[flag,id,[]]:op==='detail'?[method.desc.startsWith('(Ljava/util/List;')?[id]:id]:[]
  const locals=method.flags&8?args:[null,...args], stack=[]
  p=method.offset
  let budget=2000000,steps=0
  while(p<method.offset+method.size){
    if(++steps>8192||stack.length>256)fail('JAR 执行上限')
    const startPC=p,op=one()
    if((op>=153&&op<=164)||[167,198,199].includes(op)){
      const offset=two(),val=op===167?null:stack.pop()
      const a=op>=159&&op<=164?Number(stack.pop()):Number(val),b=op>=159&&op<=164?Number(val):0
      const take=op===167||(op===198&&val==null)||(op===199&&val!=null)||(op<=164&&[a===b,a!==b,a<b,a>=b,a>b,a<=b][(op-153)%6])
      if(take){
        if(offset<3||offset>=32768||startPC+offset>=method.offset+method.size)fail('不支持循环或无效跳转')
        p=startPC+offset
      }
    }else if(op>=26&&op<=29)stack.push(locals[op-26])
    else if(op===16)stack.push(one()<<24>>24)
    else if(op===17)stack.push(two()<<16>>16)
    else if(op===21)stack.push(locals[one()])
    else if(op===54)locals[one()]=stack.pop()
    else if(op>=59&&op<=62)locals[op-59]=stack.pop()
    else if(op===96||op===100){const y=stack.pop(),x=stack.pop();stack.push((op===96?x+y:x-y)|0)}
    else if(op===1)stack.push(null)
    else if(op===18||op===19){
      const ref=cp[op===18?one():two()]
      if(ref?.tag!==8)fail("仅支持字符串常量")
      stack.push(cp[ref.x])
    }else if(op>=42&&op<=45)stack.push(locals[op-42])
    else if(op===25)stack.push(locals[one()])
    else if(op>=75&&op<=78)locals[op-75]=stack.pop()
    else if(op===58)locals[one()]=stack.pop()
    else if(op>=2&&op<=8)stack.push(op-3)
    else if(op===192)p+=2
    else if(op===186){
      const dyn=cp[two()],factory=bootstrap[dyn.x],desc=cp[cp[dyn.y].y];p+=2
      if(factory?.owner!=='java/lang/invoke/StringConcatFactory'||factory.name!=='makeConcatWithConstants')fail('仅支持 Java 字符串拼接')
      const recipe=cp[factory.params[0]?.x]
      if(typeof recipe!=='string'||recipe.includes(String.fromCharCode(2)))fail('不支持此拼接模板')
      const parts=recipe.split(String.fromCharCode(1))
      if(parts.length-1>stack.length||!desc.endsWith(')Ljava/lang/String;'))fail('拼接参数不匹配')
      const values=stack.splice(stack.length-parts.length+1)
      budget-=recipe.length+values.reduce((sum,x)=>sum+String(x).length,0)
      if(budget<0)fail("JAR 输出过长")
      stack.push(parts.map((part,i)=>i<values.length?part+String(values[i]):part).join(''))
    }else if(op===187){
      if(cp[cp[two()].x]!=='java/lang/StringBuilder')fail('仅支持 StringBuilder')
      stack.push({text:''})
    }else if(op===89)stack.push(stack.at(-1))
    else if(op===182||op===185||op===183){
      const ref=cp[two()],cls=cp[cp[ref.x].x],name=cp[cp[ref.y].x]
      if(op===185)p+=2
      if(cls==='java/lang/String'&&['substring','indexOf','lastIndexOf','replace'].includes(name)){
        const desc=cp[cp[ref.y].y]
        const pair=desc.startsWith('(II)')||name==='replace'
        const second=pair?stack.pop():null,first=stack.pop(),str=stack.pop()
        if(typeof str!=='string'||(budget-=str.length)<0)fail('字符串超限')
        if(name==='substring'){
          if(!Number.isInteger(first)||first<0||first>str.length||(pair&&(second<first||second>str.length)))fail('截取范围无效')
          stack.push(str.slice(first,pair?second:undefined))
        }else if(name==='replace'){
          const pat=typeof first==='number'?String.fromCharCode(first):first
          const repl=typeof second==='number'?String.fromCharCode(second):second
          if(!pat||typeof pat!=='string'||typeof repl!=='string'||(budget-=Math.floor(str.length/pat.length)*repl.length)<0)fail('替换内容超限')
          stack.push(str.split(pat).join(repl))
        }else stack.push(str[name](typeof first==='number'?String.fromCharCode(first):first))
        continue
      }
      if(cls==='java/lang/StringBuilder'){
        const desc=cp[cp[ref.y].y]
        const value=desc.startsWith('()')?'':stack.pop(),builder=stack.pop()
        if(typeof builder?.text!=='string'||typeof value!=='string')fail("StringBuilder 参数无效")
        budget-=value.length+builder.text.length
        if(budget<0)fail("JAR 输出过长")
        if(name==='<init>')builder.text=value
        else if(name==='append'){builder.text+=value;stack.push(builder)}
        else if(name==='toString')stack.push(builder.text)
        else fail("未知 StringBuilder 操作")
        continue
      }
      if(cls==='java/lang/String'&&['trim','toLowerCase','toUpperCase','isEmpty','length'].includes(name)){
        const str=stack.pop()
        if(typeof str!=='string'||(budget-=str.length)<0)fail('无效的字符串调用')
        stack.push(name==='length'?str.length:name==='isEmpty'?!str.length:str[name]())
        continue
      }
      const arg=stack.pop(),receiver=stack.pop()
      if(cls==='java/lang/String'&&typeof receiver==='string'&&['equals','startsWith','endsWith','contains'].includes(name)){
        if((budget-=receiver.length)<0)fail('字符串操作过多')
        stack.push(name==='equals'?receiver===arg:receiver[name==='contains'?'includes':name](arg))
        continue
      }
      if(cls==='java/lang/String'&&name==='concat'&&typeof receiver==='string'&&typeof arg==='string'){
        budget-=receiver.length+arg.length
        if(budget<0)fail("JAR 输出过长")
        stack.push(receiver+arg)
      }else if(cls==='java/util/List'&&name==='get'&&Array.isArray(receiver)&&arg===0)stack.push(receiver[0])
      else fail("不支持该 Java 方法："+name)
    }else if(op===176&&typeof stack.at(-1)==='string')return stack.pop()
    else fail("暂不支持 Java 指令 "+op)
  }
  fail("JAR 方法未返回字符串")
}
if(payload.mode==='jar')return await localJar()

function resolveURL(path,base=payload.base){
  if(!path)return ''
  try{return new URL(path,base).href}catch{return ''}
}
function nodes(doc,sel){
  if(!sel||sel==='*'||sel==='body'&&doc.nodeType===1)return [doc]
  let list=[doc]
  for(const segment of sel.split('&&')){
    const match=segment.match(/:(eq|lt|gt)\((-?\d+)\)$/)
    const css=segment.replace(/:(eq|lt|gt)\((-?\d+)\)$/,'').replace(/:first$/,'')
    list=list.flatMap(n=>Array.from(n.querySelectorAll(css)))
    if(match){
      let index=+match[2];if(index<0)index+=list.length
      list=match[1]==='eq'?[list[index]].filter(Boolean):list.filter((_,i)=>match[1]==='lt'?i<index:i>index)
    }else if(segment.endsWith(':first'))list=list.slice(0,1)
  }
  return list
}
const dom=x=>typeof x==='string'?new DOMParser().parseFromString(x,'text/html'):x
const pdfa=(x,sel)=>nodes(dom(x),sel).map(n=>n.outerHTML)
function pdfh(x,sel){
  if(!sel)return ''
  const parts=sel.split('&&'),attr=parts.pop(),n=nodes(dom(x),parts.join('&&'))[0]
  if(!n)return ''
  if(attr==='Text')return n.textContent.trim()
  if(attr==='Html')return n.innerHTML
  return n.getAttribute(attr)||''
}
const pd=(x,sel,base)=>resolveURL(pdfh(x,sel),base)
async function drpy(){
  const helpers={pdfh,pdfa,pd,request,req,getHtml:request,urljoin:(base,path)=>resolveURL(path,base)}
  const code=source.replace(/^\s*export\s+default\s+/m,'var rule=')
  const rule=new Function('MOBILE_UA','PC_UA','UA',...Object.keys(helpers),code+'\n;return rule')('Mobile','Desktop','Mobile',...Object.values(helpers))
  const {op,id,wd,pg}=payload,host=rule.host||payload.base
  const url=x=>resolveURL(x,host)
  if(op==='classes'){
    const ids=String(rule.class_url||'').split('&')
    const rows=String(rule.class_name||'').split('&').map((type_name,i)=>({type_name,type_id:ids[i]}))
    let filters=rule.filter
    if(typeof filters==='string'){try{filters=JSON.parse(filters)}catch{filters={}}}
    return {class:rows.filter(row=>row.type_name&&row.type_id),filters}
  }
  const renderFilters=template=>String(template||'').replace(/\{\{\s*fl\.([\w-]+)(?:\s+(?:or|\|\|)\s+["']([^"']*)["'])?\s*\}\}/g,(_,key,def)=>{
    const raw=Object.prototype.hasOwnProperty.call(criteria,key)?criteria[key]:def||''
    return encodeURIComponent(String(raw))
  })
  const categoryPath=renderFilters(String(rule.url||'').replaceAll('fyfilter',()=>String(rule.filter_url||'')))
    .replaceAll('fyclass',encodeURIComponent(id||'')).replaceAll('fypage',pg||'1')
  const method={category:rule.一级,search:rule.搜索,home:rule.推荐,detail:rule.二级,play:rule.lazy}[op]
  if(typeof method==='function'&&op!=='play'){
    const query=String(rule.searchUrl||'').replaceAll('**',encodeURIComponent(wd||'')).replaceAll('fypage',pg||'1')
    const input=op==='category'&&categoryPath?url(categoryPath):op==='search'?url(query):op==='home'?url(rule.homeUrl||host):id
    const scope={...rule,...helpers,HOST:host,input,MY_PAGE:Number(pg||1),KEY:wd,orId:id,MY_CATE:id,MY_FL:criteria}
    const result=await method.call(scope,...(op==='category'?[id,scope.MY_PAGE,filtered,criteria]:op==='search'?[wd,false,scope.MY_PAGE]:op==='detail'?[id]:[]))
    if(typeof result==='string')return JSON.parse(result)
    if(Array.isArray(result))return {list:result}
    return result?.vod_id?{list:[result]}:result
  }
  if(op==='play'){
    if(rule.lazy&&rule.lazy!=='*'){
      const execute=Object.getPrototypeOf(async function(){}).constructor
      const fn=typeof rule.lazy==='function'?rule.lazy:new execute('input','request','req','pdfh','pd','rule','HOST',String(rule.lazy).replace(/^js:/,'')+'\n;return input')
      const output=typeof rule.lazy==='function'?await fn.call({...rule,...helpers,input:id,HOST:host},payload.flag,id,[]):await fn.call(rule,id,request,req,pdfh,pd,rule,host)
      if(typeof output==='string')return {url:url(output),parse:0}
      if(Array.isArray(output?.url))return output
      if(output?.url)return {...output,url:url(output.url)}
      throw Error('lazy 未返回地址')
    }
    return {url:url(id),parse:rule.play_parse?1:0}
  }
  const path=op==='category'?categoryPath:op==='detail'?id:op==='search'?rule.searchUrl:rule.homeUrl||host
  if(!path||path.startsWith('js:'))throw Error('缺少可用的规则网址')
  const [target,httpMethod]=path.split(';')
  const expand=s=>s.replaceAll('**',encodeURIComponent(wd||'')).replaceAll('fypage',pg||'1')
  const post=httpMethod?.toLowerCase()==='post'
  const pathAndBody=expand(target)
  const sep=post?pathAndBody.indexOf('#'):-1
  const page=url(sep<0?pathAndBody:pathAndBody.slice(0,sep))
  if(op==='detail'&&(!rule.二级||rule.二级==='*'))return {list:[{vod_id:id,vod_name:rule.title||'正片',vod_play_url:'正片$'+page}]}
  const raw=await request(page,post?{method:'POST',body:sep<0?'':pathAndBody.slice(sep+1),headers:{'Content-Type':'application/x-www-form-urlencoded'}}:{})
  const abs=x=>resolveURL(x,page)
  if(op==='detail'){
    const r=rule.二级
    if(typeof r==='string'&&r.startsWith('js:')){
      const Async=Object.getPrototypeOf(async function(){}).constructor
      const fn=new Async('input','html','orId','HOST','request','req','pdfa','pdfh','pd','rule','let VOD={};\n'+r.slice(3)+'\n;return VOD')
      const data=await fn(page,raw,id,host,request,req,pdfa,pdfh,pd,rule)
      if(data?.list)return data
      if(!data||typeof data!=='object')throw Error('二级规则没有返回 VOD')
      return {list:[{vod_id:id,vod_name:rule.title||'详情',...data}]}
    }
    const doc=dom(raw)
    const tabs=r.tabs?nodes(doc,r.tabs):[]
    const lines=[],labels=[]
    for(let i=0;i<Math.max(1,Math.min(50,tabs.length));i++){
      const items=nodes(doc,(r.lists||'a').replaceAll('#id',String(i))).slice(0,1500)
      const episodes=items.map(n=>[pdfh(n,r.list_text||'Text'),abs(pdfh(n,r.list_url||'href'))]).filter(x=>x[1])
      if(episodes.length){lines.push(episodes.map(x=>x.join('$')).join('#'));labels.push(tabs[i]?.textContent.trim()||'正片')}
    }
    return {list:[{vod_id:id,vod_name:pdfh(doc,r.title?.split(';')[0])||doc.title||rule.title||'详情',vod_pic:abs(pdfh(doc,r.img)),vod_content:pdfh(doc,r.content),vod_play_from:labels.join('$$$'),vod_play_url:lines.join('$$$')}]}
  }
  let spec=op==='category'?rule.一级:op==='search'?rule.搜索:rule.推荐
  if(!spec||spec==='*')spec=rule.一级
  if(typeof spec==='string'&&spec.startsWith('js:')){
    const Async=Object.getPrototypeOf(async function(){}).constructor
    const run=new Async('input','html','KEY','MY_PAGE','MY_CATE','MY_FL','HOST','request','req','pdfa','pdfh','pd','rule',
      'let VODS=[];function setResult(rows){VODS=rows};\n'+spec.slice(3)+'\n;return VODS')
    const data=await run(page,raw,wd,Number(pg||1),id,criteria,host,request,req,pdfa,pdfh,pd,rule)
    if(!Array.isArray(data))return data
    return {list:data.slice(0,200).map(row=>({...row,vod_name:row.vod_name||row.title,vod_id:row.vod_id||abs(row.url),vod_pic:row.vod_pic||abs(row.pic_url||row.img),vod_remarks:row.vod_remarks||row.desc}))}
  }
  if(typeof spec!=='string')throw Error('需要可用的 drpy 规则')
  const common=String(rule.一级||'').split(';')
  const [selector,title,pic,note,link]=spec.split(';').map((s,i)=>s==='*'?common[i]:s)
  const json=selector.startsWith('json:')
  const at=(o,key)=>key?.replace(/\[(\d+)\]/g,'.$1').replace(/^\$\.?/,'').split('.').reduce((a,k)=>a?.[k],o)
  const entries=json?at(JSON.parse(raw),selector.slice(5)):nodes(dom(raw),selector)
  const get=(n,k)=>String((json?at(n,k):pdfh(n,k))??'')
  return {list:entries.slice(0,200).map(n=>{
    const key=get(n,link)
    const detail=rule.detailUrl?url(rule.detailUrl.replaceAll('fyid',key)):abs(key)
    return {vod_name:get(n,title),vod_pic:abs(get(n,pic)),vod_remarks:get(n,note),vod_id:detail}
  })}
}
if(payload.mode==='drpy')return JSON.stringify(await drpy())

let client
function __jsEvalReturn(value) {client=value;return value}
let code = source.replace(/^\s*export\s*\{([\w$,\s]+)\}\s*;?\s*$/gm,(_,names)=>{
    const entries=names.split(',').map(x=>x.trim()).filter(Boolean).map(item=>{
      const match=/^([a-zA-Z_$][\w$]*)(?:\s+as\s+([a-zA-Z_$][\w$]*))?$/.exec(item)
      if(!match)throw Error('不支持的导出名称 '+item)
      return (match[2]||match[1])+':'+match[1]
    })
    return 'Object.assign(module.exports,{'+entries.join(',')+'});'
  })
    .replace(/^\s*export\s+(?=(const|let|var)\s+)/gm,'')
    .replace(/^\s*export\s+default\s+/m,'client = ')
    .replace(/^\s*export\s+(?=(async\s+)?function\s+)/gm,'')
const run = new Function('req','request','__jsEvalReturn','payload','pdfa','pdfh','pd','urljoin',
  '"use strict"; let client; const module={exports:{}};const exports=module.exports;\n'+code+
  '\n;return client || (typeof module.exports=="function"||Object.keys(module.exports).length?module.exports:{'+
  'init:typeof init=="function"?init:null,home:typeof home=="function"?home:null,homeVod:typeof homeVod=="function"?homeVod:null,'+
  'category:typeof category=="function"?category:null,homeContent:typeof homeContent=="function"?homeContent:null,categoryContent:typeof categoryContent=="function"?categoryContent:null,'+
  'homeVideoContent:typeof homeVideoContent=="function"?homeVideoContent:null,searchContent:typeof searchContent=="function"?searchContent:null,detailContent:typeof detailContent=="function"?detailContent:null,playerContent:typeof playerContent=="function"?playerContent:null,'+
  'search:typeof search=="function"?search:null,detail:typeof detail=="function"?detail:null,play:typeof play=="function"?play:null});')
const obj=run(req,request,__jsEvalReturn,payload,pdfa,pdfh,pd,(base,path)=>resolveURL(path,base))
let spider=await ((client||obj).default||client||obj)
if(typeof spider==='function')spider=/^class\s/.test(String(spider))?new spider():await spider()
if(!spider)throw Error('脚本未返回站点接口')
let ext=payload.ext
if(typeof ext==='string'&&/^[\[{]/.test(ext.trim())){try{ext=JSON.parse(ext)}catch{}}
if(typeof spider.init==='function')await spider.init(ext)
if(typeof spider.__jsEvalReturn==='function'){
  const wrapper=spider
  const returned=await wrapper.__jsEvalReturn()
  spider=returned?.default||returned
  if(spider!==wrapper&&typeof spider?.init==='function')await spider.init(ext)
}
if(!spider)throw Error('站点初始化没有返回接口')
const alias={classes:'home',category:'categoryContent',home:'homeVideoContent',search:'searchContent',play:'playerContent',detail:'detailContent'}[payload.op]
const candidates=payload.op==='home'?['homeVod','homeVideo','homeVideoContent','home','homeContent']:
  [payload.op,alias,{classes:'homeContent',search:'searchVod',detail:'detailVod',play:'player'}[payload.op]]
const fn=candidates.filter(Boolean).map(k=>spider[k]).find(f=>typeof f==='function')
if(!fn){
  if(payload.op==='play' && /^https?:\/\//i.test(payload.id)) return JSON.stringify({url:payload.id,parse:0})
  throw Error('缺少接口 '+payload.op)
}
const args=payload.op==='category'?[payload.id,Number(payload.pg||1),filtered,criteria]:payload.op==='search'?[payload.wd,false,Number(payload.pg)]:
           payload.op==='detail'?[payload.id]:
           payload.op==='play'?[payload.flag,payload.id,[]]:[true]
if(payload.op==='detail'&&fn===spider.detailContent)args[0]=[payload.id]
let value=await fn.apply(spider,args)
if(typeof value==='string'&&/^[\[{]/.test(value.trim())) {
  try {value=JSON.parse(value)} catch {}
}
if(payload.op==='play'&&typeof value==='string'&&/^https?:/.test(value))value={url:value,parse:0}
if(Array.isArray(value))value=payload.op==='play'?{url:value}:payload.op==='classes'?{class:value}:{list:value}
if(value?.vod_id&&!value.list)value={list:[value]}
return typeof value==='string'?value:JSON.stringify(value)
