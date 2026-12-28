const {execFile}=require('node:child_process')
const run=require('node:util').promisify(execFile)
const nap=ms=>new Promise(r=>setTimeout(r,ms))
function reason(e){
  if(e.name==='TimeoutError'||e.killed)return 'timeout'
  const code=String(e.message).match(/status (\d+)/)
  return code?'HTTP'+code[1]:'error'
}
module.exports=async({call,config,src,ff,child})=>{
  const sites=config.video.sites
  const focused=new Set(['hanxiaoquan','wexDuBoKu','wexaitiantang','ikanbot','huya','duanjuxingya','baiduduanju','duanjuqimiao','animegongheguo','animemodu','sportaiguazi','sportaikafei','sportaikanqiutong','sportaiwwe','biliys'])
let cursor=0
  async function test(site,n){
    const api=site.api
    const key=String(site.key).replace(/^nodejs_/,'')
    if(process.env.FOCUS==='play'&&!focused.has(key))return
    const row={n,key,name:String(site.name||'').slice(0,48),api,init:'-',search:'-',detail:'-',play:'-',decode:'-',source:'-'}
    const query=key==='livetovod'?'Island':key.startsWith('children')?'儿童':key.startsWith('sport')?'足球':/动漫/.test(row.name)?'海贼王':/短剧/.test(row.name)?'总裁':'中国'
    row.query=query
    const audio=/音乐|电台|听书|歌曲|舞曲/.test(row.name)
    const args={wd:query,key:query,keyword:query,page:1,pg:1,quick:false}
    async function op(field,method,data){
      try{
        const r=await fetch('http://127.0.0.1:55812'+api+'/'+method,{method:'POST',headers:{'X-Ruins-Session':'isolated-test','Content-Type':'application/json'},body:JSON.stringify(data),signal:AbortSignal.timeout(12000)})
        const raw=await r.text()
        if(!r.ok){
          row[field]='HTTP'+r.status
          const tags=[/login|登录|cookie|token|credential/i,/timeout|超时|ETIMEDOUT/i,/ENOTFOUND|EAI_AGAIN/i,/ECONNRESET|ECONNREFUSED|socket hang up/i,/certificat|SSL|TLS/i,/is not a function|not defined|Cannot read/i,/status code 40[134]/i,/JSON|Unexpected token/i]
          const why=['login','timeout','dns','network','tls','module','upstream','json'][tags.findIndex(t=>t.test(raw))]
          if(why)row[field+'Reason']=why
          return null
        }
        if(!raw.trim()){row[field]='empty';return null}
        const obj=JSON.parse(raw)
        row[field]='ok';return obj
      }catch(e){row[field]=reason(e);return null}
    }
    function list(x){
      const items=x?.list??x?.data?.list??x?.data??x
      return (Array.isArray(items)?items:items?.vod_id?[items]:[]).filter(i=>i?.vod_id!=null||i?.id!=null)
    }
    try {
      if(!/^\/spider\/[^/]+\/\d+$/.test(api)){row.search='unsupported';return}
      await op('init','init',{})

      let found=await op('search','search',args)
      let rows=list(found)
      if(found && !rows.length && !/音乐|听书|电台|歌曲|舞曲/.test(row.name)){
        const q=/动漫/.test(row.name)?'动漫':/短剧/.test(row.name)?'重生':'三国'
        found=await op('search','search',{...args,wd:q,key:q,keyword:q})
        row.query+=' / '+q;rows=list(found)
      }
      if(found)row.search=rows.length?'ok':'empty'
      row.source='search'
      if(key==='push'){rows=[{vod_id:src}];row.source='sample'}
      if(!rows.length){
        row.source='home'
        const home=await op('home','homeVod',{})
        rows=list(home)
        if(!rows.length){
          const root=await op('home','home',{})
          if(!list(root).length && !root?.class?.length){
            const other=await op('video','homeVideo',{})
            if(list(other).length)rows=list(other)
          }
          if(!rows.length)rows=list(root)
          if(!rows.length&&root?.class?.[0]?.type_id!=null){
            const tid=root.class[0].type_id
            rows=list(await op('category','category',{tid,id:tid,page:1,pg:1,extend:{},filter:false}))
            row.source='category'
          }
        }
      }
      if(!rows.length){row.source='-';return}
      const id=String(rows[0].vod_id??rows[0].id)
      let d=await op('detail','detail',{id,ids:[id]})
      let item=list(d).find(x=>x.vod_play_url)
      if(!item&&d?.list?.length===1&&d.list[0].vod_play_url){
        item=d.list[0];row.detail='inherit'
      }
      if(d?.list?.[0]&&!item)row.shape=Object.keys(d.list[0]).filter(k=>['vod_id','vod_name','vod_play_url','vod_play_from','id','name','vod_content'].includes(k))
      if(!item&&rows.length>1&&d){
        for(const alt of rows.slice(1,2)){
          const oid=String(alt.vod_id??alt.id)
          const a=await op('detail','detail',{id:oid,ids:[oid]})
          item=list(a).find(x=>x.vod_play_url)
          if(item){row.detail='second';break}
        }
      }
      if(!item&&row.detail!=='HTTP404'&&row.detail!=='timeout'){
        d=await op('detail','detail',{id:[id],ids:[id]})
        item=list(d).find(x=>x.vod_play_url)
        if(item)row.detail='array'
      }
      if(!item&&d)row.detail=list(d).length?'noEpisodes':'empty'
      if(!item&&rows[0].vod_play_url)item=rows[0]
      if(!item&&key==='push'){row.detail='noEpisodes';item={vod_play_url:src,vod_play_from:'直连'}}
      if(!item)return
      const line=String(item.vod_play_url).split('$$$')[0].split('#')[0]
      const raw=line.startsWith('http')?line:line.slice(line.indexOf('$')+1)
      const flag=String(item.vod_play_from||'').split('$$$')[0]
      let result=await op('play','play',{id:raw,flag,flags:[]})
      if(!result && row.play==='HTTP404' && /^https?:\/\/[^ ]+\.(mp4|m3u8)(\?|$)/i.test(raw)){result={url:raw};row.play='direct'}
      if(!result)return
      result=result.data||result
      const url=[].concat(result.url||result.urls||result.play_url||(typeof result==='string'?result:[])).map(x=>x?.url||x).find(x=>/^https?:\/\//i.test(x))
      if(!url){row.play='empty';return}
      if(+result.parse===1){row.play='web';return}
      const u=new URL(url)
      if(u.username||u.password||u.hostname==='127.0.0.1'&&url!==src&&!(u.port==='55812'&&u.pathname.includes('/proxy/'))){row.decode='restricted';return}
      row.scheme=u.protocol.slice(0,-1)
      row.format=(u.pathname.match(/\.(mp4|m3u8|flv|mp3|m4a|ts|mpd|webm|mkv)$/i)||[])[1]||'other'
      if(audio||['mp3','m4a'].includes(row.format)){row.decode='audio';return}
      row.local=u.hostname==='127.0.0.1'
      row.port=u.port? 'explicit':'default'
      const extra=['-rw_timeout','9000000','-threads','1','-filter_threads','1']
      for(const [k,v] of Object.entries(result.header||result.headers||{})){
        if(!/^(user-agent|referer)$/i.test(k)||typeof v!=='string'||/[\r\n]/.test(v)||v.length>1024)continue
        if(k.toLowerCase()==='referer')extra.push('-headers','Referer: '+v+'\r\n')
        else extra.push('-user_agent',v)
      }
      try{
        const {stdout}=await run('/usr/bin/ffmpeg',['-nostdin','-v','error','-protocol_whitelist','http,https,tcp,tls,crypto','-threads','1',...extra,'-i',url,'-map','0:v:0','-an','-frames:v','1','-f','framemd5','-'],{timeout:14000,killSignal:'SIGKILL',maxBuffer:100000})
        row.decode=/^0,/m.test(stdout)?'frame':'empty'
      }catch(e){row.exit=String(e.signal||e.code);const msg=e.stderr||''
        const stripped=msg.replace(/https?:\/\/\S+/g,'<media>').replace(/\b[A-Za-z0-9_=.-]{25,}\b/g,'…')
        const summary=stripped.split('\n').filter(Boolean).slice(-2).join(' ').slice(-240)
        row.hint=summary.replace(/[^A-Za-z0-9 _:<>.,()-]/g,' ')
        const kinds=[/HTTP error 4|403 Forbidden|404 Not Found|401 Unauthorized|Server returned 4/i,/HTTP error 5|Server returned 5/i,/Invalid data|Invalid argument/i,/does not match|no streams/i,/Connection|I\/O error|timed out/i,/TLS|SSL|certificate/i,/not on whitelist|Protocol not found/i,/option .*not found|Unrecognized option/i,/resolve hostname/i]
        row.decode=e.killed?'timeout':(['HTTP4xx','HTTP5xx','invalid','noVideo','network','tls','protocol','option','dns'][kinds.findIndex(t=>t.test(msg))]||'error')}
    }catch(e){row.problem=reason(e)}
    finally{console.log('RUINS_ROW '+Buffer.from(JSON.stringify(row)).toString('base64'))}
  }
  async function worker(){
    while(cursor<sites.length){
      if(child.exitCode!==null)throw Error('Node exited during matrix')
      const i=cursor++
      await test(sites[i],i+1)
      await nap(450)
    }
  }
  await Promise.all([worker(),worker(),worker()])
  console.log('PASS: completed matrix',process.env.FOCUS==='play'?focused.size:sites.length)
}
