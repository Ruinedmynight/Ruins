import SwiftUI

struct BoxSettings:View {
    @EnvironmentObject var box:BoxCatalog
    @State private var external=false
    @State private var authorization: ManualSource?
    @State private var catServer=""
    @State private var name=""
    @State private var url=""
    @State private var message=""
    @State private var busy=false
    @State private var pending:BoxFeed?
    @State private var work:Task<Void,Never>?
    @State private var batch: Task<Void,Never>?
    @State private var progress = ""
    private var ready: [BoxFeed] { box.feeds.filter { !$0.inactive } }

    @MainActor private func update(_ targets: [BoxFeed]) {
        guard batch == nil else { return }
        progress = "正在准备更新…"
        batch = Task {
            defer { batch = nil }
            var failed = 0
            for (i, feed) in targets.enumerated() {
                progress = "正在更新 \(i+1)/\(targets.count) · \(feed.name)"
                await box.refresh(feed)
                if Task.isCancelled { progress = "已取消，已完成的更新保留。"; return }
                if box.failures[feed.id] != nil { failed += 1 }
            }
            progress = "更新成功 \(targets.count - failed) 个，失败 \(failed) 个"
        }
    }

    private var batchControls: some View {
        Section {
            if let batch {
                HStack { ProgressView(); Text(progress); Spacer(); Button("取消") { batch.cancel() } }
            } else {
                Button("更新已开启的订阅（\(ready.count)）") { update(ready) }.disabled(ready.isEmpty)
                let failed = ready.filter { box.failures[$0.id] != nil }
                if !failed.isEmpty { Button("重试失败的订阅（\(failed.count)）") { update(failed) } }
                if !progress.isEmpty { Text(progress).foregroundStyle(.secondary) }
            }
        } footer: { Text("跳过已关闭的订阅。更新失败时保留原有站点和开关。") }
    }
    var body:some View {
        List {
            if !box.feeds.isEmpty { batchControls }
            Section {
                TextField("源名称（建议区分不同账号）",text:$name)
                TextField("https://…/config.json",text:$url).textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
                if let path = Catalog.web(url)?.path.lowercased(), path.hasSuffix(".js") || path.hasSuffix(".js.md5") {
                    Toggle("使用外部服务",isOn:$external)
                    if external {TextField("猫爪服务地址",text:$catServer).textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()}
                }
                if busy {ProgressView("正在校验并连接片源…")}
                else {Button("添加订阅"){sync(url,name)}.disabled(url.isEmpty || batch != nil)}
            } header:{Text("TVBox 接口")} footer:{
                Text("支持 TVBox、猫爪 /config、JS、JS.md5 和部分 drpy 规则。新增站点默认全部开启，搜索词会发给已启用的内容站。脚本可访问网络，请只添加可信订阅。")
            }
            Section {
                Text("手动粘贴猫源的 index.js 或 index.js.md5，授权后在本机运行。登录请点订阅名称，再点「配置与网盘登录」。").font(.caption).foregroundStyle(.secondary)
            }
            NavigationLink {BridgeOptions()} label:{Label("Windows JAR 连接（可选）",systemImage:"desktopcomputer")}
            if !message.isEmpty {Text(message).font(.footnote)}
            ForEach($box.feeds) { $feed in
                Section {
                    NavigationLink {
                        SitePicker(feed:$feed)
                    } label:{
                        VStack(alignment:.leading,spacing:6){
                            Text(feed.name).font(.headline)
                            Text((feed.url.host ?? "") + (feed.runsLocally ? " · 本机 " + String(feed.id.uuidString.prefix(4)) : "")).font(.caption).foregroundStyle(.secondary)
                            Text("已启用 \(feed.sites.filter(\.enabled).count) / \(feed.sites.count)   ·   跳过 \(feed.skipped)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let reason = box.failures[feed.id] {
                        Text(reason).foregroundStyle(.orange).font(.footnote)
                    }
                    HStack {
                        if feed.profile?.allowed == false { Text("点订阅名称重新授权").font(.caption) }
                        else { Button(box.failures[feed.id] == nil ? "更新" : "重试") { update([feed]) } }
                        Spacer()
                        Button("取消订阅",role:.destructive){pending=feed}
                    }.buttonStyle(.borderless)
                 } footer:{Text("上次更新 \(feed.date.formatted(date:.abbreviated,time:.shortened))")}.disabled(batch != nil)
            }
        }.disabled(busy).navigationTitle("TVBox 订阅").navigationBarTitleDisplayMode(.inline)
        .onDisappear{work?.cancel();batch?.cancel()}
        .alert("允许在本机运行猫爪模块？", isPresented: Binding(get: { authorization != nil }, set: { if !$0 { authorization = nil } }), presenting: authorization) { source in
            Button("取消",role:.cancel){}
            Button("信任并启动") { activate(source) }
        } message: { source in Text("来源 \(source.url.host ?? "")。第三方 Node 代码可访问应用内文件和网络、向片源发送搜索词。仅在信任来源时启用。默认每日检查更新，HTTPS 清单中的新模块可在下次启动自动生效，HTTP 清单需要另行确认。")}
        .confirmationDialog("移除该订阅？保留已加入媒体库的内容。",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),titleVisibility:.visible,presenting:pending){ f in
            Button("确认移除",role:.destructive){PanelWeb.forget(f.id); box.remove(f)}
        }
    }
    func sync(_ raw: String, _ title: String) {
        let path = Catalog.web(raw)?.path.lowercased() ?? ""
        let script = path.hasSuffix(".js") || path.hasSuffix(".js.md5")
        let useServer = external
        let server = script && useServer ? catServer : nil
        busy = true
        message = ""
        work = Task {
            defer { busy = false }
            do {
                message = try await box.subscribe(raw, title, externalServer: server)
                name = ""; url = ""; external = false; catServer = ""
            } catch let source as ManualSource {
                if !Task.isCancelled { authorization = source }
            } catch { message = error.localizedDescription }
        }
    }

    func activate(_ source: ManualSource) {
        let previous = box.feeds.first { $0.url == source.url }?.profile
        busy = true
        message = ""
        work = Task {
            defer { busy = false }
            do {
                let profile = try previous ?? CatDevice.allocate()
                profile.authorize()
                let feed: BoxFeed
                do {
                    feed = try await source.fetch(using: profile)
                    try Task.checkCancellation()
                } catch { profile.revoke(); throw error }
                message = box.save(feed, checksum: source.url.pathExtension.lowercased() == "md5")
                name = ""; url = ""; external = false
            } catch { message = error.localizedDescription }
        }
    }
}

struct ArtTile:View {
    let url:URL?
    var ready:((Image)->Void)?=nil
    var body:some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors:[.indigo,.teal],startPoint:.topLeading,endPoint:.bottomTrailing)
                Image(systemName:"film").font(.title).foregroundStyle(.white.opacity(0.7))
                AsyncImage(url:url){p in if let image=p.image {image.resizable().scaledToFill().onAppear{ready?(image)}}}
            }.frame(width:g.size.width,height:g.size.height).clipped()
        }
    }
}

struct EpisodeHistory {
    var saved=[String:Film]()
    var resume:Int?
    init(rows:[Film],films:[Film]) {
        for f in films where f.position>0 {saved[f.address]=f}
        resume=rows.indices.filter{saved[rows[$0].address] != nil}.max {
            (saved[rows[$0].address]?.watched ?? .distantPast) < (saved[rows[$1].address]?.watched ?? .distantPast)
        }
    }
}
struct EpisodeChip:View {
    let name:String
    let saved:Film?
    var body:some View {
        VStack(spacing:4){
            Text(name).lineLimit(2).font(.caption.bold())
            if let saved,saved.duration>0 {ProgressView(value:min(1,saved.position/saved.duration)).tint(.teal)}
        }.padding(.horizontal,8).frame(maxWidth:.infinity,minHeight:46)
         .background(Color.teal.opacity(saved==nil ? 0.09:0.22),in:RoundedRectangle(cornerRadius:12))
    }
}

struct BoxDetail:View {
    let matches:[BoxHit]
    let play:(Film)->Void
    var resumeFrom: Film? = nil
    @EnvironmentObject var db:Library
    @State private var source=0
    @State private var entry:BoxHit?
    @State private var selected=0
    @State private var reversed=false
    @State private var filter=""
    @State private var note=""
    @State private var busy=false
    @State private var expanded=false
    @State private var requestID = UUID()
    @State private var cancelled = false
    private func cancelDetail(_ message:String) {
        cancelled = true
        requestID = UUID()
        busy = false
        note = message
    }
    private func refreshDetail() {
        busy = true
        cancelled = false
        requestID = UUID()
        note = ""
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                let hit=entry ?? matches[source]
                ZStack(alignment:.bottomLeading){
                    ArtTile(url:hit.poster).blur(radius:24).scaleEffect(1.18)
                    LinearGradient(colors:[Color.black.opacity(0.18),Color.black.opacity(0.83)],startPoint:.topTrailing,endPoint:.bottomLeading)
                    HStack(alignment:.bottom,spacing:16){
                        ArtTile(url:hit.poster).frame(width:113,height:158).clipShape(RoundedRectangle(cornerRadius:13))
                        VStack(alignment:.leading,spacing:7){
                            Text(hit.title).font(.title2.bold()).lineLimit(3)
                            Text([hit.year,hit.note].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption)
                            Text(hit.site.name).foregroundStyle(.mint).font(.caption.bold()).lineLimit(2)
                            if let entry {Text("\(entry.lines.count) 条线路  ·  "+hit.site.engine).font(.caption2).padding(.horizontal,9).padding(.vertical,5).background(.ultraThinMaterial,in:Capsule())}
                        }.foregroundStyle(.white)
                    }.padding()
                }.frame(height:210).clipShape(RoundedRectangle(cornerRadius:23))
                if matches.count>1 {
                    Text("选择来源").font(.headline)
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {ForEach(matches.indices,id:\.self){i in
                            Button(matches[i].site.name){if source != i {entry=nil;source=i;refreshDetail()}}.buttonStyle(.bordered).tint(i==source ? .teal:.secondary)
                        }}
                    }
                }
                if resumeFrom == nil {
                    NavigationLink {MoreSources(hit:matches[source],play:play)} label:{
                        Label("在其他站源搜索此片",systemImage:"magnifyingglass").font(.subheadline.bold())
                    }
                }
                if busy {
                    HStack {
                        ProgressView("正在获取播放线路…")
                        Spacer()
                        Button("取消") { cancelDetail("已取消加载。") }
                    }
                } else if entry == nil && !note.isEmpty {
                    Button("重试获取线路") { refreshDetail() }
                }
                if !note.isEmpty {Text(note).foregroundStyle(.secondary)}
                if let entry,entry.lines.indices.contains(selected) {
                    let line=entry.lines[selected]
                    let rows=entry.films(line)
                    let history=EpisodeHistory(rows:rows,films:db.films)
                    if let origin = resumeFrom, origin.position > 0 {
                        if let i = entry.continuationIndex(from:origin,in:line) {
                            Button { open(rows,i,transfer:true) } label: {
                                Label("换源续播 · \(line.episodes[i].name) · \(origin.timeText)",systemImage:"arrow.triangle.swap")
                                    .frame(maxWidth:.infinity)
                            }.buttonStyle(.borderedProminent).controlSize(.large)
                        } else {
                            Text("未能确认同一部影片或同一集。请手动选集，将使用新来源自己的进度。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button {open(rows,history.resume ?? 0)} label:{Label(history.resume.map{"继续 · "+line.episodes[$0].name} ?? "立即播放",systemImage:"play.fill").lineLimit(1).frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).tint(.teal)
                        Button {open(rows,nil)} label:{Label("入库",systemImage:"plus")}.buttonStyle(.bordered)
                    }.controlSize(.large)
                    HStack {
                        Text("选集 · \(rows.count)").font(.headline)
                        Spacer()
                        Menu {ForEach(entry.lines.indices,id:\.self){i in Button(entry.lines[i].name){selected=i;filter=""}}} label:{Label(line.name,systemImage:"point.3.connected.trianglepath.dotted")}
                    }
                    if rows.count>6 {
                        HStack {
                            TextField("搜索集名或集数",text:$filter).textFieldStyle(.roundedBorder)
                            Button {reversed.toggle()} label:{Label(reversed ? "倒序":"正序",systemImage:"arrow.up.arrow.down")}
                        }
                    }
                    let visible=rows.indices.filter { rows[$0].matchesEpisode(filter) }
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:88))],spacing:10) {
                        ForEach(reversed ? Array(visible.reversed()):visible,id:\.self){i in
                            Button {open(rows,i)} label:{EpisodeChip(name:line.episodes[i].name,saved:history.saved[rows[i].address])}
                        }
                    }
                }
                if !hit.info.isEmpty {
                    Text("剧情简介").font(.headline)
                    Text(hit.info).font(.subheadline).lineSpacing(5).foregroundStyle(.secondary).lineLimit(expanded ? nil:4)
                    if hit.info.count>90 {Button(expanded ? "收起":"展开全文"){expanded.toggle()}.font(.caption.bold())}
                }
            }.padding()
        }.navigationTitle("影片详情").navigationBarTitleDisplayMode(.inline)
        .task(id:requestID) {
            guard !cancelled else { return }
            let token = requestID
            let timeout = Task { @MainActor in
                do { try await Task.sleep(nanoseconds:25_000_000_000) } catch { return }
                if requestID == token && busy { cancelDetail("站点响应超时，请重试或切换来源。") }
            }
            defer { timeout.cancel() }
            let current=matches[source];busy=true;entry=nil;selected=0;note="";filter=""
            do {
                let row=try await current.site.details(current)
                try Task.checkCancellation()
                guard requestID == token else { return }
                entry=row
            } catch {if !Task.isCancelled && token == requestID {note=error.localizedDescription}}
            if !Task.isCancelled && token == requestID {busy=false}
        }
    }
    func open(_ rows:[Film],_ index:Int?,transfer:Bool = false) {
        do {
            try db.keep(rows)
            if let i=index,var row=db.films.first(where:{$0.address==rows[i].address}) {
                if transfer, let origin = resumeFrom { row.position = origin.position }
                play(row)
            }
            else {note="已加入媒体库"}
        } catch {note=error.localizedDescription}
    }
}

struct CatDashboard:View {
    let profile: CatProfile
    let feedID: UUID
    @EnvironmentObject var box:BoxCatalog
    @AppStorage("cat.auto") var automatic=true
    @AppStorage("cat.current") var current=CatDevice.bodyHash
    @AppStorage("cat.pending") var pending=""
    @AppStorage("cat.next") var next=""
    @AppStorage("cat.previous") var previous=""
    @AppStorage("cat.report") var report="等待首次检查"
    @AppStorage("cat.lastCheck") var last=0.0
    @State private var editing=""
    @State private var busy=false
    @State private var note=""
    @State private var trust=false
    var body:some View {
        Form {
            Section {
                NodeVitals(profile: profile)
                Text("模块 "+String(current.prefix(12))).font(.caption.monospaced()).foregroundStyle(.secondary)
                Toggle("自动更新",isOn:$automatic)
                Button("检查更新"){Task{busy=true;await profile.updates.check(manual:true);busy=false}}.disabled(busy)
                if last>0 {Text("上次检查 "+Date(timeIntervalSince1970:last).formatted(date:.abbreviated,time:.shortened)).font(.caption)}
                Text(report).font(.footnote).foregroundStyle(.secondary)
                if !pending.isEmpty {
                    Text("SHA-256\n"+pending).font(.caption.monospaced()).textSelection(.enabled)
                    Button("核对后使用此版本"){trust=true}
                    Button("忽略这个版本",role:.destructive){
                        profile.prefs.set(pending,forKey:"cat.blocked")
                        pending="";report="已忽略。"
                    }
                }
                if !next.isEmpty {
                    Button("取消切换 "+String(next.prefix(10))){next="";profile.prefs.removeObject(forKey:"cat.next");report="保留当前版本。"}
                } else if !previous.isEmpty {
                    Button("恢复上一版本",role:.destructive){
                        profile.prefs.set(current,forKey:"cat.blocked")
                        let version = previous; Task { await profile.updates.queue(version) }
                    }
                }
            } footer:{Text("每日首次使用时检查。仅由 HTTPS 清单确认的版本可自动切换；其他更新需自行核对来源。完全退出后重新打开生效。若试启动失败，下次启动恢复原版。")}
            Section {
                TextEditor(text:$editing).frame(minHeight:96).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("保存到直播转点播"){Task{await store()}}.disabled(busy || editing.isEmpty)
                if busy {ProgressView()}
                if !note.isEmpty {Text(note).font(.footnote)}
            } header:{Text("猫爪 · 我的 M3U")} footer:{Text("粘贴有权使用的 M3U 文本或播放列表网址，仅替换当前源的直播转点播片单。保存后可在聚合搜索中按频道名查找。部分模块会短暂缓存片单。")}
        }.navigationTitle("猫爪管理").navigationBarTitleDisplayMode(.inline)
        .alert("确认已核对模块来源和 SHA-256？",isPresented:$trust){
            Button("取消",role:.cancel){}
            Button("信任并安排更新"){if !pending.isEmpty {let version = pending; Task { await profile.updates.queue(version) }}}
        } message:{Text("模块可访问应用文件和网络。无法确认来源时请取消。")}
    }
    @MainActor func store() async {
        busy=true;defer{busy=false}
        do {
            let text=editing.trimmingCharacters(in:.whitespacesAndNewlines)
            guard text.utf8.count<=500000,text.hasPrefix("#EXTM3U") || Catalog.web(text) != nil else {throw Issue("请提供 500 KB 内的 M3U 或可用网址。")}
            let url=profile.config.deletingLastPathComponent().appendingPathComponent("website/api/livetovod/url")
            var req=try await CatDevice.request(url)
            req.httpMethod="PUT"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody=try JSONSerialization.data(withJSONObject:["url":text])
            let data=try await CatDevice.read(req)
            guard let reply=try JSONSerialization.jsonObject(with:data) as? [String:Any],BoxHit.str(reply["code"])=="0" else {throw Issue("模块未确认保存。")}
            var found=false
            for i in box.feeds.indices where box.feeds[i].id == feedID {
                if let j=box.feeds[i].sites.firstIndex(where:{CatDevice.local($0.api) && $0.api.port == profile.port && $0.api.path=="/spider/livetovod/3"}){
                    box.feeds[i].sites[j].enabled=true
                    found=true
                }
            }
            note=found ? "已保存，已开启直播转点播。现在可以搜索频道名。":"已保存。请刷新本机猫爪订阅以显示站点。"
        } catch {note=error.localizedDescription}
    }
}
