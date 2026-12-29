const assert=require('node:assert/strict')
const fs=require('fs'),path=require('path'),os=require('os'),exec=require('child_process').execFileSync
const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor
const run=new AsyncFunction("source","payload","window",fs.readFileSync("Runtime/Spider.js","utf8"))
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'ruins-'))
const host='https://example.org'
async function test(){
  exec('javac',['--release','17','-encoding','UTF-8','-d',tmp,'Tests/Guide.java'])
  for(const compression of ['cf','c0f']){
    exec('jar',[compression,tmp+'/guide.jar','-C',tmp,'Guide.class'])
    const bytes=fs.readFileSync(tmp+'/guide.jar').toString('base64')
    const call=async(op,data={})=>JSON.parse(await run(bytes,{mode:'jar',site:'csp_Guide',op,...data},{}))
    assert.deepEqual((await call('search',{wd:''})).list,[])
    assert.equal((await call('search',{wd:' hello '})).list[0].vod_name,'hello')
    assert.equal((await call('search',{wd:'clip:blue_moon'})).list[0].vod_name,'blue moon')
    assert.equal((await call('classes')).class[0].type_id,'film')
    assert.equal((await call('category',{id:'film',pg:'4'})).list[0].vod_id,'film4')
    assert.equal((await call('home')).list[0].vod_name,'Ruins')
    assert.equal((await call('search',{wd:'测试'})).list[0].vod_name,'测试')
    assert.equal((await call('detail',{id:'9'})).list[0].vod_id,'9')
    assert.equal((await call('play',{id:'guide'})).url,host+'/guide.mp4')
    await assert.rejects(run(bytes,{mode:'jar',site:'csp_Missing'},{}))
  }
  const script="export default class Sample {init(o){this.tag=o.tag} searchVod(q){return [{vod_id:this.tag,vod_name:q}]}}"
  const js=JSON.parse(await run(script,{op:'search',wd:'test',ext:JSON.stringify({tag:'sample'})},{}))
  assert.equal(js.list[0].vod_id,'sample')
  const details="var rule={host:'https://example.org',二级:'js:VOD={vod_name:html,vod_play_url:orId}'}"
  const result=JSON.parse(await run(details,{mode:'drpy',op:'detail',id:'/guide',base:host},{webkit:{messageHandlers:{ruinsFetch:{postMessage:async()=>({content:'Movie'})}}}}))
  assert.equal(result.list[0].vod_name,'Movie')
  console.log('PASS: drpy script detail, JS class/config and JAR string indexing and replacement')
  const functions="export default {host:'https://example.org',async 搜索(wd){return [{vod_id:'a',vod_name:this.KEY}]},async 二级(id){return {vod_id:id,vod_name:'A'}},async lazy(flag,id){return {url:this.input+'.mp4'}}}"
  const ruleCall=async op=>JSON.parse(await run(functions,{mode:'drpy',op,wd:'Island',id:'episode',base:host},{}))
  assert.equal((await ruleCall('search')).list[0].vod_name,'Island')
  assert.equal((await ruleCall('detail')).list[0].vod_id,'episode')
  assert.equal((await ruleCall('play')).url,host+'/episode.mp4')
  console.log('PASS: function-based drpy search, detail and lazy')
  const jsSource="function homeContent(){return {class:[{type_name:'Demo',type_id:'d'}]}};function categoryContent(t,p){return [{vod_name:t,vod_id:p+1}]};function playerContent(){return ['HD','https://example.org/a.mp4']}"
  const jsOp=async op=>JSON.parse(await run(jsSource,{op,id:'d',pg:'3'},{}))
  assert.equal((await jsOp('classes')).class[0].type_id,'d')
  assert.equal((await jsOp('category')).list[0].vod_id,4)
  assert.equal((await jsOp('play')).url[1],host+'/a.mp4')
  const categories="var rule={host:'https://example.org',class_name:'Films&Series',class_url:'film&tv',url:'/list/fyclass/fypage',一级:'json:list;name;cover;tag;link'}"
  const channel=async op=>JSON.parse(await run(categories,{op,mode:'drpy',id:'film',pg:'2',base:host},{webkit:{messageHandlers:{ruinsFetch:{postMessage:async({url})=>{
    assert.equal(url,host+'/list/film/2')
    return {content:JSON.stringify({list:[{name:'News',link:'/n'}]})}
  }}}}}))
  assert.equal((await channel('classes')).class[1].type_id,'tv')
  assert.equal((await channel('category')).list[0].vod_id,host+'/n')
  console.log('PASS: Java, JS and drpy categories, pagination and JS quality arrays')
  const rule="var rule={host:'https://example.org',searchUrl:'/find?q=**&page=fypage',一级:'json:list;name;cover;tag;link',搜索:'*',二级:'*'}"
  const fake={webkit:{messageHandlers:{ruinsFetch:{postMessage:async({url})=>{
      assert.ok([host+'/find?q=%E6%B5%8B&page=3',host+'/film.mp4'].includes(url))
      return {content:JSON.stringify({list:[{name:'Ruins',cover:'/pic.jpg',link:'/film.mp4'}]})}
  }}}}}
  const dr=async(op,id)=>JSON.parse(await run(rule,{mode:'drpy',op,base:host,wd:'测',pg:'3',id},fake))
  const item=(await dr('search')).list[0]
  assert.equal(item.vod_pic,host+'/pic.jpg')
  assert.equal((await dr('detail',item.vod_id)).list[0].vod_play_url,'正片$'+host+'/film.mp4')
  assert.equal((await dr('play',item.vod_id)).url,host+'/film.mp4')
  assert.equal(JSON.parse(await run("module.exports={detailContent(ids){return {id:ids[0]}}}",{op:'detail',id:'abc'},{})).id,'abc')
  const scripted="var rule={host:'https://example.org',searchUrl:'/find#q=**&p=fypage;post',搜索:'js:setResult([{title:KEY,url:html}])',lazy:'js:input={parse:0,url:input+&quot;.mp4&quot;}'}".replaceAll('&quot;','"')
  const web={webkit:{messageHandlers:{ruinsFetch:{postMessage:async({method,body})=>{
    assert.equal(method,'POST');assert.equal(body,'q=test&p=2');return {content:'/one'}
  }}}}}
  const more=async(op,id)=>JSON.parse(await run(scripted,{mode:'drpy',op,base:host,wd:'test',pg:'2',id},web))
  assert.equal((await more('search')).list[0].vod_id,host+'/one')
  assert.equal((await more('play','/one')).url,host+'/one.mp4')
  assert.equal(JSON.parse(await run('export const search=k=>({q:k})\nexport {search}',{op:'search',wd:'demo'},{})).q,'demo')
  console.log('PASS: drpy POST, js lists, lazy, ES named exports')
  console.log('PASS: stored and deflated Java classes, search/detail/play, missing class, drpy JSON and JS aliases')
}
test().finally(()=>fs.rmSync(tmp,{recursive:true,force:true}))
