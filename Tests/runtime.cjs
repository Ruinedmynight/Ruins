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
