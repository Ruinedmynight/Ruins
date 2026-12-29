'use strict'
const fs=require('node:fs'),path=require('node:path'),http=require('node:http')
const {Worker, isMainThread, workerData}=require('node:worker_threads')

// NodeMobile can enter node_start only once. Each subscription gets its own
// V8 isolate, module cache, environment, listener and storage.
if(isMainThread && process.argv[2]==='--profiles'){
  const inbox=process.argv[3], running=new Map()
  function poll(){
    for(const file of fs.readdirSync(inbox)){
      if(!/^\d+\.json$/.test(file)) continue
      const command=path.join(inbox,file)
      let job
      try {
        job=JSON.parse(fs.readFileSync(command,'utf8'))
        fs.unlinkSync(command)
        const {directory,port,nonce}=job
        if(file!==port+'.json'||!path.isAbsolute(directory)||!nonce) continue
        const previous=running.get(port)
        const state=path.join(directory,'state')
        const report=value=>fs.writeFileSync(state,nonce+' '+value)
        if(job.stop){
          running.delete(port)
          if(previous) previous.terminate().then(()=>report('stopped'))
          else report('stopped')
          continue
        }
        const start=()=>{
          try {
            const worker=new Worker(__filename,{workerData:job})
            running.set(port,worker)
            worker.on('error',err=>{
              if(running.get(port)===worker)report('failed '+err.message.slice(0,120))
            })
            worker.on('exit',code=>{
              if(running.get(port)!==worker)return
              running.delete(port)
              if(!fs.existsSync(state)||fs.readFileSync(state,'utf8').endsWith(' ready'))report('failed exit '+code)
            })
          } catch(e){report('failed '+e.message.slice(0,120))}
        }
        if(previous){running.delete(port);previous.terminate().then(start)}
        else start()
      } catch(e){console.error('Profile command:',e.message)}
    }
  }
  poll()
  setInterval(poll,250)
  return
}
const [directory,port,nonce]=isMainThread?process.argv.slice(2):
  [workerData.directory,String(workerData.port),workerData.nonce]
if(!isMainThread){
  const temp=path.join(directory,'tmp')
  fs.mkdirSync(temp,{recursive:true})
  Object.assign(process.env,{HOME:directory,TMPDIR:temp,TEMP:temp,TMP:temp})
}
if(!directory||!/^\d+$/.test(port)||!nonce)throw Error('Invalid runtime arguments')
Object.assign(process.env,{CATVOD_DISABLE_AUTOSTART:'1',NODE_PATH:directory,HOST:'127.0.0.1',PORT:port,DEV_HTTP_PORT:port,NODE_ENV:'production'})
process.cwd=()=>directory
require('node:dns').setDefaultResultOrder('ipv4first')
for(const transport of [http,require('node:https')]){
  transport.globalAgent.keepAlive=true
  transport.globalAgent.maxSockets=12
  transport.globalAgent.maxFreeSockets=3
}
if(!Array.prototype.with)Object.defineProperty(Array.prototype,'with',{value:function(index,value){
  let i=Math.trunc(index)||0
  if(i<0)i+=this.length
  if(i<0||i>=this.length)throw new RangeError('Invalid index')
  const copy=Array.from(this);copy[i]=value;return copy
}})
if(!globalThis.crypto)globalThis.crypto=require('node:crypto').webcrypto
const status=(state)=>fs.writeFileSync(path.join(directory,'state'),nonce+' '+state)
if(!globalThis.File)globalThis.File=require('node:buffer').File
if(!Array.prototype.toSorted)Object.defineProperty(Array.prototype,'toSorted',{value:function(c){return [...this].sort(c)}})
if(!Array.prototype.toReversed)Object.defineProperty(Array.prototype,'toReversed',{value:function(){return [...this].reverse()}})
if(!String.prototype.toWellFormed){
  const {toUSVString}=require('node:util')
  Object.defineProperty(String.prototype,'toWellFormed',{value:function(){return toUSVString(String(this))}})
  Object.defineProperty(String.prototype,'isWellFormed',{value:function(){return toUSVString(String(this))===String(this)}})
}
let requests=0,failures=0,active=0,configured=0
const panelKey=require('node:crypto').randomBytes(32).toString('hex')
const emit=http.Server.prototype.emit
http.Server.prototype.emit=function(event,...args){
  if(event==='request'){
    const [req,res]=args
    const name=req.url.split('?')[0]
    const host='127.0.0.1:'+port
    const panel=name==='/website'||name.startsWith('/website/')
    const top=req.headers['x-ruins-session']===nonce
    const same=!req.headers.origin||req.headers.origin==='http://'+host
    const cookie=(req.headers.cookie||'').split(/;\s*/).includes('ruinsPanel='+panelKey)
    const proxy=['GET','HEAD'].includes(req.method)&&/^\/spider\/[^/]+\/[^/]+\/proxy(?:\/|$)/.test(name)
    if(req.headers.host!==host || !(top || proxy || (panel&&same&&cookie))){
      res.writeHead(403);res.end();return true
    }
    if(panel && top && name==='/website'){
      res.setHeader('Set-Cookie','ruinsPanel='+panelKey+'; HttpOnly; SameSite=Strict; Path=/website')
    }
    if(panel && cookie)req.headers.cookie=req.headers.cookie.split(/;\s*/).filter(x=>!x.startsWith('ruinsPanel=')).join('; ')
    if(panel)delete req.headers['x-ruins-session']
    if(name==='/ruins/status' && req.headers['x-ruins-session']===nonce){
      res.writeHead(200,{'Content-Type':'application/json','Cache-Control':'no-store'})
      res.end(JSON.stringify({version:process.versions.node,seconds:Math.floor(process.uptime()),requests,active,failures,configured}))
      return true
    }
    if(name.startsWith('/spider/')){
      requests++;active++
      res.once('close',()=>{active--;if(!res.writableFinished||res.statusCode>=400)failures++})
    }
  }
  return emit.call(this,event,...args)
}
async function launch(){
  const api=await import('node-fetch')
  for(const key of ['fetch','Headers','Request','Response','FormData','File','Blob']){
    const value=key==='fetch'?api.default:api[key]
    if(value)Object.defineProperty(globalThis,key,{value,writable:true,configurable:true})
  }
  const service=require(path.join(directory,'service.cjs'))
  await service.start()
  const res=await fetch('http://127.0.0.1:'+port+'/config',{headers:{'x-ruins-session':nonce},signal:AbortSignal.timeout(12000)})
  const sites=res.ok?(await res.json()).video?.sites:null
  if(!Array.isArray(sites)||!sites.length)throw Error('No compatible video sites')
  configured=sites.length
  status('ready')
  const timer=setInterval(async()=>{
    if(!fs.existsSync(path.join(directory,'stop')))return
    clearInterval(timer)
    try{await service.stop?.();status('stopped')}catch{status('failed stop')}
  },1000)
}
launch().catch(err=>{status('failed '+String(err.message).slice(0,140))})
