const assert=require("node:assert/strict")
const fs=require("node:fs")
const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor
const run=new AsyncFunction("source","payload","window",fs.readFileSync("Runtime/Spider.js","utf8"))
const sample=fs.readFileSync("Bridge/sample.js","utf8")
const base="https://example.org"
const window={webkit:{messageHandlers:{ruinsFetch:{postMessage:async({url})=>{
    assert.equal(url,base+"/index.json")
    return {content:JSON.stringify({list:[{vod_name:"落日航线",vod_id:"sunset"}]})}
}}}}}
async function test(){
    const call=async(op,opts={},src=sample)=>JSON.parse(await run(src,{op,ext:base,pg:"1",...opts},window))
    assert.equal((await call("search",{wd:"落日"})).list[0].vod_id,"sunset")
    assert.equal((await call("home")).list.length,1)
    assert.equal((await call("detail",{id:"sunset"})).list[0].vod_play_url,"正片$watch")
    assert.equal((await call("play",{id:"watch"})).url,base+"/watch.html")
    for(const prefix of ["module.exports = ","export default "]){
        const r=await call("search",{wd:"abc"},prefix+"{search(k){return {word:k}}}")
        assert.equal(r.word,"abc")
    }
    const aliasSource='const find = word => [{vod_id:1,vod_name:word}]\nexport { find as search }'
    assert.equal((await call('search',{wd:'named'},aliasSource)).list[0].vod_name,'named')
    const factory='module.exports=async()=>({init(ext){this.ext=ext},search(key){return [{vod_id:1,vod_name:this.ext+key}]}})'
    assert.equal((await call('search',{wd:'/movie'},factory)).list[0].vod_name,base+'/movie')
    const wrapper='module.exports={__jsEvalReturn(){return {init(ext){this.host=ext},homeVideoContent(){return [{vod_id:2,vod_name:this.host}]}}}}'
    assert.equal((await call('home',{},wrapper)).list[0].vod_name,base)
    const mixed='module.exports={home(){return {class:[{type_id:1}]}},homeVideoContent(){return [{vod_id:2}]},player:()=>JSON.stringify(["HD","https://example.org/a.mp4"])}'
    assert.equal((await call('classes',{},mixed)).class[0].type_id,1)
    assert.equal((await call('home',{},mixed)).list[0].vod_id,2)
    assert.equal((await call('play',{},mixed)).url[1],base+'/a.mp4')
    console.log("PASS: aliases, async CommonJS factories, nested init, separate category and home APIs, JSON quality arrays")
    const filterArgs={id:'film',pg:'3',filters:JSON.stringify({area:'中国 + 1',year:'2026'})}
    const categorySource='module.exports={category(t,p,filtered,extend){return {t,p,filtered,extend}}}'
    assert.deepEqual(await call('category',filterArgs,categorySource),{t:'film',p:3,filtered:true,extend:{area:'中国 + 1',year:'2026'}})
    assert.deepEqual(await call('category',{id:'tv'},categorySource),{t:'tv',p:1,filtered:false,extend:{}})
    const filteredRule="var rule={host:'https://example.org',class_name:'电影',class_url:'film',filter:{film:[{key:'year',name:'年份',value:[{v:'2026',n:'2026'}]}]},url:'/fyclass/fypage?fyfilter',filter_url:'area={{fl.area}}&y={{fl.year or \"all\"}}',一级:'json:list;name;cover;tag;link'}"
    const requestPaths=[]
    const ruleWindow={webkit:{messageHandlers:{ruinsFetch:{postMessage:async({url})=>{
      requestPaths.push(url)
      return {content:'{"list":[]}'}
    }}}}}
    const ruleCall=async(op,args={})=>JSON.parse(await run(filteredRule,{mode:'drpy',op,base,...args},ruleWindow))
    assert.equal((await ruleCall('classes')).filters.film[0].key,'year')
    await ruleCall('category',filterArgs)
    await ruleCall('category',{id:'film',pg:'1'})
    assert.deepEqual(requestPaths,[base+'/film/3?area='+encodeURIComponent('中国 + 1')+'&y=2026',base+'/film/1?area=&y=all'])
    const customRule="var rule={host:'https://example.org',一级(id,pg,filter,ext){return [{vod_id:ext.year,vod_name:this.MY_FL.area}]}}"
    assert.deepEqual((await call('category',{mode:'drpy',base,...filterArgs},customRule)).list[0],{vod_id:'2026',vod_name:'中国 + 1'})
    console.log('PASS: JS and drpy category filters, pagination, URL escaping and reset')
    const parse=new Function("document","location", "return "+fs.readFileSync("Runtime/Page.js","utf8").trim())
    const doc={baseURI:base+"/watch.html",querySelectorAll(sel){
        if(sel.startsWith("video"))return [{getAttribute:k=>k==="src"?"/video.mp4":null}]
        if(sel.startsWith("script"))return [{textContent:JSON.stringify({"@type":"VideoObject",contentUrl:"/two.m3u8"})}]
        if(sel.startsWith("meta"))return [{content:"/video.mp4"}]
        return [{href:"file:///test.mp4"},{href:"blob:test.mov"}]
    }}
    assert.deepEqual(parse(doc,{href:doc.baseURI}),[base+"/video.mp4",base+"/two.m3u8"])
    console.log("PASS: JS spider lifecycle, HTTP helper, three module styles, HTML5 and JSON-LD candidates")
}
test().catch(e=>{console.error(e);process.exitCode=1})
