import SwiftUI
import AVFoundation

struct SiteCheck:Identifiable {
    let site:BoxSite
    var id:String {site.id}
    var count=0
    var episodes=0
    var state="待检测"
    var resolved=false
    var readable=false
    var elapsed=0.0
    var hit:BoxHit?
    static func check(_ site:BoxSite,query:String) async->SiteCheck {
        let began=Date()
        var r=SiteCheck(site:site)
        var stage="搜索"
        do {
            let hits=try await site.search(query,page:1)
            r.count=hits.count
            if let hit=hits.first {
                r.hit=hit
                try Task.checkCancellation()
                stage="详情"
                let item=try await site.details(hit)
                r.hit=item
                r.episodes=item.lines.reduce(0){$0+$1.episodes.count}
                guard let first=item.lines.first?.episodes.first else {throw Issue("没有可用剧集")}
                try Task.checkCancellation()
                stage="解析"
                var url=first.url
                if let action=first.action {
                    let raw=try await site.rpc("play",id:action.raw,flag:action.flag)
                    let result=try BoxSite.playback(raw,base:site.api)
                    guard !result.1 else {throw Issue("返回网页，请在播放器打开")}
                    url=result.0
                }
                r.resolved=true
                stage="媒体"
                try Task.checkCancellation()
                let asset=AVURLAsset(url:url)
                let limit=Task {
                    do {try await Task.sleep(nanoseconds:10_000_000_000);asset.cancelLoading()} catch {}
                }
                defer {limit.cancel()}
                r.readable=try await withTaskCancellationHandler(operation:{try await asset.load(.isPlayable)},onCancel:{asset.cancelLoading()})
                r.state=r.readable ? "系统播放器可读取":"已解析，建议尝试 mpv"
            } else {r.state="搜索无匹配"}
        } catch {r.state=stage+" · "+error.localizedDescription}
        r.elapsed=Date().timeIntervalSince(began)
        return r
    }
}

@MainActor final class HealthRun:ObservableObject {
    @Published var rows=[SiteCheck]()
    @Published var active=false
    @Published var total=0
    private var work:Task<Void,Never>?
    private var revision=UUID()
    func stop(){revision=UUID();work?.cancel();active=false}
    func run(_ sites:[BoxSite],_ query:String) {
        stop()
        rows=[];active=true;total=sites.count
        let key=revision
        work=Task {
            await withTaskGroup(of:SiteCheck.self){ group in
                var it=sites.makeIterator()
                func next(){
                    guard let site=it.next() else {return}
                    group.addTask {await SiteCheck.check(site,query:query)}
                }
                next();next()
                for await row in group {
                    guard !Task.isCancelled,key==revision else {group.cancelAll();return}
                    rows.append(row)
                    next()
                }
            }
            if revision==key {active=false}
        }
    }
}
struct SiteHealth:View {
    @EnvironmentObject var box:BoxCatalog
    let play:(Film)->Void
    @StateObject private var run=HealthRun()
    @State private var query=""
    @State private var filter=0
    var sites:[BoxSite]{box.active.filter{$0.plugin=="cat" && $0.supportsSearch}}
    var visible:[SiteCheck] {run.rows.filter{filter==0 || (filter==1 ? $0.resolved:!$0.resolved)}}
    var body:some View {
        List {
            Section {
                TextField("输入要检测的片名",text:$query).autocorrectionDisabled()
                if run.active {Button("停止检测",role:.destructive){run.stop()}}
                else {
                    Button("检测已开启的 \(sites.count) 个猫爪站点"){
                        run.run(sites,query.trimmingCharacters(in:.whitespacesAndNewlines))
                    }.disabled(sites.isEmpty || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                NavigationLink("管理站点"){BoxSettings()}
            } footer:{Text("仅向已启用的内容站点发送关键词。逐站检查首条结果、首集和系统播放器可读性；可能使用移动数据。实际播放请点进详情。")}
            if run.total>0 {
                Section {
                    ProgressView(value:Double(run.rows.count),total:Double(run.total)).tint(.mint)
                    Text("完成 \(run.rows.count)/\(run.total)    已解析 \(run.rows.filter{$0.resolved}.count)    可读取 \(run.rows.filter{$0.readable}.count)").font(.caption.monospacedDigit())
                    Picker("结果",selection:$filter){Text("全部").tag(0);Text("已解析").tag(1);Text("需检查").tag(2)}.pickerStyle(.segmented)
                }
                ForEach(visible) { row in
                    if let item=row.hit {NavigationLink {BoxDetail(matches:[item],play:play)} label:{cell(row)}}
                    else {cell(row)}
                }
            }
        }.navigationTitle("猫爪站点检测").navigationBarTitleDisplayMode(.inline).onDisappear{run.stop()}
    }
    func cell(_ row:SiteCheck)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Circle().fill(row.readable ? Color.mint:row.resolved ? Color.blue:Color.orange).frame(width:8,height:8)
                Text(row.site.name).font(.headline).lineLimit(1)
                Spacer()
                Text("\(row.elapsed,specifier:"%.1f")s").font(.caption.monospacedDigit())
            }
            Text("搜索 \(row.count) 条 · 选集 \(row.episodes) 条").font(.caption)
            Text(row.state).foregroundStyle(.secondary).font(.caption).lineLimit(3)
        }.padding(.vertical,5)
    }
}

struct NodeVitals:View {
    let profile: CatProfile
    struct Summary:Decodable {
        let version:String
        let seconds:Int
        let configured:Int
        let active:Int
        let requests:Int
        let failures:Int
    }
    @State private var summary:Summary?
    @State private var error=""
    @State private var checking=false
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Label("Node.js "+(summary?.version ?? "18.20.4"),systemImage:"cpu").font(.headline)
                Spacer()
                if checking {ProgressView()}
                else {Button {Task{await refresh()}} label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.borderless).accessibilityLabel("刷新运行状态")}
            }
            if let s=summary {
                Label("本机运行 · \(s.configured) 站 · \(s.seconds/60) 分钟",systemImage:"checkmark.circle.fill").foregroundStyle(.mint).font(.subheadline)
                HStack {
                    metric(s.requests,"站点请求")
                    metric(s.active,"进行中")
                    metric(s.failures,"异常响应")
                }
                Text("仅统计本次启动后的站点请求，包括部分站点不提供的接口。").font(.caption2).foregroundStyle(.secondary)
            } else if !error.isEmpty {Text(error).font(.footnote).foregroundStyle(.secondary)}
        }.padding(.vertical,5).task {await refresh()}
    }
    func metric(_ value:Int,_ label:String)->some View {
        VStack {Text(String(value)).font(.title3.bold().monospacedDigit());Text(label).font(.caption2)}
            .frame(maxWidth:.infinity).padding(.vertical,10).background(.teal.opacity(0.10),in:RoundedRectangle(cornerRadius:12))
    }
    @MainActor func refresh() async {
        checking=true;defer{checking=false}
        do {
            let u=profile.config.deletingLastPathComponent().appendingPathComponent("ruins/status")
            let r=try await CatDevice.request(u)
            summary=try JSONDecoder().decode(Summary.self,from:try await CatDevice.read(r))
            error=""
        } catch {summary=nil;self.error=error.localizedDescription}
    }
}

struct SitePicker:View {
    @EnvironmentObject var box: BoxCatalog
    @State private var confirmingStop = false
    @State private var restart = false
    @State private var starting = false
    @State private var startupError = ""
    @State private var refreshTask: Task<Void,Never>?
    private var refreshControls: some View {
        Section {
            if let reason = box.failures[feed.id] {
                Label("更新失败，已保留原有站点",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                Text(reason).font(.footnote)
            }
            if box.refreshing.contains(feed.id) {
                HStack { ProgressView("正在更新"); Spacer(); Button("取消") { refreshTask?.cancel() } }
            } else {
                Button(box.failures[feed.id] == nil ? "更新此订阅" : "重试更新") {
                    refreshTask = Task { await box.refresh(feed) }
                }
            }
        } footer: { Text("上次成功更新 " + feed.date.formatted(date:.abbreviated,time:.shortened)) }
        .onDisappear { refreshTask?.cancel() }
    }
    @AppStorage("sources.recent") private var recent = ""
    @EnvironmentObject private var navigation: Navigation
    @Binding var feed:BoxFeed
    init(feed:Binding<BoxFeed>,initial:String=""){
        self._feed=feed
        self._filter=State(initialValue:initial)
    }
    @State private var filter=""
    @State private var enabledOnly=false
    @State private var genre=""
    func group(_ site:BoxSite)->String {
        if site.utility {return "工具"}
        guard site.plugin=="cat" else {return site.engine}
        let parts=site.name.split(separator:"|")
        return parts.count==2 ? String(parts[1]):"其他"
    }
    var groups:[String]{Array(Set(feed.sites.map(group))).sorted()}
    func matches(_ site:BoxSite)->Bool {
        (!enabledOnly || site.enabled) && (genre.isEmpty || group(site)==genre) &&
        (filter.isEmpty || site.name.localizedCaseInsensitiveContains(filter) || site.engine.localizedCaseInsensitiveContains(filter))
    }
    var body:some View {
        List {
            if feed.profile?.allowed != false && !starting { SourcePanelLink(feed: feed); refreshControls }
            if let profile = feed.profile {
                Section("本机运行") {
                    if profile.allowed && !starting {
                        NavigationLink("模块更新与自有片单") {
                            CatDashboard(profile: profile, feedID: feed.id).defaultAppStorage(profile.prefs)
                        }
                        Button("停止此源并撤销授权", role: .destructive) { confirmingStop = true }
                            .confirmationDialog("仅停止当前源，保留其配置。", isPresented: $confirmingStop) {
                                Button("确认停止", role: .destructive) { PanelWeb.forget(feed.id); profile.revoke(); box.objectWillChange.send() }
                            }
                    } else {
                        Button("重新授权并启动") { restart = true }.disabled(starting)
                            .confirmationDialog("允许此源在本机运行？模块可访问文件与网络，仅授权可信来源。",isPresented:$restart) {
                                Button("信任并启动") {
                                    profile.authorize()
                                    box.objectWillChange.send()
                                    starting = true
                                }
                            }
                        if starting { ProgressView("正在启动") }
                    }
                    if !startupError.isEmpty { Text(startupError).foregroundStyle(.secondary) }
                }
            }
            Section {
                Picker("类型",selection:$genre) {
                    Text("全部类型").tag("")
                    ForEach(groups,id:\.self){g in Text(g).tag(g)}
                }
                Toggle("仅显示已启用",isOn:$enabledOnly)
                HStack {
                    Button("启用筛选内的猫爪站点"){
                        feed.sites=feed.sites.map{site in
                            var s=site
                            if matches(site) && site.plugin=="cat" && !site.utility {s.enabled=true}
                            return s
                        }
                    }.disabled(!feed.sites.contains{$0.plugin=="cat" && !$0.utility && matches($0) && !$0.enabled})
                    Spacer()
                    Button("关闭筛选项",role:.destructive){
                        feed.sites=feed.sites.map{site in var s=site;if matches(site){s.enabled=false};return s}
                    }
                }.font(.subheadline).buttonStyle(.borderless)
                if feed.sites.contains(where:{$0.plugin==nil}) {
                    Button("开启全部普通接口"){feed.sites=feed.sites.map{site in var s=site;if site.plugin==nil{s.enabled=true};return s}}
                }
            } footer:{Text("启用后，聚合搜索会向对应内容站点发送关键词。建议先按类型筛选。")}
            Section("显示 \(feed.sites.filter(matches).count) · 已启用 \(feed.sites.filter(\.enabled).count)") {
                ForEach($feed.sites){$site in
                    if matches(site){
                        HStack {
                        Toggle(isOn:$site.enabled){
                            VStack(alignment:.leading,spacing:5){
                                Text(site.name).font(.subheadline.bold())
                                Text(site.utility ? "工具接口 · 不参与聚合搜索":site.engine+" · "+(site.plugin?.hasPrefix("csp_")==true ? site.plugin ?? "":site.api.host ?? "")).font(.caption).foregroundStyle(.secondary)
                            }
                        }.tint(.teal)
                        if site.enabled && !site.utility && feed.profile?.allowed != false {
                            NavigationLink { SingleStation(site:site,play:navigation.play) } label: { Image(systemName:"play.circle").font(.title2).accessibilityLabel("浏览本站") }.buttonStyle(.borderless).frame(width:48)
                        }
                        }
                    }
                }
            }
        }.navigationTitle(feed.name).navigationBarTitleDisplayMode(.inline)
        .searchable(text:$filter,prompt:"搜索站点或接口类型")
        .onAppear {
            let id = feed.id.uuidString
            recent = ([id] + recent.components(separatedBy:",").filter { !$0.isEmpty && $0 != id }).prefix(8).joined(separator:",")
        }
        .task(id:starting) {
            guard starting, let profile = feed.profile else { return }
            defer { starting = false }
            startupError = ""
            do { try await IslandNode.shared.ready(profile) }
            catch { profile.revoke(); startupError = error.localizedDescription }
            box.objectWillChange.send()
        }
    }
}
