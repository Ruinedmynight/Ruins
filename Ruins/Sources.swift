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

    var body: some View {
        List {
            Section("导入") { ImportActions() }
            Section("订阅与工具") {
                NavigationLink { BoxSettings() } label: { Label("站源订阅", systemImage: "plus.circle") }
                NavigationLink { StationList(play: nav.play) } label: {
                    LabeledContent("全部站点", value: "\(box.active.count) / \(box.directory.count)")
                }
                NavigationLink("站点检测") { SiteHealth(play: nav.play) }
                NavigationLink("猫爪配置中心") { CatPanel() }
            }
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
        }.navigationTitle("片源")
    }
}

struct Preferences: View {
    @EnvironmentObject private var db: Library
    @AppStorage("theme") private var theme = 0
    @AppStorage("playerMode") private var mode = 0
    @AppStorage("speed") private var speed = 1.0
    @AppStorage("chat") private var chat = true
    @AppStorage("autoNext") private var next = false
    @AppStorage("tryRoutes") private var retry = false
    var body: some View {
        Form {
            Section("放映厅") {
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
                Toggle("自动连播", isOn: $next)
                Toggle("失败时切换线路", isOn: $retry)
                Toggle("显示弹幕", isOn: $chat)
            }
            Section("内容服务") {
                NavigationLink("字幕与弹幕样式") { Form { TrackPreferences() }.navigationTitle("字幕与弹幕") }
                NavigationLink("在线字幕") { Form { SubPreferences() }.navigationTitle("在线字幕") }
                NavigationLink("海报与简介") { Form { MetadataOptions() }.navigationTitle("TMDB") }
            }
            Section("Ruins 1.0") {
                Button("恢复示例短片") {
                    do { try db.addShorts() } catch { db.error = error.localizedDescription }
                }
                Link("AMSMB2 · LGPL 2.1", destination: URL(string: "https://github.com/amosavian/AMSMB2")!)
                Link("MPVKit", destination: URL(string: "https://github.com/mpvkit/MPVKit")!)
            }
        }.navigationTitle("设置")
    }
}
