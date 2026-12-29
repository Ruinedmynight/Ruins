import Foundation
let base=URL(string:"https://media.example.org/dav/")!
let server=Server(name:"Sample",kind:.dav,base:base)
precondition(server.trusted(base.appendingPathComponent("目录/test.mkv")))
precondition(!server.trusted(URL(string:"https://media.example.org/dav2/video")!))
precondition(!server.trusted(URL(string:"https://media.example.org:8443/dav/test")!))
precondition(!server.trusted(URL(string:"https://other.example.org/dav/test")!))
let request=try server.request(base,secret:"a")
precondition(request.value(forHTTPHeaderField:"Authorization")=="Basic a")
let xml=#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response><d:response><d:href>/dav/movie.mkv</d:href></d:response></d:multistatus>"#
let entries=try DAV.parse(Data(xml.utf8))
precondition(entries.count==2 && entries[0].1 && !entries[1].1 && entries[1].0=="/dav/movie.mkv")
let json=#"{"Items":[{"Id":"test","Name":"Pilot","SeriesId":"abc","SeriesName":"Series","IndexNumber":3,"ParentIndexNumber":2,"RunTimeTicks":300000000,"Container":"mkv"}],"TotalRecordCount":1}"#
let page=try JSONDecoder().decode(Server.Page.self,from:Data(json.utf8))
for kind in [Provider.emby,.jelly] {
    let s=Server(name:"demo",kind:kind,base:base)
    let f=try s.film(page.Items[0])
    precondition(f.useMPV && f.duration==30 && f.label=="S02 E03")
    precondition(f.matchesEpisode(" 03 ") && !f.matchesEpisode("2") && f.matchesEpisode("s02 e03"))
    precondition(f.url?.path=="/dav/Videos/test/stream" && f.poster?.path=="/dav/Items/abc/Images/Primary")
    let r=try s.request(f.url!,secret:"fixture")
    precondition(r.value(forHTTPHeaderField:"Authorization")?.contains("fixture")==true)
    precondition(r.url?.absoluteString.contains("fixture")==false)
}
for name in ["Ruins.S02E03","Ruins第2季3集"] {
    var f=Film(title:name,group:"Test",address:"a.mkv",local:true)
    f.detectEpisode()
    precondition(f.episode==3 && f.season==2 && f.series=="Ruins")
}
let legacy=try Catalog.read(Data(contentsOf:URL(fileURLWithPath:"Examples/list.m3u")))
let series=try Catalog.read(Data(contentsOf:URL(fileURLWithPath:"Examples/series.json")))
precondition(legacy.count==1 && series.count==3 && series[2].season==2)
print("PASS: WebDAV parsing, origin checks, server mapping, playback routing, episodes, M3U and JSON")
for host in ["10.0.0.5","192.168.1.2","172.31.255.10","media.local"] {
    precondition(Catalog.web("http://"+host+":8096/test") != nil)
}
for host in ["8.8.8.8","example.org","192.168.1.1.example.org","172.32.0.1","192.168.1.1@example.org","127.0.0.1"] {
    precondition(Catalog.web("http://"+host+"/test")==nil)
}
let shared=LAN.share("smb://192.168.1.2/Video/Series/")!
precondition(shared.pathComponents[1]=="Video")
precondition(LAN.share("smb://user:secret@media.local/share")==nil)
let file=shared.appendingPathComponent("Movie.mkv")
let candidates=["Other.srt","Movie.en.srt","Movie.zh-Hans.vtt"].map{shared.appendingPathComponent($0)}
precondition(LAN.select(file,candidates)==candidates.last)
let chatXML=try Tracks.parse(Data(#"<i><d p="1.25,1,25">字幕测试</d></i>"#.utf8),chat:true)
let chatJSON=try Tracks.parse(Data(#"{"comments":[{"p":"3.5,1,25","m":"Ruins"}]}"#.utf8),chat:true)
let vtt=try Tracks.parse(Data("WEBVTT\n\n00:01.000 --> 00:05.000 align:start\n<b>Ruins</b>".utf8),chat:false)
precondition(chatXML.first?.start==1.25 && chatJSON.first?.start==3.5 && vtt.first?.text=="Ruins")
print("PASS: LAN boundaries, SMB paths, subtitle selection, WebVTT, XML and JSON chat")
let config=try BoxFeed.parse(Data(contentsOf:URL(fileURLWithPath:"Docs/tvbox.json")),base:URL(string:"https://example.org/box.json")!,name:"测试")
precondition(config.sites.count==4 && config.skipped==0 && config.sites[3].engine=="JAR" && !config.sites[3].enabled && !config.sites[2].enabled)
let wrappedSites = Data(#"{"data":{"sites":[null,{"type":1,"name":"展示","api":"/only","searchable":false},{"type":1,"name":"电影","api":"/films","searchable":1}]}}"#.utf8)
let encodedSites = Data(("base64://" + wrappedSites.base64EncodedString()).utf8)
let decodedFeed = try BoxFeed.parse(encodedSites,base:base,name:"Wrapped")
precondition(decodedFeed.sites.count == 2 && decodedFeed.skipped == 1)
precondition(!decodedFeed.sites[0].supportsSearch && decodedFeed.sites[1].supportsSearch)
let directSites = Data(#"[{"name":"A","type":1,"api":"./one"}]"#.utf8)
let stringifiedSites = try JSONEncoder().encode(String(decoding:directSites,as:UTF8.self))
let flatFeed = try BoxFeed.parse(stringifiedSites,base:base,name:"Flat")
precondition(flatFeed.sites[0].api.path == "/dav/one")
let legacySite = try JSONDecoder().decode(BoxSite.self,from:Data(#"{"name":"Old","api":"https://example.org/list","type":1,"enabled":true}"#.utf8))
precondition(legacySite.searchable == nil && legacySite.supportsSearch)
let oldConfig = try BoxFeed.configuration(Data(#"["./child.json","https://example.org/second"]"#.utf8))
precondition((oldConfig["urls"] as? [String])?.count == 2)
let savedFlags = try JSONDecoder().decode(BoxFeed.self,from:JSONEncoder().encode(decodedFeed))
precondition(savedFlags.sites[0].searchable == false && savedFlags.sites[1].searchable == true)
print("PASS: wrapped, Base64, mixed rows, stringified arrays and search flags")
let endpoint=try config.sites[0].endpoint(["wd":"山海 + 电影","pg":"2"])
precondition(endpoint.absoluteString.contains("%2B"))
let boxData=Data(#"{"list":[{"vod_id":12,"vod_name":"群岛","vod_play_from":"主线$$$备线","vod_play_url":"第1集$https://example.org/a.m3u8#第2集$https://example.org/b.mp4$$$第1集$https://example.org/c.mp4#第2集$https://example.org/d.mp4"}]}"#.utf8)
let hits=try BoxHit.decode(boxData,site:config.sites[0])
let films=hits[0].films(hits[0].lines[0])
precondition(films.count==2 && films[1].episode==2 && films[0].routes?.count==2 && films[1].routes?.last?.url.lastPathComponent=="d.mp4")
let seasonFixture = Data(#"""
{"data":{"vod_list":[{"vod_id":"show","vod_name":"Demo","vod_play_list":[
 {"player_info":{"from":"a","show":"Primary"},"urls":[{"name":"第1季第2集","url":"a/2.mp4"},{"name":"S02E02","url":"a/202.mp4"}]},
 {"name":"Backup","episodes":[{"title":"S02E02","src":"/b202.mp4"},{"title":"EP02","src":"/b2.mp4"}]},
 {"name":"Ambiguous","urls":[{"name":"2","url":"/x.mp4"},{"name":"第02集","url":"/y.mp4"}]}
]}]}}
"""#.utf8)
let show = try BoxHit.decode(seasonFixture,site:config.sites[0])[0]
precondition(show.lines.count == 3 && show.lines[0].name == "Primary")
let seasonRows = show.films(show.lines[0])
precondition(seasonRows.count == 2 && seasonRows[0].season == 1 && seasonRows[1].season == 2)
precondition(seasonRows[0].episode == 2 && seasonRows[1].episode == 2)
precondition(seasonRows[0].routes?.count == 2 && seasonRows[0].routes?.last?.url.lastPathComponent == "b2.mp4")
precondition(seasonRows[1].routes?.last?.url.lastPathComponent == "b202.mp4")
precondition(EpisodeNumber.parse("第123集")?.episode == 123 && EpisodeNumber.parse("4K") == nil)
var episodeForSwap = seasonRows[1]
episodeForSwap.position = 86
episodeForSwap.subtitleDelay = -0.3
episodeForSwap.commentDelay = 1.2
let restoredEpisode = try JSONDecoder().decode(Film.self,from:JSONEncoder().encode(episodeForSwap))
precondition(restoredEpisode.subtitleDelay == -0.3 && restoredEpisode.commentDelay == 1.2)
precondition(show.continuationIndex(from:restoredEpisode,in:show.lines[1]) == 0)
episodeForSwap.season = 1
precondition(show.continuationIndex(from:episodeForSwap,in:show.lines[1]) == nil)
precondition(show.continuationIndex(from:episodeForSwap,in:show.lines[2]) == nil)
episodeForSwap.title = "第1季第2集"
precondition(show.continuationIndex(from:episodeForSwap,in:show.lines[1]) == 1)
precondition(show.continuationIndex(from:episodeForSwap,in:show.lines[2]) == nil)
episodeForSwap.title = "预告"
precondition(show.continuationIndex(from:episodeForSwap,in:show.lines[1]) == nil)
episodeForSwap.title = "第1季第2集"
episodeForSwap.series = "Another"
precondition(show.continuationIndex(from:episodeForSwap,in:show.lines[1]) == nil)
let facets = BoxSite.Facet.parse([["key":"year","name":"年份","value":[["n":"2025","v":"2025"],["n":"2025","v":"2025"],["n":"全部","v":"all"]]]] as [[String:Any]])
precondition(facets.count == 1 && facets[0].options.map(\.id) == ["2025"])
print("PASS: unambiguous episode continuation, per-film timing and filter choices")
let choices = BoxSite.playbackChoices(Data(#"{"data":{"url":["蓝光","/video.mp4",{"quality":"HD","src":"./low.mp4"},"/video.mp4","file:///tmp/unsupported"]}}"#.utf8),base:base)
precondition(choices.map { $0.name } == ["蓝光","HD"] && choices[1].url.path == "/dav/low.mp4")
let barePlayback = try BoxSite.playback(Data("https://example.org/direct.mp4".utf8),base:base)
precondition(barePlayback.0.lastPathComponent == "direct.mp4" && !barePlayback.1)
print("PASS: structured playlist, season-aware route matching and quality names")
let boxXML=Data(#"<rss><list><video><id>5</id><name>Ruins</name><dl><dd flag="HD"><![CDATA[正片$https://example.org/file.mp4]]></dd></dl></video></list></rss>"#.utf8)
let xmlCategories = BoxXML()
let xmlParser = XMLParser(data: Data(#"<rss><class><ty id="1">电影</ty><ty id="1">重复</ty><ty id="2"><![CDATA[剧集]]></ty></class></rss>"#.utf8))
xmlParser.delegate = xmlCategories
let xmlParsed = xmlParser.parse()
precondition(xmlParsed && xmlCategories.categories.map(\.name) == ["电影","剧集"])
let xmlHits=try BoxHit.decode(boxXML,site:config.sites[1])
precondition(xmlHits[0].lines[0].episodes[0].url.lastPathComponent=="file.mp4")
let subs=try SubFile.parse(Data(#"{"data":[{"attributes":{"language":"zh-cn","files":[{"file_id":16,"file_name":"群岛.S01E02.srt"}],"feature_details":{"parent_title":"群岛","episode_number":2,"season_number":1}}}]}"#.utf8))
precondition(SubFile.best(subs,films[1],language:"zh-cn")?.id==16)
precondition(SubFile.best(subs,films[0],language:"zh-cn")==nil && SubFile.best(subs,films[1],language:"en")==nil)
print("PASS: TVBox sites, query encoding, JSON/XML parsing, episode routes and OpenSubtitles matching")
let advanced=try BoxFeed.parse(Data(#"{"sites":[{"type":3,"api":"./example.js","name":"JS"},{"type":3,"api":"csp_Island"},{"type":4,"api":"https://example.org/api"}]}"#.utf8),base:URL(string:"https://example.org/sub/list.json")!,name:"New")
precondition(advanced.sites.map(\.engine)==["JS","JAR","T4"])
precondition(!advanced.sites[0].enabled && !advanced.sites[1].enabled && advanced.sites[0].api.path=="/sub/example.js")
for site in advanced.sites {
    let item=try BoxHit.decode(Data(#"{"data":{"list":[{"id":"k","name":"Ruins","vod_play_url":"正片$abc"}]}}"#.utf8),site:site)[0]
    let video=item.films(item.lines[0])[0]
    precondition(video.action?.raw=="abc" && video.address.hasPrefix("ruins-action://"))
    let back=try JSONDecoder().decode(Film.self,from:JSONEncoder().encode(video))
    precondition(back.action==video.action)
}
let parsed=try BoxSite.playback(Data(#"{"url":"/watch.html","parse":1}"#.utf8),base:advanced.sites[0].api)
precondition(parsed.0.absoluteString=="https://example.org/watch.html" && parsed.1)
precondition(BoxHit.parseLines("网页","正片$https://example.org/video.html",base:base)[0].episodes[0].action?.web==true)
print("PASS: disabled JS and JAR, relative scripts, opaque IDs, Type 4, HTML playback and persistence")

let sample07=URL(string:"https://example.org/config")!
let cat07=try BoxFeed.parse(Data(#"{"video":{"sites":[{"key":"nodejs_demo","type":3,"api":"/spider/demo/3","name":"猫爪示例"},{"api":"https://other.example.org/spider/unknown/3"}]}}"#.utf8),base:sample07,name:"")
precondition(cat07.sites.count==1 && cat07.sites[0].engine=="猫爪" && !cat07.sites[0].enabled)
let local07=try BoxFeed.parse(Data(#"{"spider":"./bundle.jar;md5;abc","sites":[{"type":3,"api":"csp_Guide"},{"type":3,"api":"./lib/drpy2.min.js","ext":"./rules/demo.js"},{"type":3,"api":"csp_Json","ext":"https://example.org/api.php/"}]}"#.utf8),base:sample07,name:"")
precondition(local07.sites.map(\.engine)==["本地 JAR","drpy","CMS"])
precondition(local07.sites[0].jar?.path=="/bundle.jar" && local07.sites[1].api.path=="/rules/demo.js")
let video07=try BoxSite.playback(Data(#"{"url":["高清","/vod.mp4"]}"#.utf8),base:sample07)
precondition(video07.0.path=="/vod.mp4")
print("PASS: cat service origin, local JAR, drpy, native CMS and multiple playback URLs")

let localConfig08=CatDevice.config
let localFeed08=try BoxFeed.parse(Data(#"{"video":{"sites":[{"api":"/spider/demo/3","name":"本机","type":3}]}}"#.utf8),base:localConfig08,name:"Test")
precondition(localFeed08.sites[0].engine=="本机")
precondition(BoxHit.link(localConfig08.absoluteString,base:sample07)==nil)
precondition(BoxHit.link("/spider/demo/3/proxy/a",base:localConfig08)?.port==CatDevice.port)
print("PASS: private loopback site scope and local proxy")

let release09=try CatRelease.read(Data(#"{"catpaw":{"url":"http://oss4liview.moji.com/thd_file/2026/12/24/a4b4c053612689e189c086934e7d0ca9.jpg","md5":"8710ed25d632befe7e8ace73d2103fb4","size":6918949}}"#.utf8))
precondition(release09.url==CatDevice.source)
precondition((try? release09.verify(Data("truncated".utf8)))==nil)
precondition((try? CatRelease.read(Data(#"{"url":"https://example.org/module.js","md5":"8710ed25d632befe7e8ace73d2103fb4","size":6918949}"#.utf8)))==nil)
let hit09=try BoxHit.decode(Data(#"{"list":[{"vod_id":"Ruins","vod_name":"Island Demo","vod_play_from":"Live","vod_play_url":"Island Demo$https://example.org/test.mp4"}]}"#.utf8),site:localFeed08.sites[0])[0]
precondition(hit09.lines[0].episodes[0].action?.raw=="https://example.org/test.mp4")
print("PASS: update manifest, allowed origin, truncated module, Cat detail to playback")

let options09=BoxSite.playbackOptions(Data(#"{"url":["高清","/a.mp4",{"url":"/b.mp4"}],"header":{"User-Agent":"Test","Authorization":"secret","Referer":"https://example.org/"}}"#.utf8),base:sample07)
precondition(options09.0.count==2 && options09.1.count==2 && options09.1["user-agent"]=="Test")
let updateCheck=DispatchSemaphore(value:0)
Task.detached {
    let profile = CatDevice.profile(CatDevice.port)
    let updates = profile.updates
    let dir=CatDevice.root
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:dir)}
    let a=Data("previous".utf8),b=Data("replacement".utf8)
    let old=CatDevice.hash(a),target=CatDevice.hash(b)
    profile.prefs.set(old,forKey:"cat.current")
    try a.write(to:dir.appendingPathComponent("service.cjs"))
    try b.write(to:await updates.file(target))
    await updates.queue(target)
    let trial=try await updates.prepare()
    precondition(trial==target)
    let recovery=try await updates.prepare()
    precondition(recovery==old)
    await updates.queue(target)
    let success=try await updates.prepare()
    await updates.confirm(success)
    let installed = await updates.current
    precondition(installed==target && profile.prefs.string(forKey:"cat.previous")==old)
    updateCheck.signal()
}
precondition(updateCheck.wait(timeout:.now()+10) == .success)
print("PASS: module activation, simulated failed boot, rollback, quality options and header filtering")

let chinese10=BoxHit.link("/spider/小学课堂/3",base:CatDevice.config)!
precondition(chinese10.path.contains("小学课堂"))
let header10=BoxSite.playbackOptions(Data(#"{"data":{"url":"/movie.mp4"},"headers":{"referer":"https://example.org/","cookie":"secret"}}"#.utf8),base:sample07)
precondition(header10.1.count==1 && header10.1["referer"] != nil)
let utility10=BoxSite(name:"设置",api:URL(string:"https://example.org/spider/baseset/3")!,type:3,plugin:"cat")
precondition(utility10.utility)
print("PASS: Unicode Cat routes, nested response headers, utility site classification")

let missingID10=try BoxHit.decode(Data(#"{"list":[{"vod_name":"直连","vod_play_url":"播放$https://example.org/video.mp4"}]}"#.utf8),site:localFeed08.sites[0],fallbackID:"requested")
precondition(missingID10.first?.key=="requested" && missingID10.first?.lines.count==1)
print("PASS: detail without vod_id inherits only the single requested ID")


let alternate11=BoxSite.playbackOptions(Data(#"{"data":{"urls":[{"src":"https://example.org/one.mp4"},"https://example.org/two.m3u8"]}}"#.utf8),base:sample07)
precondition(alternate11.0.count==2)
let empty11=BoxCatalog()
empty11.feeds=[]
precondition(empty11.directory.isEmpty)
print("PASS: alternative URL fields and subscription-only catalog")

let nested12=try BoxHit.decode(Data(#"{"data":{"items":[{"id":"a","title":"Test","poster":"https://example.org/a.png"}]}}"#.utf8),site:localFeed08.sites[0])
precondition(nested12.first?.poster?.lastPathComponent=="a.png")
print("PASS: nested poster results")


func checkRuinsArchive() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let list = "https://example.org/demo.json"
    let prior = Library(directory: directory)
    let samples = (0...2).map { Film(title: "Sample", group: "Ruins 短片", address: "isle\($0)") }
    let userVideo = Film(title: "星环之下", group: "Ruins 短片", address: "isle0.mp4", local: true)
    try prior.add(samples + [userVideo])
    let migrated = Library(directory: directory)
    precondition(migrated.films.map(\.id) == [userVideo.id])
    let library = Library(directory: directory.appendingPathComponent("clean"))
    var row = Film(title: "Ruins.S01E03", group: "Series", address: "https://example.org/03.mp4")
    try library.sync([row, row], from: list)
    precondition(library.films.count == 1 && library.films.first?.episode == 3)
    library.change(row.id) {
        $0.favorite = true
        $0.position = 32.5
        $0.summary = "Personal note"
        $0.externalSummary = true
    }
    row.id = UUID()
    row.title = "New.S01E03"
    row.summary = "Publisher note"
    try library.sync([row], from: list)
    let restored = Library(directory: directory.appendingPathComponent("clean"))
    let film = restored.films[0]
    precondition(film.favorite && film.position == 32.5 && film.summary == "Personal note")
    precondition(film.title == row.title && film.id != row.id)
    try restored.unsubscribe(list)
    precondition(restored.films.count == 1 && restored.films[0].source == nil)
    let index = directory.appendingPathComponent("clean/archive.json")
    let broken = Data("invalid".utf8)
    try broken.write(to: index)
    let locked = Library(directory: directory.appendingPathComponent("clean"))
    precondition(locked.error != nil)
    do { try locked.add([row]); preconditionFailure("Overwrote damaged archive") } catch {}
    let bytes = try Data(contentsOf: index)
    precondition(bytes == broken)
}
try checkRuinsArchive()
print("PASS: Ruins archive merge, local overrides, reload, unsubscribe and corrupt file protection")

let quotedPlaylist = Data("""
#EXTM3U
#EXTINF:-1 group-title="Movie, Drama",Demo, Part One
https://example.org/one.mp4
https://example.org/one.mp4
""".utf8)
let quotedItems = try Catalog.read(quotedPlaylist)
precondition(quotedItems.count == 1 && quotedItems.first?.group == "Movie, Drama")
precondition(quotedItems.first?.title == "Demo, Part One")
let rejectedHLS = try? Catalog.read(Data("#EXTM3U\n#EXT-X-ENDLIST\nhttps://example.org/sample.ts".utf8))
precondition(rejectedHLS == nil)
print("PASS: quoted M3U fields, duplicate URLs and HLS rejection")


var rotation = HomeRotation()
let providers = (0..<30).map { n in
    BoxSite(name: "Test \(n)", api: URL(string: "https://example.org/provider/\(n)")!, type: 1)
}
let firstBatch = rotation.next(providers, previous: [])
let secondBatch = rotation.next(providers, previous: [])
precondition(firstBatch.count == 12 && secondBatch.count == 12)
precondition(Set(firstBatch.map(\.id)).isDisjoint(with: secondBatch.map(\.id)))
let thirdBatch = rotation.next(providers, previous: [providers[4].id])
precondition(thirdBatch.first?.id == providers[4].id)
precondition(Set((firstBatch + secondBatch + thirdBatch).map(\.id)).count == 30)
precondition(rotation.next([], previous: []).isEmpty)
print("PASS: sample migration, provider rotation, working provider preference")


let manualShell = Data("module.exports = {catpaw: true}".utf8)
precondition(ManualSource.recognizes(manualShell))
precondition(!ManualSource.recognizes(Data("module.exports = {search: function(){}}".utf8)))
let panelFixture = Data(#"{"video":{"sites":[{"api":"/spider/baseset/3","name":"Settings","type":3}]}}"#.utf8)
let manualFeed = try BoxFeed.parse(panelFixture, base: CatDevice.config, name: "Manual")
let externalFeed = try BoxFeed.parse(panelFixture, base: sample07, name: "Remote")
precondition(manualFeed.runsLocally && manualFeed.sites[0].isPanel)
precondition(!externalFeed.runsLocally && !externalFeed.sites[0].isPanel)
let savedManualFeed = try JSONDecoder().decode(BoxFeed.self, from: JSONEncoder().encode(manualFeed))
precondition(savedManualFeed.runsLocally && savedManualFeed.id == manualFeed.id)
print("PASS: manual bootstrap recognition, saved local sources and provider-owned settings route")


// A provider can serve /website without listing a settings spider.
precondition(!localFeed08.sites.contains(where: \.isPanel))
precondition(localFeed08.managementURL?.path == "/website")
precondition(localFeed08.managementURL?.port == CatDevice.port)
var disabledSettings = manualFeed
disabledSettings.sites[0].enabled = false
precondition(disabledSettings.managementURL == localFeed08.managementURL)
var hostedSettings = externalFeed
hostedSettings.url = URL(string: "https://example.org/prefix/config?token=private")!
precondition(hostedSettings.managementURL?.absoluteString == "https://example.org/prefix/website")
hostedSettings.url = URL(string: "https://other.example.org/config")!
precondition(hostedSettings.managementURL == nil)
precondition(local07.managementURL == nil)
print("PASS: provider management with missing/disabled settings site and external scope checks")


var duplicateProfile = manualFeed
duplicateProfile.id = UUID()
duplicateProfile.url = URL(string:"https://second.example.org/index.js")!
let pair = try BoxCatalog.isolate([manualFeed, duplicateProfile])
var pausedFeed = pair[0]
pausedFeed.sites[0].enabled = false
pausedFeed.sites[0].owner = pausedFeed.id
var incomingFeed = pair[0]
incomingFeed.id = UUID()
incomingFeed.sites.append(BoxSite(name:"Extra", api:base, type:1))
let refreshedFeed = try pausedFeed.mergingRefresh(incomingFeed)
precondition(refreshedFeed.id == pausedFeed.id && refreshedFeed.sites.count == 2)
precondition(refreshedFeed.sites.allSatisfy { !$0.enabled && $0.owner == pausedFeed.id })
var wrongProfile = pair[1]
wrongProfile.url = pausedFeed.url
precondition((try? pausedFeed.mergingRefresh(wrongProfile)) == nil)
incomingFeed.sites = []
precondition((try? pausedFeed.mergingRefresh(incomingFeed)) == nil)
print("PASS: subscription update identity, disabled sites, empty results and profile changes")
let firstProfile = pair[0].profile!
let secondProfile = pair[1].profile!
precondition(firstProfile.port != secondProfile.port && firstProfile.token != secondProfile.token)
precondition(firstProfile.root != secondProfile.root && pair[0].managementURL != pair[1].managementURL)
precondition(pair[0].sites[0].id != pair[1].sites[0].id)
precondition(BoxHit.link(firstProfile.config.absoluteString, base: secondProfile.config) == nil)
firstProfile.authorize()
precondition(!secondProfile.allowed)
secondProfile.authorize()
secondProfile.prefs.set(false,forKey:"cat.auto")
precondition(firstProfile.prefs.object(forKey:"cat.auto") == nil)
let reloadedPair = try BoxCatalog.isolate(JSONDecoder().decode([BoxFeed].self, from: JSONEncoder().encode(pair)))
precondition(reloadedPair[1].managementURL == pair[1].managementURL)
let isolatedCatalog = BoxCatalog()
var browsableFeed = decodedFeed
browsableFeed.sites[0].enabled = true
isolatedCatalog.feeds = [browsableFeed, flatFeed]
precondition(isolatedCatalog.searchSites("").count == 2)
precondition(isolatedCatalog.searchSites("feed:" + browsableFeed.id.uuidString).map(\.id) == [browsableFeed.sites[1].id])
precondition(isolatedCatalog.searchSites("local").isEmpty)
precondition(isolatedCatalog.searchSites(browsableFeed.sites[0].id).isEmpty)
precondition(isolatedCatalog.searchSites("feed:deleted").isEmpty)
print("PASS: subscription search scope, local-only and browse-only exclusions")
isolatedCatalog.feeds = pair
precondition(isolatedCatalog.directory.count == 2 * manualFeed.sites.count)
precondition(isolatedCatalog.directory[0].name != isolatedCatalog.directory[manualFeed.sites.count].name)
isolatedCatalog.remove(pair[1])
precondition(isolatedCatalog.feeds.count == 1 && isolatedCatalog.feeds[0].id == pair[0].id)
isolatedCatalog.feeds = []
precondition(!secondProfile.allowed && firstProfile.allowed)
print("PASS: legacy source split, isolated permissions, home routes, preferences and restart")
