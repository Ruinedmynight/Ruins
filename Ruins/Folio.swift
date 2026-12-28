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
                    NavigationLink("批量管理 · "+feed.name){SitePicker(feed:$feed)}
                }
            }
            Section("显示 \(rows.count) / \(sites.count) · 已启用 \(box.active.count)"){
                ForEach(rows){site in
                    NavigationLink {
                        if site.isPanel {CatPanel()} else {SingleStation(site:site,play:play)}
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
    @State var term=""
    @AppStorage("cat.node.consent") var token=""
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
    var live:BoxSite? {box.active.first{$0.api==site.api && $0.plugin==site.plugin && ($0.id==site.id || CatDevice.local(site.api))}}
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16){
                if let current=live, !CatDevice.local(site.api) || token==CatDevice.bodyHash {
                    if !current.utility {
                        TextField("输入片名搜索本站",text:$term).submitLabel(.search).padding().pane(14)
                            .onSubmit{result.run(term,[current])}
                    }
                    if result.running {ProgressView("正在读取…")}
                    else if result.results.isEmpty {Text(result.failures.first ?? "本站暂无首页内容，可尝试搜索。").foregroundStyle(.secondary)}
                    HitGrid(items:result.results,play:play)
                    if !result.running && result.hasNext && !result.term.isEmpty {
                        Button("下一页"){result.run(result.term,[current],append:true)}
                    }
                } else if CatDevice.local(site.api) {
                    Text(token==CatDevice.bodyHash ? "请在下方开启本站":"请在订阅管理中重新授权并更新。")
                }
                management
            }.padding().frame(maxWidth:.infinity,alignment:.leading)
        }.background(Aurora(plum:true)).navigationTitle(site.name).navigationBarTitleDisplayMode(.inline)
        .task(id:(live?.id ?? "")+token){if let live, !CatDevice.local(site.api) || CatDevice.allowed {result.run("",[live])}}
        .onDisappear{result.stop()}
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
    @AppStorage("cat.node.consent") var token=""
    @State var lines=[ShelfLine]()
    @State var loaded=Set<String>()
    @State var covers=[String:Image]()
    @State var problem=""
    @Binding var waiting:Bool
    @State var retry=0
    @Binding var art:URL?
    @Binding var titles:[String]
    let play:(Film)->Void
    var source:BoxSite? {
        let options=box.active.filter{!$0.utility && (!CatDevice.local($0.api) || token==CatDevice.bodyHash)}
        return options.first{$0.id==choice} ?? options.min{$0.priority<$1.priority}
    }
    @MainActor func update() async {
        lines=[];loaded=[];covers=[:];problem="";art=nil;titles=[]
        guard let site=source else {waiting=false;problem="没有能展示推荐的内容站，请检查订阅授权或启用状态。";return}
        waiting=true
        defer {if !Task.isCancelled {waiting=false}}
        if choice.isEmpty {
            let eligible=box.active.filter{!$0.utility && (!CatDevice.local($0.api) || CatDevice.allowed)}.sorted{$0.priority<$1.priority}
            var types=Set<String>()
            let unique=eligible.filter{types.insert(String($0.name.split(separator:"|").last ?? "")).inserted}
            var seen=Set<String>()
            let candidates=Array((Array(unique.prefix(4))+eligible).filter{seen.insert($0.id).inserted}.prefix(10))
            await withTaskGroup(of:(String,[BoxHit]).self){group in
                var pending=candidates.makeIterator()
                func enqueue(_ entry:BoxSite){
                    group.addTask {
                        let hits=(try? await entry.browse()) ?? []
                        return (entry.name,hits)
                    }
                }
                for _ in 0..<4 {if let next=pending.next(){enqueue(next)}}
                for await (name,hits) in group {
                    if Task.isCancelled {group.cancelAll();return}
                    if !hits.isEmpty {
                        append(name,hits)
                        waiting=false
                    }
                    if lines.count>=5 {group.cancelAll();return}
                    if let next=pending.next(){enqueue(next)}
                }
            }
            if !Task.isCancelled && lines.isEmpty {problem="推荐站点未返回内容，点此重试或从右上角指定站点。"}
            return
        }
        do {
            if site.plugin=="cat",let data=try? await site.rpc("classes"),
               let root=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
               let classes=root["class"] as? [[String:Any]] {
                if let hits=try? BoxHit.decode(data,site:site),!hits.isEmpty,!Task.isCancelled {append("推荐",hits)}
                for row in classes.prefix(5){
                    try Task.checkCancellation()
                    let id=BoxHit.str(row["type_id"]),name=BoxHit.str(row["type_name"])
                    if id.isEmpty || name.isEmpty || lines.contains(where:{$0.id==name}) {continue}
                    if let raw=try? await site.rpc("category",id:id),let hits=try? BoxHit.decode(raw,site:site),!hits.isEmpty,!Task.isCancelled {
                        append(name,hits)
                    }
                }
            }
            if lines.isEmpty {
                try Task.checkCancellation()
                let hits=try await site.browse()
                try Task.checkCancellation()
                if hits.isEmpty {throw Issue("暂无推荐，可切换首页站源或搜索片名。")}
                append("推荐",hits)
            }
        } catch {
            guard !Task.isCancelled else {return}
            let reason=error.localizedDescription

            if !Task.isCancelled {problem=site.name+" · "+reason}
        }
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
        }.task(id:choice+String(retry)+box.active.map(\.id).joined()){await update()}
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
    let hit:BoxHit
    let play:(Film)->Void
    var choices:[BoxSite] {box.active.filter{!$0.utility && $0.id != hit.site.id}}
    var body:some View {
        List {
            NavigationLink {StationList(play:play)} label:{Text("管理站源 · 另有 \(choices.count) 个已启用内容站")}
            if results.running {ProgressView(value:Double(results.progress),total:Double(max(1,results.count)))}
            else if results.results.isEmpty {Text(choices.isEmpty ? "请先启用其他内容站":"其他站点未找到匹配的影片。")}
            ForEach(results.results){item in
                NavigationLink {BoxDetail(matches:[item],play:play)} label:{
                    HStack {
                        ArtTile(url:item.poster).frame(width:54,height:78).clipShape(RoundedRectangle(cornerRadius:8))
                        VStack(alignment:.leading,spacing:6){
                            Text(item.title)
                            Text(item.site.name+" · "+item.year+" "+item.note).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            ForEach(results.failures,id:\.self){Text($0).font(.caption).foregroundStyle(.secondary)}
        }.scrollContentBackground(.hidden).background(Aurora()).navigationTitle(hit.title)
        .task(id:choices.map(\.id)){results.run(hit.title,choices)}
        .onDisappear {results.stop()}
    }
}

#if targetEnvironment(simulator) && DEBUG
import Libmpv
extension BoxCatalog {
    @MainActor func liveCheck() async {
        let dir=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        var report=""
        func note(_ value:String){
            report+=value+"\n"
            try? report.write(to:dir.appendingPathComponent("probe.txt"),atomically:true,encoding:.utf8)
        }
        try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        note("BEGIN")
        UserDefaults.standard.set(CatDevice.bodyHash,forKey:"cat.node.consent")
        do {
            let message=try await subscribe(CatDevice.address,"猫爪")
            note(message+" active \(active.count)")
            for key in ["hanxiaoquan","animemodu","wexDuBoKu","wexYueYue"] {
                guard let site=active.first(where:{$0.api.path.contains("/"+key+"/")}) else {continue}
                do {
                    let hits=try await site.search(key=="animemodu" ? "海贼王":"中国",page:1)
                    note(key+" search \(hits.count) posters \(hits.filter{$0.poster != nil}.count)")
                    guard let hit=hits.first else {continue}
                    let item=try await site.details(hit)
                    note("detail lines \(item.lines.count)")
                    guard let a=item.lines.first?.episodes.first?.action else {continue}
                    let data=try await site.rpc("play",id:a.raw,flag:a.flag)
                    let (url,web)=try BoxSite.playback(data,base:site.api)
                    note("play URL local \(CatDevice.local(url)) web \(web)")
                    if web {continue}
                    let engine=CompatiblePlayer()
                    let canvas=MovieSurface(frame:CGRect(x:0,y:0,width:192,height:108))
                    let window=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first?.windows.first
                    window?.addSubview(canvas)
                    engine.headers=BoxSite.playbackOptions(data,base:site.api).1
                    engine.silent=true
                    engine.start(canvas,url,1)
                    for _ in 0..<60 {
                        try await Task.sleep(nanoseconds:250_000_000)
                        if !engine.error.isEmpty || engine.seconds>2 {break}
                    }
                    let width=engine.width
                    note("mpv video width \(width) seconds \(engine.seconds)")
                    engine.stop()
                    canvas.removeFromSuperview()
                    if width>0 && engine.seconds>1 {break}
                } catch {note(key+" "+String(error.localizedDescription.prefix(140)))}
            }
        } catch {note("subscribe "+String(error.localizedDescription.prefix(160)))}
        note("END")
    }
}
#endif

import WebKit
extension BoxSite {
    var isPanel:Bool {CatDevice.local(api) && api.deletingLastPathComponent().lastPathComponent=="baseset"}
}
struct CatPanel:View {
    @EnvironmentObject var box:BoxCatalog
    @State var request:URLRequest?
    @State var error=""
    @State var attempt=0
    var body:some View {
        Group {
            if !box.directory.contains(where:{$0.isPanel}) || !CatDevice.allowed {
                VStack(spacing:16){
                    Text("请先添加猫爪订阅，授权本机运行后可登录网盘。")
                    SubscriptionEntry()
                }.padding()
            } else if !error.isEmpty {
                VStack {Text(error);Button("重新连接"){attempt+=1}}.padding()
            } else if let request {
                PanelWeb(request:request,error:$error).id(attempt)
            } else {ProgressView("正在打开配置中心…")}
        }.navigationTitle("配置中心").navigationBarTitleDisplayMode(.inline)
        .toolbar {Button("刷新"){attempt+=1}}
        .task(id:attempt){
            request=nil;error=""
            guard CatDevice.allowed,box.directory.contains(where:{$0.isPanel}) else {return}
            do {request=try await CatDevice.request(CatDevice.config.deletingLastPathComponent().appendingPathComponent("website"))}
            catch {self.error=error.localizedDescription}
        }
    }
}
struct PanelWeb:UIViewRepresentable {
    let request:URLRequest
    @Binding var error:String
    func makeCoordinator()->Delegate {Delegate($error)}
    func makeUIView(context:Context)->WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web=WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate=context.coordinator
        web.allowsBackForwardNavigationGestures=true
        web.load(request)
        return web
    }
    func updateUIView(_ web:WKWebView,context:Context){}
    final class Delegate:NSObject,WKNavigationDelegate {
        var error:Binding<String>
        init(_ error:Binding<String>){self.error=error}
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            guard let url=action.request.url else {decisionHandler(.cancel);return}
            if CatDevice.local(url) || (action.targetFrame?.isMainFrame==false && url.scheme=="https") {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
                if url.scheme=="https",action.navigationType == .linkActivated {UIApplication.shared.open(url)}
            }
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
