const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const {spawn} = require('node:child_process')
const {randomUUID} = require('node:crypto')
const {setTimeout: pause} = require('node:timers/promises')
const net = require('node:net')

async function run() {
  const root = fs.mkdtempSync(path.join(require('node:os').tmpdir(),'ruins-pair-'))
  const inbox = path.join(root,'inbox')
  fs.mkdirSync(inbox)
  fs.cpSync('Runtime/fetch/node_modules',path.join(root,'node_modules'),{recursive:true})
  const host = path.join(root,'IslandNode.cjs')
  fs.copyFileSync('Runtime/IslandNode.cjs',host)
  const child = spawn(process.execPath,[host,'--profiles',inbox],{stdio:'inherit'})
  async function create(name) {
    const probe = net.createServer()
    await new Promise(resolve=>probe.listen(0,'127.0.0.1',resolve))
    const port = probe.address().port
    await new Promise(resolve=>probe.close(resolve))
    const directory = path.join(root,name)
    fs.mkdirSync(directory)
    fs.copyFileSync('Tests/service.cjs',path.join(directory,'service.cjs'))
    return {directory,port,nonce:randomUUID()}
  }
  async function command(p,stop=false){
    const state = path.join(p.directory,'state')
    fs.rmSync(state,{force:true})
    const file = path.join(inbox,p.port+'.json')
    fs.writeFileSync(file+'.tmp',JSON.stringify({...p,stop}))
    fs.renameSync(file+'.tmp',file)
    for(let i=0;i<140;i++){
      const value=fs.existsSync(state)?fs.readFileSync(state,'utf8'):''
      if(value===p.nonce+(stop?' stopped':' ready'))return
      if(value.includes('failed'))throw Error(value)
      await pause(100)
    }
    throw Error('worker timeout')
  }
  const url=p=>'http://127.0.0.1:'+p.port+'/website'
  async function login(p){
    const response=await fetch(url(p),{headers:{'X-Ruins-Session':p.nonce}})
    return response.headers.get('set-cookie').split(';')[0]
  }
  async function config(p,cookie,value){
    const r=await fetch(url(p)+'/api/profile',{method:value?'PUT':'GET',headers:{cookie,'X-Test-Value':value||''}})
    assert.equal(r.status,200)
    return (await r.json()).value
  }
  try {
    const [a,b]=await Promise.all([create('one'),create('two')])
    await Promise.all([command(a),command(b)])
    const [ac,bc]=await Promise.all([login(a),login(b)])
    assert.notEqual(ac,bc)
    assert.equal((await fetch(url(b),{headers:{cookie:ac}})).status,403)
    assert.equal((await fetch(url(a),{headers:{'X-Ruins-Session':b.nonce}})).status,403)
    await config(a,ac,'one')
    assert.equal(await config(b,bc),null)
    await config(b,bc,'two')
    assert.equal(await config(a,ac),'one')
    await command(a,true)
    assert.equal(await config(b,bc),'two')
    await command(a)
    assert.equal(await config(a,await login(a)),'one')
    assert.equal(await config(b,bc),'two')
    console.log('PASS: independent worker sessions, files, stop and restart')
  } finally {
    child.kill()
    if(child.exitCode===null)await new Promise(resolve=>child.once('exit',resolve))
    fs.rmSync(root,{recursive:true,force:true})
  }
}
run().catch(e=>{console.error(e);process.exitCode=1})
