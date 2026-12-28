import SwiftUI

struct BoxSettings:View {
    @EnvironmentObject var box:BoxCatalog
    @State private var name=""
    @State private var url=""
    @State private var message=""
    @State private var busy=false
    @State private var pending:BoxFeed?
    @State private var work:Task<Void,Never>?
    var body:some View {
        List {
            Section {
                TextField("名称（可选）",text:$name)
                TextField("https://…/config.json",text:$url).textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
                if busy {ProgressView("正在校验并连接片源…")}
                else {Button("添加订阅"){sync(url,name)}.disabled(url.isEmpty)}
            } header:{Text("TVBox 接口")} footer:{
                Text("支持 TVBox、外部 /config、JS、JS.md5 和部分 drpy 规则。新增站点默认全部开启，搜索词会发给已启用的内容站。脚本可访问网络，请只添加可信订阅。")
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
                            Text("已启用 \(feed.sites.filter(\.enabled).count) / \(feed.sites.count)   ·   跳过 \(feed.skipped)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button("更新"){sync(feed.url.absoluteString,feed.name)}
                        Spacer()
                        Button("取消订阅",role:.destructive){pending=feed}
                    }.buttonStyle(.borderless)
                } footer:{Text("上次更新 \(feed.date.formatted(date:.abbreviated,time:.shortened))")}
            }
        }.disabled(busy).navigationTitle("TVBox 订阅").navigationBarTitleDisplayMode(.inline)
        .onDisappear{work?.cancel()}
        .confirmationDialog("移除该订阅？保留已加入媒体库的内容。",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),titleVisibility:.visible,presenting:pending){ f in
            Button("确认移除",role:.destructive){box.feeds.removeAll{$0.id==f.id}}
        }
    }
    func sync(_ raw:String,_ title:String){
        busy=true;message=""
        work=Task {
            defer {busy=false}
            do {message=try await box.subscribe(raw,title);name="";url=""} catch {message=error.localizedDescription}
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
    @EnvironmentObject var db:Library
    @State private var source=0
    @State private var entry:BoxHit?
    @State private var selected=0
    @State private var reversed=false
    @State private var filter=""
    @State private var note=""
    @State private var busy=false
    @State private var expanded=false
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
                            Button(matches[i].site.name){if source != i {entry=nil;source=i}}.buttonStyle(.bordered).tint(i==source ? .teal:.secondary)
                        }}
                    }
                }
                NavigationLink {MoreSources(hit:matches[source],play:play)} label:{
                    Label("在其他站源搜索此片",systemImage:"magnifyingglass").font(.subheadline.bold())
                }
                if busy {ProgressView("正在获取播放线路…")}
                if !note.isEmpty {Text(note).foregroundStyle(.secondary)}
                if let entry,entry.lines.indices.contains(selected) {
                    let line=entry.lines[selected]
                    let rows=entry.films(line)
                    let history=EpisodeHistory(rows:rows,films:db.films)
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
                    let visible=rows.indices.filter{filter.isEmpty || line.episodes[$0].name.localizedCaseInsensitiveContains(filter)}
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
        .task(id:source){
            let current=matches[source];busy=true;entry=nil;selected=0;note="";filter=""
            do {
                let row=try await current.site.details(current)
                try Task.checkCancellation()
                entry=row
            } catch {if !Task.isCancelled {note=error.localizedDescription}}
            if !Task.isCancelled {busy=false}
        }
    }
    func open(_ rows:[Film],_ index:Int?) {
        do {
            try db.keep(rows)
            if let i=index,let row=db.films.first(where:{$0.address==rows[i].address}) {play(row)}
            else {note="已加入媒体库"}
        } catch {note=error.localizedDescription}
    }
}
