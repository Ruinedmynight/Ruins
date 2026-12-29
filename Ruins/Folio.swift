import SwiftUI

struct Aurora:View {
    @Environment(\.colorScheme) var scheme
    var plum=false
    var body:some View {
        Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
    }
}
extension View {
    func pane(_ radius:CGFloat=22)->some View {
        background(.primary.opacity(0.08),in:RoundedRectangle(cornerRadius:radius,style:.continuous))
    }
}
struct Orb:View {
    let icon:String
    init(_ icon:String){self.icon=icon}
    var body:some View {
        Image(systemName:icon).font(.system(size:17,weight:.medium)).frame(width:44,height:44)
            .background(.ultraThinMaterial,in:Circle()).overlay(Circle().stroke(.white.opacity(0.18)))
    }
}
struct SubscriptionEntry:View {
    @EnvironmentObject var box:BoxCatalog
    var body:some View {
        NavigationLink {BoxSettings()} label:{
            HStack(spacing:14){
                Image(systemName:"plus.circle.fill").font(.title).foregroundStyle(.blue)
                VStack(alignment:.leading,spacing:5){
                    Text(box.feeds.isEmpty ? "添加站源订阅":"管理订阅").font(.headline)
                    Text(box.feeds.isEmpty ? "粘贴订阅地址，获取站点和首页推荐":"添加、更新或移除订阅").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName:"chevron.right").font(.footnote)
            }.frame(maxWidth:.infinity,alignment:.leading).padding().pane()
        }.buttonStyle(.plain)
    }
}

struct StationList:View {
    @EnvironmentObject var box:BoxCatalog
    let play:(Film)->Void
    @State var term=""
    @State var enabled=false
    @State var group=""
    func kind(_ s:BoxSite)->String {s.utility ? "工具":s.name.split(separator:"|").count==2 ? String(s.name.split(separator:"|")[1]):s.engine}
    var body:some View {
        let sites=box.directory
        let rows=sites.filter{(!enabled || $0.enabled) && (group.isEmpty || group==kind($0)) && (term.isEmpty || ($0.name.replacingOccurrences(of:"|",with:"").localizedCaseInsensitiveContains(term) || $0.name.localizedCaseInsensitiveContains(term)))}
        List {
            SubscriptionEntry().listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            Section {
                Toggle("仅已启用",isOn:$enabled)
                Picker("分类",selection:$group){
                    Text("全部").tag("")
                    ForEach(Array(Set(sites.map(kind))).sorted(),id:\.self){Text($0).tag($0)}
                }
                ForEach($box.feeds){$feed in
                    NavigationLink("配置与站点 · "+feed.name){SitePicker(feed:$feed)}
                }
            }
            Section("显示 \(rows.count) / \(sites.count) · 已启用 \(box.active.count)"){
                ForEach(rows){site in
                    NavigationLink {
                        SingleStation(site:site,play:play)
                    } label:{
                        HStack {
                            Text(site.name)
                            Spacer()
                            Text(site.enabled ? "已启用":site.engine+" · 未启用").font(.caption).foregroundColor(site.enabled ? .green:.secondary)
                        }
                    }
                }
            }
        }.scrollContentBackground(.hidden).background(Aurora(plum:true))
        .navigationTitle("站源（\(sites.count)）").navigationBarTitleDisplayMode(.inline).searchable(text:$term,prompt:"查找站源")
    }
}
struct SingleStation:View {
    @EnvironmentObject var box:BoxCatalog
    let site:BoxSite
    let play:(Film)->Void
    @StateObject private var result=Aggregate()
    @Environment(\.scenePhase) private var phase
    @State private var paused = false
    @State private var categories = [BoxSite.Category]()
    @State private var category: String?
    @State private var criteria = [String:String]()
    private func apply(_ site:BoxSite, _ values:[String:String]) {
        criteria = values
        term = ""
        result.run("",[site],category:category,filters:values)
    }
    private func filters(_ site:BoxSite,_ facets:[BoxSite.Facet]) -> some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack {
                if !criteria.isEmpty { Button("重置") { apply(site,[:]) } }
                ForEach(facets) { facet in
                    let selected = facet.options.first { $0.id == criteria[facet.id] }
                    Menu {
                        Picker(facet.name,selection:Binding<String>(get:{ criteria[facet.id] ?? "" },set:{ value in
                            var updated = criteria
                            updated[facet.id] = value.isEmpty ? nil : value
                            apply(site,updated)
                        })) {
                            Text("不限").tag("")
                            ForEach(facet.options) { option in Text(option.name).tag(option.id) }
                        }
                    } label: {
                        Label(selected?.name ?? facet.name,systemImage:"chevron.down")
                            .font(.subheadline).padding(.horizontal,10).padding(.vertical,7)
                            .background((selected == nil ? Color.secondary : Color.orange).opacity(0.14),in:Capsule())
                    }.tint(selected == nil ? Color.secondary : Color.orange)
                }
            }
        }
    }
    private func browse(_ site: BoxSite, _ id: String?) {
        term = ""
        category = id
        criteria.removeAll()
        result.run("",[site],category:id)
    }
    private func categoryBar(_ site: BoxSite) -> some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack {
                Button("推荐") { browse(site,nil) }.tint(category == nil ? Color.orange : Color.secondary)
                ForEach(categories) { row in
                    Button(row.name) { browse(site,row.id) }.tint(category == row.id ? Color.orange : Color.secondary)
                }
            }.buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
    }
    @State var term=""
    private var management:some View {
        ForEach($box.feeds){$feed in
            if feed.sites.contains(where:{$0.id==site.id}){
                NavigationLink {
                    SitePicker(feed:$feed,initial:site.name)
                } label:{
                    Text("管理启用状态 · "+feed.name)
                }
            }
        }
    }
    var live:BoxSite? {box.active.first{$0.api==site.api && $0.plugin==site.plugin && $0.id==site.id}}
    var body:some View {
        if let current = live, current.isPanel, CatDevice.authorized(current.api),
           let feed = box.feeds.first(where: { $0.sites.contains(where: { $0.id == current.id }) }),
           let url = feed.managementURL {
            SourcePanel(url: url, feedID: feed.id)
        } else {
        ScrollView {
            VStack(alignment:.leading,spacing:16){
                if let current=live, !CatDevice.local(site.api) || CatDevice.authorized(site.api) {
                    if !current.utility {
                        if current.supportsSearch {
                            TextField("输入片名搜索本站",text:$term).submitLabel(.search).padding().pane(14)
                                .onSubmit{category = nil; criteria.removeAll(); result.run(term,[current])}
                        } else { Text("本站仅支持浏览").font(.footnote).foregroundStyle(.secondary) }
                        if !categories.isEmpty { categoryBar(current) }
                        if let channel = categories.first(where:{ $0.id == category }), !channel.facets.isEmpty {
                            filters(current,channel.facets)
                        }
                    }
                    if result.running { HStack { ProgressView("正在读取…"); Spacer(); Button("取消") { result.stop() } } }
                    else if result.results.isEmpty || !result.failures.isEmpty {
                        Text(result.failures.first ?? "本站暂无首页内容，可尝试搜索。").foregroundStyle(.secondary)
                        if result.canRetry { Button("重试本页") { result.retry([current]) } }
                        else { Button("重新加载") { result.run(result.term, [current], category:category,filters:criteria) } }
                    }
                    HitGrid(items:result.results,play:play)
                    if !result.running && result.hasNext && (!result.term.isEmpty || category != nil) {
                        Button("下一页"){result.run(result.term,[current],append:true,category:category,filters:criteria)}
                    }
                } else if CatDevice.local(site.api) {
                    Text(CatDevice.authorized(site.api) ? "请在下方开启本站":"请在订阅管理中重新授权并更新。")
                }
                management
            }.padding().frame(maxWidth:.infinity,alignment:.leading)
        }.background(Aurora(plum:true)).navigationTitle(site.name).navigationBarTitleDisplayMode(.inline)
        .task(id: live?.id) {
            guard let live, !CatDevice.local(live.api) || CatDevice.authorized(live.api) else { result.stop(); return }
            if result.results.isEmpty || !result.failures.isEmpty || result.results.first?.site.id != live.id {
                result.run(term, [live], category:category,filters:criteria)
            }
            if categories.isEmpty, let rows = try? await live.categories(), !Task.isCancelled { categories = rows }
        }
        .onChange(of: phase) { state in
            if state == .background { paused = true }
            if state == .active && paused {
                paused = false
                if let live, !CatDevice.local(live.api) || CatDevice.authorized(live.api),
                   result.results.isEmpty || !result.failures.isEmpty {
                    result.run(result.term, [live],category:category,filters:criteria)
                }
            }
        }
        .onDisappear{result.stop()}
        }
    }
}
struct HitCard:View {
    let hit:BoxHit
    let play:(Film)->Void
    var ready:((Image)->Void)?=nil
    var body:some View {
        NavigationLink {BoxDetail(matches:[hit],play:play)} label:{
            VStack(spacing:7){
                Color.clear.aspectRatio(2.0/3,contentMode:.fit).overlay{ArtTile(url:hit.poster,ready:ready)}
                    .overlay(alignment:.bottomLeading){
                        if !hit.note.isEmpty || !hit.score.isEmpty {
                            Text(hit.score.isEmpty ? hit.note:"评分："+hit.score).lineLimit(1).font(.caption).foregroundStyle(.white).padding(9).frame(maxWidth:.infinity,alignment:.leading).padding(.top,22).background(LinearGradient(colors:[.clear,.black.opacity(0.86)],startPoint:.top,endPoint:.bottom))
                        }
                    }.clipShape(RoundedRectangle(cornerRadius:12))
                Text(hit.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
            }
        }.buttonStyle(.plain)
    }
}
struct HitGrid:View {
    let items:[BoxHit]
    let play:(Film)->Void
    var body:some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:99),spacing:12,alignment:.top)],spacing:18){
            ForEach(items){HitCard(hit:$0,play:play)}
        }
    }
}

struct ShelfLine:Identifiable {
    let id:String
    let hits:[BoxHit]
}
struct OnlineRows:View {
    @EnvironmentObject var box:BoxCatalog
    @AppStorage("home.site") var choice=""
    @State var lines=[ShelfLine]()
    @State var loaded=Set<String>()
    @State var covers=[String:Image]()
    @State var problem=""
    @Binding var waiting:Bool
    @Binding var retry:Int
    @Binding var art:URL?
    @Binding var titles:[String]
    let play:(Film)->Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var rotation = HomeRotation()
    @State private var lastSuccess = Date.distantPast
    @State private var previousScope = [String]()
    @State private var lastRetry = -1
    @State private var generation = UUID()
    @State private var suspended = false
    var eligible: [BoxSite] {
        box.active.filter { !$0.utility && (!CatDevice.local($0.api) || CatDevice.authorized($0.api)) }
    }
    var scope: [String] {
        [choice] + eligible.map(\.id) + box.feeds.map { String($0.date.timeIntervalSince1970) }
    }

    @MainActor func update() async {
        let key = scope
        let run = UUID()
        generation = run
        if previousScope != key {
            previousScope = key
            lines = []; loaded = []; covers = [:]; titles = []; art = nil
            rotation = HomeRotation()
            lastSuccess = .distantPast
        } else if lastRetry == retry && !lines.isEmpty && problem.isEmpty && Date().timeIntervalSince(lastSuccess) < 180 {
            waiting = false
            return
        }
        lastRetry = retry
        let sites = eligible
        guard !sites.isEmpty else {
            waiting = false
            problem = "没有可用内容站，请检查授权和站点开关。"
            return
        }
        let selected = sites.first { $0.id == choice }
        waiting = lines.isEmpty
        problem = ""
        var received = false
        var failure = ""
        defer { if generation == run { waiting = false } }

        func publish(_ name: String, _ hits: [BoxHit]) {
            guard !hits.isEmpty, !Task.isCancelled, generation == run else { return }
            if !received {
                lines = []; loaded = []; covers = [:]; art = nil
                received = true
                lastSuccess = Date()
            }
            append(name, hits)
        }

        for attempt in 0...1 {
            guard !Task.isCancelled, generation == run else { return }
            if attempt == 1 {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
            if let site = selected {
                do {
                    if site.plugin == "cat", let data = try? await site.rpc("classes"),
                       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        if let hits = try? BoxHit.decode(data, site: site) { publish("推荐", hits) }
                        let categories = root["class"] as? [[String: Any]] ?? []
                        for row in categories.prefix(5) {
                            try Task.checkCancellation()
                            let id = BoxHit.str(row["type_id"]), name = BoxHit.str(row["type_name"])
                            guard !id.isEmpty, !name.isEmpty else { continue }
                            if let raw = try? await site.rpc("category", id: id),
                               let hits = try? BoxHit.decode(raw, site: site) { publish(name, hits) }
                        }
                    }
                    if !received {
                        try Task.checkCancellation()
                        let hits = try await site.browse()
                        publish("推荐", hits)
                    }
                } catch { failure = site.name + " · " + error.localizedDescription }
                if !received && !Task.isCancelled { await site.expireSession() }
            } else {
                let working = Set(lines.compactMap { $0.hits.first?.site.id })
                let candidates = rotation.next(sites, previous: working)
                await withTaskGroup(of: (String, [BoxHit], String?).self) { group in
                    var pending = candidates.makeIterator()
                    func enqueue(_ entry: BoxSite) {
                        group.addTask {
                            do {
                                try Task.checkCancellation()
                                return (entry.name, try await entry.browse(), nil)
                            } catch {
                                if !Task.isCancelled { await entry.expireSession() }
                                return (entry.name, [], error.localizedDescription)
                            }
                        }
                    }
                    for _ in 0..<4 { if let next = pending.next() { enqueue(next) } }
                    for await (name, hits, message) in group {
                        guard !Task.isCancelled, generation == run else { group.cancelAll(); return }
                        if let message, failure.isEmpty { failure = name + " · " + message }
                        publish(name, hits)
                        if received && lines.count >= 5 { group.cancelAll(); return }
                        if let next = pending.next() { enqueue(next) }
                    }
                }
            }
            if received { return }
        }
        guard !Task.isCancelled, generation == run else { return }
        let reason = failure.isEmpty ? "站点暂未返回影片，可尝试搜索或更换站点。" : failure
        problem = lines.isEmpty ? reason : "刷新失败，已保留上次推荐。\(reason)"
    }
    @ViewBuilder func cover(_ hit:BoxHit)->some View {
        if let image=covers[hit.id] {
            GeometryReader { g in
                image.resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped()
            }
        } else {ArtTile(url:hit.poster)}
    }
    var displayLines:[ShelfLine] {
        lines.sorted{a,b in loaded.contains(a.id) && !loaded.contains(b.id)}
    }
    func append(_ name:String,_ hits:[BoxHit]){
        guard !lines.contains(where:{$0.id==name}) else {return}
        waiting=false
        if lines.isEmpty || art==nil {art=hits.compactMap(\.poster).first;titles=Array(hits.prefix(8).map(\.title))}
        lines.append(ShelfLine(id:name,hits:hits))
    }
    var body:some View {
        VStack(spacing:24){
            if let first=displayLines.first(where:{$0.hits.contains(where:{$0.poster != nil})}) {
                let posters=Array(first.hits.filter{$0.poster != nil}.prefix(6)).sorted{covers[$0.id] != nil && covers[$1.id]==nil}
                if !posters.isEmpty {
                    TabView {
                        ForEach(posters){hit in
                            NavigationLink {BoxDetail(matches:[hit],play:play)} label:{
                                ZStack(alignment:.bottomLeading){
                                    cover(hit).blur(radius:26)
                                    LinearGradient(colors:[.black.opacity(0.18),.black.opacity(0.85)],startPoint:.top,endPoint:.bottom)
                                    HStack(alignment:.bottom,spacing:16){
                                        cover(hit).frame(width:112,height:168).clipShape(RoundedRectangle(cornerRadius:12))
                                        VStack(alignment:.leading,spacing:9){
                                            Text(hit.site.name).font(.caption.bold()).foregroundStyle(.mint)
                                            Text(hit.title).font(.title2.bold()).lineLimit(3)
                                            Text([hit.year,hit.note].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).lineLimit(2)
                                            Label("查看详情",systemImage:"arrow.right.circle.fill").font(.subheadline.bold())
                                        }.foregroundStyle(.white)
                                    }.padding(18).padding(.bottom,26)
                                }.clipShape(RoundedRectangle(cornerRadius:24)).padding(.horizontal)
                            }.buttonStyle(.plain)
                        }
                    }.tabViewStyle(.page(indexDisplayMode:posters.count>1 ? .always:.never)).frame(height:236)
                }
            }
            ForEach(displayLines){line in
                VStack(spacing:20){
                    NavigationLink {
                        ScrollView {HitGrid(items:line.hits,play:play).padding()}.background(Aurora()).navigationTitle(line.id)
                    } label:{HStack {Text(line.id).font(.headline);Spacer();Image(systemName:"chevron.right")}.padding(.horizontal)}.buttonStyle(.plain)
                    ScrollView(.horizontal,showsIndicators:false){
                        LazyHStack(alignment:.top,spacing:13){
                            ForEach(line.hits){hit in HitCard(hit:hit,play:play,ready:{ image in
                                if covers[hit.id]==nil && covers.count<48 {covers[hit.id]=image}
                                if loaded.isEmpty {art=hit.poster;titles=Array(line.hits.prefix(8).map(\.title))}
                                if !loaded.contains(line.id) {loaded.insert(line.id)}
                            }).frame(width:min(155,(UIScreen.main.bounds.width-44)/3))}
                        }.padding(.horizontal)
                    }
                }
            }

            if !problem.isEmpty {Button {retry+=1} label:{Label(problem+"  重试",systemImage:"arrow.clockwise").font(.footnote).padding(.horizontal)}}
        }.task(id:scope + [String(retry)]) { await update() }
        .onChange(of: scenePhase) { phase in
            if phase == .background { suspended = true }
            if phase == .active && suspended {
                suspended = false
                if lines.isEmpty || !problem.isEmpty || Date().timeIntervalSince(lastSuccess) > 180 { retry += 1 }
            }
        }
    }
}
struct WatchDay:Codable {
    var hours=Array(repeating:0.0,count:24)
    var movies=Set<UUID>()
    var episodes=Set<UUID>()
    var seconds:Double {hours.reduce(0,+)}
    static func key(_ date:Date)->String {"day."+String(Int(Calendar.current.startOfDay(for:date).timeIntervalSince1970))}
    static func load(_ date:Date)->Self {
        guard let data=UserDefaults.standard.data(forKey:key(date)),let row=try? JSONDecoder().decode(Self.self,from:data) else {return Self()}
        return row
    }
    static func record(_ elapsed:Double,_ film:Film){
        let now=Date()
        var row=load(now)
        row.hours[Calendar.current.component(.hour,from:now)]+=elapsed
        if film.series==nil {row.movies.insert(film.id)} else {row.episodes.insert(film.id)}
        UserDefaults.standard.set(try? JSONEncoder().encode(row),forKey:key(now))
    }
}
struct Almanac:View {
    @State var day=Date()
    @State var calendar=false
    let cal=Calendar.current
    var week:[Date] {
        let start=1-cal.component(.weekday,from:day)
        return (0..<7).compactMap{cal.date(byAdding:.day,value:start+$0,to:day)}
    }
    var body:some View {
        let record=WatchDay.load(day)
        VStack(spacing:28){
            HStack(spacing:4){
                ForEach(week,id:\.self){date in
                    let selected=cal.isDate(day,inSameDayAs:date)
                    Button {day=date} label:{
                        VStack(spacing:5){
                            Text("\(cal.component(.day,from:date))").font(.headline)
                            Text(["周日","周一","周二","周三","周四","周五","周六"][cal.component(.weekday,from:date)-1]).font(.caption).foregroundColor(selected ? .pink:.secondary)
                        }.frame(maxWidth:.infinity,minHeight:50).background(.primary.opacity(selected ? 0.12:0),in:RoundedRectangle(cornerRadius:12))
                    }
                }
                Button {calendar.toggle()} label:{Image(systemName:"calendar").padding(6)}.accessibilityLabel("选择日期")
            }.buttonStyle(.plain)
            if calendar {DatePicker("选择日期",selection:$day,displayedComponents:.date).datePickerStyle(.graphical)}
            VStack(alignment:.leading,spacing:16){
                HStack {Text(cal.isDateInToday(day) ? "今天":"观看统计");Spacer();Text(day,style:.date)}.font(.subheadline).foregroundStyle(.secondary)
                HStack(alignment:.bottom){
                    VStack(alignment:.leading,spacing:6){
                        Text("\(record.seconds/3600,specifier:"%.1f") 小时")
                        Text("\(record.movies.count) 部电影")
                        Text("\(record.episodes.count) 集剧")
                    }.font(.title3.bold()).monospacedDigit()
                    Spacer()
                    VStack {
                        HStack(spacing:3){
                            ForEach(0..<24,id:\.self){i in Circle().fill(record.hours[i]>0 ? Color.blue:Color.primary.opacity(0.2)).frame(maxHeight:6)}
                        }
                        HStack {Text("00:00");Spacer();Text("12:00");Spacer();Text("24:00")}.font(.caption2).foregroundStyle(.secondary)
                    }.frame(maxWidth:190)
                }
            }.padding(20).pane()
            VStack(alignment:.leading,spacing:12){
                Text("历史观看 · 近 70 天").foregroundStyle(.secondary)
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3),count:14),spacing:3){
                    ForEach(-69...0,id:\.self){i in
                        let date=cal.date(byAdding:.day,value:i,to:Date()) ?? Date()
                        let duration=WatchDay.load(date).seconds
                        Button {day=date} label:{
                            RoundedRectangle(cornerRadius:4).fill(duration>0 ? Color.blue.opacity(min(1,0.35+duration/5400)):Color.primary.opacity(0.1)).frame(height:26)
                        }.accessibilityLabel(Text(date,style:.date))
                    }
                }
            }.padding(18).pane()
        }
    }
}

struct MoreSources:View {
    @EnvironmentObject var box:BoxCatalog
    @StateObject private var results=Aggregate()
    let play:(Film)->Void
    private let origin: Film?
    private let excluded: String?
    @State private var scope = ""
    @State private var query: String
    @State private var submitted: String
    @AppStorage("query.exact") private var exact = false

    init(hit:BoxHit,play:@escaping(Film)->Void) {
        self.play=play
        origin=nil
        excluded="box:"+hit.site.id
        _query=State(initialValue:hit.title)
        _submitted=State(initialValue:hit.title)
    }
    init(origin:Film,play:@escaping(Film)->Void) {
        self.play=play
        self.origin=origin
        excluded=origin.source
        _query=State(initialValue:origin.series ?? origin.title)
        _submitted=State(initialValue:"")
    }
    var choices:[BoxSite] { box.searchSites(scope).filter { "box:" + $0.id != excluded } }
    var matches:[BoxHit] { results.results.filter { !exact || $0.title.localizedCaseInsensitiveCompare(submitted) == .orderedSame } }
    private func submit() {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        submitted = term
        results.run(term,choices)
    }
    var body:some View {
        List {
            if let origin {
                Section("正在播放") {
                    Text(origin.series ?? origin.title).font(.headline)
                    Text((origin.episode == nil ? "" : origin.label + " · ") + (origin.position > 0 ? origin.timeText : "00:00"))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Section {
                SearchScopePicker(scope:$scope,includeLibrary:false)
                Toggle("精确匹配片名",isOn:$exact)
                HStack {
                    TextField("输入片名",text:$query).submitLabel(.search).onSubmit { submit() }
                    Button("搜索") { submit() }.buttonStyle(.borderless)
                        .disabled(query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || choices.isEmpty)
                }
            } footer: {
                Text("搜索会把片名发送至所选范围内的 \(choices.count) 个其他站点。")
            }
            if origin == nil { NavigationLink { StationList(play:play) } label: { Text("管理站源") } }
            if choices.isEmpty { Text("当前范围没有其他可搜索站点。") }
            else if !submitted.isEmpty {
                if results.running {
                    HStack {
                        ProgressView(value:Double(results.progress),total:Double(max(1,results.count)))
                        Button("停止") { results.stop() }
                    }
                } else if matches.isEmpty { Text("当前页未找到匹配的影片。") }
                ForEach(matches){item in
                    NavigationLink {BoxDetail(matches:[item],play:play,resumeFrom:origin)} label:{
                        HStack {
                            ArtTile(url:item.poster).frame(width:54,height:78).clipShape(RoundedRectangle(cornerRadius:8))
                            VStack(alignment:.leading,spacing:6){
                                Text(item.title)
                                Text(item.site.name+" · "+item.year+" "+item.note).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !results.running && results.hasNext { Button("加载更多") { results.run(submitted,choices,append:true) } }
                if results.canRetry { Button("仅重试失败站点") { results.retry(choices) } }
                ForEach(results.failures.indices,id:\.self){Text(results.failures[$0]).font(.caption).foregroundStyle(.secondary)}
            }
        }.scrollContentBackground(.hidden).background(Aurora()).navigationTitle("换源")
        .onAppear { if !submitted.isEmpty && results.term.isEmpty { submit() } }
        .onChange(of:choices.map(\.id)) { _ in
            results.stop()
            if origin == nil { submit() } else { submitted = "" }
        }
        .onChange(of:query) { newValue in
            if newValue.trimmingCharacters(in:.whitespacesAndNewlines) != submitted { results.stop(); submitted = "" }
        }
        .onDisappear {results.stop()}
    }
}

import WebKit

struct SourcePanelLink: View {
    let feed: BoxFeed
    var body: some View {
        if let url = feed.managementURL {
            NavigationLink {
                SourcePanel(url: url, feedID: feed.id)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("配置与网盘登录").font(.headline)
                        Text(feed.name).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "externaldrive.badge.person.crop") }
            }
        }
    }
}

private struct SourcePanel: View {
    let url: URL
    let feedID: UUID
    @State private var request: URLRequest?
    @State private var error = ""
    @State private var attempt = 0

    var body: some View {
        Group {
            if !error.isEmpty {
                VStack(spacing: 16) { Text(error); Button("重新连接") { attempt += 1 } }.padding()
            } else if let request {
                PanelWeb(request: request, feedID: feedID, error: $error).id(attempt)
            } else { ProgressView("正在打开源配置…") }
        }
        .navigationTitle("配置与网盘登录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("刷新") { attempt += 1 } }
        .task(id: attempt) {
            request = nil
            error = ""
            do {
                if CatDevice.local(url) && !CatDevice.authorized(url) {
                    throw Issue("请回到「站源订阅」，点该源的「更新」并授权本机运行。")
                }
                let next = try await CatDevice.request(url)
                try Task.checkCancellation()
                request = next
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
struct PanelWeb:UIViewRepresentable {
    private static var stores = [UUID: WKWebsiteDataStore]()
    static func forget(_ id: UUID) { stores[id] = nil }
    let request:URLRequest
    let feedID: UUID
    @Binding var error:String
    func makeCoordinator()->Delegate {Delegate($error, origin: request.url)}
    func makeUIView(context:Context)->WKWebView {
        let config=WKWebViewConfiguration()
        let store = Self.stores[feedID] ?? WKWebsiteDataStore.nonPersistent()
        Self.stores[feedID] = store
        config.websiteDataStore = store
        let web=WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate=context.coordinator
        web.allowsBackForwardNavigationGestures=true
        web.load(request)
        return web
    }
    func updateUIView(_ web:WKWebView,context:Context){}
    final class Delegate:NSObject,WKNavigationDelegate {
        var error:Binding<String>
        let origin: URL?
        init(_ error:Binding<String>, origin: URL?){self.error=error;self.origin=origin}
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            guard let url=action.request.url else {decisionHandler(.cancel);return}
            let sameOrigin = url.scheme == origin?.scheme && url.host == origin?.host && url.port == origin?.port
            if sameOrigin || (action.targetFrame?.isMainFrame==false && url.scheme=="https") {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
                if url.scheme=="https",action.navigationType == .linkActivated {UIApplication.shared.open(url)}
            }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError err: Error) {
            if (err as NSError).code != NSURLErrorCancelled { error.wrappedValue = err.localizedDescription }
        }
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError err:Error){
            if (err as NSError).code != NSURLErrorCancelled {error.wrappedValue=err.localizedDescription}
        }
        func webView(_ webView:WKWebView,decidePolicyFor response:WKNavigationResponse,decisionHandler:@escaping(WKNavigationResponsePolicy)->Void){
            if response.isForMainFrame,let http=response.response as? HTTPURLResponse,http.statusCode>=400 {
                error.wrappedValue="配置中心请求失败 · HTTP \(http.statusCode)"
                decisionHandler(.cancel)
            } else {decisionHandler(.allow)}
        }
    }
}
