let base;
function init(ext) { base = ext; }
async function homeVod() { return JSON.parse((await req(base + '/index.json')).content); }
async function search(key, quick, page) {
    const data = await homeVod();
    data.list = data.list.filter(x => x.vod_name.toLowerCase().includes(key.toLowerCase()));
    return data;
}
function detail(id) {
    return {list:[{vod_id:id,vod_name:"落日航线 · JS",vod_play_from:"HTML5",vod_play_url:"正片$watch"}]};
}
function play(flag,id) { return {parse:1,url:base+"/watch.html"}; }
__jsEvalReturn({init, homeVod, search, detail, play});
