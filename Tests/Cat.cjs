const fs=require('node:fs'),http=require('node:http'),cp=require('node:child_process'),assert=require('node:assert/strict'),{promisify}=require('node:util')
const ff='/fixture/package/ffmpeg',dir='/tmp/island',port=55812,nonce='isolated-test'
fs.mkdirSync(dir)
fs.copyFileSync('/fixture/module.bin',dir+'/service.cjs')
cp.execFileSync(ff,['-v','error','-f','lavfi','-i','testsrc2=size=320x180:rate=24','-t','2','-c:v','libx264','-pix_fmt','yuv420p','-movflags','faststart','/tmp/test.mp4'])
const file=fs.readFileSync('/tmp/test.mp4')
const server=http.createServer((req,res)=>{
  res.writeHead(200,{'Content-Type':'video/mp4','Content-Length':file.length})
  res.end(file)
}).listen(55813,'127.0.0.1')
fs.mkdirSync('/tmp/inbox')
fs.writeFileSync('/tmp/inbox/55812.json',JSON.stringify({directory:dir,port,nonce}))
const child=cp.spawn(process.execPath,['--jitless','--no-experimental-fetch','/fixture/IslandNode.cjs','--profiles','/tmp/inbox'],{stdio:['ignore','ignore','pipe']})
let errors=''
child.stderr.on('data',b=>errors=(errors+b).slice(-2400))
const pause=ms=>new Promise(r=>setTimeout(r,ms))
async function call(path,data,method){
  const r=await fetch('http://127.0.0.1:'+port+path,{method:method||(data?'POST':'GET'),headers:{'X-Ruins-Session':nonce,'Content-Type':'application/json'},body:JSON.stringify(data),signal:AbortSignal.timeout(10000)})
  assert.equal(r.status,200,path+' status '+r.status)
  return r.json()
}
async function run(){
  for(let i=0;i<180&&child.exitCode===null&&!fs.existsSync(dir+'/state');i++)await pause(200)
  assert.equal(fs.readFileSync(dir+'/state','utf8'),nonce+' ready')
  const config=await call('/config')
  console.log('Provider lists baseset:',config.video.sites.some(s=>/\/baseset\//i.test(s.api)))
  const panel='http://127.0.0.1:'+port+'/website'
  assert.equal((await fetch(panel)).status,403)
  const first=await fetch(panel,{headers:{'X-Ruins-Session':nonce},redirect:'manual'})
  const cookie=first.headers.get('set-cookie')?.split(';')[0]
  assert.ok(cookie)
  const page=await fetch(panel,{headers:{cookie}})
  const html=await page.text()
  assert.ok(page.ok && /<html/i.test(html))
  assert.equal((await fetch(panel,{headers:{cookie,origin:'https://example.org'}})).status,403)
  console.log('PASS: website panel session, HTML bytes',html.length)
  const site=config.video.sites.find(x=>x.api==='/spider/livetovod/3')
  assert.ok(site,'livetovod missing')
  console.log('PASS: Node 18 jitless Cat startup, video sites',config.video.sites.length)
  const src='http://127.0.0.1:55813/test.mp4'
  const playlist='#EXTM3U\n#EXTINF:-1 group-title="Ruins",Island Demo\n'+src
  const saved=await call('/website/api/livetovod/url',{url:playlist},'PUT')
  assert.equal(saved.code,0)
  await call(site.api+'/init',{})
  const search=await call(site.api+'/search',{wd:'Island',key:'Island',page:1,pg:1})
  const hit=search.list.find(x=>x.vod_name==='Island Demo')
  assert.ok(hit,'No result: '+JSON.stringify(search).slice(0,200))
  console.log('PASS: Cat search returned Island Demo')
  const item=(await call(site.api+'/detail',{id:hit.vod_id,ids:[hit.vod_id]})).list[0]
  assert.ok(item.vod_play_url.endsWith('$'+src))
  console.log('PASS: Cat detail and episode URL')
  const play=await call(site.api+'/play',{flag:item.vod_play_from,id:item.vod_play_url.split('$')[1],flags:[]})
  assert.equal(play.url,src)
  const decoded=await promisify(cp.execFile)(ff,['-v','error','-i',play.url,'-map','0:v:0','-f','framemd5','-'])
  let frames=decoded.stdout.split('\n').filter(line=>line.startsWith('0,'))
  assert.equal(frames.length,48)
  console.log('PASS: Cat play, HTTP GET and 48 decoded H.264 frames')
}
run().catch(e=>{console.error(String(e).slice(0,480),errors.slice(-700));process.exitCode=1}).finally(()=>{child.kill('SIGKILL');server.close()})
