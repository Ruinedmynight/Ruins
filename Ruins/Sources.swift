import SwiftUI

struct ImportActions: View {
    @EnvironmentObject private var nav: Navigation
    var body: some View {
        Button { nav.pick(.videos) } label: { Label("本地视频与同名字幕", systemImage: "folder") }
        Button { nav.showURL = true } label: { Label("网络视频与片单地址", systemImage: "link") }
        Button { nav.pick(.playlist) } label: { Label("JSON 或 M3U 文件", systemImage: "doc.text") }
    }
}

struct StationPicker: View {
    @EnvironmentObject private var box: BoxCatalog
    @AppStorage("home.site") private var preferred = ""
    var body: some View {
        Picker("首页推荐", selection: $preferred) {
            Text("自动").tag("")
            ForEach(box.active.filter { !$0.utility }) { Text($0.name).tag($0.id) }
        }
    }
}

struct Connections: View {
    @EnvironmentObject private var box: BoxCatalog
    @EnvironmentObject private var nav: Navigation
    @EnvironmentObject private var db: Library
    @State private var refreshing: String?
    var playlists: [String] { Set(db.films.compactMap(\.source).filter { Catalog.web($0) != nil }).sorted() }

    @AppStorage("sources.recent") private var recent = ""
    @State private var disabledOnly = false
    private var visibleFeeds: [BoxFeed] {
        let order = recent.components(separatedBy: ",")
        return box.feeds.filter { !disabledOnly || $0.inactive }.sorted { a,b in
            let left = order.firstIndex(of: a.id.uuidString) ?? Int.max
            let right = order.firstIndex(of: b.id.uuidString) ?? Int.max
            return left == right ? a.date > b.date : left < right
        }
    }
    private var overview: some View {
        NavigationLink { StationList(play: nav.play) } label: {
            HStack(spacing: 16) {
                Image(systemName:"rectangle.stack.fill").font(.title).foregroundStyle(.orange)
                    .frame(width:54,height:54).background(.orange.opacity(0.14),in:RoundedRectangle(cornerRadius:16))
                VStack(alignment:.leading,spacing:5) {
                    Text("全部站点").font(.headline)
                    Text("\(box.feeds.count) 个订阅 · \(box.active.count) / \(box.directory.count) 已启用")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }.padding(.vertical,8)
        }
    }
    private var subscriptions: some View {
        Section {
            if box.feeds.isEmpty {
                SubscriptionEntry()
            } else {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:12) {
                        ForEach(visibleFeeds.prefix(disabledOnly ? box.feeds.count : 8)) { feed in
                            NavigationLink {
                                if let index = box.feeds.firstIndex(where: { $0.id == feed.id }) {
                                    SitePicker(feed:$box.feeds[index])
                                }
                            } label: { SubscriptionCard(feed:feed) }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if visibleFeeds.isEmpty { Text("没有已关闭的订阅").foregroundStyle(.secondary) }
            }
        } header: {
            HStack {
                Text("我的订阅").font(.headline).foregroundStyle(.primary)
                Spacer()
                if !box.feeds.isEmpty {
                    Button(disabledOnly ? "最近使用" : "已关闭") { disabledOnly.toggle() }
                    NavigationLink("查看全部") { BoxSettings() }.buttonStyle(.borderless)
                }
            }.textCase(nil).padding(.bottom,4)
        }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }
    var body: some View {
        List {
            Section {
                overview
                if box.active.contains(where: { $0.plugin == "cat" && !$0.utility }) {
                    NavigationLink { SiteHealth(play: nav.play) } label: { Label("站点检测",systemImage:"waveform.path.ecg") }
                }
            }
            subscriptions
            Section("导入") { ImportActions() }
            ServerSection { server in AnyView(CollectionView(source: server.key, title: server.name)) }
            if !playlists.isEmpty {
                Section("已订阅的片单") {
                    ForEach(playlists, id: \.self) { source in
                        if let url = Catalog.web(source) {
                            VStack(alignment: .leading, spacing: 10) {
                                NavigationLink(url.host ?? "片单") { CollectionView(source: source, title: url.lastPathComponent) }
                                HStack {
                                    Text(url.lastPathComponent).font(.caption).lineLimit(1)
                                    Spacer()
                                    Button(refreshing == source ? "刷新中" : "刷新") {
                                        refreshing = source
                                        Task {
                                            defer { refreshing = nil }
                                            do { try db.sync(try await downloadList(url), from: source) }
                                            catch { db.error = error.localizedDescription }
                                        }
                                    }
                                    Button("退订", role: .destructive) {
                                        do { try db.unsubscribe(source) } catch { db.error = error.localizedDescription }
                                    }
                                }.buttonStyle(.borderless).disabled(refreshing != nil)
                            }
                        }
                    }
                }
            }
        }.navigationTitle("点播源").toolbar { ToolbarItem(placement:.navigationBarTrailing) { NavigationLink { BoxSettings() } label: { Label("添加订阅",systemImage:"plus") } } }
    }
}

struct Preferences: View {
    @EnvironmentObject private var db: Library
    @AppStorage("theme") private var theme = 0
    @AppStorage("playerMode") private var mode = 0
    @AppStorage("speed") private var speed = 1.0
    @AppStorage("chat") private var chat = true
    @AppStorage("player.thinProgress") private var thinProgress = true
    @AppStorage("player.swipeEpisodes") private var swipeEpisodes = false
    @AppStorage("player.seekStep") private var step = 10
    @AppStorage("outroSeconds") private var outro = 0
    @AppStorage("autoNext") private var next = false
    @AppStorage("player.renew") private var renew = true
    @AppStorage("tryRoutes") private var retry = false
    var body: some View {
        Form {
            Section("现在观看") {
                Picker("外观", selection: $theme) {
                    Text("深色").tag(0)
                    Text("浅色").tag(1)
                    Text("跟随系统").tag(2)
                }
                StationPicker()
                NavigationLink("站源订阅") { BoxSettings() }
            }
            Section("播放") {
                Picker("内核", selection: $mode) {
                    Text("自动").tag(0)
                    Text("系统").tag(1)
                    Text("mpv").tag(2)
                }
                Picker("默认倍速", selection: $speed) {
                    ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                        Text("\(rate, specifier: "%g")×").tag(rate)
                    }
                }
                Toggle("沉浸模式细进度条",isOn:$thinProgress)
                Toggle("自动连播", isOn: $next)
                Toggle("上下滑动切集",isOn:$swipeEpisodes)
                Picker("双击快进或快退",selection:$step) {
                    ForEach([5,10,15,30],id:\.self) { Text("\($0) 秒").tag($0) }
                }
                Picker("片尾跳过按钮",selection:$outro) {
                    Text("关闭").tag(0)
                    ForEach([30,60,90,120,180],id:\.self) { Text("剩余 \($0) 秒").tag($0) }
                }
                Toggle("中断后刷新播放地址",isOn:$renew)
                Toggle("失败时切换线路", isOn: $retry)
                Toggle("显示弹幕", isOn: $chat)
            }
            Section("内容服务") {
                NavigationLink("字幕与弹幕样式") { Form { TrackPreferences() }.navigationTitle("字幕与弹幕") }
                NavigationLink("在线字幕") { Form { SubPreferences() }.navigationTitle("在线字幕") }
                NavigationLink("海报与简介") { Form { MetadataOptions() }.navigationTitle("TMDB") }
            }
            Section("Ruins 1.2.0") {
                Link("AMSMB2 · LGPL 2.1", destination: URL(string: "https://github.com/amosavian/AMSMB2")!)
                Link("MPVKit", destination: URL(string: "https://github.com/mpvkit/MPVKit")!)
            }
        }.navigationTitle("设置")
    }
}

private struct SubscriptionCard: View {
    @EnvironmentObject private var box: BoxCatalog
    let feed: BoxFeed
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Image(systemName:feed.runsLocally ? "iphone" : "globe").font(.title3)
                Spacer()
                if box.refreshing.contains(feed.id) { ProgressView() }
                else if box.failures[feed.id] != nil { Label("更新失败",systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                else { Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary) }
            }
            Text(feed.name).font(.headline).lineLimit(1)
            Text(feed.profile?.allowed == false ? "已停止 · 等待授权" :
                 feed.inactive ? "已关闭 · 点按管理" : "\(feed.sites.filter(\.enabled).count) 个站点已启用")
                .font(.caption).foregroundStyle(.secondary)
            Text(feed.runsLocally ? "本机 · " + String(feed.id.uuidString.prefix(4)) : feed.url.host ?? "网络订阅")
                .lineLimit(1).font(.caption.bold()).foregroundStyle(feed.inactive ? Color.secondary : Color.orange)
        }.padding(16).frame(width:192,alignment:.leading)
        .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:20))
    }
}
