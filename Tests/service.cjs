'use strict'
const http=require('node:http')
let server
exports.start=()=>new Promise((done,reject)=>{
  server=http.createServer((req,res)=>{
    res.setHeader('Content-Type','application/json')
    if(req.url==='/website/api/profile'){
      const fs=require('node:fs'), file=require('node:path').join(process.cwd(),'profile.txt')
      if(req.method==='PUT')fs.writeFileSync(file,req.headers['x-test-value'])
      return res.end(JSON.stringify({value:fs.existsSync(file)?fs.readFileSync(file,'utf8'):null}))
    }
    if(req.url==='/website' || req.url==='/website/api/session') return res.end(JSON.stringify({ok:true,forwarded:!!req.headers['x-ruins-session']}))
    if(req.url==='/config')return res.end(JSON.stringify({video:{sites:[{key:'mock',api:'/spider/mock/3',type:3}]}}))
    if(req.url==='/spider/mock/3/search' && req.method==='POST')return res.end(JSON.stringify({list:[{vod_id:'demo',vod_name:'Island'}]}))
    if(req.url==='/spider/mock/3/detail')return res.end(JSON.stringify({list:[{vod_id:'demo',vod_name:'Island',vod_play_url:'Demo$clip'}]}))
    if(req.url==='/spider/mock/3/play')return res.end(JSON.stringify({url:'http://127.0.0.1:53951/spider/mock/3/proxy/clip.mp4'}))
    if(req.url==='/spider/mock/3/proxy/clip.mp4'){
      res.setHeader('Content-Type','video/mp4')
      return require('node:fs').createReadStream(process.env.NODE_PATH+'/clip.mp4').pipe(res)
    }
    res.statusCode=404;res.end('{}')
  })
  server.on('error',reject)
  server.listen(+process.env.PORT,process.env.HOST,done)
})
exports.stop=()=>new Promise(resolve=>server.close(resolve))
